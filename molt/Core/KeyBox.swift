import Foundation

/// NCM 音频流用的"RC4 变种"：S-box 只构建一次，流生成阶段不做 swap，
/// 因此 keystream 以 256 字节为周期，可以预计算后整块 XOR。
///
/// 与 ncmdump 参考实现逐行对应：
/// ```
/// for i in 0..<256 { swap = box[i]; c = (swap + last + key[ko]) & 0xff; ko = (ko+1) % keyLen
///                    box[i] = box[c]; box[c] = swap; last = c }
/// 对第 i 字节: j = (i+1) & 0xff
/// 明文[i] = 密文[i] ^ box[(box[j] + box[(box[j] + j) & 0xff]) & 0xff]
/// ```
enum KeyBox {
    static func keystream(for key: [UInt8]) -> [UInt8] {
        precondition(!key.isEmpty, "RC4 key 不能为空")
        var box = [UInt8](repeating: 0, count: 256)
        for i in 0..<256 { box[i] = UInt8(i) }

        var c: UInt8 = 0
        var last: UInt8 = 0
        var ko = 0
        for i in 0..<256 {
            let swap = box[i]
            c = swap &+ last &+ key[ko]
            ko += 1
            if ko >= key.count { ko = 0 }
            box[i] = box[Int(c)]
            box[Int(c)] = swap
            last = c
        }

        func f(_ j: Int) -> UInt8 {
            let a = box[j]
            let b = box[(Int(a) + j) & 0xFF]
            return box[(Int(a) + Int(b)) & 0xFF]
        }
        return (0..<256).map { f(($0 + 1) & 0xFF) }
    }
}
