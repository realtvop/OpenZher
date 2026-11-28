import SwiftUI

struct PairingView: View {
    @ObservedObject var viewModel: WatchAppViewModel

    @State private var pairingJson: String = ""
    @State private var workerUrl: String = ""
    @State private var secret: String = ""

    var body: some View {
        NavigationStack {
            List {
                if let error = viewModel.pairingError, !error.isEmpty {
                    Section {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                Section("粘贴配对 JSON") {
                    TextField("{\"url\":\"...\",\"secret\":\"...\"}", text: $pairingJson)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button {
                        Task {
                            await viewModel.pairWithJson(pairingJson)
                        }
                    } label: {
                        HStack {
                            if viewModel.isPairing {
                                ProgressView()
                            }
                            Text(viewModel.isPairing ? "正在连接..." : "解析并连接")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(viewModel.isPairing || pairingJson.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                Section("手动输入") {
                    TextField("https://worker.example.com", text: $workerUrl)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    SecureField("访问密钥（至少 32 位）", text: $secret)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button {
                        Task {
                            await viewModel.pairManually(workerUrl: workerUrl, secret: secret)
                        }
                    } label: {
                        HStack {
                            if viewModel.isPairing {
                                ProgressView()
                            }
                            Text(viewModel.isPairing ? "正在连接..." : "连接 Worker")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(
                        viewModel.isPairing
                            || workerUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                }
            }
            .navigationTitle("配对 Worker")
        }
    }
}
