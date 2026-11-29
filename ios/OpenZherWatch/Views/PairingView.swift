import SwiftUI

struct PairingView: View {
    @ObservedObject var viewModel: WatchAppViewModel

    @State private var pairingJson: String = ""
    @State private var workerUrl: String = ""
    @State private var secret: String = ""

    private var isBusy: Bool {
        viewModel.isPairing || viewModel.isRequestingFromPhone
    }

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

                Section("iPhone 同步") {
                    Button {
                        Task {
                            await viewModel.requestPairingFromPhone()
                        }
                    } label: {
                        HStack {
                            if viewModel.isRequestingFromPhone || viewModel.isPairing {
                                ProgressView()
                            }
                            Text(viewModel.isRequestingFromPhone ? "获取中..." : "从 iPhone 获取配对")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(isBusy)
                }

                Section("配对 JSON") {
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
                            Text("连接")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(isBusy || pairingJson.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                Section("手动输入") {
                    TextField("https://worker.example.com", text: $workerUrl)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    SecureField("访问密钥", text: $secret)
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
                            Text("连接 Worker")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(
                        isBusy
                            || workerUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                }
            }
            .navigationTitle("开这儿")
        }
    }
}
