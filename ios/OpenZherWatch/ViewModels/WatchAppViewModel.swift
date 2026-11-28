import Foundation
import WatchKit

// TODO: Implement pairing, Worker session sync/refresh, dashboard loading/caching, favorites, and remote door open with haptics.
@MainActor
final class WatchAppViewModel: ObservableObject {
    @Published var isPaired: Bool = false
}
