import Combine
import Foundation

/// 設定 1 つの宣言(2026-12-20)。保存の鍵・既定値・選べる範囲・「この画面を初期設定に戻す」で戻す画面を、その設定の宣言 1 か所に書く。
///
/// 以前は設定を 1 つ足すたびに、鍵の一覧・`@Published` の宣言・`didSet` の保存・`init` の読み込み・「初期設定に戻す」の鍵の一覧・
/// 写しの一覧の 6 か所へ同じ名前を書いていた(足し忘れは、値が保存されない・戻らない形で静かに現れた)。
///
/// 見え方は `@Published` と同じ: 代入の前に持ち主の `objectWillChange` を送り、`$x` は購読した時点の値から始まる
/// (受け取る側が `x` を読むとまだ前の値)。読み込みでは知らせも保存もしない。保存のあとに働くことは `onChange` に書く。
@propertyWrapper
final class Setting<Value>: AnySetting {
    /// 知らせも保存もせずに置き換えてよいのは、持ち主の `init` で読み込んだ値を直すときだけ。
    var value: Value
    private let defaultValue: Value
    private let load: (SavedSettings, [String]) -> Value?
    private let store: (Value, SavedSettings, [String]) -> Void
    private var subject: CurrentValueSubject<Value, Never>?

    init(
        _ defaultValue: Value, keys: [String], pane: SettingsPane?,
        load: @escaping (SavedSettings, [String]) -> Value?, store: @escaping (Value, SavedSettings, [String]) -> Void
    ) {
        self.value = defaultValue
        self.defaultValue = defaultValue
        self.load = load
        self.store = store
        super.init(keys: keys, pane: pane)
    }

    /// 中身は要らない。書かないと Xcode 26 の Swift(6.2・6.3)が Release の最適化中に落ちる ―― 既定のアクタがメインの総称クラスの deinit で
    /// 起きるコンパイラの不具合(swiftlang/swift #87462・#88173。Xcode 27 で直っている)。`nonisolated` な総称クラスには要らない。
    @_optimize(none) deinit {}

    var wrappedValue: Value {
        get { value }
        set {
            willChange?.send()
            subject?.send(newValue)
            value = newValue
            if let settings { store(newValue, settings, keys) }
            onChange?()
        }
    }

    var projectedValue: AnyPublisher<Value, Never> {
        let subject = subject ?? CurrentValueSubject(value)
        self.subject = subject
        return subject.eraseToAnyPublisher()
    }

    /// 保存先の今の値(無い・読めないときは既定値)。
    var stored: Value { settings.flatMap { load($0, keys) } ?? defaultValue }

    override var currentValue: Any { value }
    override func read() { value = stored }
    override func reload() { wrappedValue = stored }
    override func reset() { wrappedValue = defaultValue }
    override func copy(from source: AnySetting) { wrappedValue = (source as! Setting<Value>).value }
}

extension Setting {
    /// 文字列で保存する値。`encode` が nil を返したら鍵ごと消す(「指定なし」)。
    convenience init(
        wrappedValue: Value, _ key: String, _ pane: SettingsPane? = nil,
        decode: @escaping (String) -> Value?, encode: @escaping (Value) -> String?
    ) {
        self.init(
            wrappedValue, keys: [key], pane: pane,
            load: { ($0.value(forKey: $1[0]) as String?).flatMap(decode) },
            store: { value, settings, keys in
                if let text = encode(value) { settings.set(text, forKey: keys[0]) } else { settings.remove(forKey: keys[0]) }
            }
        )
    }

    convenience init(wrappedValue: Value, _ key: String, _ pane: SettingsPane? = nil) where Value: RawRepresentable<String> {
        self.init(wrappedValue: wrappedValue, key, pane, decode: Value.init(rawValue:), encode: \.rawValue)
    }

    convenience init(wrappedValue: Value, _ key: String, _ pane: SettingsPane? = nil) where Value: SettingValue {
        self.init(
            wrappedValue, keys: [key], pane: pane,
            load: { $0.value(forKey: $1[0]) }, store: { $1.set($0, forKey: $2[0]) }
        )
    }
}

extension Setting where Value == Double {
    /// 画面で選べる範囲へ収めて読む数(`AppPreferences.storedDouble`)。
    convenience init(wrappedValue: Double, _ key: String, _ pane: SettingsPane? = nil, range: ClosedRange<Double>) {
        self.init(
            wrappedValue, keys: [key], pane: pane,
            load: { AppPreferences.storedDouble($0.value(forKey: $1[0]), default: wrappedValue, range: range) },
            store: { $1.set($0, forKey: $2[0]) }
        )
    }
}

extension Setting where Value == CGFloat {
    convenience init(wrappedValue: CGFloat, _ key: String, range: ClosedRange<CGFloat>) {
        self.init(
            wrappedValue, keys: [key], pane: nil,
            load: { settings, keys in
                CGFloat(AppPreferences.storedDouble(
                    settings.value(forKey: keys[0]), default: wrappedValue, range: range.lowerBound...range.upperBound
                ))
            },
            store: { $1.set(Double($0), forKey: $2[0]) }
        )
    }
}

/// 値の型を問わずに設定を扱う側(読み込み・写し・初期設定に戻す)。
class AnySetting {
    fileprivate(set) var keys: [String]
    let pane: SettingsPane?
    /// 保存したあとに働くこと。
    var onChange: (() -> Void)?
    fileprivate var settings: SavedSettings?
    fileprivate var willChange: ObservableObjectPublisher?

    fileprivate init(keys: [String], pane: SettingsPane?) {
        self.keys = keys
        self.pane = pane
    }

    /// `Setting` の `deinit` と揃える(書かないとこちらだけメインアクタに縛られ、上書きできない)。
    deinit {}

    /// 型ごとの、`Mirror` の並びの中の設定の位置(ウインドウごとに作り直す型で、設定でないプロパティまで毎回取り出さないため)。
    private static var positions: [ObjectIdentifier: [Int]] = [:]

    /// 持ち主の `init` で呼ぶ。宣言した設定をすべて保存先につないで読み込み、宣言の順に返す(`@Published` と同じく、持ち主の
    /// プロパティを Mirror で数えるので、一覧を別に書かなくてよい)。
    @discardableResult
    static func connect(
        _ owner: AnyObject, to settings: SavedSettings, willChange: ObservableObjectPublisher, key: ((String) -> String)? = nil
    ) -> [AnySetting] {
        let children = Mirror(reflecting: owner).children
        let type = ObjectIdentifier(type(of: owner))
        let places = positions[type] ?? children.enumerated().filter { $0.element.value is AnySetting }.map(\.offset)
        positions[type] = places
        return places.map { place in
            let setting = children[children.index(children.startIndex, offsetBy: place)].value as! AnySetting
            if let key { setting.keys = setting.keys.map(key) }
            setting.settings = settings
            setting.willChange = willChange
            setting.read()
            return setting
        }
    }

    /// 今の値(テストが全部の設定を並べて比べる)。
    var currentValue: Any { () }
    fileprivate func read() {}
    /// 保存先から読み直して、今の値を入れ替える。
    func reload() {}
    func copy(from source: AnySetting) {}

    /// 出荷時の既定値(宣言に書いた値)へ戻す。
    func reset() {}
}
