import Foundation
import Testing

@testable import qooViewer

/// 保存先をまたぐ操作の**今の一覧**を、期待値として写す(段 0、2026-12-07 ―― docs/plans/db-access-plan-2026-12-07.md §4 の段 0)。
///
/// 段 6 で、これらの一覧を保存の登録表(仕様 M4)から作る形に替える。そのとき「登録表から作った一覧が今と同じ」(仕様 §9 の V7)を、
/// この期待値と比べて確かめる。**一覧が変わるのは、仕様の表 A を直したときだけ**(ここを直すだけで通さない)。
@MainActor
struct PersistenceCurrentListsTests {
    /// コンテナの中の置き場所(どの基のフォルダの下か + そこからの相対パス)。
    struct Place: Hashable, CustomStringConvertible {
        let base: String
        let relative: String
        var description: String { "\(base)/\(relative)" }
    }

    private static let bundleID = Bundle.main.bundleIdentifier ?? "qooViewer"

    private static func place(of url: URL) -> Place? {
        let bases: [(String, FileManager.SearchPathDirectory)] = [
            ("Caches", .cachesDirectory), ("Application Support", .applicationSupportDirectory),
        ]
        for (name, directory) in bases {
            guard let base = FileManager.default.urls(for: directory, in: .userDomainMask).first?.standardizedFileURL.path
            else { continue }
            let path = url.standardizedFileURL.path
            if path.hasPrefix(base + "/") { return Place(base: name, relative: String(path.dropFirst(base.count + 1))) }
        }
        return nil
    }

    // MARK: - すべてのデータの削除(表 A の「全」の列)

    @Test("すべてのデータの削除で、終了時に消すフォルダの今の一覧(表 A の「全」が「消える」のファイルの種類)")
    func fullResetDirectoriesToday() {
        let places = QooViewerApp.fullResetDirectories.map { Self.place(of: $0) }
        #expect(!places.contains(nil), "コンテナの外を指すフォルダがある: \(QooViewerApp.fullResetDirectories)")
        let expected: [Place] = [
            Place(base: "Caches", relative: "\(Self.bundleID)/PageThumbnails"),          // F6 ページのサムネイル
            Place(base: "Caches", relative: "\(Self.bundleID)/BookPageLists"),           // F5 ページ一覧
            Place(base: "Caches", relative: "\(Self.bundleID)/CollectionTiles"),         // F8 コレクションの札
            Place(base: "Caches", relative: "\(Self.bundleID)/FileBrowserThumbnails"),   // F7 ファイルブラウザの絵
            Place(base: "Application Support", relative: "\(Self.bundleID)/CollectionCovers"),       // F9 コレクション表紙
            Place(base: "Application Support", relative: "\(Self.bundleID)/CollectionCoverSources"), // F10 表紙の元画像
            Place(base: "Application Support", relative: "qooMeta"),                     // F1・F2 メタデータの規則・下書き
            Place(base: "Application Support", relative: "SmartLibrary"),                // F4 スマートライブラリの一覧
            Place(base: "Application Support", relative: "MetadataCorpus"),              // F3 メタデータ生成の母体
        ]
        #expect(places.compactMap { $0 } == expected)
    }

    // MARK: - 保存データの JSON(表 A の「JSON」の列)

    @Test("保存データの JSON の最上位の項目の今の一覧(formatVersion 7)")
    func exportFileSectionsToday() {
        let file = QooLibraryExportFile()
        #expect(file.formatVersion == 7)
        let sections = Mirror(reflecting: file).children.compactMap(\.label)
        #expect(sections == [
            "formatVersion", "bookmarks", "layouts", "metadata", "metadataFormats", "metadataRules", "libraries",
            "readingStates", "smartLibrary", "fileBrowser", "settings", "secretFolders",
        ])
    }

    @Test("保存データの JSON の「環境設定」に入るキーの決まりの今の値(接頭辞・名指し・除外)")
    func settingsBackupKeysToday() {
        #expect(SettingsBackup.preferencePrefix == "qooViewer.pref.")
        #expect(SettingsBackup.keyBindingKeys == [
            "qooViewer.keyBindings.v1", "qooViewer.mouseTriggerBindings.v1", "qooViewer.modeKeyBindings.v1",
            "qooViewer.modeMouseTriggerBindings.v1", "qooViewer.modeWheelBehaviors.v1", "qooViewer.modeScrollSteps.v1",
        ])
        #expect(SettingsBackup.excludedKeyMarker == "FolderBookmark")
        let namedExclusions: Set<String> = [
            "qooViewer.pref.appleLanguagesOverrideApplied", "qooViewer.pref.usesFinderSortOrder",
            "qooViewer.pref.defaultReadingDirection", "qooViewer.pref.fileBrowser.showsRecents",
        ]
        #expect(SettingsBackup.excludedKeys == namedExclusions.union(AppPreferences.retiredFavoritesKeys))
        // 決まりの当てはめ(接頭辞の外は名指しのものだけ、除外と印は接頭辞に合っても入れない)。
        #expect(SettingsBackup.isBackupKey("qooViewer.pref.anything"))
        #expect(SettingsBackup.isBackupKey("qooViewer.keyBindings.v1"))
        #expect(!SettingsBackup.isBackupKey("qooViewer.secretFolders"))
        #expect(!SettingsBackup.isBackupKey("qooViewer.pref.exportFolderBookmark"))
        #expect(!SettingsBackup.isBackupKey("qooViewer.pref.usesFinderSortOrder"))
    }
}
