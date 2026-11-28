import SwiftUI

@main
struct OpenZherWatchApp: App {
    @StateObject private var viewModel = WatchAppViewModel()

    var body: some Scene {
        WindowGroup {
            if viewModel.isPaired {
                DoorListView(viewModel: viewModel)
            } else {
                PairingView(viewModel: viewModel)
            }
        }
    }
}
