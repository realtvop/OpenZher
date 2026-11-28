import SwiftUI

struct DoorListView: View {
    @ObservedObject var viewModel: WatchAppViewModel

    private var navigationTitleText: String {
        if let project = viewModel.currentHouse?.projectName, !project.isEmpty {
            return project
        }
        return "OpenZher"
    }

    var body: some View {
        NavigationStack {
            List {
                if let banner = viewModel.statusBanner {
                    Section {
                        HStack(spacing: 6) {
                            Image(systemName: bannerIcon(for: banner))
                                .foregroundStyle(bannerColor(for: banner))
                            Text(banner.message)
                                .font(.footnote)
                                .foregroundStyle(bannerColor(for: banner))
                        }
                    }
                } else if viewModel.isSyncing {
                    Section {
                        HStack(spacing: 6) {
                            ProgressView()
                            Text("正在同步...")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if viewModel.devices.isEmpty {
                    Section {
                        if viewModel.isSyncing {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("正在加载门禁...")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("暂无门禁设备")
                                    .font(.headline)
                                Text("请确认手机端已同步，或点击下方重新同步。")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Button("立即同步") {
                                    Task { await viewModel.syncNow() }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                } else {
                    if !viewModel.favoriteDevices.isEmpty {
                        Section("收藏门禁") {
                            ForEach(viewModel.favoriteDevices) { device in
                                doorRow(for: device)
                            }
                        }
                    }

                    if !viewModel.otherDevices.isEmpty {
                        Section("全部门禁") {
                            ForEach(viewModel.otherDevices) { device in
                                doorRow(for: device)
                            }
                        }
                    }
                }

                Section {
                    if viewModel.houses.count > 1 {
                        NavigationLink {
                            HouseSwitcherView(viewModel: viewModel)
                        } label: {
                            HStack {
                                Image(systemName: "house")
                                Text(viewModel.currentHouse?.displayLabel ?? "切换房屋")
                                    .lineLimit(1)
                            }
                        }
                    }

                    NavigationLink {
                        SettingsView(viewModel: viewModel)
                    } label: {
                        HStack {
                            Image(systemName: "gearshape")
                            Text("设置与同步")
                        }
                    }
                }
            }
            .navigationTitle(navigationTitleText)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        SettingsView(viewModel: viewModel)
                    } label: {
                        Image(systemName: "gearshape")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func doorRow(for device: AccessDevice) -> some View {
        let isOpening = viewModel.openingDeviceKey == device.uniqueKey

        Button {
            Task {
                await viewModel.openDoor(device)
            }
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(device.name)
                        .font(.body)
                        .lineLimit(1)
                        .foregroundStyle(device.supportsRemote ? .primary : .secondary)

                    HStack(spacing: 4) {
                        Text(device.vendorLabel)
                            .font(.caption2)
                            .foregroundStyle(.secondary)

                        if !device.supportsRemote {
                            Text("仅蓝牙")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                    }
                }

                Spacer(minLength: 4)

                if isOpening {
                    ProgressView()
                } else if device.supportsRemote {
                    Image(systemName: "lock.open")
                        .font(.footnote)
                        .foregroundStyle(.tint)
                } else {
                    Image(systemName: "bolt.slash")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }
            .contentShape(Rectangle())
        }
        .disabled(viewModel.openingDeviceKey != nil && !isOpening)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button {
                viewModel.toggleFavorite(device)
            } label: {
                Label(
                    device.isFavorite ? "取消收藏" : "收藏",
                    systemImage: device.isFavorite ? "star.slash" : "star.fill"
                )
            }
            .tint(.yellow)
        }
        .contextMenu {
            Button {
                viewModel.toggleFavorite(device)
            } label: {
                Label(
                    device.isFavorite ? "取消收藏" : "收藏门禁",
                    systemImage: device.isFavorite ? "star.slash" : "star.fill"
                )
            }
        }
    }

    private func bannerIcon(for banner: WatchStatusBanner) -> String {
        if banner.isInfo { return "info.circle.fill" }
        return banner.isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
    }

    private func bannerColor(for banner: WatchStatusBanner) -> Color {
        if banner.isInfo { return .blue }
        return banner.isSuccess ? .green : .orange
    }
}

private struct HouseSwitcherView: View {
    @ObservedObject var viewModel: WatchAppViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List(viewModel.houses) { house in
            let isSelected = viewModel.currentHouse?.isSameHouse(as: house) == true
            Button {
                Task {
                    await viewModel.selectHouse(house)
                    dismiss()
                }
            } label: {
                HStack {
                    Text(house.displayLabel)
                        .font(.footnote)
                        .lineLimit(2)
                    Spacer()
                    if isSelected {
                        Image(systemName: "checkmark")
                            .foregroundStyle(.tint)
                    }
                }
            }
        }
        .navigationTitle("切换房屋")
    }
}
