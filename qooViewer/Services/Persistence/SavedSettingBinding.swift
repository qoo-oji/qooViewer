import SwiftUI

/// 画面が設定の値を束縛として持つ口(2026-12-18。.claude/plans/duplicate-implementations-audit-2026-12-18.md の C1)。
///
/// 以前は画面が `@AppStorage` で UserDefaults を直に読み書きし、`SettingsNavigator` が同じ鍵へ `UserDefaults.standard` で書いていた
/// (設定の窓口 `SavedSettings` と別の手段で、同じ読み書きを実装していた)。段 9 では「窓口に変化の知らせの口が無い」として外に
/// 残したが、それは外に置く理由にならないので、束縛をこの窓口の中に置いた。中身は今までと同じ `AppStorage`(保存先は `SavedSettings`
/// の保存先)で、ほかから書かれた値も拾う。機能から見えるのは鍵と既定値と `SavedSettings` だけ。
@propertyWrapper
struct SavedSettingBinding<Value>: DynamicProperty {
    @AppStorage private var storage: Value

    var wrappedValue: Value {
        get { storage }
        nonmutating set { storage = newValue }
    }

    var projectedValue: Binding<Value> { $storage }
}

extension SavedSettingBinding where Value == String {
    init(wrappedValue: String, _ key: String, settings: SavedSettings = .app) {
        _storage = AppStorage(wrappedValue: wrappedValue, key, store: settings.store)
    }
}

extension SavedSettingBinding where Value: RawRepresentable, Value.RawValue == String {
    init(wrappedValue: Value, _ key: String, settings: SavedSettings = .app) {
        _storage = AppStorage(wrappedValue: wrappedValue, key, store: settings.store)
    }
}
