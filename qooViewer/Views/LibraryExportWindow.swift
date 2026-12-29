import SwiftUI
import SwiftData
import AppKit
import UniformTypeIdentifiers

/// 設計コンセプト6.2節: エクスポート用の独立ウインドウ。ブックマーク・ページ
/// レイアウト設定などのうち書き出す種類をチェックボックスで選び、NSSavePanelで保存先を選ぶ。
/// 「ブックマーク・レイアウトの編集」ウインドウと同じく、本を今開いているかどうかに関わらず
/// メニューバーの「ファイル」メニューからいつでも開ける独立ウインドウとして実装している。
struct LibraryExportWindow: View {
    let stores: LibraryImportExportService.Stores
    @EnvironmentObject private var preferences: AppPreferences

    /// 書き出す種類。アプリ全体の設定を置き換える種類は、既定では外しておく(バックアップとして丸ごと取っておくときは「すべて」で入れる)。
    @State private var selection = Set(LibraryImportExportService.Category.allCases.filter { !$0.replacesAppSettings })
    @State private var isExporting = false
    @State private var resultMessage: String?
    @State private var didSucceed = false
    /// ユーザー要望: ファイルが見つからなかった本のパスを、カテゴリ(ブックマーク/
    /// レイアウト)をまたいで重複なく1つのリストにまとめてウインドウ下部に表示したい。
    /// 以前は「N冊はファイルが見つからなかったためスキップしました」という件数だけの文言
    /// だった(LibraryImportExportService.ExportResult.allSkippedFilePaths参照)。
    @State private var skippedFilePaths: [String] = []

    var body: some View {
        SavedDataTransferForm(
            width: 440,
            runningMessage: isExporting ? "Exporting saved data… It continues even if you close this window." : nil,
            title: "Export Saved Data", isDisabled: selection.isEmpty, action: {
                let locale = preferences.effectiveLocale
                let panel = ChoosingPanel.save(
                    [.json],
                    name: locale.text("qooViewer Library.json"),
                    message: locale.text("Choose where to save the exported JSON file.")
                )
                WindowSheet.beginChoosing(panel, startingAt: .libraryIO) { url in
                    isExporting = true
                    resultMessage = nil
                    skippedFilePaths = []
                    // ⌘Q の確認のために数える(RunningWorkRegistry)。
                    let work = RunningWorkRegistry.forCurrentProcess?.begin()
                    Task {
                        defer { work?.end() }
                        let (file, result) = await LibraryImportExportService.buildExportFile(
                            selection: selection, stores: stores
                        )
                        do {
                            // 符号化はここ(メイン。JSON の型の `Codable` はメインに分離されている)、書き込みは FileSystem の上で(保存先が応答しない共有でも
                            // メインを止めない。2026-10-05 の効率の監査 A4)。`FileItems.place` で置く(計画 fs-commonization の表 2 の 14 ――
                            // 以前は選んだ場所へ直に書き、置いたことを知らせなかった)。
                            // - Parameter fileItems: 置く窓口(アプリは `.shared`。テストは自前のもの)。
                            let fileItems: FileItems = .shared
                            let encoder = JSONEncoder()
                            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                            let data = try encoder.encode(file)
                            try await fileItems.place(data, at: url)
                            didSucceed = true
                            resultMessage = locale.text("Export complete.")
                            skippedFilePaths = result.allSkippedFilePaths
                        } catch {
                            didSucceed = false
                            resultMessage = locale.text("Export failed: %@", error.localizedDescription)
                        }
                        isExporting = false
                    }
                }
            }
        ) {
            Section {
                ForEach(LibraryImportExportService.Category.allCases, id: \.self) { category in
                    Toggle(category.titleKey, isOn: $selection[contains: category])
                }
                // 「すべて」: バックアップとして取っておく使い方(利用者の運用 2026-09-23: この JSON とコレクション表紙の組で環境を
                // 戻す)では、チェックを毎回入れ直すことになるため。
                Button("Select All") { selection = Set(LibraryImportExportService.Category.allCases) }
                    .disabled(selection.count == LibraryImportExportService.Category.allCases.count)
            } footer: {
                Text("Together with the collection covers, a file that includes everything restores this Mac's setup, apart from folder access permissions. This creates a single JSON file that only qooViewer can read back in. ComicInfo.xml is not supported.")
                    .secondaryNote()
            }

            if let resultMessage {
                Section {
                    ResultLabel(message: resultMessage, didSucceed: didSucceed).font(.caption)
                }
            }

            // ユーザー要望: 「N冊はファイルが見つからなかったためスキップしました」という
            // 件数だけの文言を廃止し、代わりに見つからなかったファイルの実際のパスを
            // 一覧表示する(カテゴリをまたいで重複があれば1回だけ表示)。
            if !skippedFilePaths.isEmpty {
                Section {
                    Text("The following files were skipped because they couldn't be found")
                        .secondaryNote()
                    ForEach(skippedFilePaths, id: \.self) { path in
                        TruncatedText(path)
                            .secondaryNote()
                    }
                }
            }
        }
        // 閉じたら結果を捨てる(`Window` シーンは閉じても @State が残る)。選んだ種類は残す。書き出しの途中で閉じた回の結果(失敗・飛ばした本)は
        // まだ見せていないので残し、次に開いたときに見せる(2026-12-28 のレビュー ―― 開いたときにも捨てていて、一度も見えなかった)。
        .auxiliaryWindowPresence { isPresented in
            guard !isPresented, !isExporting else { return }
            resultMessage = nil
            skippedFilePaths = []
        }
    }
}

/// 保存データの書き出し・読み込みのウインドウの器(中身のフォームと、下のボタンの行)。
///
/// ユーザー要望: 実行のボタンをウインドウ右下に、その左に「キャンセル」ボタンを置き、EPUB出力ウインドウの
/// 「EPUB出力を開始」ボタンと同じアクセントカラー(既定ボタン=.keyboardShortcut(.defaultAction))にする。
struct SavedDataTransferForm<Content: View>: View {
    let width: CGFloat
    /// 実行中に出す説明。nil なら実行していない。
    let runningMessage: LocalizedStringKey?
    let title: LocalizedStringKey
    let isDisabled: Bool
    let action: () -> Void
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Form { content }
            // ユーザー報告: 素のForm(既定スタイル)に変更したところ、トグルがスイッチ状の
            // .formStyle(.grouped)の見た目(チェックボックス状の既定スタイルではなく)から
            // 変わってしまった、との指摘を受け、.formStyle(.grouped)に戻した。
            // 中身とボタン行の間の大きな空白の原因は、.formStyle(.grouped)がList相当の実装で、
            // 既定では親(このVStack)が与える高さをそのまま引き受けようとするため
            // (中身が少なくても、与えられた高さ分だけ余白を残して伸びる)。
            // .fixedSize(horizontal: false, vertical: true)を付けて「縦方向は中身の実サイズを
            // 使う」よう明示することで、見た目(グループ化されたトグル)を変えずにこの余白だけを
            // 無くす。
            //
            // ユーザー報告(左右の余白): .formStyle(.grouped)は内容を最大600ptまでの幅で
            // 中央寄せする仕様がある。ウインドウ自体の幅が.frame(minWidth:)で指定した最小幅
            // より広く開かれると、その余った幅がそのまま左右の余白として見えてしまう
            // (パディングの問題ではなく、ウインドウの既定幅がFormの実際に必要な幅より広い、
            // という指摘の通り)。.windowResizability(.contentSize)はコンテンツの「idealSize」を
            // 見てウインドウの既定サイズを決めるため、idealWidth/maxWidthを明示してForm自身が
            // 「本当はこの程度の幅で十分」と申告するようにし、ウインドウが不必要に広く開かない
            // ようにした。
            //
            // ユーザー報告(不要なスクロールバー): .formStyle(.grouped)はList相当の実装のため、
            // スクロールの必要が無い(中身が全部収まっている)場合でもスクロールバーの表示領域を
            // 予約してしまうことがある。.scrollIndicators(.hidden)で明示的に非表示にする
            // (.fixedSize(vertical: true)により実際にスクロールが発生することは無いため、
            // 隠しても操作性への影響は無い)。
                .formStyle(.grouped)
                .fixedSize(horizontal: false, vertical: true)
                .scrollIndicators(.hidden)
            Divider()
            HStack {
                Spacer()
                if let runningMessage {
                    DelayedProgressIndicator(controlSize: .small)
                    // 実行中は止められない(読み込みは途中で切ると保存データが半分だけ書き換わる)。以前は「キャンセル」が押せて、
                    // 窓を閉じるだけで処理は最後まで続いていた(2026-10-04 の監査 TW-12)。淡色にして、閉じても続くことを言葉で示す。
                    Text(runningMessage)
                        .secondaryNote()
                }
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(runningMessage != nil)
                Button(title, action: action)
                    .disabled(isDisabled || runningMessage != nil)
                    .keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(minWidth: width, idealWidth: width, maxWidth: width + 80)
    }
}
