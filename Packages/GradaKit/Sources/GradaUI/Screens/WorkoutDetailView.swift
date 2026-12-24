#if os(iOS)
import Charts
import GradaDesign
import GradaDomain
import GradaPresentation
import MapKit
import SwiftUI

/// Opens one workout's screen.
struct WorkoutRoute: Hashable {
    let workout: WorkoutSummary
}

/// One workout, the way Garmin and Whoop show it: key stats, training load, heart rate by zone,
/// splits and route. Sections without data are left out.
struct WorkoutDetailView: View {
    let workout: WorkoutSummary
    @Environment(\.healthSource) private var source
    @State private var detail: WorkoutDetail?
    @AppStorage(SettingsKey.colorBlindPalette) private var colorBlind = false
    @State private var maxHeartRate: Double?
    @State private var loaded = false

    private var color: Color { WorkoutColors.color(symbol: workout.symbol) }
    private var end: Date { workout.start.addingTimeInterval(workout.duration) }
    private var units: DistanceUnits { DistanceUnits(symbol: workout.symbol) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header
                DetailSection(title: String(localized: "Summary", bundle: .module)) { stats }
                if let effort = detail?.effort {
                    DetailSection(title: String(localized: "Effort", bundle: .module)) { EffortView(effort: effort, duration: workout.duration) }
                }
                if let detail, let maxHeartRate, !detail.heartRate.isEmpty {
                    let zones = HeartRateZones.time(detail.heartRate, end: end, maxHeartRate: maxHeartRate)
                    DetailSection(title: String(localized: "Training Load", bundle: .module)) { TrainingLoadView(timeInZones: zones) }
                    DetailSection(title: String(localized: "Heart Rate", bundle: .module)) {
                        HeartRateChart(readings: detail.heartRate, start: workout.start, end: end, maxHeartRate: maxHeartRate)
                        ZoneRows(seconds: zones, maxHeartRate: maxHeartRate)
                    }
                } else if loaded, detail?.heartRate.isEmpty == false {
                    DetailSection(title: String(localized: "Heart Rate Zones", bundle: .module)) {
                        Text("Add your birth date in Apple Health to see heart rate zones and training load.", bundle: .module)
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                if let detail {
                    let splits = Splits.make(track: detail.distanceTrack, heartRate: detail.heartRate,
                                             start: workout.start, length: units.splitMeters)
                    if splits.count > 1 {
                        DetailSection(title: String(localized: "Splits", bundle: .module)) { SplitsTable(splits: splits, units: units) }
                    }
                    if detail.route.count > 1 {
                        DetailSection(title: String(localized: "Route", bundle: .module)) { RouteMap(route: detail.route, color: color) }
                    }
                }
                if !loaded {
                    ProgressView().frame(maxWidth: .infinity).padding()
                }
            }
            .padding(.horizontal)
            .padding(.bottom)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(workout.name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: workout.id) {
            detail = try? await source.workoutDetail(workout)
            maxHeartRate = (try? await HealthProfile.load(from: source))?.maxHeartRate
            loaded = true
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: workout.symbol)
                .font(.title2)
                .foregroundStyle(color)
                .frame(width: 52, height: 52)
                .background(color.opacity(0.15), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(workout.name).font(.title2.weight(.semibold))
                Text("\(workout.start.formatted(.dateTime.weekday(.wide).day().month(.wide))), \(workout.start.formatted(date: .omitted, time: .shortened))–\(end.formatted(date: .omitted, time: .shortened))", bundle: .module)
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
    }

    private var stats: some View {
        let whole = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0))
        var items: [(label: String, value: String)] = [(String(localized: "Duration", bundle: .module), DurationText.hoursMinutes(workout.duration))]
        if let meters = detail?.distance, meters > 0 {
            items.append((String(localized: "Distance", bundle: .module), units.distance(meters)))
            items.append(units.paceOrSpeed(meters: meters, seconds: workout.duration))
        }
        if let kcal = workout.energyKcal { items.append((String(localized: "Calories", bundle: .module), String(localized: "\(kcal.formatted(whole)) kcal", bundle: .module, comment: "Energy in kilocalories"))) }
        if let average = workout.averageHeartRate { items.append((String(localized: "Avg Heart Rate", bundle: .module), String(localized: "\(average.formatted(whole)) bpm", bundle: .module, comment: "Heart rate in beats per minute"))) }
        if let highest = detail?.maxHeartRate { items.append((String(localized: "Max Heart Rate", bundle: .module), String(localized: "\(highest.formatted(whole)) bpm", bundle: .module, comment: "Heart rate in beats per minute"))) }
        if let climb = detail?.elevationGain { items.append((String(localized: "Elevation Gain", bundle: .module), units.elevation(climb))) }
        // Colored like the Recovery Heart Rate card: orange at or below Cole's cut-off (#131).
        var colors: [String: Color] = [:]
        if let recovery = detail?.heartRateRecovery {
            let label = String(localized: "Recovery HR", bundle: .module, comment: "Heart rate fall in the minute after the workout")
            items.append((label, String(localized: "\(recovery.formatted(whole)) bpm", bundle: .module, comment: "Heart rate in beats per minute")))
            colors[label] = HeartRateRecovery.rating(recovery).text(colorBlind: colorBlind)
        }
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3), alignment: .leading, spacing: 12) {
            ForEach(items, id: \.label) { item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.label).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                    Text(item.value).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(colors[item.label] ?? .primary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// Zone colors as Garmin draws them: grey, blue, green, orange, red.
enum ZoneColors {
    static func color(_ zone: Int) -> Color {
        switch zone {
        case 1: .gray
        case 2: .blue
        case 3: .green
        case 4: .orange
        default: .red
        }
    }
}

/// The effort rating out of 10, whose it is, and the session-RPE load it makes with the workout's minutes (#134).
private struct EffortView: View {
    let effort: WorkoutEffort
    let duration: TimeInterval

    var body: some View {
        // The load uses the score as shown, so the two always multiply out.
        let shown = effort.score.rounded()
        let score = shown.formatted(.number.precision(.fractionLength(0)))
        let load = Int(SessionRPE.load(effort: shown, duration: duration).rounded())
        let whose = effort.isEstimate ? String(localized: "Apple's estimate", bundle: .module) : String(localized: "Your rating", bundle: .module)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(score)/10", bundle: .module, comment: "Workout effort rating out of 10")
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text(whose).font(.headline).foregroundStyle(.secondary)
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Effort Load", bundle: .module).font(.caption).foregroundStyle(.secondary)
                    Text("\(load)", bundle: .module).font(.headline).monospacedDigit()
                }
            }
            Text("Effort load is the rating times the workout's minutes (session RPE). In one study (Foster et al. 2001) it rose and fell with heart rate load (TRIMP) over steady and interval cycling and basketball, on a higher scale of its own.", bundle: .module)
                .font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Effort \(score) out of 10, \(whose), effort load \(load)", bundle: .module))
    }
}

/// Edwards TRIMP as a big number over a bar split by how much each heart rate zone added.
private struct TrainingLoadView: View {
    let timeInZones: [TimeInterval]

    var body: some View {
        let byZone = TrainingLoad.edwardsTRIMPByZone(timeInZones: timeInZones)
        let total = byZone.reduce(0, +)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(Int(total.rounded()))", bundle: .module)
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text("TRIMP", bundle: .module).font(.headline).foregroundStyle(.secondary)
            }
            GeometryReader { proxy in
                HStack(spacing: 2) {
                    ForEach(byZone.indices.filter { byZone[$0] > 0 }, id: \.self) { index in
                        Capsule().fill(ZoneColors.color(index + 1))
                            .frame(width: max(proxy.size.width * byZone[index] / max(total, 1) - 2, 4))
                    }
                }
            }
            .frame(height: 12)
            Text("Minutes in each heart rate zone weighted 1 to 5 and added up (Edwards TRIMP). A higher number is a harder workout; compare it with your other workouts, as there's no published scale for what a score means.", bundle: .module)
                .font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Training load \(Int(total.rounded())) TRIMP", bundle: .module))
    }
}

/// Heart rate across the workout over its zone bands, the line colored by the zone it was in.
private struct HeartRateChart: View {
    let readings: [TimedValue]
    let start: Date
    let end: Date
    let maxHeartRate: Double

    var body: some View {
        let low = min((readings.map(\.value).min() ?? 60) - 10, maxHeartRate * 0.5)
        let domain = low...max(maxHeartRate, readings.map(\.value).max() ?? 0)
        // Gradient stops at the zone bounds, so the line changes color where it crosses into a zone. The
        // gradient spans the line's own bounds, lowest to highest reading, not the chart's.
        let lowest = readings.map(\.value).min() ?? 0
        let span = max((readings.map(\.value).max() ?? 0) - lowest, 1)
        let stops = [Gradient.Stop(color: ZoneColors.color(1), location: 0)] + HeartRateZones.lowerBounds.enumerated().flatMap { index, bound in
            let location = max(0, min(1, (bound * maxHeartRate - lowest) / span))
            return [Gradient.Stop(color: ZoneColors.color(max(index, 1)), location: location),
                    Gradient.Stop(color: ZoneColors.color(index + 1), location: location)]
        }
        Chart {
            // Each zone's band behind the line, cut to the plotted range so the axis isn't stretched to fit.
            ForEach(HeartRateZones.lowerBounds.indices, id: \.self) { index in
                let bandLow = max(HeartRateZones.lowerBounds[index] * maxHeartRate, domain.lowerBound)
                let bandHigh = index + 1 < HeartRateZones.lowerBounds.count
                    ? min(HeartRateZones.lowerBounds[index + 1] * maxHeartRate, domain.upperBound) : domain.upperBound
                if bandLow < bandHigh {
                    RectangleMark(yStart: .value(Text("Low", bundle: .module), bandLow), yEnd: .value(Text("High", bundle: .module), bandHigh))
                        .foregroundStyle(ZoneColors.color(index + 1).opacity(0.15))
                        .accessibilityHidden(true)
                }
            }
            ForEach(readings, id: \.date) { reading in
                LineMark(x: .value(Text("Time", bundle: .module), reading.date), y: .value(Text("Heart rate", bundle: .module), reading.value))
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                    .foregroundStyle(LinearGradient(stops: stops, startPoint: .bottom, endPoint: .top))
            }
        }
        .chartYScale(domain: domain)
        .chartXScale(domain: start...end)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.hour().minute())
            }
        }
        .frame(height: 160)
        .accessibilityLabel(Text("Heart rate during the workout", bundle: .module))
    }
}

/// Time in each zone, zone 5 first, with a bar for its share of the workout.
private struct ZoneRows: View {
    let seconds: [TimeInterval]
    let maxHeartRate: Double

    var body: some View {
        let total = max(seconds.reduce(0, +), 1)
        VStack(spacing: 8) {
            ForEach((1...seconds.count).reversed(), id: \.self) { zone in
                let share = seconds[zone - 1] / total
                let low = Int((HeartRateZones.lowerBounds[zone - 1] * maxHeartRate).rounded())
                let high = zone < seconds.count ? Int((HeartRateZones.lowerBounds[zone] * maxHeartRate).rounded()) - 1 : Int(maxHeartRate.rounded())
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Zone \(zone)", bundle: .module).font(.subheadline.weight(.semibold)).foregroundStyle(ZoneColors.color(zone))
                        Text("\(low)–\(high) bpm", bundle: .module).font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .frame(width: 84, alignment: .leading)
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(ZoneColors.color(zone).opacity(0.2))
                            Capsule().fill(ZoneColors.color(zone)).frame(width: proxy.size.width * share)
                        }
                    }
                    .frame(height: 10)
                    Text(DistanceUnits.clock(seconds[zone - 1]))
                        .font(.subheadline).monospacedDigit()
                        .frame(width: 56, alignment: .trailing)
                    Text("\(Int((share * 100).rounded()))%", bundle: .module)
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        .frame(width: 36, alignment: .trailing)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Zone \(zone), \(DistanceUnits.clock(seconds[zone - 1])), \(Int((share * 100).rounded())) percent", bundle: .module))
            }
        }
        .padding(.top, 8)
    }
}

private struct SplitsTable: View {
    let splits: [Splits.Split]
    let units: DistanceUnits

    var body: some View {
        let fastest = splits.filter { $0.meters >= units.splitMeters }.map { $0.duration }.min()
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
            GridRow {
                Text(units.splitName)
                Text("Time", bundle: .module, comment: "Splits table column: time for the split")
                Text("Pace", bundle: .module).gridColumnAlignment(.trailing)
                Text("Avg HR", bundle: .module).gridColumnAlignment(.trailing)
            }
            .font(.caption).foregroundStyle(.secondary)
            Divider()
            ForEach(splits.indices, id: \.self) { index in
                let split = splits[index]
                let isPartial = split.meters < units.splitMeters
                GridRow {
                    Text(isPartial ? (split.meters / units.splitMeters).formatted(.number.precision(.fractionLength(2))) : "\(index + 1)")
                    Text(DistanceUnits.clock(split.duration))
                    Text(units.pace(meters: split.meters, seconds: split.duration))
                        .fontWeight(split.duration == fastest && !isPartial ? .bold : .regular)
                    Text(split.averageHeartRate.map { "\(Int($0.rounded()))" } ?? "–", bundle: .module)
                }
                .font(.subheadline).monospacedDigit()
            }
        }
    }
}

/// The GPS route as a line on a map, start and finish marked.
private struct RouteMap: View {
    let route: [RoutePoint]
    let color: Color

    var body: some View {
        let coordinates = route.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        Map(initialPosition: .automatic, interactionModes: []) {
            MapPolyline(coordinates: coordinates).stroke(color, lineWidth: 4)
            if let first = coordinates.first {
                Annotation(coordinate: first) {
                    Circle().fill(.green).stroke(.white, lineWidth: 2).frame(width: 12, height: 12)
                } label: {
                    Text("Start", bundle: .module)
                }
            }
            if let last = coordinates.last {
                Annotation(coordinate: last) {
                    Circle().fill(.red).stroke(.white, lineWidth: 2).frame(width: 12, height: 12)
                } label: {
                    Text("Finish", bundle: .module)
                }
            }
        }
        .frame(height: 220)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityLabel(Text("Route map", bundle: .module))
    }
}
#endif
