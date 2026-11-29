import SwiftUI

struct DoorListView: View {
    @ObservedObject var viewModel: WatchAppViewModel
    @State private var selectedPage: Int = 0

    private static let brandAccent = Color(red: 0.42, green: 0.84, blue: 0.63)

    private var hasFavorites: Bool {
        !viewModel.favoriteDevices.isEmpty
    }

    private var pageTitle: String {
        if viewModel.devices.isEmpty {
            return "开这儿"
        }
        if hasFavorites && selectedPage == 0 {
            return "常用门禁"
        }
        return "全部门禁"
    }

    var body: some View {
        NavigationStack {
            Group {
                if viewModel.devices.isEmpty {
                    emptyOrLoadingPage
                } else if hasFavorites {
                    // watchOS 10 上下滚动衔接分页：第 1 页常用门禁（仅来自 Worker 同步），第 2 页全部门禁
                    TabView(selection: $selectedPage) {
                        favoritesPage
                            .tag(0)
                        allDoorsPage
                            .tag(1)
                    }
                    .tabViewStyle(.verticalPage)
                } else {
                    allDoorsPage
                }
            }
            .navigationTitle(Text(pageTitle).foregroundColor(.white))
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink {
                        SettingsView(viewModel: viewModel)
                    } label: {
                        Image(systemName: "gearshape")
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if let banner = viewModel.statusBanner {
                    toastView(banner)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 6)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.2), value: viewModel.statusBanner)
            .onChange(of: hasFavorites) { _, newValue in
                if !newValue {
                    selectedPage = 0
                }
            }
        }
    }

    // MARK: - Pages

    private var favoritesPage: some View {
        List {
            ForEach(viewModel.favoriteDevices) { device in
                doorRow(for: device, showFavoriteIcon: false)
            }
        }
    }

    private var allDoorsPage: some View {
        List {
            ForEach(viewModel.devices) { device in
                doorRow(for: device, showFavoriteIcon: true)
            }
        }
    }

    private var emptyOrLoadingPage: some View {
        List {
            if viewModel.isSyncing {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("同步中")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else {
                Button("同步门禁") {
                    Task { await viewModel.syncNow() }
                }
            }
        }
    }

    // MARK: - Components

    @ViewBuilder
    private func doorRow(for device: AccessDevice, showFavoriteIcon: Bool) -> some View {
        let isOpening = viewModel.openingDeviceKey == device.uniqueKey
        let isRecentSuccess = viewModel.lastOpenedDeviceKey == device.uniqueKey

        Button {
            Task {
                await viewModel.openDoor(device)
            }
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(device.name)
                        .font(.body)
                        .fontWeight(.medium)
                        .lineLimit(1)
                        .foregroundStyle(device.supportsRemote ? .primary : .secondary)

                    HStack(spacing: 6) {
                        if device.isFavorite && showFavoriteIcon {
                            Image(systemName: "star.fill")
                                .font(.caption2)
                                .foregroundStyle(Self.brandAccent)
                        }

                        if !device.isOnline {
                            Image(systemName: "icloud.slash")
                                .font(.caption2)
                                .foregroundStyle(.red)
                        } else if device.supportsRemote {
                            Image(systemName: "wifi")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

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
                } else if isRecentSuccess {
                    Image(systemName: "checkmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Self.brandAccent)
                }
            }
            .contentShape(Rectangle())
        }
        .disabled(viewModel.openingDeviceKey != nil && !isOpening)
    }

    private func toastView(_ banner: WatchStatusBanner) -> some View {
        HStack(spacing: 6) {
            Image(systemName: bannerIcon(for: banner))
                .font(.caption)
            Text(banner.message)
                .font(.caption2)
                .lineLimit(2)
        }
        .foregroundStyle(bannerColor(for: banner))
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
    }

    private func bannerIcon(for banner: WatchStatusBanner) -> String {
        if banner.isInfo { return "info.circle.fill" }
        return banner.isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
    }

    private func bannerColor(for banner: WatchStatusBanner) -> Color {
        if banner.isInfo { return .blue }
        return banner.isSuccess ? Self.brandAccent : .orange
    }
}
