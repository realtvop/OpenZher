import Combine
import Foundation
import WatchKit

struct WatchStatusBanner: Equatable {
    let isSuccess: Bool
    let isInfo: Bool
    let message: String

    init(isSuccess: Bool, message: String, isInfo: Bool = false) {
        self.isSuccess = isSuccess
        self.isInfo = isInfo
        self.message = message
    }
}

@MainActor
final class WatchAppViewModel: ObservableObject {
    @Published var isPaired: Bool = false
    @Published var config: CloudSyncConfig?
    @Published var session: CloudSessionSnapshot?
    @Published var currentHouse: HouseInfo?
    @Published var mainHouse: HouseInfo?
    @Published var houses: [HouseInfo] = []
    @Published var devices: [AccessDevice] = []
    @Published var userMobile: String = ""
    @Published var userDisplayName: String = ""

    @Published var isPairing: Bool = false
    @Published var isRequestingFromPhone: Bool = false
    @Published var isPhoneReachable: Bool = false
    @Published var pairingError: String?
    @Published var isSyncing: Bool = false
    @Published var openingDeviceKey: String?
    @Published var lastOpenedDeviceKey: String?
    @Published var statusBanner: WatchStatusBanner?

    private let storage: WatchStorage
    private let cloudSyncClient: CloudSyncClient
    private let apiClient: ZhuzherApiClient
    private let watchConnectivityReceiver: WatchConnectivityReceiver
    private var cancellables: Set<AnyCancellable> = []
    private var bannerDismissTask: Task<Void, Never>?
    private var dashboardRequestId: Int = 0

    init(
        storage: WatchStorage = WatchStorage(),
        cloudSyncClient: CloudSyncClient = CloudSyncClient(),
        watchConnectivityReceiver: WatchConnectivityReceiver = WatchConnectivityReceiver()
    ) {
        self.storage = storage
        self.cloudSyncClient = cloudSyncClient
        self.apiClient = ZhuzherApiClient(storage: storage)
        self.watchConnectivityReceiver = watchConnectivityReceiver

        restoreLocalStateImmediately()
        setupWatchConnectivity()
        if isPaired {
            Task { [weak self] in
                await self?.backgroundSyncOnLaunch()
            }
        }
    }

    // MARK: - Computed Properties

    var favoriteDevices: [AccessDevice] {
        devices.filter(\.isFavorite)
    }

    var otherDevices: [AccessDevice] {
        devices.filter { !$0.isFavorite }
    }

    var displayUserName: String {
        if !userDisplayName.isEmpty { return userDisplayName }
        if let nickname = session?.nickname, !nickname.isEmpty { return nickname }
        if !displayUserMobile.isEmpty { return displayUserMobile }
        return "住这儿用户"
    }

    var displayUserMobile: String {
        if !userMobile.isEmpty { return userMobile }
        return session?.mobile ?? ""
    }

    // MARK: - Cold Start Restore

    private func restoreLocalStateImmediately() {
        let savedConfig = storage.loadCloudSyncConfig()
        let savedSession = storage.loadCloudSession()
        self.config = savedConfig
        self.session = savedSession
        self.isPaired = (savedConfig != nil && savedSession != nil)

        if let savedSession {
            self.userMobile = savedSession.mobile
            self.userDisplayName = savedSession.nickname
        }

        if let cached = storage.loadDashboard() {
            self.currentHouse = cached.currentHouse
            self.mainHouse = cached.mainHouse
            self.houses = cached.houses
            self.userMobile = cached.userMobile.isEmpty ? self.userMobile : cached.userMobile
            self.userDisplayName = cached.userDisplayName.isEmpty ? self.userDisplayName : cached.userDisplayName
            let favorites = storage.loadFavoriteKeys(projectCode: cached.currentHouse.projectCode)
            let quickOrder = storage.loadQuickDeviceOrder(projectCode: cached.currentHouse.projectCode)
            self.devices = Self.applyFavoritesAndSort(cached.devices, favoriteKeys: favorites, quickOrder: quickOrder)
        }
    }

    private func backgroundSyncOnLaunch() async {
        guard isPaired else { return }
        await syncCloudSessionAndRefreshIfNeeded(force: false, silent: true)
        guard isPaired else { return }
        await syncCloudPreferences(force: false)
        await refreshDashboard(selectedHouse: currentHouse, silent: true)
    }

    // MARK: - WatchConnectivity

    private func setupWatchConnectivity() {
        watchConnectivityReceiver.$isPhoneReachable
            .receive(on: DispatchQueue.main)
            .sink { [weak self] reachable in
                self?.isPhoneReachable = reachable
            }
            .store(in: &cancellables)

        watchConnectivityReceiver.onReceivePairingPayload = { [weak self] workerUrl, secret, pushedAt in
            Task { @MainActor [weak self] in
                await self?.handleIncomingPairingPayload(
                    workerUrl: workerUrl,
                    secret: secret,
                    pushedAt: pushedAt
                )
            }
        }

        watchConnectivityReceiver.activate()
    }

    private func handleIncomingPairingPayload(
        workerUrl: String,
        secret: String,
        pushedAt: Int64
    ) async {
        let lastHandled = storage.loadLastHandledPushTimestamp()
        if pushedAt > 0 && pushedAt <= lastHandled {
            return
        }

        let effectiveTimestamp = pushedAt > 0
            ? pushedAt
            : Int64(Date().timeIntervalSince1970 * 1000)
        storage.saveLastHandledPushTimestamp(effectiveTimestamp)

        let normalizedUrl = CloudSyncConfig.normalizeWorkerUrl(workerUrl)
        let trimmedSecret = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        let shouldPair = !isPaired
            || config?.workerUrl != normalizedUrl
            || config?.secret != trimmedSecret
        guard shouldPair, !isPairing else { return }

        await pairManually(workerUrl: normalizedUrl, secret: trimmedSecret)
    }

    func requestPairingFromPhone() async {
        guard !isPairing, !isRequestingFromPhone else { return }
        isRequestingFromPhone = true
        pairingError = nil

        let result = await watchConnectivityReceiver.requestPairingFromPhone()
        isRequestingFromPhone = false

        switch result {
        case .success(let payload):
            let effectiveTimestamp = payload.pushedAt > 0
                ? payload.pushedAt
                : Int64(Date().timeIntervalSince1970 * 1000)
            storage.saveLastHandledPushTimestamp(effectiveTimestamp)
            await pairManually(workerUrl: payload.workerUrl, secret: payload.secret)
        case .failure(let error):
            pairingError = error.localizedDescription
            WKInterfaceDevice.current().play(.failure)
        }
    }

    // MARK: - Pairing

    func pairWithJson(_ rawInput: String) async {
        guard let parsed = CloudSyncConfig.tryParsePairingInput(rawInput) else {
            pairingError = "配对 JSON 格式无效，请粘贴手机端导出的完整配置"
            WKInterfaceDevice.current().play(.failure)
            return
        }
        await pairManually(workerUrl: parsed.workerUrl, secret: parsed.secret)
    }

    func pairManually(workerUrl: String, secret: String) async {
        if let urlError = CloudSyncConfig.validateWorkerUrl(workerUrl) {
            pairingError = urlError
            WKInterfaceDevice.current().play(.failure)
            return
        }
        if let secretError = CloudSyncConfig.validateSecret(secret) {
            pairingError = secretError
            WKInterfaceDevice.current().play(.failure)
            return
        }

        isPairing = true
        pairingError = nil
        defer { isPairing = false }

        let baseConfig = CloudSyncConfig(workerUrl: workerUrl, secret: secret)
        do {
            let result = try await cloudSyncClient.fetchSession(
                workerUrl: baseConfig.workerUrl,
                secret: baseConfig.secret
            )
            switch result {
            case .empty:
                pairingError = CloudSyncError.uninitializedWorkerMessage
                WKInterfaceDevice.current().play(.failure)
            case .notModified:
                pairingError = "Worker 响应格式异常"
                WKInterfaceDevice.current().play(.failure)
            case .session(let snapshot):
                let savedConfig = makeUpdatedConfig(baseConfig, from: snapshot)
                applySnapshot(snapshot, config: savedConfig)
                WKInterfaceDevice.current().play(.success)
                showBanner(isSuccess: true, message: "配对成功", isInfo: true)
                await syncCloudPreferences(force: true)
                await refreshDashboard(selectedHouse: nil, silent: false)
            }
        } catch {
            pairingError = error.localizedDescription
            WKInterfaceDevice.current().play(.failure)
        }
    }

    // MARK: - Sync & Dashboard

    func syncNow() async {
        guard isPaired, !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }

        let syncOk = await syncCloudSessionAndRefreshIfNeeded(force: true, silent: false)
        guard syncOk, isPaired else { return }
        await syncCloudPreferences(force: true)
        let dashboardOk = await refreshDashboard(selectedHouse: currentHouse, silent: false)
        if dashboardOk {
            showBanner(isSuccess: true, message: "已同步 \(devices.count) 个门禁")
        }
    }

    private func syncCloudPreferences(force: Bool) async {
        guard let currentConfig = config else { return }
        do {
            let result = try await cloudSyncClient.fetchPreferences(
                workerUrl: currentConfig.workerUrl,
                secret: currentConfig.secret,
                ifNoneMatchVersion: force ? nil : currentConfig.preferencesSyncedVersion
            )
            switch result {
            case .notModified:
                break
            case .empty:
                storage.clearPreferences()
                var updated = currentConfig
                updated.preferencesSyncedVersion = nil
                storage.saveCloudSyncConfig(updated)
                self.config = updated
                reapplySyncedPreferencesToDevices()
            case .preferences(let snapshot):
                storage.savePreferences(snapshot)
                var updated = currentConfig
                updated.preferencesSyncedVersion = snapshot.version
                storage.saveCloudSyncConfig(updated)
                self.config = updated
                reapplySyncedPreferencesToDevices()
            }
        } catch {
            // 偏好同步失败不阻断门禁列表与开门功能，保留本地缓存
        }
    }

    private func reapplySyncedPreferencesToDevices() {
        guard let activeHouse = currentHouse, !devices.isEmpty else { return }
        let favorites = storage.loadFavoriteKeys(projectCode: activeHouse.projectCode)
        let quickOrder = storage.loadQuickDeviceOrder(projectCode: activeHouse.projectCode)
        let updated = Self.applyFavoritesAndSort(devices, favoriteKeys: favorites, quickOrder: quickOrder)
        self.devices = updated
        let dashboard = CachedWatchDashboard(
            currentHouse: activeHouse,
            mainHouse: mainHouse,
            houses: houses,
            devices: updated,
            userMobile: userMobile,
            userDisplayName: userDisplayName,
            updatedAt: Date()
        )
        storage.saveDashboard(dashboard)
    }

    @discardableResult
    private func syncCloudSessionAndRefreshIfNeeded(force: Bool, silent: Bool) async -> Bool {
        guard let currentConfig = config else { return false }
        do {
            let result = try await cloudSyncClient.fetchSession(
                workerUrl: currentConfig.workerUrl,
                secret: currentConfig.secret,
                ifNoneMatchVersion: force ? nil : currentConfig.syncedVersion
            )
            switch result {
            case .notModified:
                var updated = currentConfig
                updated.lastSyncedAt = Date()
                storage.saveCloudSyncConfig(updated)
                self.config = updated
            case .empty:
                if !silent {
                    showBanner(isSuccess: false, message: CloudSyncError.uninitializedWorkerMessage)
                    WKInterfaceDevice.current().play(.failure)
                }
                return false
            case .session(let snapshot):
                let updatedConfig = makeUpdatedConfig(currentConfig, from: snapshot)
                applySnapshot(snapshot, config: updatedConfig)
            }
        } catch {
            if !silent {
                showBanner(isSuccess: false, message: error.localizedDescription)
                WKInterfaceDevice.current().play(.failure)
            }
            return false
        }

        // 若会话即将过期（< 2 天），触发 Worker 服务端刷新
        if let activeSession = session, activeSession.token.shouldRefresh, let activeConfig = config {
            do {
                let refreshed = try await cloudSyncClient.refreshSession(
                    workerUrl: activeConfig.workerUrl,
                    secret: activeConfig.secret
                )
                let updatedConfig = makeUpdatedConfig(activeConfig, from: refreshed.session)
                applySnapshot(refreshed.session, config: updatedConfig)
            } catch {
                var failedConfig = activeConfig
                failedConfig.lastRefreshStatus = "failed"
                if let cloudError = error as? CloudSyncError {
                    failedConfig.lastRefreshErrorCode = cloudError.code
                }
                storage.saveCloudSyncConfig(failedConfig)
                self.config = failedConfig
                if !silent {
                    showBanner(isSuccess: false, message: error.localizedDescription)
                    WKInterfaceDevice.current().play(.failure)
                }
                return !(session?.token.isExpired ?? true)
            }
        }

        return true
    }

    @discardableResult
    func refreshDashboard(selectedHouse: HouseInfo? = nil, silent: Bool = false) async -> Bool {
        guard isPaired else { return false }
        dashboardRequestId += 1
        let requestId = dashboardRequestId

        if !silent {
            isSyncing = true
        }
        defer {
            if !silent && requestId == dashboardRequestId {
                isSyncing = false
            }
        }

        do {
            var streetCode = storage.loadStreetCode()
            if streetCode.isEmpty, let cachedStreet = currentHouse?.streetCode, !cachedStreet.isEmpty {
                streetCode = cachedStreet
                storage.saveStreetCode(streetCode)
            }
            if streetCode.isEmpty {
                if let fetchedStreet = try? await apiClient.fetchMainStreetCode(), !fetchedStreet.isEmpty {
                    streetCode = fetchedStreet
                    storage.saveStreetCode(streetCode)
                }
            }

            let userDetail = try await apiClient.fetchUserDetail()
            guard requestId == dashboardRequestId else { return false }

            if !userDetail.mainStreetCode.isEmpty {
                streetCode = userDetail.mainStreetCode
                storage.saveStreetCode(streetCode)
            }

            let resolvedMainHouse = userDetail.toMainHouse(fallbackStreetCode: streetCode)
                ?? HouseInfo(
                    houseCode: "",
                    houseName: "默认房屋",
                    buildingCode: "",
                    buildingName: "",
                    projectCode: "",
                    projectName: "当前社区",
                    streetCode: streetCode
                )

            let activeSelection: HouseInfo?
            if let explicit = selectedHouse {
                activeSelection = explicit
            } else if let prevMain = mainHouse,
                      let prevCurrent = currentHouse,
                      prevMain.isSameHouse(as: resolvedMainHouse),
                      !prevCurrent.isSameHouse(as: prevMain) {
                activeSelection = prevCurrent
            } else {
                activeSelection = nil
            }

            let requestHouse = activeSelection ?? resolvedMainHouse
            let projectCode = !requestHouse.projectCode.isEmpty
                ? requestHouse.projectCode
                : resolvedMainHouse.projectCode
            if !projectCode.isEmpty {
                storage.saveProjectCode(projectCode)
            }

            let resolvedMobile = !userDetail.mobile.isEmpty
                ? userDetail.mobile
                : (!displayUserMobile.isEmpty ? displayUserMobile : "")
            let resolvedDisplayName = !userDetail.bestDisplayName.isEmpty
                ? userDetail.bestDisplayName
                : displayUserName

            let hasHouse = !requestHouse.projectCode.isEmpty && !requestHouse.houseCode.isEmpty
            let resolvedStreetCode = streetCode

            async let housesTask: [HouseInfo] = {
                guard !projectCode.isEmpty else { return [] }
                return (try? await self.apiClient.fetchProjectHouses(projectCode: projectCode, streetCode: resolvedStreetCode)) ?? []
            }()

            async let easygoTask: [EasygoDeviceDTO] = {
                guard hasHouse else { return [] }
                return (try? await self.apiClient.fetchEasygoDevices(
                    buildingCode: requestHouse.buildingCode,
                    houseCode: requestHouse.houseCode,
                    projectCode: requestHouse.projectCode
                )) ?? []
            }()

            async let yundingTask: [YdDeviceDTO] = {
                (try? await self.apiClient.fetchYundingDevices(projectCode: requestHouse.projectCode)) ?? []
            }()

            async let wanruiTask: [WrDeviceDTO] = {
                guard hasHouse && !resolvedMobile.isEmpty else { return [] }
                return (try? await self.apiClient.fetchAcsAuthList(
                    propertyCode: requestHouse.houseCode,
                    projectCode: requestHouse.projectCode,
                    userName: resolvedMobile
                )) ?? []
            }()

            let (fetchedHouses, easygoDtos, yundingDtos, wrDtos) = await (housesTask, easygoTask, yundingTask, wanruiTask)
            guard requestId == dashboardRequestId else { return false }

            let finalHouses = fetchedHouses.isEmpty ? [resolvedMainHouse] : fetchedHouses
            let activeHouse: HouseInfo
            if let activeSelection {
                activeHouse = finalHouses.first(where: { $0.isSameHouse(as: activeSelection) }) ?? activeSelection
            } else {
                activeHouse = finalHouses.first(where: { $0.houseCode == resolvedMainHouse.houseCode }) ?? finalHouses.first ?? resolvedMainHouse
            }

            let favoriteKeys = storage.loadFavoriteKeys(projectCode: activeHouse.projectCode)
            var deduplicatedOrder: [String] = []
            var deduplicatedMap: [String: AccessDevice] = [:]

            func appendIfNeeded(_ device: AccessDevice) {
                guard deduplicatedMap[device.uniqueKey] == nil else { return }
                deduplicatedOrder.append(device.uniqueKey)
                deduplicatedMap[device.uniqueKey] = device
            }

            for dto in easygoDtos {
                let device = dto.toDomain(
                    currentHouse: activeHouse,
                    isFavorite: favoriteKeys.contains("easygo:\(!dto.deviceCode.isEmpty ? dto.deviceCode : dto.deviceId)")
                )
                if device.code.isEmpty && device.deviceId.isEmpty { continue }
                appendIfNeeded(device)
            }

            for dto in wrDtos {
                let device = dto.toDomain(
                    currentHouse: activeHouse,
                    isFavorite: favoriteKeys.contains("wr:\(dto.devId)")
                )
                if device.code.isEmpty { continue }
                appendIfNeeded(device)
            }

            for dto in yundingDtos {
                let device = dto.toDomain(
                    currentHouse: activeHouse,
                    isFavorite: favoriteKeys.contains("yd:\(dto.uuid)")
                )
                if device.code.isEmpty { continue }
                appendIfNeeded(device)
            }

            let quickOrder = storage.loadQuickDeviceOrder(projectCode: activeHouse.projectCode)
            let mergedDevices = deduplicatedOrder.compactMap { deduplicatedMap[$0] }
            let sortedDevices = Self.applyFavoritesAndSort(mergedDevices, favoriteKeys: favoriteKeys, quickOrder: quickOrder)

            self.mainHouse = resolvedMainHouse
            self.currentHouse = activeHouse
            self.houses = finalHouses
            self.devices = sortedDevices
            self.userMobile = resolvedMobile
            self.userDisplayName = resolvedDisplayName

            let dashboard = CachedWatchDashboard(
                currentHouse: activeHouse,
                mainHouse: resolvedMainHouse,
                houses: finalHouses,
                devices: sortedDevices,
                userMobile: resolvedMobile,
                userDisplayName: resolvedDisplayName,
                updatedAt: Date()
            )
            storage.saveDashboard(dashboard)
            return true
        } catch {
            if !silent {
                showBanner(isSuccess: false, message: error.localizedDescription)
                WKInterfaceDevice.current().play(.failure)
            }
            return false
        }
    }

    // MARK: - House

    func selectHouse(_ house: HouseInfo) async {
        currentHouse = house
        if !house.projectCode.isEmpty {
            storage.saveProjectCode(house.projectCode)
        }
        await refreshDashboard(selectedHouse: house, silent: false)
    }

    // MARK: - Remote Door Open

    func openDoor(_ device: AccessDevice) async {
        guard openingDeviceKey == nil else { return }

        if !device.supportsRemote {
            showBanner(
                isSuccess: false,
                message: "该门禁仅支持蓝牙开门，手表蓝牙功能将在后续版本支持"
            )
            WKInterfaceDevice.current().play(.failure)
            return
        }

        openingDeviceKey = device.uniqueKey
        defer { openingDeviceKey = nil }

        do {
            try await executeRemoteOpen(for: device)
            lastOpenedDeviceKey = device.uniqueKey
            WKInterfaceDevice.current().play(.success)
            showBanner(isSuccess: true, message: "「\(device.name)」开门成功")
        } catch let apiError as ZhuzherApiError where apiError.isSessionExpired {
            // 遇到 401/会话过期时，尝试从 Worker 同步/刷新一次会话后再重试
            let recovered = await syncCloudSessionAndRefreshIfNeeded(force: true, silent: true)
            if recovered, let activeSession = session, !activeSession.token.isExpired {
                do {
                    try await executeRemoteOpen(for: device)
                    lastOpenedDeviceKey = device.uniqueKey
                    WKInterfaceDevice.current().play(.success)
                    showBanner(isSuccess: true, message: "「\(device.name)」开门成功")
                    return
                } catch {
                    WKInterfaceDevice.current().play(.failure)
                    showBanner(isSuccess: false, message: error.localizedDescription)
                    return
                }
            }
            WKInterfaceDevice.current().play(.failure)
            showBanner(isSuccess: false, message: "会话已过期，请在手机 App 重新同步")
        } catch {
            WKInterfaceDevice.current().play(.failure)
            showBanner(isSuccess: false, message: error.localizedDescription)
        }
    }

    private func executeRemoteOpen(for device: AccessDevice) async throws {
        switch device.vendor {
        case .easygo:
            try await apiClient.openEasygoRemote(deviceCode: device.code)

        case .wanrui:
            let mobile = displayUserMobile
            guard !mobile.isEmpty else {
                throw ZhuzherApiError(code: -1, message: "缺少手机号，请先同步门禁信息")
            }
            let buildingCode = device.buildingCode ?? currentHouse?.buildingCode ?? ""
            let propertyCode = device.houseCode ?? currentHouse?.houseCode ?? ""
            let projectCode = device.projectCode ?? currentHouse?.projectCode ?? ""
            try await apiClient.openWanruiRemote(
                userName: mobile,
                devId: device.code,
                buildingCode: buildingCode,
                propertyCode: propertyCode,
                projectCode: projectCode
            )

        case .yunding:
            try await apiClient.openYundingRemote(uuid: device.code)
        }
    }

    // MARK: - Local-Only Unpair

    func unpairLocal() {
        bannerDismissTask?.cancel()
        storage.clearLocalPairing()
        apiClient.reloadCookiesFromStorage()

        isPaired = false
        config = nil
        session = nil
        currentHouse = nil
        mainHouse = nil
        houses = []
        devices = []
        userMobile = ""
        userDisplayName = ""
        pairingError = nil
        statusBanner = nil
        openingDeviceKey = nil
        lastOpenedDeviceKey = nil
        isSyncing = false
        WKInterfaceDevice.current().play(.click)
    }

    // MARK: - Helpers

    private func makeUpdatedConfig(
        _ base: CloudSyncConfig,
        from snapshot: CloudSessionSnapshot
    ) -> CloudSyncConfig {
        CloudSyncConfig(
            workerUrl: base.workerUrl,
            secret: base.secret,
            syncedVersion: snapshot.version,
            preferencesSyncedVersion: base.preferencesSyncedVersion,
            lastSyncedAt: Date(),
            lastRefreshedAt: Date(timeIntervalSince1970: TimeInterval(snapshot.lastRefreshedAt)),
            lastRefreshStatus: snapshot.lastRefreshStatus,
            lastRefreshErrorCode: snapshot.lastRefreshErrorCode
        )
    }

    private func applySnapshot(_ snapshot: CloudSessionSnapshot, config: CloudSyncConfig) {
        storage.applyCloudSession(snapshot, config: config)
        apiClient.reloadCookiesFromStorage()
        self.config = config
        self.session = snapshot
        self.isPaired = true
        if !snapshot.mobile.isEmpty {
            self.userMobile = snapshot.mobile
        }
        if !snapshot.nickname.isEmpty && self.userDisplayName.isEmpty {
            self.userDisplayName = snapshot.nickname
        }
    }

    private func showBanner(isSuccess: Bool, message: String, isInfo: Bool = false) {
        bannerDismissTask?.cancel()
        statusBanner = WatchStatusBanner(isSuccess: isSuccess, message: message, isInfo: isInfo)
        let dismissDelayNs: UInt64 = isSuccess ? 3_500_000_000 : 4_500_000_000
        bannerDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: dismissDelayNs)
            guard !Task.isCancelled else { return }
            self?.statusBanner = nil
            self?.lastOpenedDeviceKey = nil
        }
    }

    private static func applyFavoritesAndSort(
        _ list: [AccessDevice],
        favoriteKeys: Set<String>,
        quickOrder: [String]
    ) -> [AccessDevice] {
        var favorites: [AccessDevice] = []
        var others: [AccessDevice] = []
        for var item in list {
            item.isFavorite = favoriteKeys.contains(item.uniqueKey)
            if item.isFavorite {
                favorites.append(item)
            } else {
                others.append(item)
            }
        }
        if !quickOrder.isEmpty {
            var orderRank: [String: Int] = [:]
            for (index, key) in quickOrder.enumerated() where orderRank[key] == nil {
                orderRank[key] = index
            }
            favorites.sort {
                let lhsRank = orderRank[$0.uniqueKey] ?? Int.max
                let rhsRank = orderRank[$1.uniqueKey] ?? Int.max
                return lhsRank < rhsRank
            }
        }
        return favorites + others
    }
}
