import CryptoKit
import Foundation

/// SHA256 の 16 進。キャッシュのファイル名(`DiskCacheBudget.entryName`)・コレクションの札の署名・スキーマの指紋が
/// それぞれ写していたものをまとめた(2026-12-18。.claude/plans/duplicate-implementations-audit-2026-12-18.md の B5)。
nonisolated enum SHA256Hex {
    /// `prefixBytes` を渡すとその長さで切る(コレクションの札の署名は 16 バイト)。
    static func of(_ data: Data, prefixBytes: Int? = nil) -> String {
        let digest = Array(SHA256.hash(data: data))
        return digest.prefix(prefixBytes ?? digest.count).map { String(format: "%02x", $0) }.joined()
    }

    static func of(_ text: String, prefixBytes: Int? = nil) -> String {
        of(Data(text.utf8), prefixBytes: prefixBytes)
    }
}
