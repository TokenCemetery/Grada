import Foundation
import GradaDomain

nonisolated extension FITImport.Reason {
    public var text: String {
        switch self {
        case .zipped: String(localized: "Unzip it in the Files app first.", bundle: .module)
        case .undecodable(.notFIT): String(localized: "Not a FIT file.", bundle: .module)
        case .undecodable(.truncated): String(localized: "The file is incomplete.", bundle: .module)
        case .undecodable(.badChecksum), .undecodable(.undefinedMessage): String(localized: "The file is damaged.", bundle: .module)
        case .unreadable(let description): description
        }
    }
}

nonisolated extension FITImport {
    /// Saved with the imported data as its origin, so it stays in the language of the import.
    public static func deviceLabel(brand: String?) -> String {
        brand.map { String(localized: "\($0) (imported)", bundle: .module) } ?? String(localized: "Imported FIT file", bundle: .module)
    }
}
