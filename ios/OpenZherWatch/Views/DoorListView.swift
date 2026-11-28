import SwiftUI

// TODO: Implement door list UI (cached startup, favorites first, tap to remote open, house switcher, settings link).
struct DoorListView: View {
    @ObservedObject var viewModel: WatchAppViewModel

    var body: some View {
        NavigationStack {
            Text("门禁列表")
        }
    }
}
