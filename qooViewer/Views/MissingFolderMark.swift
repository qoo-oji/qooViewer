import SwiftUI

/// 見つからないフォルダの設定の印と「場所を指定…」(2026-12-06、計画の段 5。仕様 §4)。スマートライブラリの対象・シークレットフォルダの
/// 設定・よく使う項目のツリーが同じ部品を使う(UI の部品の共通化)。印は Finder のエイリアスの元が見つからないときの注意の三角。
/// 押すと「場所を指定…」(段 4 の `FileLocating`。フォルダも本と同じ 1 つの操作)。
///
/// すりガラス面に置くときは、呼ぶ側の `.panelOutlinedContent()` が輪郭を付ける(素の記号なので)。
struct MissingFolderMark: View {
    let path: String
    let fileRecords: FileRecordStore?
    /// 書き込める窓か(シークレットウインドウでは押せない ―― 付け替えは保存データへの書き込み)。
    var isEnabled = true

    @Environment(\.locale) private var locale

    var body: some View {
        Button {
            FolderSettingLocating.locate(path: path, fileRecords: fileRecords, locale: locale)
        } label: {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }
        .buttonStyle(.borderless)
        .disabled(!isEnabled || fileRecords == nil)
        .help(String(localized: "This folder can’t be found. Click to locate it.", language: locale))
        .accessibilityLabel(Text("Locate…"))
    }
}

/// フォルダの設定の「場所を指定…」(右クリックの項目・印のボタンが呼ぶ)。付け替えはアプリの中の移動と同じ知らせで届き、設定・その中の
/// 本の保存データが付いていく。
@MainActor
enum FolderSettingLocating {
    static func locate(path: String, fileRecords: FileRecordStore?, locale: Locale) {
        guard let fileRecords else { return UserFeedback.beep() }
        let locating = FileLocating(fileRecords: fileRecords, collectionStore: nil, undo: nil, locale: locale)
        let name = (path as NSString).lastPathComponent
        Task { @MainActor in _ = await locating.locate(bookID: path, name: name) }
    }
}
