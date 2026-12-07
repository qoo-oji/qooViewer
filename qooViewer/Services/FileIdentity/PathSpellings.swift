import Foundation
import Synchronization

/// **綴りの対応表**(リンク越しの頭 → 実体の頭。2026-12-06、同定の共通化 ―― 計画 docs/plans/file-identity-plan-2026-12-06.md §16-A1、
/// 利用者が手順と状態の表に合意)。
///
/// ■ なぜ要るか
/// 記録・設定のパスは実体のパスで持つ(仕様 §1)が、ファイルブラウザは**リンクのよく使う項目**(以前の版で足した `~/nas` → `/Volumes/X`
/// など)の下を、リンク越しの綴りのまま並べる。`canonicalPathKey` は途中のリンクは解くが末端のリンクは解かない(2026-12-06 の実測)ので、
/// よく使う項目の `~/nas` はリンクの綴りのまま残り、その下のシークレットフォルダ `~/nas/秘密` は判定の「綴り違い」で `/Volumes/X/秘密` へ
/// 書き換わる。すると `~/nas/秘密/…` で届くパスが照合から外れ、シークレットフォルダの本のサムネイルなどが残りえた(ブランチのレビュー)。
///
/// ■ 何をするか
/// 「パスの下か」を文字列で比べる所(シークレットフォルダの照合・同期フォルダの直下か)は、比べる前に `comparable(_:)` で両側を実体の綴りへ
/// 写す。**ファイルには触らない**(表を引くだけ ―― メインからも呼べる)。表に入るのは、よく使う項目の根のうちリンクを辿ると別のパスになる
/// もの。表を作る(`make`)のは FileIO の上で、起動時・よく使う項目が変わったとき・ボリュームの着脱のとき(`AppStores.refreshPathSpellings`)。
/// 作り終える前は写さない(今までと同じ比べ方)。
///
/// ■ 状態の表(§16-A1)
/// | 届く綴り | 比べる前の形 |
/// |---|---|
/// | 実体のパス | そのまま |
/// | リンクのよく使う項目の下 | 実体の頭へ写す(いちばん深い頭を 1 つだけ) |
/// | `/tmp`・`/var` | 頭の `/private` を揃える(`MountTable.comparable`) |
/// | リンクの先が応答しない共有 | リンクを読むのはローカルなので表に入る(共有には触らない) |
/// | リンクが循環・読めない | 表に入れない |
///
/// 範囲外: よく使う項目以外から入るリンク越しの綴り・大小文字の違う綴り・フォルダのアクセス許可の照合(段 10)。
nonisolated struct PathSpellings: Sendable, Equatable {
    /// 1 組。どちらも比べる形(`MountTable.comparable`)。
    struct Alias: Sendable, Equatable {
        let linkPrefix: String
        let realPrefix: String
    }

    /// いちばん深い頭が先。
    let aliases: [Alias]

    static let empty = PathSpellings(aliases: [])

    init(aliases: [Alias]) {
        self.aliases = aliases.sorted { $0.linkPrefix.count > $1.linkPrefix.count }
    }

    /// 比べるための形: `MountTable.comparable` に、リンク越しの頭を実体の頭へ写したもの。**ファイルには触らない。**
    func comparable(_ path: String) -> String {
        let key = MountTable.comparable(path)
        for alias in aliases where MountTable.path(key, isAtOrUnder: alias.linkPrefix) {
            return alias.realPrefix + key.dropFirst(alias.linkPrefix.count)
        }
        return key
    }

    /// 根(よく使う項目のパス)から表を作る。リンクは 1 段ずつ読み、**共有の段の手前で止める**(共有には触らない ―― 自動登録フォルダの
    /// 実体のパスと同じ辿り方 `FileBrowserLinkResolver.followSymbolicLinksAsFarAsAllowed`)。辿っても同じパスの根・辿れない根(循環・
    /// 読めないリンク)は入れない。**ブロッキングする**(ローカルのリンクを読む)ので FileIO の上で。
    static func make(roots: some Sequence<String>, mounts: MountTable = .current()) -> PathSpellings {
        var aliases: [Alias] = []
        for root in Set(roots.map(MountTable.normalized)) where !root.isEmpty {
            let url = URL(filePath: root, directoryHint: .isDirectory)
            guard let reached = FileBrowserLinkResolver.followSymbolicLinksAsFarAsAllowed(
                url, mayRead: { !NetworkVolumeReading.isOnNetworkVolume($0, mounts: mounts) }) else { continue }
            let link = MountTable.comparable(root)
            let real = MountTable.comparable(reached.path)
            if link != real { aliases.append(Alias(linkPrefix: link, realPrefix: real)) }
        }
        return PathSpellings(aliases: aliases)
    }

    // MARK: - アプリに 1 つの表

    /// アプリの表(`AppStores` が作り直す。テストの中のアプリでは作らない ―― 共有の状態に触らない。テストは自分の表を渡す)。
    private static let appWideStorage = Mutex<PathSpellings>(.empty)

    static var appWide: PathSpellings { appWideStorage.withLock { $0 } }

    static func setAppWide(_ spellings: PathSpellings) {
        appWideStorage.withLock { $0 = spellings }
    }
}
