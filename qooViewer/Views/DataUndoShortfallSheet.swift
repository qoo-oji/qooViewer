import SwiftUI

/// 取り消し(⌘Z)・やり直し(⇧⌘Z)で戻せなかったものの一覧(2026-12-06、利用者の決定「戻せるものは戻し、戻せなかったものは理由と
/// 一緒に一覧で出す。シートでよい」)。
///
/// 戻せなかったものは、戻す側(`CollectionStore.restore` / `reapply`)が飛ばした分岐そのもの(`DataUndoShortfall.Reason`)。以前は
/// 1 つでも戻せれば黙って成功とし、戻せなかった本はどこにも出なかった(1 つも戻せなければ鳴らすだけ)。
///
/// 知らせるだけの面なので、ボタンは「OK」1 つ(表示言語で ―― docs/09「ダイアログとシートの作法」)。一覧の行は、見つからない本の
/// 一覧と同じ部品(`CollectionBookListRow`。利用者の指示「部品はなるべく共通化」)。
///
/// シートの中身はmacOSが不透明に描くので、すりガラス面の輪郭は要らない(CLAUDE.md参照)。
struct DataUndoShortfallSheet: View {
    let report: DataUndoStack.ShortfallReport

    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss

    private func reasonText(_ reason: DataUndoShortfall.Reason) -> String {
        switch reason {
        case .collectionGone:
            String(localized: "The collection no longer exists", language: locale)
        case .collectionSynced:
            report.isRedo
                ? String(localized: "The collection is synced with a folder, so it can’t be removed by hand", language: locale)
                : String(localized: "The collection is synced with a folder, so it can’t be added by hand", language: locale)
        case .groupGone:
            String(localized: "The collection group no longer exists", language: locale)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 題は 1 文(ダイアログの作法 ―― docs/09)。理由は行ごとに出るので、説明の文は置かない。
            Text(report.isRedo ? "These items couldn’t be redone." : "These items couldn’t be restored.")
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(report.shortfalls) { shortfall in
                        CollectionBookListRow(
                            title: shortfall.title, path: shortfall.path,
                            details: [shortfall.place, reasonText(shortfall.reason)]
                        )
                    }
                }
                .padding(8)
            }
            .collectionBookListBox(height: 180)

            HStack {
                Spacer(minLength: 0)
                Button {
                    dismiss()
                } label: {
                    Text(String(localized: "OK", language: locale)).frame(minWidth: 60)
                }
                .keyboardShortcut(.defaultAction)
                // Esc でも閉じる(2026-12-07、同定の外の点検表 ―― 読んで閉じるだけの一覧)。
                .background {
                    Button("") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                        .opacity(0)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(20)
        .frame(width: 480)
    }
}

extension View {
    /// この積み場所で戻せなかったものがあれば、このウインドウのシートで一覧を出す(本のウインドウは ContentView、道具のウインドウは
    /// `ownsDataUndoStack()` が付ける)。
    func dataUndoShortfallSheet(_ stack: DataUndoStack) -> some View {
        modifier(DataUndoShortfallPresenter(stack: stack))
    }
}

private struct DataUndoShortfallPresenter: ViewModifier {
    @Bindable var stack: DataUndoStack

    func body(content: Content) -> some View {
        content.sheet(item: $stack.shortfallReport) { report in
            DataUndoShortfallSheet(report: report)
        }
    }
}
