import Foundation
import CommonCrypto

/// NCM 用到的两把固定 AES-128 密钥与 ECB 解密（CryptoKit 不提供 ECB，故用 CommonCrypto）。
enum NCMCrypto {
    /// 解密 key_data（音频流 RC4 密钥）
    static let coreKey: [UInt8] = [
        0x68, 0x7A, 0x48, 0x52, 0x41, 0x6D, 0x73, 0x6F, 0x35, 0x6B, 0x49, 0x6E, 0x62, 0x61, 0x78, 0x57,
    ]
    /// 解密元数据 JSON
    static let modifyKey: [UInt8] = [
        0x23, 0x31, 0x34, 0x6C, 0x6A, 0x6B, 0x5F, 0x21, 0x5C, 0x5D, 0x26, 0x30, 0x55, 0x3C, 0x27, 0x28,
    ]

    enum CryptoError: LocalizedError {
        case badInput
        case ccFailure(Int32)

        var errorDescription: String? {
            switch self {
            case .badInput: return "AES 输入长度不是 16 的整数倍或密钥长度错误"
            case .ccFailure(let code): return "CommonCrypto 解密失败（状态 \(code)）"
            }
        }
    }

    /// AES-128-ECB 解密并做 PKCS7 去填充（与 ncmdump 一致：pad = 末字节，>16 视为 0）。
    static func aesECBDecrypt(_ data: Data, key: [UInt8]) throws -> Data {
        guard key.count == kCCKeySizeAES128, !data.isEmpty, data.count % kCCBlockSizeAES128 == 0 else {
            throw CryptoError.badInput
        }
        var out = Data(count: data.count)
        var outLength = 0
        let status: CCCryptorStatus = out.withUnsafeMutableBytes { outPtr in
            data.withUnsafeBytes { inPtr in
                CCCrypt(
                    CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode),
                    key, key.count, nil,
                    inPtr.baseAddress, data.count,
                    outPtr.baseAddress, outPtr.count, &outLength
                )
            }
        }
        guard status == kCCSuccess else { throw CryptoError.ccFailure(status) }
        out.count = outLength
        if let pad = out.last, (1...16).contains(pad) {
            out = out.prefix(out.count - Int(pad))
        }
        return out
    }
}
