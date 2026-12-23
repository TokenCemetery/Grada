import Foundation
import GradaDomain

nonisolated extension FITImport.Reason {
    var text: String {
        switch self {
        case .zipped: String(localized: "Unzip it in the Files app first.")
        case .undecodable(.notFIT): String(localized: "Not a FIT file.")
        case .undecodable(.truncated): String(localized: "The file is incomplete.")
        case .undecodable(.badChecksum), .undecodable(.undefinedMessage): String(localized: "The file is damaged.")
        case .unreadable(let description): description
        }
    }
}

nonisolated extension FITImport {
    /// Saved with the imported data as its origin, so it stays in the language of the import.
    static func deviceLabel(brand: String?) -> String {
        brand.map { String(localized: "\($0) (imported)") } ?? String(localized: "Imported FIT file")
    }
}
