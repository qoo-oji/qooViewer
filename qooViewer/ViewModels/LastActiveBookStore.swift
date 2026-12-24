import Foundation

/// 「起動時に前回開いていた本を自動的に開く」設定のために、直前にアクティブだった
/// ウインドウ/タブが表示していた本のURLを記録しておく仕組み。
///
/// すべてのウインドウ・タブを復元するわけではなく、終了時にアクティブだった1つの本だけを
/// 対象にする。そのため、キーウインドウになった/本を切り替えた、といったタイミングの
/// たびに記録を更新しておき、「最後にアクティブだった状態」が常にここに反映されるようにする
/// (ContentView.swiftのobserveWindowBecameKey/onChange(of: appState.currentBook)参照)。
/// アプリの終了時に何か特別な処理をする必要はない(終了時点で最後に記録された内容が
/// そのまま使われる)。
///
/// サンドボックス環境では単なるファイルパスの文字列を保存しても、次回アプリを起動したときに
/// そのURLへアクセスする権限がない。そのため、RecentFilesStoreと同じく
/// 「セキュリティスコープ付きブックマーク」(bookmarkData)を持つ。**ブックマークは項目の記録(窓口 C の `ItemRecords`、札
/// `.lastBook`)に置き、UserDefaults にはパスだけを書く**(2026-12-13。以前はブックマークだけを UserDefaults に持っていた ――
/// 同じ本の手がかりを機能ごとに持たない。.claude/plans/identity-complete-plan-2026-12-13.md)。
///
/// 関数が受け取る`defaults`は**テストのための口**で、既定はこれまでどおり`.standard`
/// (LastUsedFolderMemory.init(defaults:)と同じ作法)。テストは実物のアプリと同じコンテナで
/// 走るため、利用者の「前回開いていた本」を書き換えてはいけない。
enum LastActiveBookStore {
    /// 記録した本のパス(記録 ―― `ItemRecords` ―― の鍵)。
    private nonisolated static let pathDefaultsKey = "qooViewer.lastActiveBookPath"
    /// 2026-12-13 まで使っていたブックマークの置き場所。移行の元として読むだけ(次に記録したときに消す)。
    private nonisolated static let legacyDefaultsKey = "qooViewer.lastActiveBookBookmark"

    /// アクティブなウインドウ/タブが表示している本が変わったとき、またはそのウインドウが
    /// キーウインドウになったときに呼ぶ。
    ///
    /// **ブックマークはメインの外で作る**(2026-09-27、表示の切り替えの監査の 11)。本を替えるたび・ウインドウを切り替えるたびに
    /// 呼ばれ、以前はここでメインのままセキュリティスコープ付きブックマークを作っていた(ボリュームへの問い合わせ。遅い・眠っている
    /// ボリュームの本では目に見えて止まる)。書き込みは作り終えた時点で、**まだ最後の記録・消去だったときだけ**行う
    /// (`recordGenerations`)―― 続けて別の本を記録した・ホームへ戻って消した後に、先の記録が遅れて届いて上書きしないように。
    /// 呼び出し側は待たない(戻り値はテストが終わりを待つためのもの)。
    ///
    /// **いま記録してある本と同じなら作り直さない**(2026-10-05 の効率の監査 C9)。ウインドウを切り替えるたびに呼ばれるので、以前は
    /// 同じ本でも毎回ブックマークを作り(ネットワーク上の本なら往復)、UserDefaults へ書いていた。「記録してある」は、この起動の中で
    /// 書き終えた記録だけ(`lastRecorded`)で、パスに加えてファイルそのもの(`FileNodeIdentifier`)も同じときだけ。パスだけで
    /// 見ると、開いている間に同じパスへ置き換えられた本(Finder の「置き換える」・ダウンロードし直し)で古い記録が残り、ブックマークが
    /// ゴミ箱へ入った前のファイルを指したまま、次の起動で開き直せなかった(2026-10-05 のコードレビュー)。確かめの stat もメインの外。
    @discardableResult
    /// - Parameter recording: `.discarded`(シークレットウインドウ・記録を残さない本・シークレットフォルダの本)なら何もしない
    ///   (記録もクリアもしない ―― 通常のウインドウの記録に干渉させない。以前は呼ぶ側の ContentView が 2 つの guard で止めていた)。
    static func record(
        url: URL, records: ItemRecords, recording: Recording, defaults: SavedSettings = .app
    ) -> Task<Void, Never> {
        guard recording == .kept else { return Task {} }
        let key = defaults
        // 記録がまだ残っているかも見る(保存先の中身が外で消された ―― テストの保存先が作り直された ―― ときは書き直す)。
        let recorded = (defaults.value(forKey: pathDefaultsKey) as String?) != nil ? lastRecorded[key] : nil
        recordGenerations[key, default: 0] &+= 1
        let generation = recordGenerations[key]
        return Task { @MainActor in
            if let recorded, recorded.path == url.path {
                let node = await FileSystem.run { access in FileNodeIdentifier.current(for: url, access: access) }
                if node != nil, node == recorded.node { return }
            }
            // 手がかりは記録の共通の手順で作る(`BookRowAnchors.probeRequiringBookmark`。作れなければ記録しない ―― 以前どおり)。
            let made = await FileSystem.run { access in try? BookRowAnchors.probeRequiringBookmark(url, access: access) }
            guard let made, made.bookmarkData != nil, generation == recordGenerations[key] else { return }
            // いま作ったブックマークがいちばん新しいので、記録のものを置き換える(`ItemRecords.register`)。
            records.register(url.path, anchors: made, owner: .lastBook, recording: recording)
            defaults.set(url.path, forKey: pathDefaultsKey)
            defaults.remove(forKey: legacyDefaultsKey)
            lastRecorded[key] = (url.path, made.fileNodeIdentifier)
        }
    }

    /// この起動の中で書き終えた記録の本のパスとファイル(`record` のコメント)。保存先ごと。
    private static var lastRecorded: [SavedSettings: (path: String, node: FileNodeIdentifier?)] = [:]

    /// 記録・消去の世代(`record` のコメント)。後から呼ばれたものが勝つ。保存先ごとに数える(テストは保存先を分けて並行に走る。
    /// 別の保存先への記録で自分の記録が捨てられないように)。
    private static var recordGenerations: [SavedSettings: Int] = [:]

    /// アクティブなウインドウ/タブが「何も本を開いていない状態(ウェルカム画面)」になった
    /// ときに呼ぶ。記録をクリアすることで、次回起動時に誤って本を復元してしまわないようにする
    /// (終了時にウェルカム画面を見ていたなら、次回もウェルカム画面から始まるのが正しい)。
    static func clear(defaults: SavedSettings = .app) {
        // 作っている最中の記録があっても、届いたときに書かせない(`record` のコメント)。
        recordGenerations[defaults, default: 0] &+= 1
        lastRecorded[defaults] = nil
        defaults.remove(forKey: pathDefaultsKey)
        defaults.remove(forKey: legacyDefaultsKey)
    }

    /// 記録そのもの(ブックマークのデータ。記録 ―― `ItemRecords` ―― から 1 回の問い合わせで引く)。起動時の確かめは、これを
    /// メインで先に読んでから解決だけをメインの外で行う ―― 確かめている間にウインドウがキーになると、本を開いていない状態として
    /// 記録が消される(`clear`)ため。2026-12-13 より前の記録(パスが無くブックマークだけ)は、次に記録するまでそちらを返す。
    static func recordedBookmarkData(records: ItemRecords, defaults: SavedSettings = .app) -> Data? {
        guard let path = recordedPath(defaults: defaults) else { return (defaults.value(forKey: legacyDefaultsKey) as Data?) }
        return records.anchorsNow(for: [path])[path]?.bookmarkData
    }

    /// アプリが動かした・アプリの外で見つけた移動(`FileSystemChange`)に、記録した本のパスを付いていかせる。記録の付け替え
    /// (`BookRecordRelocator`・`FoundMoves` の受け手)と同じ知らせで呼ぶ ―― 記録は新しいパスの鍵へ移るので、パスが古いままだと
    /// ブックマークが引けず、次の起動で開き直せない(以前はブックマークだけを持っていたので、どこへ動いても追えた)。記録の手がかりも
    /// 新しい鍵へ写す(付け替えが来ない本 ―― 本の表にも履歴にも行の無い本 ―― でも開き直せるように。2026-12-13 のレビューの H1)。
    /// 載っているボリューム(`mountVolume`)は写さない(別のボリュームへの移動では値が違う。最後の本は使わない)。
    static func relocate(using change: FileSystemChange, records: ItemRecords, defaults: SavedSettings = .app) {
        guard let path = recordedPath(defaults: defaults), let moved = change.relocatedPath(for: path), moved != path else { return }
        if let anchors = records.anchorsNow(for: [path])[path] {
            records.register(
                [moved: BookRowAnchors(fileNodeIdentifier: anchors.fileNodeIdentifier, bookmarkData: anchors.bookmarkData)],
                owner: .lastBook, recording: .kept)  // 今ある記録を動かすだけ
        }
        defaults.set(moved, forKey: pathDefaultsKey)
        // 書き終えた記録の控え(`lastRecorded`)は古いパスのままにする ―― 次の `record` は作り直して新しいパスで書く。
    }

    /// 記録した本のパス(起動の準備で `ItemRecords.keep` へ渡す ―― 札 `.lastBook` の鍵はこれで全部)。
    static func recordedPath(defaults: SavedSettings = .app) -> String? {
        (defaults.value(forKey: pathDefaultsKey) as String?)
    }

    /// 記録のブックマークから URL を解決する。指しているファイル/フォルダが実際にはもう存在しない(削除・移動された)場合は nil を返す。
    /// 内容が変わっていないかどうかまではここでは確認しない(呼び出し元のContentView.swift
    /// resolveLastActiveBookURLIfUnchanged参照。BookReadingStateの指紋と比較する必要があり、
    /// SwiftDataのModelContextを使うため、ここでは行わない)。
    ///
    /// ブックマークの解決と存在確認でファイルシステムに触れるので、メインの外(FileSystem)から呼ぶ(2026-09-27、表示の切り替えの
    /// 監査の 11。以前は起動時にメインで呼んでいて、応答しないボリューム上の本だと起動が止まった)。
    nonisolated static func resolve(bookmarkData data: Data, access: borrowing FileAccess) -> URL? {
        // 場所の割り出しは窓口 C(`ItemStatus.judge`)。起動時に自動で開き直すものなので、繋がっていない共有へは繋ぎに行かない
        // (既定の `.background`。NAS の電源が落ちていると起動のたびに 30 秒後にダイアログが出る)。ゴミ箱へ移した本は開き直さない
        // (ブックマークはゴミ箱の中まで追う。2026-09-22 の監査)。
        ItemStatus.judge(.init(recordedPath: nil, bookmark: data), volumes: .current(), access: access).usableURL
    }
}
