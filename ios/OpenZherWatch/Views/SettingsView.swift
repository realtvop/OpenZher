import SwiftUI

struct SettingsView: View {
    @ObservedObject var viewModel: WatchAppViewModel
    @State private var showUnpairConfirmation = false

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter
    }()

    var body: some View {
        List {
            Section("云同步信息") {
                infoRow(title: "Worker", value: viewModel.config?.workerHost ?? "-")
                infoRow(title: "账号", value: viewModel.displayUserName)
                if !viewModel.displayUserMobile.isEmpty && viewModel.displayUserMobile != viewModel.displayUserName {
                    infoRow(title: "手机号", value: viewModel.displayUserMobile)
                }
                if let version = viewModel.config?.syncedVersion {
                    infoRow(title: "同步版本", value: "v\(version)")
                }
                if let lastSyncedAt = viewModel.config?.lastSyncedAt {
                    infoRow(title: "上次同步", value: Self.dateFormatter.string(from: lastSyncedAt))
                }
                if viewModel.config?.lastRefreshStatus == "failed" {
                    let codeText = viewModel.config?.lastRefreshErrorCode.map { " (\($0))" } ?? ""
                    Text("上次会话刷新失败\(codeText)")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }

            Section("操作") {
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
                        Text(viewModel.isSyncing ? "同步中..." : "立即同步会话与门禁")
                    }
                }
                .disabled(viewModel.isSyncing)

                Button(role: .destructive) {
                    showUnpairConfirmation = true
                } label: {
                    HStack {
                        Image(systemName: "link.badge.plus")
                        Text("解除配对（仅清除手表本地）")
                    }
                }
            }
        }
        .navigationTitle("设置")
        .alert("解除手表本地配对？", isPresented: $showUnpairConfirmation) {
            Button("取消", role: .cancel) {}
            Button("解除配对", role: .destructive) {
                viewModel.unpairLocal()
            }
        } message: {
            Text("仅清除手表本地存储的密钥、会话与门禁缓存，不会删除 Worker 上的云端会话。")
        }
    }

    private func infoRow(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.footnote)
                .lineLimit(2)
        }
    }
}
