import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// EPUB / PDF / CBZ の各出力ウインドウが共有する部品。
///
/// 元々はEpubExportWindow内のprivateな型としてだけ存在し、PDF出力ウインドウを足す際に
/// 「PDF」を頭に付けた同じ実装がもう1組コピーされていた。CBZ出力ウインドウで3組目に
/// なるため、形式に依存しないものをここへ集約した(ViewModel側をBookExportViewModelへ
/// 集約したのと同じ理由)。

/// 出力ウインドウの各列(ファイル名・タイトル・著者名)の幅を、ウインドウを開いた時点の
/// 一覧の内容に応じて自動調整するための計算ロジック(ユーザー要望: 各列に表示する文字列の
/// 長さに応じて、ウインドウ幅と各列の幅を自動調整してほしい)。SidebarWidthEstimatorと
/// 同じ考え方・同じ実装パターン(NSStringのサイズ計測を使う)。
enum ExportColumnWidthEstimator {
    /// テキスト自体の幅以外に、列の左右パディングなどでおおよそ必要になる余白。
    private static let baseChrome: CGFloat = 20

    /// 保存データの削除ウインドウ(本ごと・履歴)のパス列。下限と自動調整の上限、形式バッジ(・アイコン)ぶんの余白は 2 つで同じ
    /// (2026-12-18 に写しをまとめた。B25)。
    static let pathColumnMin: CGFloat = 220
    static let pathColumnMax: CGFloat = 620

    static func pathColumnWidth(for paths: [String]) -> CGFloat {
        idealWidth(for: paths, minWidth: pathColumnMin, maxWidth: pathColumnMax, extraChrome: 44)
    }

    /// - Parameters:
    ///   - texts: この列に実際に表示されるテキストの一覧。
    ///   - extraChrome: baseChromeに加えて確保しておきたい余白(例: フォーマットバッジの分)。
    static func idealWidth(
        for texts: [String], minWidth: CGFloat, maxWidth: CGFloat, extraChrome: CGFloat = 0
    ) -> CGFloat {
        idealWidth(
            for: texts.map { (text: $0, extraChrome: extraChrome) },
            minWidth: minWidth, maxWidth: maxWidth
        )
    }

    /// 行ごとに必要な余白が違う場合用。行末に付く形式バッジ(FormatBadgeView)のように、
    /// 添え物の幅が項目ごとに変わるときは、一律の値で見積もると「7Z」に合わせて足りなく
    /// なるか「フォルダ」に合わせて広すぎるかのどちらかになるため、項目ごとに渡す。
    ///
    /// - Parameter items: (テキスト, その行だけに必要な追加の余白)の一覧。
    static func idealWidth(
        for items: [(text: String, extraChrome: CGFloat)], minWidth: CGFloat, maxWidth: CGFloat
    ) -> CGFloat {
        guard !items.isEmpty else { return minWidth }
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let widest = items.map { item -> CGFloat in
            (item.text as NSString).size(withAttributes: [.font: font]).width + item.extraChrome
        }.max() ?? 0
        return min(maxWidth, max(minWidth, (widest + baseChrome).rounded(.up)))
    }
}

/// 書き出し中の進捗シート。
///
/// 同名ファイルの確認は、ファイルブラウザのコピーと同じく **Finder の操作ウインドウの行**で尋ねる(2026-10-24、ユーザー決定。
/// 以前はこのシートの上のアラートで「スキップ / 以降すべてスキップ / 上書き / 以降すべて上書き」の 4 つを並べ、本が 1 冊でも
/// 「以降すべて」が出ていた)。ボタンは「スキップ / 中止 / 置き換える」、後に本が残っているときだけ「すべてに適用」。
struct ExportProgressSheet: View {
    @Environment(\.locale) private var locale
    @ObservedObject var viewModel: BookExportViewModel
    /// 「EPUBファイルをエクスポート中…」など、形式ごとの見出し。
    let progressTitle: LocalizedStringKey
    /// 書き出すファイルの拡張子(同名の確認の文と行のアイコンに使う)。
    let fileExtension: String

    var body: some View {
        VStack(spacing: 16) {
            Text(progressTitle)
                .font(.headline)
            ProgressView(
                value: Double(viewModel.completedCount), total: Double(max(viewModel.totalCount, 1))
            )
            .frame(width: 320)
            Text(viewModel.currentBookDisplayName ?? "")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(viewModel.currentBookDisplayName ?? "")
                .frame(width: 320)
            Text(
                String(format: String(localized: "%d of %d", language: locale), viewModel.completedCount, viewModel.totalCount)
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            // 押したら見た目でも分かるようにする(2026-10-04 の監査 TW-4。以前は押しても何も変わらず、いま書いている本は
            // 最後まで書かれていた)。止まるのはいま書いているページの次。
            if viewModel.wasCancelled {
                Text("Cancelling…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button("Cancel") {
                viewModel.cancel()
            }
            .keyboardShortcut(.cancelAction)
            .disabled(viewModel.wasCancelled)
        }
        .padding(32)
        .frame(minWidth: 380, minHeight: 220)
        // 待ちが変わったら(答えた・中止した)前の行は片付く(`FileOperationPromptCenter.ask` は取り消されると「中止」で答える)。
        .task(id: viewModel.pendingOverwriteBookDisplayName) {
            guard let displayName = viewModel.pendingOverwriteBookDisplayName else { return }
            await askOverwrite(displayName)
        }
    }

    private func askOverwrite(_ displayName: String) async {
        let fileName = displayName + "." + fileExtension
        let skip = String(localized: "Skip", language: locale)
        let stop = String(localized: "Stop", language: locale)
        let replace = String(localized: "Replace", language: locale)
        let hasMore = viewModel.totalCount - viewModel.completedCount > 1
        let icon = UTType(filenameExtension: fileExtension).map { NSWorkspace.shared.icon(for: $0) } ?? NSWorkspace.shared.icon(for: .data)
        // 持ち主は書き出しのシートを出しているウインドウ(シートそのものではない ―― シートは書き終えると閉じる)。
        let owner = NSApp.keyWindow.map { $0.sheetParent ?? $0 }
        let answer = await FileOperationPromptCenter.shared.ask(FileOperationPrompt(
            icon: icon,
            message: String(
                format: String(localized: "An item named “%@” already exists in this location. Do you want to replace it with the one you’re exporting?", language: locale),
                fileName
            ),
            buttons: [skip, stop, replace],
            checkboxTitle: hasMore ? String(localized: "Apply to All", language: locale) : nil,
            answerWhenOwnerCloses: 1,
            windowTitle: String(localized: "Export", language: locale)
        ), owner: owner)
        guard viewModel.pendingOverwriteBookDisplayName == displayName else { return }
        switch answer.button {
        case 0: viewModel.resolveOverwrite(.skip, applyToRemaining: answer.checkboxIsOn)
        case 2: viewModel.resolveOverwrite(.overwrite, applyToRemaining: answer.checkboxIsOn)
        default: viewModel.cancel()
        }
    }
}

/// 書き出し完了後の結果シート。成功件数と、失敗した本の一覧(理由つき)を表示する。
/// 形式による差が無いため、そのまま3つのウインドウで共有する。
struct ExportResultSheet: View {
    @Environment(\.locale) private var locale
    @ObservedObject var viewModel: BookExportViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 取り消したときは「完了」と言わない(TW-4)。数は取り消す前に書き終えた本。
            Text(viewModel.wasCancelled ? LocalizedStringKey("Export Cancelled") : LocalizedStringKey("Export Complete"))
                .font(.headline)
            Text(
                String(
                    format: String(localized: "%d of %d book(s) exported successfully.", language: locale),
                    viewModel.successCount, viewModel.totalCount
                )
            )
            if !viewModel.failures.isEmpty {
                Text("Failed:")
                    .font(.subheadline)
                    .padding(.top, 4)
                List(viewModel.failures) { failure in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(failure.displayName)
                            .font(.callout)
                        Text(failure.message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: 120)
            }
            HStack {
                Spacer()
                Button("OK") {
                    viewModel.acknowledgeFinish()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(minWidth: 420, minHeight: viewModel.failures.isEmpty ? 160 : 320)
    }
}

// MARK: - 形式ごとの書き出しオプション

/// EPUB / PDF / CBZ それぞれの書き出しオプション(チェックボックス群)。
///
/// 元は各書き出しウインドウの中のprivateな型として3つ別々に置いてあった。ビューアの
/// 右クリックから1冊だけ書き出すシート(`OpenBookExportSheet`)でも**同じ項目を同じ並びで**
/// 出す必要が生まれたため、ここへ集約した(3か所で内容を揃える、というこのリポジトリの
/// 既定の作法。`PageContextMenuItems`のコメント参照)。
///
/// 受け取るのは基底クラスの`BookExportViewModel`。CBZ固有の項目だけは、その場で
/// `CbzExportViewModel`へ降ろして観測し直す(同じインスタンスなので、どちらで観測しても
/// 変更通知は届く)。
struct BookExportFormatOptions: View {
    let format: BookExportFormat
    @ObservedObject var viewModel: BookExportViewModel

    var body: some View {
        // どの項目を出すかはBookExportFormatが決める(環境設定「レイアウト」の既定値の行と
        // 同じ判断を2か所に書かないため。BookExportFormat.supportsImageRenumbering参照)。
        if format == .cbz {
            Toggle("Renumber Image Files Sequentially", isOn: $viewModel.renumberImagesSequentially)
                // CBZには読み順を表すメタデータが無く、ファイル名の並び順だけが順序を決めるため、
                // OFFにするとページの並べ替え・除外が他アプリで再現されないことがある
                // (この補足はCBZにしか当てはまらないので、EPUBの同じ項目には付けない)。
                .help("CBZ files have no page-order metadata, so readers sort by file name. Turn this off only if you want to keep the original file names.")
        } else if format.supportsImageRenumbering {
            Toggle("Renumber Image Files Sequentially", isOn: $viewModel.renumberImagesSequentially)
        }
        Toggle("Include Excluded Pages", isOn: $viewModel.includeExcludedPages)
        if format.supportsComicInfoVolumeElement, let cbz = viewModel as? CbzExportViewModel {
            CbzVolumeElementToggle(viewModel: cbz)
        }
    }
}

/// CBZ固有の1項目。`writesVolumeElement`は`CbzExportViewModel`にしかないため、双方向の
/// Bindingを作るにはその型として観測している必要がある。
private struct CbzVolumeElementToggle: View {
    @ObservedObject var viewModel: CbzExportViewModel

    var body: some View {
        Toggle("Also Write the Volume Number to ComicInfo\u{2019}s Volume Element", isOn: $viewModel.writesVolumeElement)
            .help("Kavita reads Volume as the volume number, but Komga appends it to the series name, which can split a series into one series per volume.")
    }
}

// MARK: - 保存先フォルダの表示

/// 「いま保存先になっているフォルダ」を1行で見せる部品。
///
/// ■ なぜフォルダ名だけではいけないのか(ユーザー報告)
/// 以前はフォルダ名(`lastPathComponent`)だけを出していた。書き出し先を形式名で分けて
/// 管理している人 ―― `.../蔵書/EPUB`、`.../蔵書/CBZ` のような作り ―― では、
/// 「保存先: EPUB」と出ることになり、**保存先ではなく書き出す形式が表示されているように
/// 読めてしまう**。実際に表示していたのは正しいフォルダ名だったが、
/// 名前だけでは「場所」だと伝わらない、という指摘。
///
/// フォルダのアイコンとパス全体を出して、場所であることを形からも文字からも示す。
/// 見せ方は環境設定「フォルダのアクセス権」の一覧(名前の下にパスを添える)と同じ考え方で、
/// あちらと違ってこの行はラベルとボタンに挟まれた1行なので、パスだけを中央省略で出す。
struct ExportDestinationLabel: View {
    /// 保存先のパス。まだ決まっていなければnil。
    let path: String?

    var body: some View {
        if let path {
            HStack(spacing: 4) {
                Image(systemName: "folder")
                    .foregroundStyle(.secondary)
                Text(path)
                    .lineLimit(1)
                    // 末尾(=フォルダ名そのもの)は最後まで残したいので、省略は真ん中で行う。
                    .truncationMode(.middle)
            }
            // 省略されて読めない場合のために、全体を吹き出しでも出す。
            .help(path)
        } else {
            Text("Not Set")
                .foregroundStyle(.secondary)
        }
    }
}
