import Foundation
import Testing
@testable import GradaUI

/// `GradaUI` has its own string catalog in the built app, like `GradaPresentation`. A lookup that misses it shows
/// English without any error, so these check the translations are there (#318).
struct UILocalizationTests {
    private func bundle(_ language: String) throws -> Bundle {
        try #require(Bundle.module.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)))
    }

    @Test func uiHasEveryLanguage() {
        #expect(Bundle.module.bundleURL.lastPathComponent == "GradaKit_GradaUI.bundle")
        #expect(Set(Bundle.module.localizations) == ["de", "en", "es", "fr", "hi", "it", "pt", "ru", "zh-Hans"])
    }

    /// Xcode writes `en.lproj` only for a catalog that spells out some English text, as `Home` does in the app's.
    /// `Bundle.main.localizations` lists English either way, so this looks for the folders.
    @Test(arguments: ["de", "en", "es", "fr", "hi", "it", "pt", "ru", "zh-Hans"])
    func appHasAFolderForEveryLanguage(language: String) {
        #expect(Bundle.main.path(forResource: language, ofType: "lproj") != nil)
    }

    /// The keys are the English texts, so each translation must split into as many paragraphs as its key (#343).
    @Test(arguments: ["de", "es", "fr", "hi", "it", "pt", "ru", "zh-Hans"])
    func translationsKeepParagraphs(language: String) throws {
        let url = try #require(try bundle(language).url(forResource: "Localizable", withExtension: "strings"))
        let texts = try #require(NSDictionary(contentsOf: url) as? [String: String]).filter { $0.key.contains("\n\n") }
        #expect(!texts.isEmpty)
        for (key, text) in texts {
            #expect(text.components(separatedBy: "\n\n").count == key.components(separatedBy: "\n\n").count, "\(key.prefix(60))")
        }
    }

    @Test(arguments: [("de", "Willkommen bei Grada"), ("ru", "Добро пожаловать в Grada")])
    func plainText(language: String, expected: String) throws {
        #expect(String(localized: "Welcome to Grada", bundle: try bundle(language), locale: Locale(identifier: language)) == expected)
    }

    /// The route map's pins, which read the same in every language before (#319).
    @Test(arguments: [("de", "Start", "Ziel"), ("ru", "Старт", "Финиш")])
    func routePins(language: String, start: String, finish: String) throws {
        let (bundle, locale) = (try bundle(language), Locale(identifier: language))
        #expect(String(localized: "Start", bundle: bundle, locale: locale) == start)
        #expect(String(localized: "Finish", bundle: bundle, locale: locale) == finish)
    }

    @Test(arguments: [("de", "Zyklustag 5"), ("ru", "День цикла 5")])
    func interpolatedText(language: String, expected: String) throws {
        #expect(String(localized: "Cycle day \(5)", bundle: try bundle(language), locale: Locale(identifier: language)) == expected)
    }

    @Test(arguments: [("de", 1, "1 guter Tag"), ("de", 3, "3 gute Tage"),
                      ("ru", 1, "1 хороший день"), ("ru", 3, "3 хороших дня"), ("ru", 5, "5 хороших дней")])
    func pluralText(language: String, count: Int, expected: String) throws {
        #expect(String(localized: "\(count) good days", bundle: try bundle(language),
                       locale: Locale(identifier: language)) == expected)
    }

    /// A key that isn't the English text.
    @Test(arguments: [("de", "Periode"), ("ru", "Менструация")])
    func namedKey(language: String, expected: String) throws {
        #expect(String(localized: "cycle.period", defaultValue: "Period", bundle: try bundle(language),
                       locale: Locale(identifier: language)) == expected)
    }
}
