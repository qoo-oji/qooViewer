import Foundation
import Testing

@testable import qooViewer

/// 設定の窓口 `SavedSettings`(Services/Persistence/SavedSettings.swift。DB 操作の共通部品化の段 9 ――
/// .claude/plans/db-stage9-settings-plan-2026-12-16.md の表 6)。保存先はどれもテストの使い捨ての領域(`PreferencesSuite`)。
@MainActor
struct SavedSettingsTests {
    @Test("アプリの保存先とテストの領域を見分け、テストの領域に書いた値はアプリの保存先から見えない")
    func appAndSuiteAreSeparate() {
        let suite = PreferencesSuite()
        let key = "qooViewerTests.savedSettings.\(UUID().uuidString)"
        suite.defaults.set("written", forKey: key)

        #expect(SavedSettings.app.isApp)  // qoo-allow: COD-283 アプリの保存先は読むだけ(テストの領域と分かれているかの確かめ)
        #expect(!suite.defaults.isApp)
        #expect((suite.defaults.value(forKey: key) as String?) == "written")
        #expect((SavedSettings.app.value(forKey: key) as String?) == nil)  // qoo-allow: COD-283 アプリの保存先は読むだけ(テストの領域と分かれているかの確かめ)
        #expect(suite.defaults != SavedSettings.app)  // qoo-allow: COD-283 アプリの保存先は読むだけ(テストの領域と分かれているかの確かめ)
    }

    @Test("8 つの種類が書いた値のまま読め、消した鍵・無い鍵は nil。文字列は数を文字にして読む")
    func eachKindRoundTrips() {
        let suite = PreferencesSuite()
        let settings = suite.defaults
        settings.set(true, forKey: "bool")
        settings.set(7, forKey: "int")
        settings.set(2.5, forKey: "double")
        settings.set("text", forKey: "string")
        settings.set(Data([1, 2, 3]), forKey: "data")
        settings.set(["a", "b"], forKey: "strings")
        settings.set([Data([4]), Data([5])], forKey: "dataList")
        settings.set(["k": Data([6])], forKey: "dataByName")

        #expect((settings.value(forKey: "bool") as Bool?) == true)
        #expect((settings.value(forKey: "int") as Int?) == 7)
        #expect((settings.value(forKey: "double") as Double?) == 2.5)
        #expect((settings.value(forKey: "string") as String?) == "text")
        #expect((settings.value(forKey: "data") as Data?) == Data([1, 2, 3]))
        #expect((settings.value(forKey: "strings") as [String]?) == ["a", "b"])
        #expect((settings.value(forKey: "dataList") as [Data]?) == [Data([4]), Data([5])])
        #expect((settings.value(forKey: "dataByName") as [String: Data]?) == ["k": Data([6])])
        // 同じ名前の領域を別に作っても、書いた値が見える。
        let reopened = SavedSettings(suiteName: suite.name)
        #expect((reopened.value(forKey: "strings") as [String]?) == ["a", "b"])
        #expect((reopened.value(forKey: "int") as Int?) == 7)
        // 以前の `string(forKey:)` と同じく、数は文字にして読む。整数の読みは小数を切り捨てない(表 4「整数の読み」)。
        #expect((settings.value(forKey: "int") as String?) == "7")
        #expect((settings.value(forKey: "double") as Int?) == nil)

        settings.remove(forKey: "bool")
        #expect((settings.value(forKey: "bool") as Bool?) == nil)
        #expect((settings.value(forKey: "missing") as String?) == nil)
    }

    @Test("真偽値は真偽値だけを読む(文字列 YES・数 2 は値が無いのと同じ)。環境設定の init も同じ答え")
    func boolReadsOnlyBools() {
        let suite = PreferencesSuite()
        let settings = suite.defaults
        settings.set("YES", forKey: "qooViewer.pref.hideToolbar")
        settings.set(2, forKey: "qooViewer.pref.hideProgressBar")
        settings.set(true, forKey: "qooViewer.pref.hideSidePanel")

        #expect((settings.value(forKey: "qooViewer.pref.hideToolbar") as Bool?) == nil)
        #expect((settings.value(forKey: "qooViewer.pref.hideProgressBar") as Bool?) == nil)
        #expect((settings.value(forKey: "qooViewer.pref.hideSidePanel") as Bool?) == true)
        let preferences = suite.makePreferences()
        #expect(!preferences.hideToolbar)
        #expect(!preferences.hideProgressBar)
        #expect(preferences.hideSidePanel)
    }

    @Test("JSON で書いた値がそのまま戻り、読めない値は nil")
    func jsonRoundTripsAndKeepsUnreadable() {
        let suite = PreferencesSuite()
        let settings = suite.defaults
        settings.encode(["x": [1, 2]], forKey: "json")
        #expect(settings.decoded([String: [Int]].self, forKey: "json") == ["x": [1, 2]])

        settings.set(Data("not json".utf8), forKey: "broken")
        #expect(settings.decoded([String: [Int]].self, forKey: "broken") == nil)
        #expect(settings.decoded([String: [Int]].self, forKey: "missing") == nil)
        // 写しを残すのは keepsUnreadable のときだけ。同じ中身は 1 つ。
        #expect(suite.storedDomain.keys.filter { $0.hasPrefix("broken.unreadable-") }.isEmpty)
        #expect(settings.decoded([String: [Int]].self, forKey: "broken", keepsUnreadable: true) == nil)
        #expect(settings.decoded([String: [Int]].self, forKey: "broken", keepsUnreadable: true) == nil)
        let copies = suite.storedDomain.filter { $0.key.hasPrefix("broken.unreadable-") }
        #expect(copies.count == 1)
        #expect(copies.values.first as? Data == Data("not json".utf8))
    }

    @Test("スマートライブラリ・よく使う項目・自動リネームの規則の JSON が読めないと、元の値の写しが残り、ストアは空で始まる(I13)")
    func unreadableUserDataIsKept() throws {
        let library = try InMemoryLibrary(label: "unreadable-user-data")
        defer { library.close() }
        let suite = PreferencesSuite()
        let settings = suite.defaults
        let broken = Data("{ broken".utf8)
        let keys = [SmartLibraryStore.defaultsKey, FavoriteLocationStore.defaultsKey, AutoRenameStore.defaultsKey]
        for key in keys { settings.set(broken, forKey: key) }

        for _ in 0..<2 {
            #expect(SmartLibraryStore(defaults: settings).shelves.isEmpty)
            #expect(FavoriteLocationStore(defaults: settings).items.isEmpty)
            #expect(AutoRenameStore(defaults: settings, records: library.layouts.records).rules.isEmpty)
        }

        for key in keys {
            let copies = suite.storedDomain.filter { $0.key.hasPrefix("\(key).unreadable-") }
            #expect(copies.count == 1, "\(key) の写し")
            #expect(copies.values.first as? Data == broken)
        }
    }

    @Test("全部消すと、指定した鍵の値だけが残る")
    func removeAllKeepsNamedKeys() {
        let suite = PreferencesSuite()
        let settings = suite.defaults
        settings.set([Data([9])], forKey: "kept")
        settings.set("gone", forKey: "dropped")

        settings.removeAll(keeping: ["kept", "absent"])

        #expect((settings.value(forKey: "kept") as [Data]?) == [Data([9])])
        #expect((settings.value(forKey: "dropped") as String?) == nil)
        #expect(suite.storedDomain.keys.sorted() == ["kept"])
    }

    @Test("窓口の外に残す SwiftUI の束縛(@AppStorage)の鍵は変えない ―― SettingsNavigator が同じ鍵へ書いて画面を切り替える")
    func appStorageKeysStayAsTheyWere() {
        #expect(SettingsNavigator.selectedPaneDefaultsKey == "qooViewer.settings.selectedPane")
        #expect(ResourceMonitorFolding.defaultsKey == "qooViewer.resourceMonitor.collapsedGroups")
    }
}
