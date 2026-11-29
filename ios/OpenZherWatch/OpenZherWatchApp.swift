import SwiftUI

@main
struct OpenZherWatchApp: App {
    @StateObject private var viewModel = WatchAppViewModel()

    // 对齐 Flutter 端 ExpressiveTheme 种子色 #2E5A44 的深色高亮主色
    private static let brandTint = Color(red: 0.42, green: 0.84, blue: 0.63)

    var body: some Scene {
        WindowGroup {
            Group {
                if viewModel.isPaired {
                    DoorListView(viewModel: viewModel)
                } else {
                    PairingView(viewModel: viewModel)
                }
            }
            .tint(Self.brandTint)
        }
    }
}
