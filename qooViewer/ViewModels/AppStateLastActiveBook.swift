import Foundation

/// 「前回開いていた本」(起動時に開き直す本。`LastActiveBookStore`)の読み書き(2026-12-08、保存データの読み書きの共通化の段 5g で
/// `ContentView` から取り出した ―― 台帳 C:U3:文脈・C:U27:E1 を、テストから入口を通して確かめるため。作業表
/// docs/plans/db-access-stage5-worktable-2026-12-08.md §7 の g12)。判定はそのまま。画面に残るのは、キーウインドウかを見ることと、
/// 確かめの間ホームではなくビューアの地を出すこと(`ContentView.awaitsInitialBook`)だけ。
///
/// `defaults` はアプリでは今のまま `.standard`(差し替えの口を組み立てへ通すのは段 7)。テストは自分の suite を渡す。
extension AppState {
    /// 起動時に一度だけ(最初のウインドウでだけ)、前回開いていた本を開き直す。開き直しを始めたら、その仕事を返す(画面はその間ビューアの
    /// 地を出し、終わったら戻す)。始めなければ nil。
    ///
    /// 「前回読んでいた本を開き直す」はシークレットウインドウでは行わない。記録を残さない
    /// ウインドウが、前回の読書内容を勝手に映し出すのでは意味が通らない(Chromeの
    /// シークレットウインドウが前回のセッションを復元しないのと同じ)。
    /// 「シークレットモードで起動」がONのときは、そもそも記録が増えないので実質何も
    /// 起きないが、モードをONにする前の記録が残っていることはありうるため明示的に弾く。
    ///
    /// 確かめ(ブックマークの解決・存在確認・指紋)はメインの外で、期限つき(2026-09-27、表示の切り替えの監査の 11。以前はメインで行い、
    /// 応答しないボリューム上の本だと起動が止まった)。中身は `LastActiveBookStore.resolveIfUnchanged`。
    func reopenLastActiveBookAtLaunch(
        opensLastBook: Bool, readingStates: ReadingStateStore, deadline: Duration, defaults: UserDefaults = .standard
    ) -> Task<Void, Never>? {
        guard opensLastBook, !isPrivateWindow, currentBook == nil,
              let recorded = LastActiveBookStore.recorded(defaults: defaults) else { return nil }
        // 利用者が頼んだのではない(起動時の動作)ので、開く意図は控えるだけで進めない ―― 確かめを待つ間に利用者が頼んだ本
        // (確かめを待っているものも)を捨てさせず、何か頼まれたらこちらが降りる(AppState.OpenIntent、2026-10-04 のレビューの R6-1)。
        let intent = openIntentWithoutClaiming()
        let fileRecords = fileRecords
        return Task { @MainActor in
            // 確かめの間(最長 2 秒)も読み込み中の札を出す(地だけが続かないように。2026-10-06 の応答性の点検 R2-8)。札の「中止」は
            // 開く意図を進めるので、下の照合で降りてホームを出す。
            let url = await self.waitingToOpen(intent: intent) {
                await LastActiveBookStore.resolveIfUnchanged(
                    recorded, fileRecords: fileRecords, readingStates: readingStates, deadline: deadline)
            }
            guard let url, self.currentBook == nil, self.loadingProgress == nil, self.isStillWanted(intent) else { return }
            self.open(url: url, intent: intent)
        }
    }

    /// 開いている本を「前回開いていた本」として記録する(本が替わったとき・ウインドウがキーになったとき)。本が無ければ記録を消す。
    ///
    /// シークレットウインドウで開いている本は「最後に開いていた本」として記録しない
    /// (クリアもしない。通常ウインドウの記録に干渉させないため)。
    /// その場限りの本(直接渡された画像から作った本)も同じ理由で記録しない。記録して
    /// しまうと、そのsourceURL(複数枚のときは先頭の1枚)が「最後に開いていた本」として残り、
    /// 次回起動時にその画像が勝手に開いてしまう(クリアもしない。直前まで開いていた
    /// 通常の本の記録を消さないため)。
    ///
    /// - Parameter opensLastBook: 「起動時に前回開いていた本を自動的に開く」。OFF のときは記録自体が使われないので書かない。
    /// - Parameter isConfirmedLegitimateWindow: 正当なウインドウと確かめたか(`ContentView.isConfirmedLegitimateWindow`。確認できていない間に
    ///   誤って記録をクリアしない)。
    /// - Parameter isKeyWindow: このウインドウがキーウインドウか(画面が見て渡す)。
    func recordLastActiveBook(
        opensLastBook: Bool, isConfirmedLegitimateWindow: Bool, isKeyWindow: Bool, defaults: UserDefaults = .standard
    ) {
        guard opensLastBook, !isPrivateWindow else { return }
        guard currentBook?.leavesNoRecord != true else { return }
        guard isConfirmedLegitimateWindow, isKeyWindow else { return }
        if let url = currentBook?.sourceURL {
            LastActiveBookStore.record(url: url, defaults: defaults)
        } else {
            LastActiveBookStore.clear(defaults: defaults)
        }
    }
}

// MARK: - 起動時の「見つからなくなった本をコレクションから外しますか」

extension AppState {
    /// 「見つからなくなった本をコレクションから外しますか」を起動時に1度だけ尋ねる
    /// (ユーザー要望 2026-09-10。既定OFFの設定。MissingBooksCleanupSheet参照)。尋ねる中身を `pendingMissingBookSweep` に入れる(画面が
    /// シートを出す)。2026-12-08、段 5g で `ContentView` から取り出した(台帳 C:U24:E3・B:E13:S9 の「見つからない本は消さずに尋ねる」を、
    /// テストから入口を通して確かめるため)。判定はそのまま。尋ねるかを決める仕事を返す(テストが待つ。画面は待たない)。
    ///
    /// **実体確認の完了を待ってから数える。** 起動直後のlocationByItemIDは空で、まだ確認できて
    /// いない本は「ある」として扱われる(cachedFileExistsの既定)ため、待たずに数えると
    /// 必ず0件になる。シークレットウインドウでは行わない ―― 削除はDBへの書き込みなので
    /// (AppState.isPrivateWindowのコメント参照)。
    @discardableResult
    func offerMissingBookSweepAtLaunch(preferences: AppPreferences, collectionStore: CollectionStore) -> Task<Void, Never>? {
        // ライブラリ機能がOFFなら尋ねない(存在確認そのものが走らない)。
        guard preferences.libraryFeatureEnabled, preferences.offersRemovingMissingCollectionBooks, !isPrivateWindow else { return nil }
        return Task { @MainActor in
            await collectionStore.settleExistenceRefresh()
            // 待っている間にライブラリ機能・この設定を OFF にされていたら尋ねない(2026-10-25 の機能の ON/OFF の監査。OFF にすると
            // 存在確認が取り消されて待ちが明け、OFF の後に削除のシートを出していた)。
            guard preferences.libraryFeatureEnabled, preferences.offersRemovingMissingCollectionBooks else { return }
            let sweep = collectionStore.missingBookSweep()
            guard !sweep.isEmpty else { return }
            self.pendingMissingBookSweep = sweep
        }
    }
}
