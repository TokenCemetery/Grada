# Grada

**Turn your Health data into daily cards and a calendar that grades each day.**

![Grada's Home, Calendar and Journal on iPhone](docs/screenshots/social-preview.png)

Grada is an iPhone and iPad app that reads Apple Health and turns it into daily cards, a graded calendar, and morning and evening reports. Every calculation runs on the device, and each metric names the research it rests on.

## Features

| Area | What it does |
|---|---|
| **Home** | Cards for recovery, sleep, heart and vitals, activity, training and body, for today or the last 7 days where both apply. Training Volume also compares the last 28 days with the 28 before, and Sports splits workout time between sports over 7 or 28 days. First launch starts with a Health, Recovery or Training set, each with Health Status and the summary card that suits it on top (only Health Status without recent heart rate or sleep); add, remove and reorder cards from there. **Customize > Top cards** shows, hides and orders three cards above them, in any combination: Health Status (last night's vitals), Overall Status, with a circle each for Load (today's against your average day), Resources and sleep, and My Day, which draws the same three as nested rings. |
| **Calendar** | Colors days by Health, Recovery or Activity (the better of steps and active energy against your goals), draws each day's sports under Workouts, or shows your Cycle. Each day opens a sheet. |
| **Detail screens** | Each metric's trend, breakdown, meaning and inputs. Some add today's advice: steps left as walking minutes, intensity minutes left this week, today's training session, a bedtime for your usual weekday wake-up (at most an hour later on weekends) and your own sleep need, a regular sleep schedule when sleep consistency is poor, or easing off when resting heart rate, HRV or training load is out of range. |
| **Goals and journal** | Personal goals based on your history, and a daily journal of habits such as alcohol, caffeine, naps or travel, with tags suggested from health data. |
| **Reports** | A morning report that plans the day (focus and a rest, easy, moderate or hard training suggestion) and an evening report that checks in on it, says what drained and restored Resources, what the week still needs and tonight's bedtime. Journal shows the half that's current in one Recommendations card above both reports' cards. Follow-ups are judged from health data only, with no scores or streaks. Journal also has a month summary and shows how alcohol and caffeine affect the next night. |
| **Notifications** | **Settings > Profile > Sleep Schedule** sends both reports, plus an afternoon check-in only when a goal is behind but still reachable. Each is one warm sentence: a greeting, by the name in **Settings > Profile** if you add one, then how things stand and the one thing to do. |
| **Widgets** | Any single-value card, such as Recovery or Training Readiness, on the Home Screen (small, medium) or Lock Screen (circular, rectangular). Touch and hold the widget > **Edit Widget** to pick a card. Resources shows as a battery with the time it was measured. It matches the Home card, updates after each Apple Health import, and clears at midnight until the next one. |
| **Cycle** | For Female users, Calendar shows period days logged to Apple Health (Cycle Tracking, Clue, Flo…), the cycle day and sleeping wrist temperature. After 3 cycles it predicts the next period as a range. Ovulation is marked only from a positive LH test or a sustained temperature rise (three-over-six rule), never ahead. There is no fertile window; it is not for birth control or pregnancy planning, and Grada only reads this data and never stores it. |

Grada follows the device language, or the one picked in Settings › Appearance › Language: English, Spanish, Simplified Chinese, Hindi, Portuguese, Russian, French, German or Italian.

## How goals work

On first launch, Grada explains which Apple Health data it reads and why, then asks for access. If it finds no data, setup shows where to allow access, and you can retry or continue without it. Grada then calibrates while it imports your history. Once the import finishes, review your starting goals and continue to choose your Home cards. You can add missing profile details in **Settings > Profile**.

Grada uses the median of measured days for steps and active energy (7 days out of 14) and floors (10 out of 21). It uses complete weekly totals for intensity minutes (3 weeks out of 4) and workouts (4 out of 6). Sleep Need uses 4 weekend nights in the last 28 days.

**Learning** shows how much data is available. Until a goal is ready, Grada uses the Balanced activity preset or a seven-hour sleep estimate and skips reminders about falling behind. A goal that is ready waits for running imports to finish, so it uses all your days. You can edit goals or choose a preset in **Settings > Goals**. Your personal intensity goal can be lower than the longer-term guidance.

Grada reviews activity goals weekly. On the first day of a week, the review waits for late data until every source was read after noon, unless you open the app or pull to refresh. It also waits for running imports to finish. A difficult week can ease the target. Two strong weeks at the same target can lead to a small increase when recovery allows. If rounding would make the increase too large, the goal stays the same.

## Data

Grada reads Apple Health and never writes to it. Garmin, Suunto and other devices reach it through their own Apple Health sync. Two optional imports fill what a sync leaves out, such as Garmin's overnight HRV; Apple Health data always comes first.

| Source | Where | What it reads |
|---|---|---|
| **Apple Health** | **Settings > Data Sources > Apple Health** | Grada imports the whole history on first launch, then only new data. **Import All History Again** re-reads every year, for example after allowing more data types in Health or after a new device syncs its history. Days already imported are updated as the import reaches them. |
| **FIT files** | **Settings > Data Sources > FIT Files** | Files or folders (for example an unzipped Garmin export): workouts, sleep stages, overnight HRV and resting heart rate, read offline on the device. The original files are kept, so an update never needs them again. By default, files fill only days Apple Health and Garmin Connect lack, re-importing changes nothing, and unreadable files are named. |
| **Garmin Connect** | **Settings > Data Sources > Garmin Connect** | Daily summaries, sleep, overnight HRV and workouts, using your own Personal API key, at most every 15 minutes. Everything Garmin returns is kept on the device, separately for each account. The key stays in the Keychain and goes only to Garmin. |
| **Zepp** (experimental) | **Settings > Data Sources > Zepp (Experimental)** | The history and latest data of your own Zepp account, at most every 15 minutes: sleep, activity, heart rate, HRV, breathing, blood oxygen, readiness and workouts. Zepp's responses are only saved; no card uses them yet. The sign-in token stays in the Keychain and goes only to Zepp. Zepp's terms don't allow access from other apps, and it may suspend accounts that use it. |

**Settings > Data Sources > Data by Type** lists each data type with its source apps and devices and the last day each sent data; detail screens name them under "Data from". When Apple Health, Garmin Connect and FIT files have the same day, Grada uses them in the order set in **Settings > Data Sources > Priority**, separately for sleep, heart rate, HRV and overnight vitals, activity, workouts and body, with the data in each group listed below it; lower sources fill the days the first one lacks. Health Status and Recovery details add "HRV Sources": where last night's HRV came from, and how many of the 30 nights before it each source supplied or had no reading. Inside Apple Health, when several apps record the same readings, Grada picks the one with the most days last month (for sleep, one app per sleep; for heart rate, one app per day, with others filling its gaps).

Each source keeps its original data in a store of its own, and Grada makes the daily values, sleeps and workouts on screen from it. They can be made again at any time without a new import or a network connection, for example after an update changes how they are worked out ([#339](https://github.com/TokenCemetery/Grada/issues/339)). If one source's store can't be opened, the rest of the app keeps working, and Data Sources names the source that isn't imported.

## Privacy

- All calculations run on the device. Grada has no accounts, analytics or advertising and sends your data to no one; its only network calls go to Garmin and Zepp, if you connect them.
- Health data never leaves the device: it doesn't go to iCloud, as App Review requires, and is left out of device backups. After restoring a phone, Apple Health, Garmin and Zepp are read again once connected, and FIT files have to be picked again.
- App data (home layout, goals, journal) lives in a separate store that can sync through your private iCloud. That sync is built but switched off until [#20](https://github.com/TokenCemetery/Grada/issues/20).
- Grada isn't a medical device. Settings and every detail screen say so, and the Illness suggestion says it isn't a diagnosis.

Full details are in the [privacy policy](PRIVACY.md), also linked from Settings.

## Scientific basis

Calculated metrics draw on published research; no study has tested Sleep Score's total, and Resources has no published method. Each detail screen lists its sources with links and marks anything no study has set as "Grada's estimate".

- **Recovery and HRV:** overnight HRV against your own baseline, the method from HRV-guided training studies.
- **Sleep Score:** 50 points for hours of sleep, 30 for falling asleep on time and 20 for time awake, the weights Apple publishes for its own score. The limits come from the National Sleep Foundation's expert panels and, for bedtime, from a study of how much it varies over a week. The fall in points between the limits is Grada's choice, and no study has tested the total.
- **Load:** Edwards' training load and the acute:chronic workload ratio, plus Foster's training monotony and strain over 7 days; weeks with monotony above 2 get a suggestion to mix hard and easy days. On iOS 18 and later, workouts rated for effort in Apple Health (or estimated by Apple Watch) show their session-RPE load (rating × minutes, Foster et al. 2001), compared with their heart rate load. Overall Status, My Day and the Load detail screen show the day's load as a percentage of your average day: the mean of the 28 days before it, leaving out days without heart rate. It needs 7 such days, Grada's own minimum, and says "so far" below 21; above 100% means more than usual, not better.
- **Health Age:** published mortality risks for VO₂ max, resting heart rate, steps, sleep and exercise.
- **Weight:** latest weight with BMI and WHO adult class and the 30-day trend, in kilograms or pounds; the detail screen adds body fat and lean body mass, and notes that BMI doesn't tell fat from muscle.
- **Blood Pressure:** the latest day's cuff reading (averaged when there were several) and the 30-day average, coloured by the 2017 ACC/AHA categories; readings over a week old show uncoloured. Grada estimates nothing here.
- **Mobility:** iPhone walking speed averaged over 7 days, with Apple's Walking Steadiness class labelled as Apple's. From age 65 the average is coloured by Studenski et al.'s survival bands (1.0, 0.8 and 0.6 m/s) as a fitness marker, not a diagnosis.
- **Recovery Heart Rate:** the heart rate drop in the minute after a workout, from Apple Watch or the heart rate around the workout's end, averaged over your last 3 workouts in 30 days because one session is noisy; the detail screen charts each workout day with a moving average. An average drop of 12 bpm or less is marked, Cole et al.'s cut-off, as a fitness marker.

Resources, an all-day energy estimate, has no published method behind it and says so.

## Build and run

**Requirements:** Xcode 27.2 or later (the project uses the Xcode 27 `project.xcproj` format). The app runs on iOS 17 or later, on iPhone and iPad.

1. Open `Grada.xcodeproj` and run the `Grada` scheme on an iPhone simulator.
2. Allow Apple Health access when asked.
3. Open **Settings > Simulator Data** and tap **Add 90 Days of Sample Data**. This screen appears only in Debug builds on the simulator.

Home and Calendar then fill with the sample days.

To skip Apple Health entirely, add the `-SampleData` launch argument to the scheme (Debug builds only); the app then uses built-in sample data.

**Settings** ends with the version and the Git commit the app was built from, such as `Version 1.3.0 (05d4d4d)`. A `-dirty` suffix means the build included uncommitted changes to tracked files.

### Zepp data capture

To study the data saved by **Settings > Data Sources > Zepp (Experimental)** ([#338](https://github.com/TokenCemetery/Grada/issues/338)), copy Grada's stores from a connected iPhone to a Mac. It works only with an app installed from Xcode. Zepp's responses are in `ZeppCapture.store`; the other files hold the rest of your health data.

```console
xcrun devicectl device copy from --device <name> --domain-type appDataContainer --domain-identifier com.GitHub.TokenCemetery.Grada --source "Library/Application Support/Health" --destination ~/GradaHealth
```

### Module layout

The code is in targets of the local Swift package `Packages/GradaKit`, plus the app and the widgets, which put them together. Each package target and the widgets may import only the modules listed for them. The compiler doesn't enforce this, as many other imports build without an error, so `.github/scripts/check-module-imports.py` does. It holds the same lists; change both together:

| Target | Holds | Imports |
|---|---|---|
| `GradaDomain` | Entities, scores, goals and other calculations, and the protocols through which screens and view models reach data | Foundation only |
| `GradaData` | Reading Apple Health, Garmin and FIT files; storing health data, goals, Home cards, the journal and day plans | `GradaDomain`, Foundation, HealthKit, SwiftData, CoreData, CoreLocation, CryptoKit, Security, Combine, Observation, os |
| `GradaPresentation` | View models, and everything that turns data into the text and values a screen shows | `GradaDomain`, Foundation, Observation, UserNotifications, os; no SwiftUI, SwiftData or HealthKit |
| `GradaDesign` | Colors that the app and the widgets share | `GradaDomain`, SwiftUI, UIKit |
| `GradaUI` | Screens, components and their environment values | `GradaDesign`, `GradaPresentation`, `GradaDomain`, SwiftUI, Charts, MapKit, Combine, UniformTypeIdentifiers, UserNotifications, WebKit; no `GradaData`, SwiftData or HealthKit |
| `Grada` (app) | Creates the stores and models, refreshes data, sends notifications, writes the widgets' cards and switches tabs | Anything; not checked |
| `GradaWidgets` | Draws the cards the app last wrote | `GradaDesign`, `GradaDomain`, SwiftUI, WidgetKit, AppIntents; no other package target, to keep the extension small |

`GradaData` does the storing, with one exception: `WidgetCards` in `GradaDomain` reads and writes its own file, because linking `GradaData` would only make the widget larger.

`GradaDesign` and `GradaUI` are iOS only. Each of their files is inside `#if os(iOS)`, because `swift test` builds every target for the Mac.

`GradaPresentation`, `GradaUI`, the app and the widgets each have a `Localizable.xcstrings`; a string used in two of them is in both. A lookup in a package target must name its bundle, or it searches the app's catalog and shows English without any error:

- `Text("…", bundle: .module)` wherever a `Text` is accepted, including titles, accessibility labels and chart values
- `String(localized: "…", bundle: .module)` where only a string is, such as a `Button` or `Toggle` title

CI checks this for each target, and the imports in the table above. Run the same checks from the repository root; they print the lines at fault, or nothing:

```bash
.github/scripts/check-localized-bundle.sh
.github/scripts/check-ui-localized-bundle.py
.github/scripts/check-module-imports.py
```

### Run the tests

The tests that need only the package run on the Mac, without a simulator:

```bash
swift test --package-path Packages/GradaKit
```

They use English and US formats whatever the Mac's language and region: each test target links `PinnedLocale`, which sets both as the tests load.

⌘U in Xcode doesn't run these tests. It runs the `Grada` scheme, which has only `GradaTests` and `GradaUITests`: Xcode 27.3 ignores the test targets of a local package there, whether the scheme or a test plan lists them. Run the command above as well.

The rest are in `GradaTests` and run inside the app. They check English text, so the shared `Grada` scheme runs them in English whatever the simulator's language, including ⌘U. From the repository root, the same command CI uses also pins the region:

```bash
xcodebuild test -project Grada.xcodeproj -scheme Grada -destination "platform=iOS Simulator,name=iPhone 15" -only-testing:GradaTests -testLanguage en -testRegion US CODE_SIGNING_ALLOWED=NO
```

Replace `iPhone 15` with any simulator from `xcrun simctl list devices available`. The command ends with `** TEST SUCCEEDED **`. CI ([build.yml](.github/workflows/build.yml)) runs both commands on every push to `main` and every pull request; UI tests in `GradaUITests` run only locally.

UI tests in `GradaUITests` need the app signed with its HealthKit entitlement, so leave code signing on: without it, Apple Health authorization fails and the first-launch tests see "Import stopped for Apple Health".

```bash
xcodebuild test -project Grada.xcodeproj -scheme Grada -destination "platform=iOS Simulator,name=iPhone 15" -only-testing:GradaUITests -testLanguage en -testRegion US
```

Let a newly created simulator run for about a minute before the UI tests: iOS restarts its home screen soon after the first boot, and taps are lost meanwhile.

### Git hooks

Turn on the hooks in `.githooks` once per clone:

```bash
git config core.hooksPath .githooks
```

| Hook | What it does |
|---|---|
| `pre-commit` | Runs the three checks from [Module layout](#module-layout) on the working tree, including unstaged changes |
| `commit-msg` | Requires a Conventional Commits subject with a type from [cliff.toml](cliff.toml) |
| `pre-push` | Runs the GradaKit tests on the working tree, unless the push changes only Markdown |

`--no-verify` skips them for one commit or push. CI runs the same checks and tests, but doesn't check commit subjects.

## Contributing

Bugs and feature requests go in [GitHub issues](https://github.com/TokenCemetery/Grada/issues); search open and closed issues first. Each issue carries one type and one priority label from [labels.yml](.github/workflows/labels.yml). Commits follow [Conventional Commits](https://www.conventionalcommits.org/), which [git-cliff](cliff.toml) turns into release notes when a version tag is pushed.

## License

[Apache License 2.0](LICENSE)
