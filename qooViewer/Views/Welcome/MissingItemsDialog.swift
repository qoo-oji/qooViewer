import SwiftUI

/// メニューバーの「ホーム」▸「見つからない項目…」の一覧(2026-12-06、計画の段 4。仕様 §7)。起動時の「見つからない本を外しますか」と
/// 同期の確認を 1 つに並べ、同じ部品(`MissingBooksCleanupSheet`)で出す。行の「場所を指定…」で付け替え、チェックした本を外す。
///
/// **`WelcomeView` の背景に置く**(`CollectionGroupDialogs` と同じ理由: ファイルブラウザ・スマートライブラリを出している間もメニューが届く。
/// 同じビューに `.sheet` を 2 つ付けないため、別のビュー)。一覧は押した時点の判定の答えから作る(裏から勝手には開かない)。
struct MissingItemsDialog: View {
    @EnvironmentObject private var collectionStore: CollectionStore
    /// 見つからないフォルダの設定(段 5。一覧の「見つからないフォルダの設定」の節)。
    @EnvironmentObject private var missingFolders: MissingFolderSettings
    @Environment(\.dataUndoStack) private var dataUndo
    @Environment(\.locale) private var locale
    @ObservedObject var state: WelcomeLibraryState
    /// 編集操作を許すか(シークレットウインドウでは false。メニューも淡色 ―― HomeMenuState.canShowMissingItems)。
    let allowsEditing: Bool

    @State private var sweep: CollectionStore.MissingBookSweep?

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .sheet(item: $sweep) { sweep in
                MissingBooksCleanupSheet(
                    sweep: sweep,
                    // 閉包は積み場所と状態を弱く掴む(シートの部品が閉じた後も最後の閉包を持つことがある ―― CollectionDetailView の
                    // 同期の一覧と同じ)。
                    onRemove: { [collectionStore, weak undo = dataUndo, weak home = state] books, collections in
                        // 押した時点でも機能が ON か(シートを出している間に OFF にされた)。
                        guard home?.isLibraryFeatureEnabled == true else { return UserFeedback.beep() }
                        // 開いているコレクションを削除するなら、先に一覧へ戻す(CollectionDetailView の同期の一覧と同じ順番)。
                        let deleting = collectionStore.missingBookSweepPlan(sweep, books: [], collections: collections)
                            .collections.map(\.id)
                        if let opened = home?.openedCollectionID, deleting.contains(opened) { home?.leaveCollection() }
                        DataUndoStack.applyMissingBookSweep(
                            sweep, books: books, collections: collections, in: collectionStore, recordingOn: undo)
                    },
                    onCancel: {},
                    onLocate: { [collectionStore, weak undo = dataUndo, locale] book in
                        await FileLocating(
                            fileRecords: collectionStore.fileRecords, collectionStore: collectionStore, undo: undo, locale: locale
                        ).locate(bookID: book.path, name: book.title).relocatedFromPaths
                    },
                    onLocateFolder: { [collectionStore, locale] folder in
                        await FileLocating(
                            fileRecords: collectionStore.fileRecords, collectionStore: nil, undo: nil, locale: locale
                        ).locate(bookID: folder.path, name: (folder.path as NSString).lastPathComponent).isRelocated
                    }
                )
            }
            // コレクションの機能を OFF にしたら、コレクションの分が並んだ一覧は下ろす(CollectionGroupDialogs と同じ)。
            .onChange(of: state.isLibraryFeatureEnabled) { _, isEnabled in
                if !isEnabled, sweep?.hasRemovableItems == true { sweep = nil }
            }
            .onChange(of: state.menuRequest) { _, _ in
                guard state.takeMenuRequest(where: { $0 == .showMissingItems }) != nil else { return }
                // 頼まれたのに出せないときは鳴らす(メニューが古い写しで押せた場合)。
                guard allowsEditing else { return UserFeedback.beep() }
                // コレクションの分は機能が ON のときだけ(OFF の間はコレクションの行を読まない ―― applyLibraryFeature の決まり)。
                // フォルダの設定は ON の機能のものだけが並ぶ(MissingFolderSettings)。
                var next = state.isLibraryFeatureEnabled ? collectionStore.homeMenuReviewSweep() : .init()
                next.missingFolders = missingFolders.entries
                guard !next.isEmpty else { return UserFeedback.beep() }
                sweep = next
            }
    }
}
