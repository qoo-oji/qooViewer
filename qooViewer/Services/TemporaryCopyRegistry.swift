import Foundation

/// 「新しい本として開く」で一時フォルダへ書き出した入れ子の書庫(`MangaBook.isTemporaryCopy`)の**持ち主の数**(2026-10-05 の監査 A7-2)。
///
/// 一時コピーの寿命はその本を表示している窓(`AppState.ownedTemporaryCopies`)が持つ(2026-10-04 の監査 SP-4)。以前はパスが一時フォルダの
/// 下かどうかだけで「自分のもの」と決めていたので、
/// - 同じ一時コピーを 2 つの窓で開くと(Finder の「表示」から落とす・シークレットウインドウへ落とす)、どちらも持ち主になり、先に別の本へ
///   移った窓が消して、もう一方の窓のページが読めなくなった。
/// - 一時フォルダそのもの(や、入れ子の書庫の解決役が使っている一時ファイル)を落とすと、窓が持ち主になって丸ごと消した。
///
/// ここでは、本の中身ブラウザが**渡したもの**(`handOff`)だけを持ち主の付く一時コピーとして扱い、持ち主の数を数える。最後の持ち主が
/// 手放したときだけ消える。渡されていない一時フォルダの中のもの(一時フォルダそのものを含む)は、どの窓も
/// 持たず消さない ―― アプリの終了時(と次の起動)に窓口が片付ける。
///
/// 段 5(計画 fs-commonization)から、一時コピーは窓口の `TemporaryFile` で持つ。消すのは窓口で(持ち主が居なくなったとき)、ここは
/// その値を持ち主の数のあいだ握るだけ(以前はここの答えを見て各窓が `removeItem` していた)。
@MainActor
final class TemporaryCopyRegistry {
    static let shared = TemporaryCopyRegistry()

    /// 渡されたが、まだどの窓も引き受けていないもの(渡した回ごとの印付き。`handOff` の後始末が、後から渡し直された同じ鍵を消さないため)。
    private var handedOff: [String: (token: UUID, file: TemporaryFile)] = [:]
    /// 引き受けた窓がある一時コピー(最後の持ち主が手放したら外す ―― 窓口が消す)。
    private var adopted: [String: TemporaryFile] = [:]
    /// 渡したまま引き受けられなかった一時コピーを消すまでの時間(`handOff`)。
    static let unclaimedLifetime: Duration = .seconds(10 * 60)
    /// 引き受けた窓の数。
    private var ownerCounts: [String: Int] = [:]

    init() {}

    /// 鍵(`PlaceKey.trimmingTrailingSlashes` したパス)。`AppState.ownedTemporaryCopies` と同じ形。
    nonisolated static func key(_ url: URL) -> String {
        PlaceKey(url).value
    }

    /// 本の中身ブラウザが書き出した一時コピーを、開く側へ渡す(`BookContentsBrowserState.handOffTemporaryFile`)。
    ///
    /// **引き受けられないまま残ったものは、しばらくしたら消す**(2026-10-25 のリークの点検)。開く側が下調べで断った・後から頼まれた
    /// 本に負けた、などで窓が引き受けないと、鍵がここに残り、一時コピー(入れ子の書庫 1 本ぶん、最大 4GB)も終了まで残った。
    /// 開く前の下調べは一時フォルダの中のファイルを読むだけなので、`unclaimedLifetime` は十分に長い。
    func handOff(_ file: TemporaryFile) {
        let key = Self.key(file.url)
        let token = UUID()
        handedOff[key] = (token, file)
        Task { [weak self] in
            try? await Task.sleep(for: Self.unclaimedLifetime)
            guard let self, self.handedOff[key]?.token == token, self.ownerCounts[key] == nil else { return }
            // 手放す(ほかに持ち主が居なければ窓口が消す)。
            self.handedOff.removeValue(forKey: key)
        }
    }

    /// 窓が `key` の一時コピーを引き受ける。渡されたもの・ほかの窓が持っているものなら持ち主を 1 つ増やして true、どちらでもなければ
    /// false(その窓は持たない ―― 消さない)。
    func adopt(_ key: String) -> Bool {
        if let handed = handedOff.removeValue(forKey: key) {
            adopted[key] = handed.file
        } else if ownerCounts[key] == nil {
            return false
        }
        ownerCounts[key, default: 0] += 1
        return true
    }

    /// 窓が `key` を手放す。最後の持ち主だったら一時コピーを手放す(窓口が消す)。持ち主でなければ何もしない。
    func release(_ key: String) {
        guard let count = ownerCounts[key] else { return }
        if count <= 1 {
            ownerCounts.removeValue(forKey: key)
            adopted.removeValue(forKey: key)
            return
        }
        ownerCounts[key] = count - 1
    }

    /// 持ち主の数(テストのための口)。
    func ownerCountForTesting(_ key: String) -> Int { ownerCounts[key] ?? 0 }
}
