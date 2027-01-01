import SwiftUI

/// 履歴の 1 件の見た目(種類のアイコンと名前、形式のバッジ)。サイドパネルの「履歴」とホームの履歴の吹き出しが同じ行をそれぞれ書いていたのを
/// まとめた(2026-12-18。.claude/plans/duplicate-implementations-audit-2026-12-18.md の B29)。`entry.path`/`isDirectory` は
/// 控えてある値で、参照してもファイルには触れない(RecentFilesStore の型コメント)。
struct HistoryEntryLabel: View {
    let entry: RecentFilesStore.Entry
    /// 今の本の行か(アイコンを選択の強調の色にする)。
    var isCurrent = false

    var body: some View {
        HStack(spacing: 8) {
            SidePanelRowTitle(
                icon: entry.isDirectory ? "folder" : sidePanelFileIconName(fileName: entry.displayURL.lastPathComponent),
                title: entry.displayName, isCurrent: isCurrent)
            // バッジの地は薄く、面を文字と同じ色で塗ると字が沈むので、輪郭は名前と一緒に付ける
            // (サイドパネル。溝を敷く形では読めなかった。2026-12-30 実測)。
            FormatBadgeView(bookID: entry.path)
        }
    }
}

/// 履歴の 1 件の右クリックメニュー(開く・新しいタブ/ウインドウで開く・Finder/ファイルブラウザで表示・履歴から削除)。
///
/// 「開く」も「新規◯◯で開く」も、選ばれた時点で初めてブックマークを解決する(消えた本は履歴から取り除かれ、何も開かずに理由を
/// 知らせる)。行を描くたびに解決すると一覧全体でディスクを触ることになるため、必ず閉包の中で行うこと。
struct HistoryEntryMenuItems: View {
    let entry: RecentFilesStore.Entry
    let onOpen: () -> Void
    let onOpenIn: (BookOpenDestination) -> Void
    /// 場所を示す項目の前に呼ぶ(吹き出しを閉じる)。
    var beforeLeaving: () -> Void = {}

    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var recentFiles: RecentFilesStore
    @Environment(\.dataUndoStack) private var dataUndo

    var body: some View {
        BookOpenContextMenuItems(onOpen: onOpen, onOpenIn: onOpenIn)
        Divider()
        // 開くときと同じく今の場所を探して示す(2026-12-27。以前は記録したパスのままで、動かした本では何も起きなかった)。フォルダかどうかは
        // 控えてある値を渡す ―― 場所を読めない本は記録したパスで示すので、サンドボックスの中からは確かめられない。
        // ファイルでない本(渡された本)には示す場所が無い。
        RevealMenuItems(isEnabled: PlaceKey.pointsToFile(entry.path)) { [recentFiles, weak appState] reveal in
            beforeLeaving()
            recentFiles.resolveForOpening(entry, reportingTo: appState, replacesBook: false, purpose: .revealing) { url, _ in
                reveal(url, entry.isDirectory)
            }
        }
        Divider()
        // ユーザー要望: 「履歴をすべて消去」しかなく、見られたくない1件だけを消すことができなかった。消えるのは履歴の項目だけで、
        // ファイルの実体には触れない(文言でもそれを明示する)。「すべて消去」と違って確認のアラートは挟まない。対象が1件だけで、
        // 消えたことが一覧からすぐ分かり、⌘Z で戻せるため。
        Button("Remove from History", role: .destructive) {
            DataUndoStack.removeHistory([entry], in: recentFiles, recordingOn: dataUndo)
        }
    }
}
