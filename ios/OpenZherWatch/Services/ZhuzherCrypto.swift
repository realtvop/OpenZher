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
}
