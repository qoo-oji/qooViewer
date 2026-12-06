import Foundation

/// 以前の版がフォルダの設定(シークレットフォルダ・スマートライブラリの対象・自動登録フォルダ)ごとに作っていたブックマークの控えの
/// **読み取りだけ**(2026-12-06、計画の段 5)。
///
/// 2026-09-22 から段 4 まで、`FolderSettingBookmarks` がパス → ブックマークの控えを UserDefaults に持ち、起動・アプリへ切り替えたとき・
/// ボリュームを付けたときに解いて、アプリの外での移動に設定を付いていかせていた。段 5 でフォルダの設定も同定の記録
/// (`FileRecord`)に登録するようになり、外での移動・「見つからない」の判定は共通の部品(`FileRecordStore` の判定 → 共通の付け替え)が
/// 受け持つ。控えは、記録を作るとき(写し取り `FileRecordSeed`・`FileRecordStore.registerFolderSettings`)にブックマークの元として読むだけ
/// ―― 許可の無いフォルダは今ブックマークを作れないが、以前作った控えなら外で動いた後も付いていける。書き込みはしない。
/// 保存データの書き出しには入らない(端末ごとの値 ―― `LibraryBackupTests`)。
enum LegacyFolderSettingBookmarks {
    static let defaultsKey = "qooViewer.folderSettingBookmarks"

    static func read(_ defaults: UserDefaults) -> [String: Data] {
        (defaults.dictionary(forKey: defaultsKey) as? [String: Data]) ?? [:]
    }
}
