import SwiftUI

struct DoorListView: View {
    @ObservedObject var viewModel: WatchAppViewModel
    @Environment(\.scenePhase) private var scenePhase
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
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        viewModel.startBleScan(clearPrevious: true)
                    } label: {
                        if viewModel.isBleScanning {
                            ProgressView()
                                .tint(Self.brandAccent)
                        } else {
                            BluetoothIcon(size: 17, lineWidth: 1.8)
                                .foregroundStyle(Self.brandAccent)
                        }
                    }
                    .disabled(viewModel.openingDeviceKey != nil)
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
            .onAppear {
                if scenePhase == .active && viewModel.isPaired {
                    viewModel.startBleScan(clearPrevious: false)
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active && viewModel.isPaired {
                    viewModel.startBleScan(clearPrevious: false)
                } else {
                    viewModel.stopBleScan()
                }
            }
            .onChange(of: viewModel.isPaired) { _, paired in
                if paired && scenePhase == .active {
                    viewModel.startBleScan(clearPrevious: false)
                } else if !paired {
                    viewModel.stopBleScan()
                }
            }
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
        let canOpen = device.supportsRemote || device.supportsBluetooth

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
                        .foregroundStyle(canOpen ? .primary : .secondary)

                    HStack(spacing: 6) {
                        if device.isFavorite && showFavoriteIcon {
                            Image(systemName: "star.fill")
                                .font(.caption2)
                                .foregroundStyle(Self.brandAccent)
                        }

                        if device.isBleNearby {
                            HStack(spacing: 2) {
                                BluetoothIcon(size: 11, lineWidth: 1.3)
                                Text("附近")
                                    .font(.caption2)
                            }
                            .foregroundStyle(Self.brandAccent)
                        } else if device.supportsBluetooth {
                            BluetoothIcon(size: 11, lineWidth: 1.3)
                                .foregroundStyle(.secondary)
                        }

                        if device.supportsRemote {
                            if !device.isOnline {
                                Image(systemName: "icloud.slash")
                                    .font(.caption2)
                                    .foregroundStyle(.red)
                            } else {
                                Image(systemName: "wifi")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        } else if device.supportsBluetooth && !device.isBleNearby {
                            Text("蓝牙")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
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

/// 系统 SF Symbols 不包含蓝牙商标图标，使用轻量 SwiftUI 矢量路径绘制标准蓝牙符号。
private struct BluetoothIcon: View {
    var size: CGFloat = 12
    var lineWidth: CGFloat = 1.4

    var body: some View {
        BluetoothShape()
            .stroke(style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

private struct BluetoothShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let left = rect.minX + w * 0.20
        let center = rect.minX + w * 0.50
        let right = rect.minX + w * 0.80
        let top = rect.minY + h * 0.12
        let midTop = rect.minY + h * 0.31
        let midBottom = rect.minY + h * 0.69
        let bottom = rect.minY + h * 0.88

        var path = Path()
        path.move(to: CGPoint(x: left, y: midTop))
        path.addLine(to: CGPoint(x: right, y: midBottom))
        path.addLine(to: CGPoint(x: center, y: bottom))
        path.addLine(to: CGPoint(x: center, y: top))
        path.addLine(to: CGPoint(x: right, y: midTop))
        path.addLine(to: CGPoint(x: left, y: midBottom))
        return path
    }
}
