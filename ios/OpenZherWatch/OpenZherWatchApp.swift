import SwiftUI

@main
struct OpenZherWatchApp: App {
    @StateObject private var viewModel = WatchAppViewModel()

    var body: some Scene {
        WindowGroup {
            Group {
                if viewModel.isPaired {
                    DoorListView(viewModel: viewModel)
                } else {
                    PairingView(viewModel: viewModel)
                }
            }
            .tint(.white)
        }
    }
}
