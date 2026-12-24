import Foundation
import Testing
@testable import GradaPresentation

/// `GradaPresentation` has its own string catalog in the built app. A lookup that misses it shows English without any
/// error, so these check the translations are there (#318).
struct PresentationLocalizationTests {
    private static let languages: Set = ["de", "en", "es", "fr", "hi", "it", "pt", "ru", "zh-Hans"]

    private func bundle(_ language: String) throws -> Bundle {
        try #require(Bundle.module.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)))
    }

    /// The app must list every language itself too, or iOS doesn't offer it.
    @Test func appAndPresentationHaveEveryLanguage() {
        #expect(Bundle.module.bundleURL.lastPathComponent == "GradaKit_GradaPresentation.bundle")
        #expect(Set(Bundle.module.localizations) == Self.languages)
        #expect(Set(Bundle.main.localizations).isSuperset(of: Self.languages))
    }

    @Test(arguments: [("de", "Ziel erreicht"), ("ru", "Цель достигнута")])
    func plainText(language: String, expected: String) throws {
        #expect(String(localized: "Goal reached", bundle: try bundle(language), locale: Locale(identifier: language)) == expected)
    }

    @Test(arguments: [("de", "3 von 7 · Lernphase"), ("ru", "3 из 7 · Изучаем привычки")])
    func interpolatedText(language: String, expected: String) throws {
        let (value, goal) = ("3", "7")
        #expect(String(localized: "\(value) of \(goal) · Learning", bundle: try bundle(language),
                       locale: Locale(identifier: language)) == expected)
    }

    @Test(arguments: [("de", 1, "1 weiterer Faktor"), ("de", 3, "3 weitere Faktoren"),
                      ("ru", 1, "ещё 1 фактор"), ("ru", 3, "ещё 3 фактора"), ("ru", 5, "ещё 5 факторов")])
    func pluralText(language: String, count: Int, expected: String) throws {
        #expect(String(localized: "\(count) more factors", bundle: try bundle(language),
                       locale: Locale(identifier: language)) == expected)
    }

    /// These are passed as literals to an initializer that looks them up, not to `String(localized:)`.
    @MainActor
    @Test func studySummary() throws {
        let summary = MetricSource.garber2011.supports
        #expect(summary == "Effort bands as a share of heart rate reserve")
        #expect(try bundle("de").localizedString(forKey: summary, value: nil, table: nil)
                == "Intensitätsbereiche als Anteil der Herzfrequenzreserve")
    }
}
