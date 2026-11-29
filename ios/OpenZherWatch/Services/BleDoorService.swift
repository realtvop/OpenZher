import Combine
import CoreBluetooth
import Foundation

struct BleDoorError: Error, LocalizedError, Equatable {
    let code: Int
    let message: String

    var errorDescription: String? {
        "\(message) (\(code))"
    }
}

/// §6 基于 CoreBluetooth 的 watchOS 前台蓝牙扫描、附近门禁匹配与 GATT 开门服务。
@MainActor
final class BleDoorService: NSObject, ObservableObject {
    // §6.2 GATT UUID 常量（与 ble_door_service.dart 严格一致）
    nonisolated static let uuidService1 = CBUUID(string: "0000ffe0-0000-1000-8000-00805f9b34fb")
    nonisolated static let uuidNotifyJs = CBUUID(string: "0000ffe8-0000-1000-8000-00805f9b34fb")
    nonisolated static let uuidWriteJs = CBUUID(string: "0000ffe7-0000-1000-8000-00805f9b34fb")
    nonisolated static let uuidPuyun = CBUUID(string: "0000ffe1-0000-1000-8000-00805f9b34fb")
    nonisolated static let uuidNotifySr = CBUUID(string: "00001002-0000-1000-8000-00805f9b34fb")
    nonisolated static let uuidWriteSr = CBUUID(string: "00001001-0000-1000-8000-00805f9b34fb")
    nonisolated static let uuidNotifyXm = CBUUID(string: "0000878b-0000-1000-8000-00805f9b34fb")
    nonisolated static let uuidWriteXm = CBUUID(string: "0000878c-0000-1000-8000-00805f9b34fb")

    // §6.1 超时常量
    nonisolated static let defaultScanTimeout: TimeInterval = 6.0
    nonisolated static let quickScanTimeout: TimeInterval = 2.0
    nonisolated static let stateWaitTimeout: TimeInterval = 2.0
    nonisolated static let connectTimeout: TimeInterval = 5.0
    nonisolated static let writeTimeout: TimeInterval = 4.0

    @Published private(set) var isScanning: Bool = false
    @Published private(set) var discoveredPeripherals: [DiscoveredBlePeripheral] = []

    private var centralManager: CBCentralManager!
    private var discoveredByRemoteId: [UUID: DiscoveredBlePeripheral] = [:]
    private var peripheralsById: [UUID: CBPeripheral] = [:]

    private var scanStopTask: Task<Void, Never>?
    private var stateWaiters: [(id: UUID, continuation: CheckedContinuation<CBManagerState, Never>)] = []
    private var isTransactionActive: Bool = false
    private var activeSession: ActiveGattSession?

    override init() {
        super.init()
        // 使用主队列确保所有 CoreBluetooth 回调与 @MainActor 状态严格串行
        centralManager = CBCentralManager(delegate: self, queue: .main)
    }

    // MARK: - Foreground Scanning

    /// 前台短扫描，按 §6.1 过滤住这儿候选门禁设备。
    func startScan(
        timeout: TimeInterval = defaultScanTimeout,
        clearPrevious: Bool = false
    ) async {
        if clearPrevious {
            let activePeripheralId = activeSession?.peripheral.identifier
            discoveredByRemoteId.removeAll()
            peripheralsById = peripheralsById.filter { $0.key == activePeripheralId }
            discoveredPeripherals = []
        }

        let state = await waitForBluetoothState(timeout: Self.stateWaitTimeout)
        guard state == .poweredOn else {
            isScanning = false
            return
        }

        scanStopTask?.cancel()
        scanStopTask = nil

        centralManager.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
        isScanning = true

        let durationNs = UInt64(max(timeout, 0.2) * 1_000_000_000)
        scanStopTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: durationNs)
            guard !Task.isCancelled else { return }
            self?.stopScan()
        }
    }

    func stopScan() {
        scanStopTask?.cancel()
        scanStopTask = nil
        if centralManager.state == .poweredOn && centralManager.isScanning {
            centralManager.stopScan()
        }
        if isScanning {
            isScanning = false
        }
    }

    /// §6.1 查找与 `devId` 匹配且信号最强（RSSI 降序）的附近蓝牙门禁。
    func findBestMatchForDevice(_ devId: String) -> DiscoveredBlePeripheral? {
        guard !devId.isEmpty else { return nil }
        return discoveredPeripherals.first { peripheral in
            ZhuzherCrypto.isMatchBleDevice(
                advertisedName: peripheral.advertisedName,
                devId: devId
            )
        }
    }

    // MARK: - BLE Door Open

    /// §6.1–§6.5 执行蓝牙点对点或广播开门（同一时间仅允许一个连接写入事务）。
    func openDoorByBle(
        devId: String,
        projectCode: String,
        buildingCode: String,
        propertyCode: String,
        account: String,
        encryptInfo: String? = nil,
        devicePwd: String? = nil,
        broadcastOpenAll: Bool = false
    ) async throws -> String {
        guard !isTransactionActive else {
            throw BleDoorError(code: 30001, message: "蓝牙通道正忙，请稍后重试")
        }
        isTransactionActive = true
        defer { isTransactionActive = false }

        let state = await waitForBluetoothState(timeout: Self.stateWaitTimeout)
        switch state {
        case .poweredOn:
            break
        case .unsupported:
            throw BleDoorError(code: 40008, message: "当前设备不支持蓝牙低功耗 (BLE)")
        case .unauthorized:
            throw BleDoorError(code: 40008, message: "请在手表设置中允许蓝牙权限")
        default:
            throw BleDoorError(code: 40008, message: "请先开启系统蓝牙")
        }

        // 先检查扫描缓存；未命中或广播模式时先执行 2.0s 快速扫描
        var targetPeripheral = broadcastOpenAll ? nil : findBestMatchForDevice(devId)
        if targetPeripheral == nil {
            await startScan(timeout: Self.quickScanTimeout, clearPrevious: false)
            do {
                try await Task.sleep(nanoseconds: UInt64(Self.quickScanTimeout * 1_000_000_000))
            } catch {
                stopScan()
                throw error
            }
            stopScan()
        }

        if broadcastOpenAll {
            let candidates = discoveredPeripherals
            guard !candidates.isEmpty else {
                throw BleDoorError(code: 10001, message: "附近未发现可连接的蓝牙门禁")
            }
            var lastError: Error?
            for candidate in candidates {
                try Task.checkCancellation()
                do {
                    return try await connectAndWrite(
                        peripheral: candidate,
                        projectCode: projectCode,
                        buildingCode: buildingCode,
                        propertyCode: propertyCode,
                        account: account,
                        encryptInfo: encryptInfo,
                        devicePwd: devicePwd
                    )
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    lastError = error
                }
            }
            if let lastBleError = lastError as? BleDoorError {
                throw lastBleError
            }
            throw BleDoorError(code: 30004, message: "蓝牙广播开门未响应")
        }

        targetPeripheral = targetPeripheral ?? findBestMatchForDevice(devId)
        guard let matched = targetPeripheral else {
            throw BleDoorError(code: 10001, message: "附近未扫描到该门禁蓝牙信号")
        }

        return try await connectAndWrite(
            peripheral: matched,
            projectCode: projectCode,
            buildingCode: buildingCode,
            propertyCode: propertyCode,
            account: account,
            encryptInfo: encryptInfo,
            devicePwd: devicePwd
        )
    }

    // MARK: - GATT Connection & Write Pipeline

    private struct GattEndpoints {
        let notifyUuid: CBUUID
        let writeUuid: CBUUID
        let frame: Data
    }

    private func connectAndWrite(
        peripheral: DiscoveredBlePeripheral,
        projectCode: String,
        buildingCode: String,
        propertyCode: String,
        account: String,
        encryptInfo: String?,
        devicePwd: String?
    ) async throws -> String {
        let endpoints = try resolveGattEndpointsAndPayload(
            advertisedName: peripheral.advertisedName,
            projectCode: projectCode,
            buildingCode: buildingCode,
            propertyCode: propertyCode,
            account: account,
            encryptInfo: encryptInfo,
            devicePwd: devicePwd
        )

        guard let cbPeripheral = resolveCBPeripheral(for: peripheral.remoteId) else {
            throw BleDoorError(code: 10001, message: "蓝牙外设连接句柄已失效，请重试")
        }

        // 停止扫描以降低连接阶段射频干扰
        stopScan()

        let session = ActiveGattSession(peripheral: cbPeripheral)
        activeSession = session
        cbPeripheral.delegate = self

        defer {
            session.failAllPending(with: CancellationError())
            cbPeripheral.delegate = nil
            if centralManager.state == .poweredOn {
                centralManager.cancelPeripheralConnection(cbPeripheral)
            }
            if activeSession === session {
                activeSession = nil
            }
        }

        // 1. 建立连接（超时 5.0s）
        try await connectPeripheral(cbPeripheral, session: session, timeout: Self.connectTimeout)

        // 2. 发现服务与特征（超时 5.0s）
        let services = try await discoverServices(for: cbPeripheral, session: session, timeout: Self.connectTimeout)
        var notifyCharacteristic: CBCharacteristic?
        var writeCharacteristic: CBCharacteristic?

        for service in services {
            let characteristics = try await discoverCharacteristics(
                for: service,
                on: cbPeripheral,
                session: session,
                timeout: Self.connectTimeout
            )
            for characteristic in characteristics {
                if characteristic.uuid == endpoints.notifyUuid {
                    notifyCharacteristic = characteristic
                }
                if characteristic.uuid == endpoints.writeUuid {
                    writeCharacteristic = characteristic
                }
            }
            if notifyCharacteristic != nil && writeCharacteristic != nil {
                break
            }
        }

        guard let writeChar = writeCharacteristic else {
            throw BleDoorError(code: 30003, message: "未找到门禁蓝牙写入特征值")
        }

        // 3. 订阅 Notify / Indicate 特征（如存在且支持）
        var activeNotifyChar: CBCharacteristic?
        if let notifyChar = notifyCharacteristic,
           notifyChar.properties.contains(.notify) || notifyChar.properties.contains(.indicate) {
            session.notifyCharacteristicUuid = notifyChar.uuid
            try await setNotifyValue(
                true,
                for: notifyChar,
                on: cbPeripheral,
                session: session,
                timeout: Self.connectTimeout
            )
            activeNotifyChar = notifyChar
        }

        // 4. 按 20 字节分包写入
        let chunks = ZhuzherCrypto.chunkBlePayload(endpoints.frame, chunkSize: 20)
        let useWithoutResponse =
            writeChar.properties.contains(.writeWithoutResponse)
            && !writeChar.properties.contains(.write)

        if useWithoutResponse {
            for chunk in chunks {
                try Task.checkCancellation()
                cbPeripheral.writeValue(chunk, for: writeChar, type: .withoutResponse)
            }
        } else {
            for chunk in chunks {
                try await writeChunkWithResponse(
                    chunk,
                    to: writeChar,
                    on: cbPeripheral,
                    session: session,
                    timeout: Self.writeTimeout
                )
            }
        }

        session.hasFinishedWriting = true

        guard activeNotifyChar != nil else {
            return "蓝牙指令已发送"
        }

        // 5. 等待门禁通知最多 4.0s，超时按成功处理（对齐 ble_door_service.dart）
        let notificationResult = try await waitForNotification(
            session: session,
            timeout: Self.writeTimeout
        )
        if !notificationResult.isSuccess {
            throw BleDoorError(code: 30006, message: notificationResult.message)
        }
        return notificationResult.message
    }

    /// §6.3 & §6.4 严格对齐 Dart `_resolveGattEndpointsAndPayload` 的厂商前缀分支。
    private func resolveGattEndpointsAndPayload(
        advertisedName: String,
        projectCode: String,
        buildingCode: String,
        propertyCode: String,
        account: String,
        encryptInfo: String?,
        devicePwd: String?
    ) throws -> GattEndpoints {
        let upper = advertisedName.uppercased()
        let seconds = Calendar.current.component(.second, from: Date())

        if upper.hasPrefix("VRD") {
            guard let devicePwd, !devicePwd.isEmpty,
                  let frame = ZhuzherCrypto.buildVrdBleFrame(devicePwd) else {
                throw BleDoorError(code: 30002, message: "缺少或无效的 VRD 蓝牙设备密钥 (ac0164)")
            }
            return GattEndpoints(
                notifyUuid: Self.uuidPuyun,
                writeUuid: Self.uuidPuyun,
                frame: frame
            )
        }

        if upper.hasPrefix("VD") {
            let raw = ZhuzherCrypto.buildVdRawPayload(projectCode: projectCode)
            return GattEndpoints(
                notifyUuid: Self.uuidPuyun,
                writeUuid: Self.uuidPuyun,
                frame: ZhuzherCrypto.buildStandardBleFrame(
                    rawPayload: raw,
                    seconds: seconds,
                    shiftCharacters: true
                )
            )
        }

        if upper.hasPrefix("XM") {
            guard let devicePwd, !devicePwd.isEmpty,
                  let frame = ZhuzherCrypto.decodeXmSrDeviceKey(devicePwd) else {
                throw BleDoorError(code: 30002, message: "缺少或无效的 XM 蓝牙设备密钥 (ac0164)")
            }
            return GattEndpoints(
                notifyUuid: Self.uuidNotifyXm,
                writeUuid: Self.uuidWriteXm,
                frame: frame
            )
        }

        if upper.hasPrefix("SR") || upper.hasPrefix("GEM") {
            if upper.hasPrefix("SR") && (devicePwd == nil || devicePwd!.isEmpty) {
                throw BleDoorError(code: 30002, message: "缺少 SR 蓝牙设备密钥 (ac0164)")
            }
            let frame: Data
            if let devicePwd, !devicePwd.isEmpty {
                guard let decoded = ZhuzherCrypto.decodeXmSrDeviceKey(devicePwd) else {
                    throw BleDoorError(code: 30002, message: "无效的 SR/GEM 蓝牙设备密钥 (ac0164)")
                }
                frame = decoded
            } else {
                frame = Data()
            }
            return GattEndpoints(
                notifyUuid: Self.uuidNotifySr,
                writeUuid: Self.uuidWriteSr,
                frame: frame
            )
        }

        if upper.hasPrefix("VK") {
            guard let encryptInfo, !encryptInfo.isEmpty else {
                throw BleDoorError(code: 30002, message: "缺少 VK 门禁加密信息")
            }
            return GattEndpoints(
                notifyUuid: Self.uuidNotifyJs,
                writeUuid: Self.uuidWriteJs,
                frame: ZhuzherCrypto.buildStandardBleFrame(
                    rawPayload: encryptInfo,
                    seconds: seconds,
                    shiftCharacters: false
                )
            )
        }

        // 默认 / JS（捷顺）分支
        let raw = ZhuzherCrypto.buildJsRawPayload(
            projectCode: projectCode,
            buildingCode: buildingCode,
            propertyCode: propertyCode,
            account: account
        )
        return GattEndpoints(
            notifyUuid: Self.uuidNotifyJs,
            writeUuid: Self.uuidWriteJs,
            frame: ZhuzherCrypto.buildStandardBleFrame(
                rawPayload: raw,
                seconds: seconds,
                shiftCharacters: true
            )
        )
    }

    // MARK: - Async CoreBluetooth Step Helpers

    private func waitForBluetoothState(timeout: TimeInterval) async -> CBManagerState {
        let current = centralManager.state
        if current != .unknown && current != .resetting {
            return current
        }

        let waiterId = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let latest = centralManager.state
                if latest != .unknown && latest != .resetting {
                    continuation.resume(returning: latest)
                    return
                }
                stateWaiters.append((id: waiterId, continuation: continuation))

                let delayNs = UInt64(max(timeout, 0.2) * 1_000_000_000)
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: delayNs)
                    self?.resolveStateWaiter(id: waiterId)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.resolveStateWaiter(id: waiterId)
            }
        }
    }

    private func resolveStateWaiter(id: UUID) {
        guard let index = stateWaiters.firstIndex(where: { $0.id == id }) else { return }
        let waiter = stateWaiters.remove(at: index)
        waiter.continuation.resume(returning: centralManager.state)
    }

    private func resolveAllStateWaitersIfReady(_ state: CBManagerState) {
        guard state != .unknown && state != .resetting else { return }
        let pending = stateWaiters
        stateWaiters.removeAll()
        for waiter in pending {
            waiter.continuation.resume(returning: state)
        }
    }

    private func resolveCBPeripheral(for remoteId: UUID) -> CBPeripheral? {
        if let cached = peripheralsById[remoteId] {
            return cached
        }
        if let retrieved = centralManager.retrievePeripherals(withIdentifiers: [remoteId]).first {
            peripheralsById[remoteId] = retrieved
            return retrieved
        }
        return nil
    }

    private func connectPeripheral(
        _ peripheral: CBPeripheral,
        session: ActiveGattSession,
        timeout: TimeInterval
    ) async throws {
        try Task.checkCancellation()
        let timeoutTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            guard !Task.isCancelled else { return }
            session.resumeConnect(with: .failure(BleDoorError(code: 30005, message: "蓝牙连接或写入超时")))
        }
        defer { timeoutTask.cancel() }

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                session.connectContinuation = continuation
                centralManager.connect(peripheral, options: nil)
            }
        } onCancel: {
            Task { @MainActor in
                session.resumeConnect(with: .failure(CancellationError()))
            }
        }
    }

    private func discoverServices(
        for peripheral: CBPeripheral,
        session: ActiveGattSession,
        timeout: TimeInterval
    ) async throws -> [CBService] {
        try Task.checkCancellation()
        let timeoutTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            guard !Task.isCancelled else { return }
            session.resumeServices(with: .failure(BleDoorError(code: 30005, message: "蓝牙连接或写入超时")))
        }
        defer { timeoutTask.cancel() }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                session.servicesContinuation = continuation
                peripheral.discoverServices(nil)
            }
        } onCancel: {
            Task { @MainActor in
                session.resumeServices(with: .failure(CancellationError()))
            }
        }
    }

    private func discoverCharacteristics(
        for service: CBService,
        on peripheral: CBPeripheral,
        session: ActiveGattSession,
        timeout: TimeInterval
    ) async throws -> [CBCharacteristic] {
        try Task.checkCancellation()
        let timeoutTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            guard !Task.isCancelled else { return }
            session.resumeCharacteristics(with: .failure(BleDoorError(code: 30005, message: "蓝牙连接或写入超时")))
        }
        defer { timeoutTask.cancel() }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                session.characteristicsContinuation = continuation
                peripheral.discoverCharacteristics(nil, for: service)
            }
        } onCancel: {
            Task { @MainActor in
                session.resumeCharacteristics(with: .failure(CancellationError()))
            }
        }
    }

    private func setNotifyValue(
        _ enabled: Bool,
        for characteristic: CBCharacteristic,
        on peripheral: CBPeripheral,
        session: ActiveGattSession,
        timeout: TimeInterval
    ) async throws {
        try Task.checkCancellation()
        let timeoutTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            guard !Task.isCancelled else { return }
            session.resumeNotifyState(with: .failure(BleDoorError(code: 30005, message: "蓝牙连接或写入超时")))
        }
        defer { timeoutTask.cancel() }

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                session.notifyStateContinuation = continuation
                peripheral.setNotifyValue(enabled, for: characteristic)
            }
        } onCancel: {
            Task { @MainActor in
                session.resumeNotifyState(with: .failure(CancellationError()))
            }
        }
    }

    private func writeChunkWithResponse(
        _ chunk: Data,
        to characteristic: CBCharacteristic,
        on peripheral: CBPeripheral,
        session: ActiveGattSession,
        timeout: TimeInterval
    ) async throws {
        try Task.checkCancellation()
        let timeoutTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            guard !Task.isCancelled else { return }
            session.resumeWrite(with: .failure(BleDoorError(code: 30005, message: "蓝牙连接或写入超时")))
        }
        defer { timeoutTask.cancel() }

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                session.writeContinuation = continuation
                peripheral.writeValue(chunk, for: characteristic, type: .withResponse)
            }
        } onCancel: {
            Task { @MainActor in
                session.resumeWrite(with: .failure(CancellationError()))
            }
        }
    }

    private func waitForNotification(
        session: ActiveGattSession,
        timeout: TimeInterval
    ) async throws -> (isSuccess: Bool, message: String) {
        if let buffered = session.bufferedNotification {
            session.bufferedNotification = nil
            return buffered
        }
        try Task.checkCancellation()

        // 通知超时按成功处理（对齐 ble_door_service.dart line 341-344）
        let timeoutTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            guard !Task.isCancelled else { return }
            session.resumeNotification(with: .success((true, "蓝牙指令已写入")))
        }
        defer { timeoutTask.cancel() }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if let buffered = session.bufferedNotification {
                    session.bufferedNotification = nil
                    continuation.resume(returning: buffered)
                    return
                }
                session.notificationContinuation = continuation
            }
        } onCancel: {
            Task { @MainActor in
                session.resumeNotification(with: .failure(CancellationError()))
            }
        }
    }

    // MARK: - Discovery Helper

    private func handleDiscoveredPeripheral(
        _ peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssiNumber: NSNumber
    ) {
        let localName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fallbackName = peripheral.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let advName = !localName.isEmpty ? localName : fallbackName

        let rawRssi = rssiNumber.intValue
        let rssi = rawRssi == 127 ? -127 : rawRssi

        guard ZhuzherCrypto.isCandidateBleDevice(advertisedName: advName, rssi: rssi) else {
            return
        }

        peripheralsById[peripheral.identifier] = peripheral
        let entry = DiscoveredBlePeripheral(
            remoteId: peripheral.identifier,
            advertisedName: advName,
            rssi: rssi,
            seenAt: Date()
        )
        discoveredByRemoteId[peripheral.identifier] = entry
        discoveredPeripherals = discoveredByRemoteId.values.sorted { lhs, rhs in
            if lhs.rssi != rhs.rssi {
                return lhs.rssi > rhs.rssi
            }
            return lhs.remoteId.uuidString < rhs.remoteId.uuidString
        }
    }
}

// MARK: - Active GATT Session State

@MainActor
private final class ActiveGattSession {
    let peripheral: CBPeripheral
    var notifyCharacteristicUuid: CBUUID?
    var hasFinishedWriting: Bool = false
    var bufferedNotification: (isSuccess: Bool, message: String)?

    var connectContinuation: CheckedContinuation<Void, Error>?
    var servicesContinuation: CheckedContinuation<[CBService], Error>?
    var characteristicsContinuation: CheckedContinuation<[CBCharacteristic], Error>?
    var notifyStateContinuation: CheckedContinuation<Void, Error>?
    var writeContinuation: CheckedContinuation<Void, Error>?
    var notificationContinuation: CheckedContinuation<(isSuccess: Bool, message: String), Error>?

    init(peripheral: CBPeripheral) {
        self.peripheral = peripheral
    }

    func resumeConnect(with result: Result<Void, Error>) {
        guard let continuation = connectContinuation else { return }
        connectContinuation = nil
        continuation.resume(with: result)
    }

    func resumeServices(with result: Result<[CBService], Error>) {
        guard let continuation = servicesContinuation else { return }
        servicesContinuation = nil
        continuation.resume(with: result)
    }

    func resumeCharacteristics(with result: Result<[CBCharacteristic], Error>) {
        guard let continuation = characteristicsContinuation else { return }
        characteristicsContinuation = nil
        continuation.resume(with: result)
    }

    func resumeNotifyState(with result: Result<Void, Error>) {
        guard let continuation = notifyStateContinuation else { return }
        notifyStateContinuation = nil
        continuation.resume(with: result)
    }

    func resumeWrite(with result: Result<Void, Error>) {
        guard let continuation = writeContinuation else { return }
        writeContinuation = nil
        continuation.resume(with: result)
    }

    func resumeNotification(with result: Result<(isSuccess: Bool, message: String), Error>) {
        guard let continuation = notificationContinuation else { return }
        notificationContinuation = nil
        continuation.resume(with: result)
    }

    func handleIncomingNotification(_ parsed: (isSuccess: Bool, message: String)) {
        if let continuation = notificationContinuation {
            notificationContinuation = nil
            continuation.resume(returning: parsed)
        } else if bufferedNotification == nil {
            bufferedNotification = parsed
        }
    }

    func failAllPending(with error: Error) {
        resumeConnect(with: .failure(error))
        resumeServices(with: .failure(error))
        resumeCharacteristics(with: .failure(error))
        resumeNotifyState(with: .failure(error))
        resumeWrite(with: .failure(error))
        resumeNotification(with: .failure(error))
    }
}

// MARK: - CBCentralManagerDelegate

extension BleDoorService: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            let state = central.state
            resolveAllStateWaitersIfReady(state)
            if state != .poweredOn {
                stopScan()
                activeSession?.failAllPending(
                    with: BleDoorError(code: 40008, message: "系统蓝牙不可用")
                )
            }
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        MainActor.assumeIsolated {
            handleDiscoveredPeripheral(
                peripheral,
                advertisementData: advertisementData,
                rssiNumber: RSSI
            )
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didConnect peripheral: CBPeripheral
    ) {
        MainActor.assumeIsolated {
            guard let session = activeSession, session.peripheral.identifier == peripheral.identifier else {
                return
            }
            session.resumeConnect(with: .success(()))
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        MainActor.assumeIsolated {
            guard let session = activeSession, session.peripheral.identifier == peripheral.identifier else {
                return
            }
            let message = error?.localizedDescription ?? "蓝牙连接失败"
            session.resumeConnect(with: .failure(BleDoorError(code: 30004, message: message)))
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        MainActor.assumeIsolated {
            guard let session = activeSession, session.peripheral.identifier == peripheral.identifier else {
                return
            }
            if session.hasFinishedWriting {
                // 部分门禁在执行开门后会主动断开蓝牙连接
                session.resumeNotification(with: .success((true, "蓝牙指令已写入")))
            } else {
                let message = error?.localizedDescription ?? "蓝牙连接已断开"
                session.failAllPending(with: BleDoorError(code: 30004, message: message))
            }
        }
    }
}

// MARK: - CBPeripheralDelegate

extension BleDoorService: CBPeripheralDelegate {
    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverServices error: Error?
    ) {
        MainActor.assumeIsolated {
            guard let session = activeSession, session.peripheral.identifier == peripheral.identifier else {
                return
            }
            if let error {
                session.resumeServices(with: .failure(BleDoorError(code: 30004, message: error.localizedDescription)))
                return
            }
            session.resumeServices(with: .success(peripheral.services ?? []))
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        MainActor.assumeIsolated {
            guard let session = activeSession, session.peripheral.identifier == peripheral.identifier else {
                return
            }
            if let error {
                session.resumeCharacteristics(with: .failure(BleDoorError(code: 30004, message: error.localizedDescription)))
                return
            }
            session.resumeCharacteristics(with: .success(service.characteristics ?? []))
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        MainActor.assumeIsolated {
            guard let session = activeSession, session.peripheral.identifier == peripheral.identifier else {
                return
            }
            if let error {
                session.resumeNotifyState(with: .failure(BleDoorError(code: 30004, message: error.localizedDescription)))
                return
            }
            session.resumeNotifyState(with: .success(()))
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didWriteValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        MainActor.assumeIsolated {
            guard let session = activeSession, session.peripheral.identifier == peripheral.identifier else {
                return
            }
            if let error {
                session.resumeWrite(with: .failure(BleDoorError(code: 30004, message: error.localizedDescription)))
                return
            }
            session.resumeWrite(with: .success(()))
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        MainActor.assumeIsolated {
            guard let session = activeSession, session.peripheral.identifier == peripheral.identifier else {
                return
            }
            if let expectedUuid = session.notifyCharacteristicUuid,
               characteristic.uuid != expectedUuid {
                return
            }
            if error != nil {
                return
            }
            guard let data = characteristic.value, !data.isEmpty else {
                return
            }
            let parsed = ZhuzherCrypto.parseBleNotification(data)
            session.handleIncomingNotification(parsed)
        }
    }
}
