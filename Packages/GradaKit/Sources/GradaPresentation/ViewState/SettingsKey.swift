/// UserDefaults keys that several screens share through `@AppStorage`, declared once so a rename can't split a
/// setting (#123). Keys used by one type are declared beside it, e.g. `SleepSchedule` and `EnteredProfile`.
public nonisolated enum SettingsKey {
    public static let appearance = "appearance"
    public static let calendarMetric = "calendarMetric"
    public static let colorBlindPalette = "colorBlindPalette"
    public static let dismissedJournalSuggestions = "dismissedJournalSuggestions"
    public static let didSeedHomeCards = "didSeedHomeCards"
    public static let topCards = "topCards"
}
