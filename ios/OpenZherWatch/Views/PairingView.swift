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

                Section("从 iPhone 同步") {
                    Text("若已在 iPhone 端配置云同步，可点击下方按钮直接获取，或在手机设置中点击「同步到 Apple Watch」。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        Circle()
                            .fill(viewModel.isPhoneReachable ? Color.green : Color.secondary)
                            .frame(width: 8, height: 8)
                        Text(viewModel.isPhoneReachable ? "iPhone 已连接" : "iPhone 未在前台")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        Task {
                            await viewModel.requestPairingFromPhone()
                        }
                    } label: {
                        HStack {
                            if viewModel.isRequestingFromPhone || viewModel.isPairing {
                                ProgressView()
                            }
                            Text(
                                viewModel.isRequestingFromPhone
                                    ? "正在获取..."
                                    : (viewModel.isPairing ? "正在连接..." : "从 iPhone 获取配对")
                            )
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(isBusy)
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
                    .disabled(isBusy || pairingJson.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
                        isBusy
                            || workerUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                }
            }
            .navigationTitle("配对 Worker")
        }
    }
}
