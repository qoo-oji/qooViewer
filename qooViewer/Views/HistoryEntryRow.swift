import SwiftUI

/// 履歴の 1 件の見た目(種類のアイコンと名前)。サイドパネルの「履歴」とホームの履歴の吹き出しが同じ行をそれぞれ書いていたのを
/// まとめた(2026-12-18。docs/plans/duplicate-implementations-audit-2026-12-18.md の B29)。`entry.path`/`isDirectory` は
/// 控えてある値で、参照してもファイルには触れない(RecentFilesStore の型コメント)。
struct HistoryEntryLabel: View {
    let entry: RecentFilesStore.Entry
    /// 今の本の行か(アイコンを選択の強調の色にする)。
    var isCurrent = false
    /// 形式のバッジを右端に出すか(吹き出し)。
    var showsFormatBadge = false

    var body: some View {
        HStack(spacing: 8) {
            Image(
                systemName: entry.isDirectory
                    ? "folder"
                    : sidePanelFileIconName(fileName: entry.displayURL.lastPathComponent)
            )
            .frame(width: 16)
            .selectionEmphasisForeground(isCurrent, otherwise: .secondary)
            Text(entry.displayName)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            if showsFormatBadge { FormatBadgeView(bookID: entry.path) }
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
    /// 画面を移る項目(ファイルブラウザで表示)の前に呼ぶ(吹き出しを閉じる)。
    var beforeLeaving: () -> Void = {}

    @EnvironmentObject private var recentFiles: RecentFilesStore
    @Environment(\.dataUndoStack) private var dataUndo
    @Environment(\.revealInFileBrowser) private var revealInFileBrowser

    var body: some View {
        BookOpenContextMenuItems(onOpen: onOpen, onOpenIn: onOpenIn)
        Divider()
        // entry.displayURLはセキュリティスコープの付いていない表示専用のURLなので、フォルダかどうかを**控えてある値から渡す**。
        // 渡さないとFinderReveal側の存在確認がサンドボックスに阻まれて失敗し、何も起きない(FinderReveal.reveal(_:isDirectory:))。
        // Finderへ場所を見せるよう頼むこと自体には、このアプリのアクセス権は要らない。
        Button("Show in Finder") {
            FinderReveal.reveal(entry.displayURL, isDirectory: entry.isDirectory)
        }
        // 同じ理由でフォルダかどうかは控えてある値を渡す。一覧を読むのはファイルブラウザ側で、そのフォルダに許可が無ければ
        // 「アクセスを許可…」が出る。環境設定「ファイルブラウザを有効にする」がOFFの間は出さない(RevealInFileBrowserAction.isFeatureEnabled)。
        if revealInFileBrowser.isFeatureEnabled, revealInFileBrowser.isAvailable {
            Button("Show in File Browser") {
                beforeLeaving()
                revealInFileBrowser(entry.displayURL, isDirectory: entry.isDirectory)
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
