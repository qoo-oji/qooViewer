import Foundation

/// 設定の窓口(2026-12-16、DB 操作の共通部品化の段 9。計画は .claude/plans/db-stage9-settings-plan-2026-12-16.md)。
///
/// 機能は鍵の文字列と値の型(`SettingValue` の準拠)だけを使い、保存先(今は UserDefaults)を持たない。保存先を替えても、変わるのは
/// このフォルダ(Services/Persistence/)の中だけにするための口で、読み書きは今の UserDefaults の呼び出しをそのまま呼ぶ:
/// - 写しを持たない(外から書かれた値とのずれを作らない)。呼んだスレッドでそのまま読み書きする(試作の実測で読みは 1 万回 4 ms、
///   書きは 1 回 約 64 µs ―― 提案 §6.6)。
/// - 既定値と範囲の丸めは設定の宣言(`Setting`)にある。ここは「値が無い」を nil で返す。
/// - 画面の束縛は `SavedSettingBinding`(2026-12-18)。窓口の外に残すもの(計画の表 7): NSTableView の列の保存・Sparkle の口・
///   OS の共通の領域を読む `CFPreferencesCopyValue`・登録の領域(`register(defaults:)`、保存されない)。
nonisolated struct SavedSettings: Hashable, @unchecked Sendable {
    /// アプリの設定。
    static let app = SavedSettings(store: .standard, domainName: Bundle.main.bundleIdentifier)

    /// 保存先。窓口の中(`SettingsBackup`)だけが使う ―― 全部の鍵を読む書き出しは、鍵ごとの口では組めないため。
    let store: UserDefaults
    private let domainName: String?

    private init(store: UserDefaults, domainName: String?) {
        self.store = store
        self.domainName = domainName
    }

    /// テストの使い捨ての領域(TestDefaultsPool が名前を使い回す)。作れない名前(アプリの bundle id・共通の領域)は止める ――
    /// 以前のようにアプリの保存先へ置き換えると、後始末の `removeAll(keeping:)` がテストホストの設定を丸ごと消す(段 9 の照合)。
    init(suiteName: String) {
        guard let suite = UserDefaults(suiteName: suiteName) else {
            preconditionFailure("UserDefaults の領域 \(suiteName) を作れない")
        }
        self.init(store: suite, domainName: suiteName)
    }

    /// 同じ保存先か(保存先ごとに控えを分ける所 ―― `LastActiveBookStore` ―― の鍵)。
    static func == (lhs: SavedSettings, rhs: SavedSettings) -> Bool { lhs.store === rhs.store }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(store)) }

    /// アプリの保存先か。テストの領域では、保存先の外へ出ていく副作用(外観の適用・キャッシュの設定・起動の移行など)を止める所が読む。
    var isApp: Bool { store === UserDefaults.standard }

    /// 保存した値。無い・型が違うときは nil(真偽値は真偽値だけを読む ―― 計画の表 2 の 2)。
    func value<V: SettingValue>(forKey key: String) -> V? {
        V.read(from: store, forKey: key)
    }

    func set<V: SettingValue>(_ value: V, forKey key: String) {
        store.set(value, forKey: key)
    }

    /// パスを持つ設定を、動いた先へ書き換える(どの設定も同じ形。呼ぶのは `AppStores.relocateSettings` の並び)。
    /// - Returns: 書き換えたか。
    @discardableResult
    func relocatePath(forKey key: String, using relocator: FileSystemChange.Relocator) -> Bool {
        guard let path = value(forKey: key) as String?, let moved = relocator.relocatedPath(for: path) else { return false }
        set(moved, forKey: key)
        return true
    }

    func remove(forKey key: String) {
        store.removeObject(forKey: key)
    }

    /// JSON で保存した値。無い・読めないときは nil。
    ///
    /// - Parameter keepsUnreadable: 利用者が作ったデータ(スマートライブラリ・よく使う項目・自動リネームの規則)だけが true。読めなかった
    ///   元の値を `<鍵>.unreadable-<日時>` へ写してから nil を返す(I13、2026-12-14 に依頼者が「よい」)。以前は空で始め、次の保存で
    ///   元の値を上書きしていた。同じ中身の写しが既にあれば足さない。知らせは出さない(写しは全削除で消え、書き出しの接頭辞の外)。
    func decoded<T: Decodable>(_ type: T.Type, forKey key: String, keepsUnreadable: Bool = false) -> T? {
        guard let data = store.data(forKey: key) else { return nil }
        if let value = try? JSONDecoder().decode(T.self, from: data) { return value }
        if keepsUnreadable { keepUnreadable(data, forKey: key) }
        return nil
    }

    private func keepUnreadable(_ data: Data, forKey key: String) {
        let prefix = UnreadableCopy.prefix(for: key)
        let kept = store.dictionaryRepresentation().filter { $0.key.hasPrefix(prefix) }
        guard !kept.values.contains(where: { ($0 as? Data) == data }) else { return }
        store.set(data, forKey: prefix + UnreadableCopy.stamp())
    }

    /// JSON にして保存する。符号化できなければ何も書かない(以前の各ストアの `guard let data = try? … else { return }` と同じ)。
    func encode<T: Encodable>(_ value: T, forKey key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        store.set(data, forKey: key)
    }

    /// 保存先の領域を丸ごと消し、`keys` の値だけを書き戻す(全削除はフォルダのアクセス権を残す ―― QooViewerApp.performPendingStoreResetIfNeeded)。
    func removeAll(keeping keys: [String]) {
        let kept = keys.compactMap { key in store.object(forKey: key).map { (key, $0) } }
        if let domainName { store.removePersistentDomain(forName: domainName) }
        for (key, value) in kept { store.set(value, forKey: key) }
    }
}

/// 設定に保存できる値の種類(Bool・Int・Double・String・Data と、その配列・文字列を鍵にした辞書)。
nonisolated protocol SettingValue: Sendable {
    static func read(from store: UserDefaults, forKey key: String) -> Self?
}

nonisolated extension SettingValue {
    static func read(from store: UserDefaults, forKey key: String) -> Self? {
        store.object(forKey: key) as? Self
    }
}

nonisolated extension Bool: SettingValue {}
nonisolated extension Int: SettingValue {}
nonisolated extension Double: SettingValue {}
nonisolated extension Data: SettingValue {}
nonisolated extension Array: SettingValue where Element: SettingValue {}
nonisolated extension Dictionary: SettingValue where Key == String, Value: SettingValue {}

nonisolated extension String: SettingValue {
    /// 数を文字にして読む(以前の `string(forKey:)` と同じ)。
    static func read(from store: UserDefaults, forKey key: String) -> String? {
        store.string(forKey: key)
    }
}

/// 読めなかった保存データの写しの名前(`<名前>.unreadable-<日時>`)。設定の鍵(`SavedSettings.keepUnreadable`)と文書のファイル
/// (`DocumentFolder.keepAside`)が同じ形を別々に組み立てていたものをまとめた(2026-12-18、D1)。
nonisolated enum UnreadableCopy {
    static func prefix(for name: String) -> String { "\(name).unreadable-" }

    /// 名前に入れる日時(ISO 8601 から「:」を除いた形。ファイル名に使えるように)。
    static func stamp(_ date: Date = Date()) -> String {
        date.formatted(.iso8601).replacingOccurrences(of: ":", with: "")
    }
}
