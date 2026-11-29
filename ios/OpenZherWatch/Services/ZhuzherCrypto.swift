import CryptoKit
import Foundation
import Security

enum ZhuzherCrypto {
    static let appVersionName = "6.0.22"
    static let appVersionCode = "20260130"
    static let platformName = "Android"

    static let acsSignKey = "9d3e8cba94ff8e5497789d4de83bb13f"
    static let acsAccessToken = "d58cd6d071fb26ef8db45383bece64c6"
    static let acsMchId = "vk7ae91a4d5d514067a027452e444128e5"

    static func md5Hex(_ input: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func computeAcsSign(
        jsonBody: String,
        timestampSec: Int,
        key: String = acsSignKey
    ) -> String {
        let b64 = jsonBody.isEmpty ? "" : Data(jsonBody.utf8).base64EncodedString()
        return md5Hex("\(b64)\(key)\(timestampSec)")
    }

    static func randomHex(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        let status = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        if status != errSecSuccess {
            for index in 0..<byteCount {
                bytes[index] = UInt8.random(in: 0...255)
            }
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    /// §5.3 根据 OpenInfo 字段生成 VK 蓝牙门禁所需的 encryptInfo。
    static func generateEncryptInfo(
        userType: String,
        ryxUserId: String,
        enclosureStr: String,
        expireTime: String,
        version: String,
        salt: String
    ) -> String {
        let originalInfo =
            "F=1\(userType)&U=\(ryxUserId)&S=\(enclosureStr)&T=\(expireTime)&V=\(version)&\(salt)"
            .uppercased()
        let digest = md5Hex(originalInfo).uppercased()
        let p = String(digest.suffix(4))
        let finalStr = "\(originalInfo)P=\(p)".uppercased()

        var shiftedUnits: [UInt16] = []
        shiftedUnits.reserveCapacity(finalStr.utf16.count)
        for (index, unit) in finalStr.utf16.enumerated() {
            let shifted = UInt32(unit) + UInt32(index % 20) + 6
            shiftedUnits.append(UInt16(truncatingIfNeeded: shifted))
        }
        return String(utf16CodeUnits: shiftedUnits, count: shiftedUnits.count)
    }

    /// §6.1 Java `String.hashCode()`（32 位有符号溢出整数）。
    static func javaStringHashCode(_ value: String) -> Int32 {
        var hash: Int32 = 0
        for unit in value.utf16 {
            hash = 31 &* hash &+ Int32(unit)
        }
        return hash
    }

    /// §6.1 Java `Integer.toHexString(hashCode)` 小写 8 位补零 hex。
    static func javaHashCodeHex8(_ value: String) -> String {
        let hash = javaStringHashCode(value)
        let unsigned = UInt32(bitPattern: hash)
        return String(format: "%08x", unsigned)
    }

    /// §6.1 判断广播名与 RSSI 是否为住这儿候选蓝牙门禁设备。
    static func isCandidateBleDevice(advertisedName: String, rssi: Int) -> Bool {
        guard !advertisedName.isEmpty else { return false }
        let upper = advertisedName.uppercased()
        if upper.hasPrefix("JS") || upper.hasPrefix("VK") {
            return true
        }
        if upper.hasPrefix("VD")
            || upper.hasPrefix("VRD")
            || upper.hasPrefix("XM")
            || upper.hasPrefix("SR")
            || upper.hasPrefix("GEM") {
            return rssi >= -85
        }
        return false
    }

    /// §6.1 判断蓝牙广播名是否匹配指定的 `devId` / `deviceCode`。
    static func isMatchBleDevice(advertisedName: String, devId: String) -> Bool {
        guard !advertisedName.isEmpty, !devId.isEmpty else { return false }
        let advUpper = advertisedName.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let idTrimmed = devId.trimmingCharacters(in: .whitespacesAndNewlines)

        if idTrimmed.hasPrefix("virtual_dev") || idTrimmed.hasPrefix("JS") {
            if advUpper == "JSST-BLE-ACS" {
                return true
            }
        }
        if advUpper == idTrimmed.uppercased() {
            return true
        }
        if idTrimmed.uppercased().hasPrefix("RX") && advUpper == "JS-\(idTrimmed.uppercased())" {
            return true
        }
        let hex8 = javaHashCodeHex8(idTrimmed).uppercased()
        if advUpper == "JS-\(hex8)" || advUpper == "VK-\(hex8)" {
            return true
        }
        return false
    }

    /// §6.4 构造捷顺 (`JS`) 6 段原始负载字符串。
    static func buildJsRawPayload(
        projectCode: String,
        buildingCode: String,
        buildingName: String = "",
        propertyCode: String,
        roomName: String = "",
        account: String
    ) -> String {
        "\(projectCode),\(buildingCode),\(buildingName),\(propertyCode),\(roomName),\(account)"
    }

    /// §6.4 构造朴云 (`VD`) 4 段原始负载字符串。
    static func buildVdRawPayload(projectCode: String) -> String {
        "\(projectCode),,,"
    }

    /// §6.4 构造标准 `[0x80, seconds, 0x01, len, payload...]` 蓝牙帧。
    static func buildStandardBleFrame(
        rawPayload: String,
        seconds: Int,
        shiftCharacters: Bool = true
    ) -> Data {
        let sec = UInt8(truncatingIfNeeded: seconds)
        let units = Array(rawPayload.utf16)
        var payloadBytes: [UInt8] = []
        payloadBytes.reserveCapacity(units.count)
        for (index, unit) in units.enumerated() {
            let code = Int(unit)
            let byteVal = shiftCharacters ? ((code + index + Int(sec)) & 0xFF) : (code & 0xFF)
            payloadBytes.append(UInt8(byteVal))
        }
        var frame = Data(capacity: 4 + payloadBytes.count)
        frame.append(0x80)
        frame.append(sec)
        frame.append(0x01)
        frame.append(UInt8(truncatingIfNeeded: payloadBytes.count))
        frame.append(contentsOf: payloadBytes)
        return frame
    }

    /// §6.4 构造 `VRD` 蓝牙帧：`[0xAA, 0x03, len, data..., 0x01, 0x01, 0xBB]`。
    static func buildVrdBleFrame(_ base64Pwd: String) -> Data? {
        let trimmedInput = base64Pwd.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedInput.isEmpty,
              let decodedData = Data(base64Encoded: trimmedInput),
              let decodedStr = String(data: decodedData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
              let k = Int64(decodedStr),
              k >= 0 else {
            return nil
        }
        var hex = String(k, radix: 16)
        if k < 256 && hex.count < 2 {
            hex = "0" + hex
        }
        if hex.count % 2 != 0 {
            hex = "0" + hex
        }
        guard let dataBytes = hexToBytes(hex) else { return nil }
        var frame = Data(capacity: 6 + dataBytes.count)
        frame.append(0xAA)
        frame.append(0x03)
        frame.append(UInt8(truncatingIfNeeded: dataBytes.count))
        frame.append(dataBytes)
        frame.append(0x01)
        frame.append(0x01)
        frame.append(0xBB)
        return frame
    }

    /// §6.3 解码 XM/SR 设备密钥：`hexToBytes(utf8(base64Decode(pwd)))`。
    static func decodeXmSrDeviceKey(_ base64Pwd: String) -> Data? {
        let trimmedInput = base64Pwd.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedInput.isEmpty,
              let decodedData = Data(base64Encoded: trimmedInput),
              let hexStr = String(data: decodedData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) else {
            return nil
        }
        return hexToBytes(hexStr)
    }

    /// §6.2 将蓝牙帧按 20 字节分包。
    static func chunkBlePayload(_ frame: Data, chunkSize: Int = 20) -> [Data] {
        guard chunkSize > 0, !frame.isEmpty else { return [] }
        var chunks: [Data] = []
        var offset = 0
        while offset < frame.count {
            let end = min(offset + chunkSize, frame.count)
            chunks.append(frame.subdata(in: offset..<end))
            offset = end
        }
        return chunks
    }

    /// §6.5 解析 GATT 通知响应字节。
    static func parseBleNotification(_ data: Data) -> (isSuccess: Bool, message: String) {
        let bytes = Array(data)
        if bytes.isEmpty {
            return (false, "蓝牙返回空通知 (30007)")
        }
        let hex = bytesToHex(data).lowercased()

        if hex.contains("44bb") || hex == "ac01c8" {
            return (true, "蓝牙开门成功")
        }

        if hex.contains("aa") && hex.contains("bb") {
            if let aaIndex = bytes.firstIndex(of: 0xAA), aaIndex + 3 < bytes.count {
                let command = bytes[aaIndex + 1]
                let status = bytes[aaIndex + 3]
                if (command == 0x01 || command == 0x03 || command == 0x81 || command == 0x83)
                    && status == 0x01 {
                    return (true, "蓝牙开门成功")
                }
                if status == 0x02 {
                    return (false, "睿开开门权限错误")
                }
            }
            return (false, "蓝牙开门失败")
        }

        // Jieshun ASCII CMDSERVER_FLAG check where byte[6] == 0
        if bytes.count > 6 && bytes[6] == 0 {
            let asciiBytes = bytes.map { $0 & 0x7F }
            let ascii = String(bytes: asciiBytes, encoding: .ascii) ?? ""
            if ascii.contains("CMDSERVER") || ascii.contains("JS") {
                return (true, "蓝牙开门成功")
            }
        }

        if hex.contains("ac") || hex.contains("bb") {
            return (false, "门禁拒绝开门请求 (\(hex))")
        }

        return (false, "未知蓝牙响应 (\(hex))")
    }

    static func hexToBytes(_ hex: String) -> Data? {
        let cleaned = hex.replacingOccurrences(of: "\\s+", with: "", options: .regularExpression)
        let length = cleaned.count / 2
        var result = Data(capacity: length)
        var index = cleaned.startIndex
        for _ in 0..<length {
            let nextIndex = cleaned.index(index, offsetBy: 2)
            let byteStr = cleaned[index..<nextIndex]
            guard let byte = UInt8(byteStr, radix: 16) else {
                return nil
            }
            result.append(byte)
            index = nextIndex
        }
        return result
    }

    static func bytesToHex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }
}
