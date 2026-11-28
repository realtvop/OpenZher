import SwiftUI

// TODO: Implement settings UI (Worker host, account info, sync now, local-only unpair).
struct SettingsView: View {
    @ObservedObject var viewModel: WatchAppViewModel

    var body: some View {
        List {
            Text("设置")
        }
    }
}
