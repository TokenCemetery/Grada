import Foundation
import GradaDomain

/// Reads FIT files, and turns what they hold into results.
nonisolated extension FITImport {
    /// Stored with every value imported from files, so it must never change.
    static let sourceID = "fitFiles"

    /// The name saved as the origin of a file's data, given the brand of the device that recorded it, or nil if unknown.
    /// The app words it, in the language of the import.
    public typealias DeviceLabel = @Sendable (_ brand: String?) -> String

    /// What the files say about `days`.
    func batch(for days: DateInterval) -> HealthBatch {
        func holds(_ date: Date) -> Bool { date >= days.start && date < days.end }
        var batch = HealthBatch(days: days)
        batch.workouts = workouts.filter { holds($0.start) }
        batch.sleepNights = sleepNights.filter { holds($0.wakeDay) }
        batch.sleepSessions = sleepSessions.filter { holds($0.wakeDay) }
        batch.overnight = overnight.filter { holds($0.wakeDay) }
        batch.daily[.restingHeartRate] = restingHeartRate.filter { holds($0.day) }
        batch.hrvMethod = hrvMethod
        batch.origins = origins.mapValues { $0.filter { holds($0.key) } }
        return batch
    }

    /// Reads every FIT file in `urls`, looking inside folders such as an unzipped Garmin export, and hands those that
    /// decode to `store`, some at a time. The same night, reading or workout found in several files counts once.
    /// `deviceLabel` names what recorded a file; see `DeviceLabel`.
    @concurrent static func read(_ urls: [URL], calendar: Calendar, deviceLabel: @escaping DeviceLabel,
                                 store: ([FITFileData]) async throws -> Void = { _ in }) async throws -> FITImport {
        var reader = Reader(calendar: calendar, deviceLabel: deviceLabel)
        var unsaved: [FITFileData] = []
        func read(_ file: URL) async throws {
            guard let data = reader.read(file) else { return }
            unsaved.append(data)
            // An export can hold thousands of files, too much to keep in memory.
            if unsaved.count >= 50 {
                try await store(unsaved)
                unsaved = []
            }
        }
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                // Hidden files include the `._` stubs macOS leaves in copied folders, which aren't FIT files.
                let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)?
                    .compactMap { $0 as? URL } ?? []
                for file in files.sorted(by: { $0.path < $1.path }) {
                    switch file.pathExtension.lowercased() {
                    case "fit": try await read(file)
                    case "zip": reader.result.failures.append(Failure(file: file.lastPathComponent, reason: .zipped))
                    default: break
                    }
                }
            } else {
                try await read(url)
            }
        }
        if !unsaved.isEmpty { try await store(unsaved) }
        return reader.finish()
    }

    /// FIT message and field numbers from the FIT SDK profile.
    private enum Message {
        static let fileID = 0, session = 18, monitoringHeartRate = 211, sleepLevel = 275
        static let hrvStatusSummary = 370, hrvValue = 371
    }

    /// Collects what files hold, whether just picked or stored.
    struct Reader {
        let calendar: Calendar
        let deviceLabel: DeviceLabel
        var result = FITImport()
        var workouts: [String: WorkoutSummary] = [:]
        /// Keyed by start, so a night found in two files counts once.
        var sleep: [Date: (period: SleepPeriod, device: String)] = [:]
        var hrvReadings: [Date: (value: Double, device: String)] = [:]
        var hrvSummaries: [Date: (value: Double, device: String)] = [:]
        var restingHeartRate: [Date: (time: Date, value: Double, device: String)] = [:]

        init(calendar: Calendar, deviceLabel: @escaping DeviceLabel) {
            self.calendar = calendar
            self.deviceLabel = deviceLabel
        }

        /// Adds `file` and returns it; nil, with a failure noted, if it can't be read.
        mutating func read(_ file: URL) -> FITFileData? {
            do {
                let data = try Data(contentsOf: file)
                let messages = try FITDecoder.decode(data)
                add(messages)
                return FITFileData(name: file.lastPathComponent, data: data, messages: messages)
            } catch let error as FITError {
                result.failures.append(Failure(file: file.lastPathComponent, reason: .undecodable(error)))
            } catch {
                result.failures.append(Failure(file: file.lastPathComponent, reason: .unreadable(error.localizedDescription)))
            }
            return nil
        }

        mutating func add(_ messages: [FITMessage]) {
            result.filesRead += 1

            let manufacturer = messages.first { $0.number == Message.fileID }?.fields[1]
            // The HRV messages are Garmin's own, and its watches measure RMSSD.
            if manufacturer != 1, messages.contains(where: { [Message.hrvValue, Message.hrvStatusSummary].contains($0.number) }) {
                result.hrvMethod = .unknown
            }
            let device = deviceLabel(FITImport.brand(manufacturer))
            var levels: [(time: Date, level: Int64)] = []
            for message in messages {
                switch message.number {
                case Message.session:
                    if let workout = FITImport.workout(message, device: device) { workouts[workout.id] = workout }
                case Message.sleepLevel:
                    if let time = message.timestamp, let level = message.fields[0] { levels.append((time, level)) }
                case Message.hrvValue:
                    if let time = message.timestamp, let value = message.fields[0] { hrvReadings[time] = (Double(value) / 128, device) }
                case Message.hrvStatusSummary:
                    if let time = message.timestamp, let value = message.fields[1] { hrvSummaries[time] = (Double(value) / 128, device) }
                case Message.monitoringHeartRate:
                    // A 0 is the watch's "no reading", such as just after midnight, so the message is skipped rather than
                    // replacing the day's value (#263). Field 0 stands in only when field 1 is missing, as before: field 0
                    // isn't the day's value, so falling back to it would replace the day's real one too.
                    if let time = message.timestamp, let value = message.fields[1] ?? message.fields[0], value > 0 {
                        let day = calendar.startOfDay(for: time)
                        if time >= restingHeartRate[day]?.time ?? .distantPast { restingHeartRate[day] = (time, Double(value), device) }
                    }
                default: break
                }
            }
            // Each sleep level lasts until the next one; the last only marks the end.
            levels.sort { $0.time < $1.time }
            for (current, next) in zip(levels, levels.dropFirst()) {
                guard let stage = FITImport.stage(current.level), next.time > current.time else { continue }
                sleep[current.time] = (SleepPeriod(start: current.time, end: next.time, stage: stage), device)
            }
        }

        mutating func finish() -> FITImport {
            result.workouts = workouts.values.sorted { $0.start > $1.start }

            let sleeps = SleepNight.separateSleeps(sleep.values.sorted { $0.period.start < $1.period.start },
                                                   start: { $0.period.start }, end: { $0.period.end })
            var vitals: [Date: OvernightVitals] = [:]
            for sleep in sleeps {
                let periods = SleepTimeline.withoutOverlaps(sleep.items.map(\.period))
                guard periods.contains(where: { $0.stage != .awake }) else { continue }
                result.sleepSessions.append(SleepRecording(wakeDay: SleepNight.wakeDay(forEnd: sleep.span.end, calendar: calendar),
                                                           periods: periods, origin: Set(sleep.items.map(\.device)).sorted().joined(separator: ", ")))
            }
            for (day, recordings) in Dictionary(grouping: result.sleepSessions, by: \.wakeDay) {
                guard let night = SleepTimeline.night(recordings) else { continue }
                result.sleepNights.append(night.night)
                result.origins[.sleep, default: [:]][day] = night.origin.map { [$0] }
                let asleep = night.periods.filter { $0.stage != .awake }
                vitals[day] = OvernightVitals(wakeDay: day, bedtime: asleep.map(\.start).min(), wakeTime: asleep.map(\.end).max())
            }

            // Nightly HRV: the average of the night's readings, else the watch's own nightly average.
            var hrv: [Date: (values: [Double], device: String)] = [:]
            for (time, reading) in hrvReadings {
                hrv[SleepNight.wakeDay(forEnd: time, calendar: calendar), default: ([], reading.device)].values.append(reading.value)
            }
            for (time, summary) in hrvSummaries {
                let day = SleepNight.wakeDay(forEnd: time, calendar: calendar)
                if hrv[day] == nil { hrv[day] = ([summary.value], summary.device) }
            }
            for (day, night) in hrv {
                vitals[day, default: OvernightVitals(wakeDay: day)].hrv = Baseline.average(night.values)
                result.origins[.overnightHRV, default: [:]][day] = [night.device]
            }
            result.overnight = vitals.values.sorted { $0.wakeDay < $1.wakeDay }
            result.sleepNights.sort { $0.wakeDay < $1.wakeDay }

            result.restingHeartRate = restingHeartRate.map { DayValue(day: $0.key, value: $0.value.value) }.sorted { $0.day < $1.day }
            for (day, reading) in restingHeartRate { result.origins[.restingHeartRate, default: [:]][day] = [reading.device] }
            return result
        }
    }

    /// A FIT `session` as a workout; its ID is its start time, which is the same in every copy of the file.
    private static func workout(_ session: FITMessage, device: String) -> WorkoutSummary? {
        guard let seconds = session.fields[8] ?? session.fields[7], seconds > 0 else { return nil }
        let duration = TimeInterval(seconds) / 1000
        // The end time less elapsed time (7), which unlike timer time (8) includes pauses.
        let elapsed = TimeInterval(session.fields[7] ?? seconds) / 1000
        guard let start = session.date(2) ?? session.timestamp?.addingTimeInterval(-elapsed) else { return nil }
        let type = activityType(sport: session.fields[5], subSport: session.fields[6])
        return WorkoutSummary(
            id: "fit-\(Int(start.timeIntervalSince(FITMessage.epoch)))",
            start: start,
            duration: duration,
            symbol: type.symbol,
            energyKcal: session.fields[11].map(Double.init),
            averageHeartRate: session.fields[16].map(Double.init),
            source: sourceID,
            origin: device,
            activityType: type.rawValue
        )
    }

    /// FIT `sport` and `sub_sport` values Grada names; others become a generic workout.
    private static func activityType(sport: Int64?, subSport: Int64?) -> WorkoutActivityType {
        switch (sport, subSport) {
        case (1, _): .running
        case (2, _), (21, _): .cycling
        case (5, _): .swimming
        case (11, _): .walking
        case (17, _): .hiking
        case (15, _), (4, 14): .rowing
        case (4, 15): .elliptical
        case (12, _): .crossCountrySkiing
        case (13, _): .downhillSkiing
        case (10, 20): .traditionalStrengthTraining
        case (10, 43): .yoga
        case (10, 70): .highIntensityIntervalTraining
        default: .other
        }
    }

    /// FIT `sleep_level`: 1 awake, 2 light, 3 deep, 4 REM; 0 (unmeasurable) is skipped.
    private static func stage(_ level: Int64) -> SleepStage? {
        switch level {
        case 1: .awake
        case 2: .core
        case 3: .deep
        case 4: .rem
        default: nil
        }
    }

    /// FIT `manufacturer` values of brands whose watches and bike computers export FIT files.
    private static func brand(_ manufacturer: Int64?) -> String? {
        switch manufacturer {
        case 1: "Garmin"
        case 23: "Suunto"
        case 32: "Wahoo"
        case 123: "Polar"
        case 260: "Zwift"
        case 267: "Bryton"
        case 289: "Hammerhead"
        case 294: "COROS"
        default: nil
        }
    }
}
