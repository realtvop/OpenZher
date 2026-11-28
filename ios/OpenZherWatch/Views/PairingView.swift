import SwiftUI

// TODO: Implement Worker pairing UI (paste pairing JSON or enter HTTPS URL and >=32-char secret).
struct PairingView: View {
    @ObservedObject var viewModel: WatchAppViewModel

    var body: some View {
        NavigationStack {
            Text("配对 Worker")
        }
    }
}
