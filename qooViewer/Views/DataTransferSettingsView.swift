import SwiftUI

/// 環境設定ウインドウの「読み込みと書き出し」画面(ユーザー判断 2026-09-11)。
///
/// ■ なぜファイルメニューから移したのか
/// ライブラリデータ(保存データ)の読み込み・書き出しは、元はファイルメニューの
/// 「読み込み…」「書き出し…」だった。そこへコレクション表紙の読み込み・書き出しを足したところで、
/// **どちらも実際の利用頻度がごく低い**という指摘を受けた(別のMacへ移す・控えを取る、
/// といった場面でしか使わない)。ファイルメニューは「本を開く/本を書き出す」に絞り、
/// 4つまとめてこの画面へ集めた。
///
/// 開けるのはこの画面だけ ―― 「本ごとの保存データの削除」「履歴の削除」が環境設定の
/// 「リセット」からしか開けないのと同じ扱い(ResetDataSettingsViewの型コメント参照)。
/// どれもウインドウを開くだけで、この画面では何も起きない。
///
/// ■ 2つのセクションに分ける理由
/// 出来上がるものが違う。上はJSONファイル1枚(このアプリだけが読み戻せる)、下は画像の入ったzip。
/// 上の書き出しには**コレクション表紙が含まれない**(画像はJSONに入れない)ので、その断りを
/// footerに書いて、下のセクションへ目を移せるようにしてある。
struct DataTransferSettingsView: View {
    private static let items: [SettingsWindowButtons.Item] = [
        .init(title: "Import Saved Data…", systemImage: "square.and.arrow.down", windowID: "libraryImport"),
        .init(title: "Export Saved Data…", systemImage: "square.and.arrow.up", windowID: "libraryExport"),
        .init(title: "Import Collection Covers…", systemImage: "square.and.arrow.down", windowID: "shelfCoverImport"),
        .init(title: "Export Collection Covers…", systemImage: "square.and.arrow.up", windowID: "shelfCoverExport"),
    ]

    var body: some View {
        SettingsPaneContainer {
            // ボタンは4つとも幅を揃える。
            Section {
                SettingsWindowButtons(items: Array(Self.items[..<2]), widthOf: Self.items)
            } header: {
                Text("Saved Data")
            } footer: {
                // 中身の列挙は書き出しウインドウの種類と同じ(QooLibraryExportFile)。以前のお気に入りは 2026-10-24 に機能ごと削除した
                // (2026-10-04 の監査 ST-15 ―― 以前は formatVersion 5 までの 5 つだけを挙げ、読書位置・スマートライブラリ・
                // ファイルブラウザ・環境設定・シークレットフォルダが抜けていた)。
                Text("Collections, bookmarks, page layout settings, metadata and its rules, reading positions, the smart library, the file browser’s favorite locations and Auto Rename rules, and your settings (including secret folders), as a single JSON file that only qooViewer can read back in. Collection covers are not included — use the section below for those.")
                    .secondaryNote()
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section {
                SettingsWindowButtons(items: Array(Self.items[2...]), widthOf: Self.items)
            } header: {
                Text("Collection Covers")
            } footer: {
                Text("One image per book, as a zip file named after each book. Only books whose collection cover is an image you chose are included. Reading one back matches each image to a book by its file name, and shows you the result before importing.")
                    .secondaryNote()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
