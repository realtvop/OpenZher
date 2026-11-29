import SwiftUI

struct SettingsView: View {
    @ObservedObject var viewModel: WatchAppViewModel
    @State private var showUnpairConfirmation = false

    private static let brandAccent = Color(red: 0.42, green: 0.84, blue: 0.63)

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter
    }()

    private var refreshSummary: String {
        guard let config = viewModel.config else { return "待同步" }
        let statusText: String
        switch config.lastRefreshStatus {
        case "ok":
            statusText = "正常"
        case "failed":
            let code = config.lastRefreshErrorCode.map { " (\($0))" } ?? ""
            statusText = "保活失败\(code)"
        default:
            statusText = "待同步"
        }
        if let ts = config.lastRefreshedAt ?? config.lastSyncedAt {
            return "\(statusText) · \(Self.dateFormatter.string(from: ts))"
        }
        return statusText
    }

    var body: some View {
        List {
            Section("账号信息") {
                infoRow(title: "昵称", value: viewModel.displayUserName)
                if !viewModel.displayUserMobile.isEmpty {
                    infoRow(title: "手机号", value: viewModel.displayUserMobile)
                }
            }

            Section("云同步") {
                infoRow(title: "Worker 地址", value: viewModel.config?.workerHost ?? "-")
                infoRow(
                    title: "自动保活状态",
                    value: refreshSummary,
                    valueColor: viewModel.config?.lastRefreshStatus == "failed" ? .orange : Self.brandAccent
                )

                Button {
                    Task {
                        await viewModel.syncNow()
                    }
                } label: {
                    HStack {
                        if viewModel.isSyncing {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                        }
                        Text(viewModel.isSyncing ? "同步中..." : "立即同步")
                    }
                }
                .disabled(viewModel.isSyncing)
            }

            Section {
                Button(role: .destructive) {
                    showUnpairConfirmation = true
                } label: {
                    Text("退出登录")
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .navigationTitle("设置")
        .alert("仅退出本机？", isPresented: $showUnpairConfirmation) {
            Button("取消", role: .cancel) {}
            Button("退出登录", role: .destructive) {
                viewModel.unpairLocal()
            }
        } message: {
            Text("不影响云端与其他设备。")
        }
    }

    private func infoRow(title: String, value: String, valueColor: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.footnote)
                .foregroundStyle(valueColor)
                .lineLimit(2)
        }
    }
}
