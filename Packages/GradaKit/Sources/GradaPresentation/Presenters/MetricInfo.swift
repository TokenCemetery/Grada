import Foundation
import GradaDomain

/// Which blocks a metric's detail screen shows.
enum DetailFamily {
    case total, vital, sleep, training, score
}

/// Where a detail screen was opened: a card for `day`, or for today when `day` is nil.
public struct MetricRoute: Hashable {
    public let kind: CardKind
    public var day: Date?

    public init(kind: CardKind, day: Date? = nil) {
        self.kind = kind
        self.day = day
    }
}

extension CardKind {
    /// Workouts Calendar opens the Calendar tab on Training instead of a detail screen.
    public var opensCalendar: Bool { self == .last30Days }

    var family: DetailFamily {
        switch self {
        case .steps, .activeEnergy, .exerciseMinutes, .intensityMinutes, .distance, .floors, .standHours, .dayIntensity, .last30Days: .total
        case .heartRate, .restingHeartRate, .hrv, .oxygenSaturation, .respiratoryRate, .wristTemperature, .vo2Max,
             .heartRateRecovery, .weight, .bloodPressure, .mobility: .vital
        case .sleepDuration, .sleepStages, .sleepNeed, .sleepConsistency, .sleepScore: .sleep
        case .lastWorkout, .weeklyTraining, .sports, .strain, .recoveryTime, .racePredictor, .trainingReadiness, .loadFocus: .training
        case .healthStatus, .recovery, .resources, .healthAge, .hrvStatus: .score
        }
    }

    /// The Apple Health quantity behind daily-total and vital cards.
    var quantityMetric: QuantityMetric? {
        switch self {
        case .steps: .steps
        case .activeEnergy: .activeEnergy
        case .exerciseMinutes: .exerciseMinutes
        case .distance: .distance
        case .floors: .floors
        case .restingHeartRate, .heartRate: .restingHeartRate
        case .hrv: .hrv
        case .oxygenSaturation: .oxygenSaturation
        case .respiratoryRate: .respiratoryRate
        case .wristTemperature: .wristTemperature
        case .vo2Max, .racePredictor: .vo2Max
        case .weight: .bodyMass
        case .bloodPressure: .bloodPressureSystolic
        case .mobility: .walkingSpeed
        default: nil
        }
    }

    /// The calendar type this metric belongs to.
    public var calendarMetric: CalendarMetric {
        if self == .lastWorkout || self == .sports || self == .last30Days { return .workouts }
        return switch category {
        case .heart: .health
        case .sleep: .recovery
        case .activity, .training, .history: .activity
        case .body: .health
        case .status: self == .recovery || self == .resources ? .recovery : .health
        }
    }

    /// Scores this metric feeds into.
    var affects: [CardKind] {
        switch self {
        case .hrv: [.healthStatus, .recovery, .hrvStatus]
        case .respiratoryRate: [.healthStatus, .recovery]
        case .restingHeartRate: [.healthStatus, .recovery, .resources, .healthAge, .dayIntensity]
        case .oxygenSaturation, .wristTemperature: [.healthStatus]
        case .heartRate: [.resources, .dayIntensity, .strain]
        case .vo2Max: [.racePredictor, .healthAge]
        case .sleepDuration, .sleepStages: [.recovery, .sleepNeed, .sleepScore, .resources, .healthAge]
        default: []
        }
    }

    /// Metrics a score is built from.
    var basedOn: [CardKind] {
        switch self {
        case .healthStatus: [.hrv, .restingHeartRate, .respiratoryRate, .oxygenSaturation, .wristTemperature]
        case .recovery: [.hrv, .restingHeartRate, .sleepDuration, .respiratoryRate]
        case .resources: [.heartRate, .restingHeartRate, .sleepStages]
        case .healthAge: [.steps, .sleepDuration, .restingHeartRate, .vo2Max, .exerciseMinutes]
        case .intensityMinutes: [.heartRate, .restingHeartRate, .exerciseMinutes]
        case .dayIntensity: [.heartRate, .restingHeartRate]
        case .hrvStatus: [.hrv]
        case .sleepScore: [.sleepStages]
        case .strain: [.heartRate]
        case .loadFocus: [.lastWorkout]
        case .trainingReadiness: [.sleepScore, .recoveryTime, .hrvStatus, .strain, .sleepNeed]
        case .recoveryTime: [.lastWorkout, .recovery]
        default: []
        }
    }

    /// The imported data a card is built from, for "Data from" on its detail screen. Heart rate through
    /// the day is read live from Apple Health rather than imported, so it has no stored origin.
    public var dataKinds: [DataKind] {
        var kinds: [DataKind] = switch self {
        case .heartRate: []
        case .sleepDuration, .sleepStages, .sleepNeed, .sleepConsistency: [.sleep]
        case .standHours: [.standHours]
        case .lastWorkout, .weeklyTraining, .sports, .heartRateRecovery: [.workouts]
        case .weight: [.bodyMass, .bodyFat, .leanBodyMass, .height]
        case .bloodPressure: [.bloodPressureSystolic, .bloodPressureDiastolic]
        case .mobility: [.walkingSpeed, .walkingSteadiness, .walkingStepLength, .walkingAsymmetry]
        case .recovery, .hrvStatus, .healthStatus: [.overnightHRV]
        default: quantityMetric.map { [DataKind($0)] } ?? []
        }
        for kind in basedOn.flatMap(\.dataKinds) where !kinds.contains(kind) { kinds.append(kind) }
        return kinds
    }

    /// The cards a detail screen links to: what this score is based on, or else what this metric affects.
    /// Retired inputs link to their replacement, which also lists what the retired card affected.
    public var related: (title: String, kinds: [CardKind]) {
        let shown = { (kinds: [CardKind]) -> [CardKind] in
            var seen: Set<CardKind> = [self]
            return kinds.compactMap { $0.isRetired ? $0.replacement : $0 }
                .filter { ($0 == .healthStatus || CardKind.gallery.contains($0)) && seen.insert($0).inserted }
        }
        let basedOn = shown(basedOn)
        if !basedOn.isEmpty { return (String(localized: "Based on", bundle: .module), basedOn) }
        let retired = CardKind.allCases.filter { $0.replacement == self }
        return (String(localized: "Affects", bundle: .module), shown(affects + retired.flatMap(\.affects)))
    }

    /// Fixed text for "What it means".
    public var explanation: String {
        switch self {
        case .healthStatus:
            String(localized: "Whether last night's vitals were in your normal range. Several vitals out of range together often come before illness or follow heavy training, alcohol or poor sleep.\n\nCompares last night's HRV, resting heart rate, breathing rate, blood oxygen and wrist temperature with your own normal range from the last 30 days. The range reaches two standard deviations either side of your average.\n\nRecovery flags smaller drops in HRV and rises in resting heart rate, so a vital in range here can still lower Recovery.", bundle: .module)
        case .recovery:
            String(localized: "How ready your body is for strain today.\n\nEach input is checked against a threshold: overnight HRV more than one standard deviation below your baseline, resting heart rate more than one standard deviation above it, under 7 hours of sleep, or breathing rate above your normal range. Good: nothing off, a good day to push. Fair: one input off. Poor: two or more; favour easy training and rest.\n\nThese thresholds are tighter than Health Status's normal range, which reaches two standard deviations either side, so HRV or resting heart rate can be in range there and still count as off here.", bundle: .module)
        case .resources:
            String(localized: "An estimate of your energy through the day.\n\nSleep and calm rest recharge it; activity and stress, seen as a raised heart rate, drain it.\n\nNo published method exists for this without beat-to-beat HRV, which iPhone doesn't record through the day, so the charge and drain rates are Grada's own guesses. For measured effort, see Day Intensity.", bundle: .module)
        case .healthAge:
            String(localized: "The age your fitness and habits over the last 30 days point to.\n\nEach input is compared with a typical adult of your age and sex, or with the guideline, and its link with lifespan from large studies is turned into years: the risk of dying doubles about every 8 years of age. Inputs: VO₂ max and resting heart rate (need your sex in Apple Health), steps, sleep (7–9 hours is the reference, narrowing to 7–8 between 60 and 70) and exercise (150 minutes a week is the reference).\n\nFit people also tend to walk and exercise more, so the inputs overlap and the total is an estimate.", bundle: .module)
        case .sleepDuration, .sleepStages:
            String(localized: "Time asleep in the night that ended this morning. Deep sleep restores the body, REM supports memory and mood. Most adults need 7–9 hours.", bundle: .module)
        case .sleepNeed:
            String(localized: "How much sleep you need tonight, and when to go to bed to get it.\n\nYour sleep goal, or what you sleep on weekend nights, when no alarm cuts sleep short, kept within the 7–9 hours experts recommend for adults (7–8 from 65). Until there are 4 weekend nights from the last 4 weeks it's 7 hours.\nSleep debt adds up how far each of the last 14 nights fell short of that.\nThe bedtime plans for your usual weekday wake-up, at most an hour later on weekends, and is never later than you usually go to bed. While you have sleep debt, the bedtime moves up to an hour earlier to pay part of it back, never past 9 hours of sleep (8 from 65).\n\nA long night doesn't cancel sleep debt: an hour of debt can take several nights of extra sleep to recover, and the bars show each night's shortfall.\nIn a lab study, adults limited to 4 or 6 hours in bed a night did steadily worse on attention and thinking tests over 14 days, yet after the first days they felt only a little sleepier.", bundle: .module)
        case .sleepConsistency:
            String(localized: "How regular your sleep times were over the last 7 days.\n\nThe Sleep Regularity Index for the last 7 days: how likely you were to be in the same state, asleep or awake, at the same time on consecutive days. 100 means identical days, 0 random ones. Green from 81, yellow from 74. Needs sleep records on 5 of the 7 days.\n\nIn a UK study of 60,000 adults the typical score was 81 and half scored between 74 and 86; the least regular fifth had the highest mortality risk.", bundle: .module)
        case .sleepScore:
            String(localized: "How well you slept last night, by how long, how on time and how unbroken your sleep was.\n\nSleep gives up to 50 points: all of them for 7–9 hours, none under 6 or over 10. Falling asleep on time gives up to 30: all of them up to 30 minutes later than usual, none from 90; earlier costs nothing. Time awake after falling asleep gives up to 20: all of them up to 20 minutes, none from 41. In between, points fall evenly. These are limits for adults. Those for sleep are different up to age 25 and from 65, and from 65 more time awake is fine. Your usual time is the middle one of the last 13 days; until there are 5 nights, the other two parts count for the whole score. Naps aren't counted. Green from 81, yellow from 61. Needs sleep stages from your watch.\n\nThe score can look too good when your watch doesn't record waking, and too low after a long flight or a shift change. Awakenings aren't counted separately, as they mostly repeat time awake. How regular your sleep is and your Sleep Need have their own cards. Sleep stages aren't scored: experts agreed on few limits for them, and watches estimate them differently.", bundle: .module)
        case .heartRate:
            String(localized: "Your heart rate through the day. It rises with activity and stress and drops during rest and sleep.", bundle: .module)
        case .restingHeartRate:
            String(localized: "Your heart rate at rest. A lower resting heart rate usually means better fitness.\n\nA rise above your normal can mean fatigue, stress, illness or alcohol. In a study of smartwatch wearers who caught COVID-19, a resting heart rate far above their own baseline could have flagged 63% of cases before symptoms began.", bundle: .module)
        case .hrv:
            String(localized: "Heart rate variability: the variation between heartbeats. Above your normal usually means you're well recovered. Below can mean stress, illness, alcohol or hard training.", bundle: .module)
        case .hrvStatus:
            String(localized: "Whether your overnight HRV is at its usual level.\n\nYour average overnight HRV over the last 7 nights, compared with your baseline from the 2 months before. Balanced: inside your baseline. Unbalanced: above or below it, often after hard training, stress or travel. Low: well below it; favour rest and sleep.\n\nIn a small four-week study of men, those who ran easy or rested when their HRV dropped gained more running speed than those on a fixed plan.", bundle: .module)
        case .oxygenSaturation:
            String(localized: "How much oxygen your blood carries. 95–100% is typical; brief dips during sleep are common.", bundle: .module)
        case .respiratoryRate:
            String(localized: "Breaths per minute while asleep. It's very stable from night to night, so a rise above your normal is an early sign of illness or strain.", bundle: .module)
        case .bloodPressure:
            String(localized: "Blood pressure from a cuff that saves its readings to Apple Health; Grada doesn't estimate it from anything else.\n\nA day with several readings shows their average, and a reading more than a week old shows without colour. The colours follow the American College of Cardiology and American Heart Association's 2017 categories: normal below 120/80 (green), elevated 120–129 over below 80, stage 1 hypertension 130–139 or 80–89 (both orange), and stage 2 from 140 or 90 (red); when the two numbers differ, the higher category counts.\n\nA diagnosis rests on the average of several readings taken on several occasions, measured the right way. Grada isn't a medical device, and only a clinician can diagnose high blood pressure.", bundle: .module)
        case .mobility:
            String(localized: "How you walk in everyday life, measured by iPhone in your pocket: walking speed, step length and asymmetry (how much your steps differ between sides).\n\nFrom 65, the card's average speed over the last 7 days is coloured: green from 1.0 m/s, orange from 0.6, red below. Walking Steadiness and its classes (OK, Low, Very Low) are Apple's own measure of how steadily you walk, which Apple uses to flag a higher risk of falling.\n\nIn a pooled study of over 34,000 adults aged 65 and older, faster walking went with longer survival: 1.0 m/s (3.6 km/h) or faster meant longer than age and sex alone predict, about 0.8 m/s sat at the average, and below 0.6 m/s may mark a higher risk. Those speeds came from timed walks, not everyday walking, so read them as a fitness marker, not a diagnosis.", bundle: .module)
        case .wristTemperature:
            String(localized: "Your overnight wrist temperature compared with your baseline. Changes follow illness, alcohol, the menstrual cycle and room temperature.", bundle: .module)
        case .steps:
            String(localized: "Steps taken during the day.\n\nAround 7,000–10,000 a day is linked with better long-term health. In a pooled study of over 47,000 adults, the risk of dying fell with more steps, levelling off at about 6,000–8,000 a day from age 60 and 8,000–10,000 below it.", bundle: .module)
        case .activeEnergy:
            String(localized: "Calories burned through movement and exercise, on top of what your body uses at rest.", bundle: .module)
        case .exerciseMinutes:
            String(localized: "Minutes of brisk activity or more. Health guidelines recommend at least 150 minutes a week.", bundle: .module)
        case .intensityMinutes:
            String(localized: "How much moderate and vigorous activity you got over the last 7 days.\n\nMinutes over the last 7 days with your heart rate at 40–59% of its reserve (moderate) or above (vigorous, counted double). Days without heart rate use exercise minutes instead.\n\nThe WHO recommends at least 150 moderate or 75 vigorous minutes a week, so a vigorous minute counts as two.", bundle: .module)
        case .dayIntensity:
            String(localized: "How hard your day was on your body, workouts aside.\n\nYour waking time outside workouts by effort, from heart rate as a share of its reserve (max minus resting), in the American College of Sports Medicine's bands: very light below 30%, light 30–39%, moderate 40–59%, vigorous 60% and up. The big number is time at light effort or harder; workouts count in Intensity Minutes instead.", bundle: .module)
        case .distance:
            String(localized: "Distance covered walking and running.", bundle: .module)
        case .floors:
            String(localized: "Flights of stairs climbed, about 3 metres of height each.", bundle: .module)
        case .standHours:
            String(localized: "Hours in which you stood and moved for at least a minute. Breaking up long sitting helps your health.", bundle: .module)
        case .lastWorkout, .weeklyTraining:
            String(localized: "Time spent in recorded workouts. Steady weekly volume builds fitness; sudden jumps raise the risk of injury.", bundle: .module)
        case .sports:
            String(localized: "How your workout time splits between sports, longest first. With more than four sports, the ones after the top three count together as Other.", bundle: .module)
        case .strain:
            String(localized: "How much load your heart took today, and how fast your training load is changing.\n\nToday's training load: minutes with your heart rate in each zone (50–60% of max counts 1 per minute, up to 90% and above counting 5), Edwards' TRIMP, over the whole day, so workouts and busy days both count.\nThe ratio compares your average daily load over the 7 days to yesterday with the 28 days to yesterday, so a day still under way doesn't pull it down; its colour marks the ratio line, not today's number. Needs 21 of the last 28 days with heart rate.\nBelow the trend, training monotony is your average daily load over the last 7 days divided by how much it varied, and training strain is the week's total load times monotony (Foster). Both need a load on all 7 days; today's week ends yesterday.\nWith at least \(SessionRPE.minimumRatedWorkouts) workouts you rated for effort in Apple Health (iOS 18 and later) that have heart rate, two more charts compare those workouts' effort load, your rating times minutes (session RPE), with their heart rate load. Apple's own effort estimates are left out, as they come partly from heart rate.\n\nIn studies of athletes, injuries were least common at ratios of 0.8–1.3 (green) and most common from 1.5 (red); below 0.8 or between 1.3 and 1.5 is yellow. Those studies were of team sports and the link is debated, so read the ratio as how fast your load is changing.\nAthletes' illnesses mostly came after weeks of high strain, and monotony above 2 is the usual warning sign: the same load every day, without easy days to recover.\nIn one study (Foster et al. 2001) effort load and heart rate load rose and fell together, so when effort load climbs while heart rate load doesn't, training felt harder than your heart rate shows.", bundle: .module)
        case .recoveryTime:
            String(localized: "Hours until your heart's rest-and-recover system is back to normal after your recent workouts.\n\nA workout counts as hard with at least 10 minutes from 88% of your max heart rate (48 hours) and as threshold with at least 10 minutes from 82% (36 hours, the middle of its range); without a heart rate timeline, its average heart rate decides. Other workouts are easy: up to 24 hours, reached after an hour, so 30 minutes counts 12 hours. Easy workouts averaging below 64% of your max heart rate, lighter than moderate exercise in ACSM's guidelines, add no recovery time. Workouts without heart rate count as easy.\nYour overnight HRV and resting heart rate measure that recovery directly: if you woke up still recovering and this morning's Recovery isn't Good, recovery runs on to tomorrow morning.\n\nA review of studies on heart rate variability after exercise (Stanley, Peake and Buchheit 2013) found it recovers within 24 hours after easy exercise, in 24–48 hours after threshold effort and in at least 48 hours after hard effort; the length of the session mattered less. Fitter people recover faster, so treat the hours as a guide.", bundle: .module)
        case .vo2Max:
            String(localized: "The most oxygen your body can use during hard exercise, a key measure of cardio fitness. It changes slowly over weeks of training.\n\nThe zones compare it with lab-measured VO₂ max of adults your age and sex in the US FRIEND registry: Poor below the bottom quarter, Fair up to the middle, Good from the middle, Excellent from the top quarter and Superior from the top tenth.", bundle: .module)
        case .racePredictor:
            String(localized: "Race times your current VO₂ max points to, assuming you've trained for the distance.", bundle: .module)
        case .heartRateRecovery:
            String(localized: "How quickly your heart slows down after a workout. A faster fall means your heart's rest-and-recover system switches back on quickly, a sign of fitness.\n\nHow far your heart rate falls in the first minute after a workout ends, from Apple Watch's own measurement or, without one, from the peak in the workout's last minute to the reading a minute after it ends. One workout varies a lot with how it ended, and recovery changes over weeks rather than days, so the card shows the average of your last 3 workouts from the last 30 days.\n\nIn a large study of adults after a treadmill test, a fall of 12 bpm or less while walking slowly was linked with higher mortality, so those workouts show orange. It's a fitness marker, not a diagnosis: stopping and standing still makes the fall bigger, and so does an easy finish.", bundle: .module)
        case .trainingReadiness:
            String(localized: "Whether today suits hard training.\n\nThe inputs are the ones Garmin uses, each checked against the threshold its own card uses: last night's Sleep Score (off when red), Recovery Time (off while it's still counting down), HRV Status (off when not Balanced), the acute:chronic load ratio from Load (off above 1.3, where studies saw injuries rise), and your last 3 nights against your Sleep Need. High: nothing off. Moderate: one off. Low: two or more; favour easy training. Needs at least 3 inputs.\n\nGarmin also uses all-day stress, which needs beat-to-beat heart rate variability that iPhone doesn't record, so it's left out. Garmin doesn't publish how it weighs these and no study has tested a weighting, so each counts the same.", bundle: .module)
        case .loadFocus:
            String(localized: "Whether enough of your training is easy.\n\nYour workout time over the last 28 days, split by heart rate as a share of your max: low below 82%, threshold from 82% and high from 88%, the boundaries between the first and second ventilatory thresholds in Seiler's zones. Green means at least 80% low. Too little low-intensity work, often from making every session moderately hard, shows yellow.\n\nStudies of successful endurance athletes found about 80% of their training at low intensity and most of the rest at high intensity, so green means at least 80% low. Counted by heart rate time rather than sessions, the low share is higher still: elite skiers spent 96% of their training time at low intensity, though 87% of their sessions were low.", bundle: .module)
        case .last30Days:
            String(localized: "Your workouts over the last 30 days.", bundle: .module)
        case .weight:
            String(localized: "Your weight from a smart scale or the Health app, with body fat, lean body mass and body mass index (BMI) from the same scale and your height.\n\nBMI is your weight in kilograms divided by your height in metres squared. The World Health Organization's classes for adults: underweight below 18.5, normal 18.5–24.9, pre-obese 25–29.9 and obese from 30.\n\nBMI doesn't tell fat from muscle, so muscular people can read as pre-obese, and it doesn't apply to children or during pregnancy. Weight moves by a kilogram or more from day to day with water and food, so watch the trend rather than single weighings.", bundle: .module)
        }
    }
}
