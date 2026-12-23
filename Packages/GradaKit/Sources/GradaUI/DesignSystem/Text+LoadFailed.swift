#if os(iOS)
import SwiftUI

extension Text {
    /// Stands in for a value whose `LoadState` is failed.
    static var loadFailed: Text { Text("Couldn't load this data.", bundle: .module) }
}
#endif
