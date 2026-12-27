import XCTest
import UIKit

/// Smoke test of the home screen using sample data (the simulator has no Health data).
final class GradaUITests: XCTestCase {
    /// Enough for the first Health request on a new simulator (#310).
    private let healthTimeout: TimeInterval = 60
    /// Set only by `tapUnlessGone`.
    private var toleratesFailedTap = false

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testFreshSetupShowsCalibratedGoalsBeforeCards() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-FreshSetup", "-SampleData", "-SlowCalibration", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

        XCTAssertTrue(app.staticTexts["Welcome to Grada"].waitForExistence(timeout: 5))
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.navigationBars["Apple Health access"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Sets your activity goals'")).firstMatch.exists)
        app.buttons["Continue"].tap()
        let calibration = app.navigationBars["Calibration"]
        XCTAssertTrue(calibration.waitForExistence(timeout: 10))
        // No goal shows, and setup can't go on, until calibration ends (#296).
        XCTAssertTrue(app.staticTexts["Calibrating Grada"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'calibration-'")).firstMatch.exists)
        XCTAssertFalse(app.buttons["Continue"].exists)
        attachScreenshot("Calibrating")
        let summary = app.staticTexts["Your starting goals"]
        XCTAssertTrue(summary.waitForExistence(timeout: 10))
        XCTAssertFalse(app.navigationBars["Profile"].exists)
        XCTAssertFalse(app.navigationBars["Choose your goals"].exists)
        XCTAssertFalse(app.navigationBars["Choose your cards"].exists)
        XCTAssertFalse(app.tabBars.buttons["Home"].exists)
        for metric in ["steps", "floors", "activeEnergy", "sleep", "intensityMinutes", "workouts"] {
            let goal = app.descendants(matching: .any).matching(identifier: "calibration-\(metric)").firstMatch
            if !goal.exists { app.swipeUp() }
            XCTAssertTrue(goal.exists, "Missing starting goal for \(metric)")
        }
        app.buttons["Continue"].tap()
        let cards = app.navigationBars["Choose your cards"]
        XCTAssertTrue(cards.waitForExistence(timeout: 5))

        cards.buttons.firstMatch.tap()
        XCTAssertTrue(calibration.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Continue"].waitForExistence(timeout: 5))
        app.buttons["Continue"].tap()
        XCTAssertTrue(cards.waitForExistence(timeout: 5))
        chooseHealthCards(app)

        openTab("Settings", in: app)
        app.buttons["Goals"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Intensity minutes")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Long-term guidance · 150 min a week"].waitForExistence(timeout: 5))
        app.buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["Goals"].waitForExistence(timeout: 5))
    }

    /// The card setup footer names the Home toolbar button as it shows, and following it opens Customize, in English
    /// and a translated locale (#290).
    @MainActor
    func testCardSetupFooterLeadsToCustomize() throws {
        let locales = [
            (language: "en", locale: "en_US", strings: ["Welcome to Grada", "Continue", "Choose your cards", "Health", "Customize", "Done", "Home", "Apple Health access", "Calibration"]),
            (language: "ru", locale: "ru_RU", strings: ["Добро пожаловать в Grada", "Продолжить", "Выберите карточки", "Здоровье", "Настроить", "Готово", "Главная", "Доступ к Apple Health", "Калибровка"]),
        ]
        for (language, locale, strings) in locales {
            let (welcome, next, chooseCards, health, customize, done, home) = (strings[0], strings[1], strings[2], strings[3], strings[4], strings[5], strings[6])
            let app = XCUIApplication()
            app.launchArguments = ["-FreshSetup", "-SampleData", "-AppleLanguages", "(\(language))", "-AppleLocale", locale]
            app.launch()

            XCTAssertTrue(app.staticTexts[welcome].waitForExistence(timeout: 5), language)
            app.buttons[next].tap()
            XCTAssertTrue(app.navigationBars[strings[7]].waitForExistence(timeout: 5), language)
            attachScreenshot("Health access step \(language)")
            app.buttons[next].tap()
            XCTAssertTrue(app.navigationBars[strings[8]].waitForExistence(timeout: 10), language)
            XCTAssertTrue(app.buttons[next].waitForExistence(timeout: 10), language)
            app.buttons[next].tap()
            XCTAssertTrue(app.navigationBars[chooseCards].waitForExistence(timeout: 5), language)
            let footer = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", home, customize)).firstMatch
            XCTAssertTrue(footer.waitForExistence(timeout: 5), "\(language): no footer naming \(home) and \(customize)")
            attachScreenshot("Card setup footer \(language)")
            app.staticTexts[health].firstMatch.tap()

            let button = app.navigationBars.buttons[customize]
            XCTAssertTrue(button.waitForExistence(timeout: 10), "\(language): no \(customize) button on Home")
            button.tap()
            XCTAssertTrue(app.navigationBars[customize].waitForExistence(timeout: 5), language)
            app.navigationBars.buttons[done].tap()
            app.terminate()
        }
    }

    @MainActor
    func testHomeScreenAndCustomize() throws {
        let app = XCUIApplication()
        // Fresh setup, so the top cards start as the Health set has them whatever ran before.
        app.launchArguments = ["-FreshSetup", "-SampleData"]
        app.launch()

        // First launch on this simulator walks through setup.
        completeOnboarding(app, screenshots: true)

        XCTAssertTrue(app.staticTexts["Health Status"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["All in range"].waitForExistence(timeout: 5))
        // The Health set puts My Day above Health Status (#303).
        XCTAssertTrue(app.staticTexts["My Day"].waitForExistence(timeout: 5))
        XCTAssertLessThan(app.staticTexts["My Day"].frame.minY, app.staticTexts["Health Status"].frame.minY)
        XCTAssertFalse(app.staticTexts["Overall Status"].exists)
        attachScreenshot("Home top")

        // A vital's tile opens that vital's card, not Health Status (#256).
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "SpO₂:")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Blood Oxygen"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Health Status"].waitForExistence(timeout: 5))

        app.swipeUp()
        // The Last Workout card is titled by its sport, so look for its Duration stat.
        XCTAssertTrue(app.staticTexts["Duration"].waitForExistence(timeout: 5))
        attachScreenshot("Home bottom")

        app.navigationBars.buttons["Customize"].tap()
        XCTAssertTrue(app.navigationBars["Customize"].waitForExistence(timeout: 5))
        attachScreenshot("Customize")

        // Overall Status and My Day show beside Health Status, and each metric opens its screen (#300, #301, #302).
        func toggle(_ titles: String...) {
            for title in titles {
                app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch.tap()
            }
            app.navigationBars.buttons["Done"].tap()
        }
        toggle("Overall Status")
        for _ in 0..<2 { app.swipeDown() }
        for title in ["Health Status", "Overall Status", "My Day"] {
            XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 5), title)
        }
        attachScreenshot("All top cards")
        for prefix in ["overallStatus", "dayProgress"] {
            for (metric, screen) in [("Strain", "Load"), ("Resources", "Resources"), ("Sleep", "Sleep Score")] {
                app.buttons["\(prefix).\(metric)"].tap()
                XCTAssertTrue(app.navigationBars[screen].waitForExistence(timeout: 5), "\(prefix): \(screen)")
                app.navigationBars.buttons.firstMatch.tap()
                XCTAssertTrue(app.staticTexts["My Day"].waitForExistence(timeout: 5))
            }
        }
        // Dragged below the others, Health Status moves on Home too; then back up (#302).
        func dragHealthStatus(to title: String, dy: CGFloat) {
            app.navigationBars.buttons["Customize"].tap()
            func handle(_ name: String) -> XCUIElement {
                app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Reorder \(name)")).firstMatch
            }
            XCTAssertTrue(handle("Health Status").waitForExistence(timeout: 5))
            let start = handle("Health Status").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.6, thenDragTo: handle(title).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: dy)))
            app.navigationBars.buttons["Done"].tap()
        }
        func top(_ title: String) -> CGFloat { app.staticTexts[title].frame.minY }
        dragHealthStatus(to: "Overall Status", dy: 0.9)
        XCTAssertGreaterThan(top("Health Status"), top("Overall Status"))
        attachScreenshot("Health Status below")
        dragHealthStatus(to: "My Day", dy: 0.1)
        XCTAssertLessThan(top("Health Status"), top("My Day"))
        // All three can be hidden; Health Status then comes back.
        app.navigationBars.buttons["Customize"].tap()
        toggle("Health Status", "Overall Status", "My Day")
        for title in ["Health Status", "Overall Status", "My Day"] {
            XCTAssertTrue(app.staticTexts[title].waitForNonExistence(timeout: 5), title)
        }
        app.navigationBars.buttons["Customize"].tap()
        toggle("Health Status")
        XCTAssertTrue(app.staticTexts["Health Status"].waitForExistence(timeout: 5))

        openTab("Journal", in: app)
        XCTAssertTrue(app.navigationBars["Journal"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Today"].exists)
        // The loaded reports push the tags below the fold, out of the lazy list, so wait for them and scroll (#185).
        let report = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sleep Score,")).firstMatch
        XCTAssertTrue(report.waitForExistence(timeout: 10))
        let alcohol = app.buttons["Alcohol"]
        for _ in 0..<5 where !alcohol.exists { app.swipeUp() }
        XCTAssertTrue(alcohol.waitForExistence(timeout: 5))
        // Marking shows the amount stepper; tapping again unmarks, leaving the simulator's journal as it was.
        let wasMarked = alcohol.isSelected
        alcohol.tap()
        let previousDay = app.buttons["Previous day"]
        if !wasMarked {
            // Saturdays' sample drinks make Alcohol a suggestion, which logs 2 rather than 1 (#185).
            let drinks = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[0-9]+ drinks?")).firstMatch
            XCTAssertTrue(drinks.waitForExistence(timeout: 5))
            attachScreenshot("Journal")
            for _ in 0..<5 where !previousDay.exists { app.swipeDown() }
            XCTAssertTrue(app.images["Saved"].waitForExistence(timeout: 5))
            for _ in 0..<5 where !alcohol.exists { app.swipeUp() }
            alcohol.tap()
        }

        for _ in 0..<5 where !previousDay.exists { app.swipeDown() }
        previousDay.tap()
        XCTAssertFalse(app.buttons["Today"].exists)
        attachScreenshot("Journal yesterday")
    }

    /// What App Review sees (#116): no sample data, Apple Health access denied, nothing in Health. Meant for a
    /// freshly erased simulator, where Apple Health asks for access on first launch.
    @MainActor
    func testFirstLaunchWithoutHealthData() throws {
        let app = XCUIApplication()
        // The Health sheet's buttons follow the language, so pin it.
        app.launchArguments = ["-FreshSetup", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

        completeOnboarding(app, timeout: 10, screenshots: true, expectsEmptyImport: true) { denyHealthAccess(app) }

        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 10))
        // Once loading ends with nothing to show, Home points to Health access and imports (#280).
        let checkAccess = app.buttons["Check Health Access"]
        XCTAssertTrue(checkAccess.waitForExistence(timeout: 30))
        // The summary cards would stay empty, so setup leaves them off (#303).
        XCTAssertTrue(app.staticTexts["Health Status"].exists)
        XCTAssertFalse(app.staticTexts["My Day"].exists)
        attachScreenshot("Home empty")
        for (link, title) in [(checkAccess, "Apple Health"), (app.buttons["Import Data"], "Data Sources")] {
            let bar = app.navigationBars[title]
            tap(link, until: "\(title) opens") { bar.exists }
            tap(bar.buttons.firstMatch, until: "\(title) closes") { !bar.exists && link.isHittable }
        }
        for tab in ["Calendar", "Journal", "Settings"] {
            openTab(tab, in: app)
            attachScreenshot("\(tab) empty")
            if tab == "Journal" { checkEmptyJournal(app) }
        }
        XCTAssertTrue(app.buttons["Privacy Policy"].exists || app.staticTexts["Privacy Policy"].exists)
        XCTAssertEqual(app.state, .runningForeground)
    }

    /// Without Health data, at an accessibility text size, the morning report's waiting messages wrap in full (#284).
    /// Like testFirstLaunchWithoutHealthData, it needs a simulator with no sleep in Apple Health: with Health access
    /// allowed and sleep recorded, the reports show rows instead of the messages.
    @MainActor
    func testEmptyJournalAtAccessibilityTextSize() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-FreshSetup", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        completeOnboarding(app, timeout: 10) { denyHealthAccess(app) }

        openTab("Journal", in: app)
        checkEmptyJournal(app, textSize: .accessibilityLarge)
    }

    /// At accessibility text sizes the Journal's report rows keep their whole card name, value and caption: stacked,
    /// not cut to "Str… Calibrating" (#293).
    @MainActor
    func testJournalReportsAtAccessibilityTextSize() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-SampleData", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        completeOnboarding(app)

        openTab("Journal", in: app)
        // Both reports' card names: the morning's, then the evening's.
        let titles = ["Sleep Score", "Sleep", "Recovery", "Health Status", "Training Readiness",
                      "Steps", "Active Energy", "Intensity Minutes", "Training Volume", "Load"]
        // A row's label starts with its card name, then a comma: "Sleep Score, 75, …" isn't the Sleep row.
        func title(_ row: XCUIElement) -> String { row.label.components(separatedBy: ",")[0] }
        func reportRows() -> [XCUIElement] {
            app.buttons.allElementsBoundByIndex.filter { titles.contains(title($0)) }
        }
        let load = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Load,'")).firstMatch
        // A stacked row's text: the name and value in body, the caption in caption, at the launch's text size.
        let traits = UITraitCollection(preferredContentSizeCategory: .accessibilityLarge)
        let stacked = 2 * UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits).lineHeight
            + UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits).lineHeight
        var seen = Set<String>()
        for screen in 0..<8 {
            _ = app.activityIndicators.firstMatch.waitForNonExistence(timeout: 10)
            let rows = reportRows()
            if !rows.isEmpty {
                attachScreenshot("Journal reports accessibility size \(screen)")
                // Each row is one button, whose label stays whole however its text is cut, and the audit hasn't been
                // seen to flag the cut rows. So the height tells: tall enough for the name, value and caption stacked,
                // not one line beside the value (about 91pt) ending in "Ste…". It can't tell a stacked row from a
                // side-by-side one that wraps to the same height; the screenshots show which.
                for row in rows {
                    XCTAssertGreaterThanOrEqual(row.frame.height, stacked, "\(row.label) isn't stacked: \(row.frame)")
                }
                let frames = rows.map(\.frame)
                // Only the report rows are under test here; issues without an element can't be placed, so are left.
                try app.performAccessibilityAudit(for: .textClipped) { issue in
                    guard let element = issue.element else { return true }
                    return !frames.contains { $0.intersects(element.frame) }
                }
                seen.formUnion(rows.map(title))
            }
            if load.exists && load.isHittable { break }
            // Slowly, so a fling doesn't carry the Load row past the screen in one swipe.
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(load.exists && load.isHittable, "The Evening Report's Load row never came on screen")
        // Sample data gives every card in both reports a value, so every row was checked.
        let missed = titles.filter { !seen.contains($0) }
        XCTAssertEqual(missed, [], "Report rows never checked: \(missed)")
    }

    /// Denies the Apple Health sheet, if it shows: only on a simulator that hasn't answered it yet.
    @MainActor
    private func denyHealthAccess(_ app: XCUIApplication) {
        // By identifier: the sheet follows the simulator's language, not the app's -AppleLanguages.
        let dontAllow = app.buttons["UIA.Health.AuthSheet.CancelButton"]
        // The first request on a new simulator can take far longer than later ones (#310). Without a sheet, as when
        // Health was asked before, the access step's own result ends the wait.
        let withoutData = app.buttons["Continue Without Data"]
        let calibration = app.navigationBars["Calibration"]
        let answered = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            dontAllow.exists || withoutData.exists || calibration.exists
        }, object: nil)
        guard XCTWaiter.wait(for: [answered], timeout: healthTimeout) == .completed, dontAllow.exists else { return }
        attachScreenshot("Health access")
        // A tap while the sheet is still sliding in can be lost, so tap until it's gone.
        for _ in 0..<5 where dontAllow.exists {
            if dontAllow.isHittable { tapUnlessGone(dontAllow) }
            _ = dontAllow.waitForNonExistence(timeout: 3)
        }
        // Health confirms that categories can be turned on later, usually in an alert whose one button has no
        // identifier and follows the simulator's language ("OK", "ОК"). Being Health's own view, it isn't always
        // reported as an alert, and it can take a while to appear.
        let alertButton = app.alerts.firstMatch.buttons.firstMatch
        let ok = app.buttons["OK"]
        let either = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in alertButton.exists || ok.exists }, object: nil)
        guard XCTWaiter.wait(for: [either], timeout: 10) == .completed else {
            // Left on screen, it stops setup further on; the screenshot shows why.
            attachScreenshot("Health confirmation not found")
            return
        }
        if alertButton.exists { alertButton.tap() } else if ok.exists { ok.tap() }
    }

    /// On a new simulator the Health sheet can close by itself, even during a tap, which would fail the test. That fails
    /// the request instead, and the access step offers to retry (#310). The sheet is another process's view, so its
    /// snapshot has no screen position to tap instead.
    @MainActor
    private func tapUnlessGone(_ element: XCUIElement) {
        // With `XCTExpectFailure` the test would end here and count as passed.
        continueAfterFailure = true
        toleratesFailedTap = true
        defer { (continueAfterFailure, toleratesFailedTap) = (false, false) }
        element.tap()
    }

    override func record(_ issue: XCTIssue) {
        if toleratesFailedTap, issue.compactDescription.contains("Failed to") { return }
        super.record(issue)
    }

    /// Overall Status and My Day show all their metrics in dark mode with the color-blind palette, in a longer language
    /// and at accessibility text sizes; the screenshots show how they fit (#300, #301).
    @MainActor
    func testTopCardVariants() throws {
        let app = XCUIApplication()
        let english = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchArguments = ["-SampleData"] + english
        app.launch()
        completeOnboarding(app)
        let variants = [
            ("dark, color-blind", english + ["-appearance", "dark", "-colorBlindPalette", "YES"]),
            ("Russian", ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]),
            ("accessibility size", english + ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]),
        ]
        for card in ["overallStatus", "dayProgress"] {
            for (name, arguments) in variants {
                app.terminate()
                app.launchArguments = ["-SampleData", "-topCards", card] + arguments
                app.launch()
                for metric in ["Strain", "Resources", "Sleep"] {
                    XCTAssertTrue(app.buttons["\(card).\(metric)"].waitForExistence(timeout: 10), "\(card) \(name): \(metric)")
                }
                _ = app.activityIndicators.firstMatch.waitForNonExistence(timeout: 10)
                attachScreenshot("\(card) \(name)")
            }
        }
    }

    /// At accessibility text sizes Home's cards keep their whole title and comparison line (#266).
    @MainActor
    func testHomeCardsAtAccessibilityTextSize() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-SampleData", "-topCards", "healthStatus,overallStatus,dayProgress", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        completeOnboarding(app)

        XCTAssertTrue(app.staticTexts["Health Status"].waitForExistence(timeout: 10))
        for screen in 0..<6 {
            // Wait for this screen's cards to finish loading before auditing it.
            _ = app.activityIndicators.firstMatch.waitForNonExistence(timeout: 10)
            attachScreenshot("Home accessibility size \(screen)")
            try app.performAccessibilityAudit(for: .textClipped) { issue in
                // Only the cards are under test; the system's tab bar and toolbar have their own large-text views.
                guard let element = issue.element else { return false }
                return element.elementType == .tabBar || app.tabBars.firstMatch.frame.contains(element.frame)
                    || app.navigationBars.firstMatch.frame.contains(element.frame)
            }
            app.swipeUp()
        }
    }

    /// Without sleep, the morning report's waiting message shows, today and on a past day, and the clipped-text audit
    /// doesn't flag it (#284). A smoke check at the launch's text size: on iOS 18.4 the message wasn't cut even before
    /// the fix, so this hasn't been seen to fail on the reported truncation.
    @MainActor
    private func checkEmptyJournal(_ app: XCUIApplication, textSize: UIContentSizeCategory = .large) {
        // The message's subheadline font at the launch's text size.
        let font = UIFont.preferredFont(forTextStyle: .subheadline,
                                        compatibleWith: UITraitCollection(preferredContentSizeCategory: textSize))
        for (message, step) in [("Waiting for last night's sleep from Apple Health.", "Previous day"),
                                ("No sleep recorded that night.", "Next day")] {
            let element = app.staticTexts[message].firstMatch
            XCTAssertTrue(element.waitForExistence(timeout: 15), "\(message) Needs a simulator without sleep in Apple Health.")
            attachScreenshot("Journal \(message)")
            // A cut message keeps its whole label, and the audit hasn't flagged one, so its height is what tells: as
            // tall as the whole message wrapped at its width, not one line ending in "…".
            let wrapped = (message as NSString).boundingRect(
                with: CGSize(width: element.frame.width, height: .greatestFiniteMagnitude),
                options: .usesLineFragmentOrigin, attributes: [.font: font], context: nil).height
            XCTAssertGreaterThanOrEqual(element.frame.height, wrapped - font.lineHeight / 2,
                                        "\(message) is \(element.frame) at \(textSize.rawValue)")
            do {
                try app.performAccessibilityAudit(for: .textClipped) { issue in
                    // Only the reports' messages are under test here. The screen also raises warnings without an
                    // element, and for Log Tags, which shows in full; the report rows' own clipping is #293.
                    issue.element?.label != message
                }
            } catch {
                XCTFail("Audit failed: \(error)")
            }
            // The chevrons are small and a tap during a reload can be lost, so tap until the day changes (#291).
            let today = app.buttons["Today"]
            for _ in 0..<3 {
                app.buttons[step].tap()
                if step == "Previous day" ? today.waitForNonExistence(timeout: 3) : today.waitForExistence(timeout: 3) { break }
            }
            XCTAssertEqual(today.exists, step == "Next day", "\(step) didn't change the day")
        }
    }

    /// Activity rates days and Workouts draws each day's sports, with a day sheet of that day's workouts (#192, #195).
    @MainActor
    func testCalendarTypes() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-SampleData", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        completeOnboarding(app)

        openTab("Calendar", in: app)
        app.buttons["Activity"].tap()
        XCTAssertTrue(app.staticTexts["Good"].waitForExistence(timeout: 10))
        attachScreenshot("Calendar Activity")

        app.buttons["Workouts"].tap()
        let workoutDay = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Walk'")).firstMatch
        XCTAssertTrue(workoutDay.waitForExistence(timeout: 10))
        attachScreenshot("Calendar Workouts")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Rest day'")).firstMatch.exists,
                       "Rest days don't open a sheet")
        workoutDay.tap()
        XCTAssertTrue(app.staticTexts["Duration"].waitForExistence(timeout: 10))
        attachScreenshot("Workouts day sheet")
    }

    /// Stepping between days shows each day's reports, and they stay usable after coming back (#257).
    @MainActor
    func testJournalReportsAcrossDays() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-SampleData", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        completeOnboarding(app)

        openTab("Journal", in: app)
        // Hidden from VoiceOver while loading or dimmed, so it exists only once the shown day's is in.
        let steps = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Steps'")).firstMatch
        XCTAssertTrue(steps.waitForExistence(timeout: 15))
        attachScreenshot("Journal today")
        for button in ["Previous day", "Previous day", "Next day"] {
            app.buttons[button].tap()
            XCTAssertTrue(steps.waitForExistence(timeout: 15), "Reports after \(button)")
        }
        attachScreenshot("Journal yesterday")
        steps.tap()
        // A past day's title adds the date, e.g. "Steps, Dec 12".
        XCTAssertTrue(app.navigationBars.matching(NSPredicate(format: "identifier BEGINSWITH 'Steps'")).firstMatch
            .waitForExistence(timeout: 10))
    }

    /// "Log Tags" beside the day picker reaches the tags without scrolling past the reports, today and on a past day,
    /// and leaves the shown day as it was (#283).
    @MainActor
    func testJournalLogTagsShortcut() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-SampleData", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        completeOnboarding(app)

        openTab("Journal", in: app)
        // The tags are far below the loaded reports, out of the lazy list.
        let report = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sleep Score,")).firstMatch
        XCTAssertTrue(report.waitForExistence(timeout: 15))
        let alcohol = app.buttons["Alcohol"]
        XCTAssertFalse(alcohol.exists && alcohol.isHittable)

        for day in ["today", "past day"] {
            if day == "past day" {
                for _ in 0..<5 where !app.buttons["Previous day"].isHittable { app.swipeDown() }
                app.buttons["Previous day"].tap()
                XCTAssertFalse(app.buttons["Today"].exists)
            }
            let shortcut = app.buttons["Log Tags"]
            XCTAssertTrue(shortcut.waitForExistence(timeout: 5))
            shortcut.tap()
            XCTAssertTrue(alcohol.waitForExistence(timeout: 5), "Tags reached for \(day)")
            XCTAssertTrue(alcohol.isHittable, "Tags on screen for \(day)")
            attachScreenshot("Journal tags \(day)")
        }
        // Still the past day: the shortcut only scrolls.
        for _ in 0..<5 where !app.buttons["Previous day"].isHittable { app.swipeDown() }
        XCTAssertFalse(app.buttons["Today"].exists)
    }

    /// Light/Dark shows only once Match System is off (#180).
    @MainActor
    func testAppearanceSettings() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-SampleData", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        completeOnboarding(app)

        openTab("Settings", in: app)
        app.buttons["Appearance"].tap()
        let matchSystem = app.switches["Match System"]
        XCTAssertTrue(matchSystem.waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches["Color-Blind Palette"].exists)
        // A run that stopped halfway can leave it off; start from the default.
        if matchSystem.value as? String == "0" { matchSystem.switches.firstMatch.tap() }
        XCTAssertFalse(app.buttons["Dark"].exists)
        attachScreenshot("Appearance")

        let dark = app.buttons["Dark"]
        tap(matchSystem.switches.firstMatch, until: "Match System turns off") { dark.exists }
        XCTAssertTrue(app.buttons["Light"].exists)
        dark.tap()
        XCTAssertTrue(dark.isSelected)
        attachScreenshot("Appearance dark")

        // Leaves the simulator following the system again.
        tap(matchSystem.switches.firstMatch, until: "Match System turns on") { !dark.exists }
    }

    /// Walks first-launch setup if it shows and chooses the Health cards. `askedForHealth` answers the Apple Health
    /// sheet, which comes from the access step or at launch when setup is already done.
    @MainActor
    private func completeOnboarding(_ app: XCUIApplication, timeout: TimeInterval = 5, screenshots: Bool = false,
                                    expectsEmptyImport: Bool = false,
                                    askedForHealth: () -> Void = {}) {
        let shot = { (name: String) in if screenshots { self.attachScreenshot(name) } }
        let welcome = app.staticTexts["Welcome to Grada"]
        let continueButton = app.buttons["Continue"]
        let calibration = app.navigationBars["Calibration"]
        let cards = app.navigationBars["Choose your cards"]
        let tabBar = app.tabBars.firstMatch
        // Setup shows in place of the tabs, so whichever appears first says whether it's due.
        let either = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            welcome.exists || calibration.exists || cards.exists || tabBar.exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [either], timeout: timeout), .completed, "Neither setup nor the tabs appeared")
        if welcome.exists {
            shot("Welcome")
            // A tap right after launch can be lost, so tap until the step changes.
            let access = app.navigationBars["Apple Health access"]
            for _ in 0..<3 where !access.exists {
                continueButton.tap()
                _ = access.waitForExistence(timeout: timeout)
            }
            XCTAssertTrue(access.exists, "Welcome didn't lead to the Health access step")
            shot("Health access step")
            continueButton.tap()
        }
        askedForHealth()
        if welcome.exists || app.navigationBars["Apple Health access"].exists {
            // Nothing readable keeps setup on the access step until the user goes on without it.
            let withoutData = app.buttons["Continue Without Data"]
            // On a simulator that hasn't shown the Health sheet yet, the request can fail before the sheet is answered.
            let failed = app.staticTexts["Grada couldn’t ask for Apple Health access. Try again, or continue without it."]
            for attempt in 1...3 {
                let checked = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    withoutData.exists || calibration.exists
                }, object: nil)
                XCTAssertEqual(XCTWaiter.wait(for: [checked], timeout: healthTimeout), .completed,
                               "The Health access check didn't finish, attempt \(attempt)")
                guard failed.exists, attempt < 3 else { break }
                shot("Health access request failed")
                let retry = app.buttons["Retry"]
                tap(retry, until: "Health is asked again") { !retry.exists }
                askedForHealth()
            }
            if withoutData.exists {
                shot("Health access without data")
                withoutData.tap()
            }
        }
        guard !tabBar.exists else { return }
        if !cards.exists {
            XCTAssertTrue(calibration.waitForExistence(timeout: timeout))
            XCTAssertTrue(continueButton.waitForExistence(timeout: timeout))
            if expectsEmptyImport {
                let empty = app.staticTexts["No health data was available. You can start with these goals while Grada learns your routine."]
                // An app built without code signing has no HealthKit entitlement, so authorization fails and setup says
                // "Import stopped for Apple Health" instead.
                let stopped = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Import stopped'")).firstMatch
                XCTAssertTrue(empty.exists, stopped.exists
                              ? "Import stopped: is the app built with CODE_SIGNING_ALLOWED=NO, so without its HealthKit entitlement?"
                              : "Setup didn't report an empty import")
            }
            shot("Calibration summary")
            continueButton.tap()
        }
        XCTAssertTrue(cards.waitForExistence(timeout: timeout))
        shot("Card setup")
        chooseHealthCards(app)
    }

    /// A tap while the step is still sliding in can be lost, so tap until setup gives way to the tabs.
    @MainActor
    private func chooseHealthCards(_ app: XCUIApplication) {
        let home = app.tabBars.buttons["Home"]
        for _ in 0..<3 where !home.exists {
            app.staticTexts["Health"].tap()
            _ = home.waitForExistence(timeout: 10)
        }
        XCTAssertTrue(home.exists, "Choosing cards didn't open Home")
    }

    /// Taps can be lost while the simulator settles or the screen reloads (#310).
    @MainActor
    private func openTab(_ name: String, in app: XCUIApplication) {
        let tab = app.tabBars.buttons[name]
        XCTAssertTrue(tab.waitForExistence(timeout: 10), "There is no \(name) tab")
        tap(tab, until: "\(name) opens") { tab.isSelected }
    }

    /// Taps again while `isDone` stays false, as a tap can be lost. An element that has gone took the tap.
    @MainActor
    private func tap(_ element: XCUIElement, until what: String, isDone: @escaping () -> Bool) {
        for _ in 0..<3 where !isDone() {
            if element.exists, element.isHittable { element.tap() }
            let done = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in isDone() }, object: nil)
            _ = XCTWaiter.wait(for: [done], timeout: 5)
        }
        XCTAssertTrue(isDone(), "Tapping didn't work: \(what)")
    }

    @MainActor
    private func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
