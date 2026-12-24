import Foundation

/// App Review 1.4.1 asks health apps to remind people to see a doctor before making medical decisions (#107).
public enum MedicalNotice {
    public static let text = String(localized: "Grada isn't a medical device and doesn't diagnose, treat or prevent any condition. Talk to a doctor before making medical decisions.", bundle: .module)
}
