import Foundation
import KazumiCore
import SwiftUI

#if os(macOS)
enum CatalogChart: CaseIterable, Hashable { case latest, popular, ranking }
#endif

enum Destination: Hashable {
    #if os(macOS)
    case favorites
    case chart(CatalogChart)
    #endif
    case show(Show)
    case artwork(Show, Namespace.ID)
    case collection(String, [Show], [Int: String])
    #if os(iOS)
    case gallery(CatalogFeed)
    case charts
    #endif
    case homeLayout
    case history
    case storage
    case group(String)
}
