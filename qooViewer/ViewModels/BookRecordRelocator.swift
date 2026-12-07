import Foundation

/// アプリ自身が移した・名前を変えた本の保存データを付け替える窓口(アプリで 1 つ。AppStores)。段取りと決まりは `BookRelocationPlan`。
///
/// `FileSystemChange` を受けるたびに、(1) どれかのストアに行のある `bookID` を集め、(2) **メインアクターの外で**移った先を求めて
/// (別ボリュームなら手がかりも取り直して)、(3) 本ごとの保存データの窓口(`BookSavedData` ―― 5 つの窓口と表紙の抽出の控え)へ当てはめる。知らせは起きた順に
/// 1 つずつ片付ける(A → B、B → C と続いたとき、先の付け替えが済んでから次を当てる)。
@MainActor
final class BookRecordRelocator {
    /// 本ごとの保存データの窓口(2026-12-08、段 4 ―― 以前は 4 つのストア・読書位置の窓口・表紙の抽出を名指しで持ち、ここで 1 つずつ付け替えていた。
    /// 表 D の D-17・D-18・D-19)。付け替え・置き換えの削除・行のある本の集合はこの窓口の 1 か所。
    /// 強く持つ(窓口は付け替え役を持たないので輪にならない。持ち主は `AppStores`)。
    private let bookSavedData: BookSavedData?
    private var tail: Task<Void, Never>?

    /// ビューアで開いている本(とその中・その上のフォルダ)に当たる付け替えを外す(2026-09-22 の監査)。アプリの外で見つけた移動
    /// (同定の記録の判定・フォルダの設定の追従・メタデータの編集ウインドウ)を流す前に通す。
    ///
    /// ビューアは「開いている間は `bookID` が変わらない」前提で、レイアウト・ブックマークを `bookID` で読み直し・書き込む。
    /// アプリの中の操作は開いている本を動かすこと自体を断る(`FileBrowserOperations.refusesBecauseOpenInViewer`)が、アプリの外での
    /// 移動は止められないので、付け替えのほうを見送る。開いたまま付け替えると、読んでいる途中でレイアウトとブックマークが外れ、
    /// その後の書き込みが古いパスに行を作って保存データが 2 か所に割れた。見送った本は、閉じた後の判定・次に開いたときの追従で
    /// 付け替わる。(起動時の見回り ExternalMoveSweeper から移した。2026-12-06、段 3d)
    nonisolated static func excludingOpenBooks(
        _ relocations: [FileSystemChange.Relocation], openBookIDs: Set<String>
    ) -> [FileSystemChange.Relocation] {
        guard !openBookIDs.isEmpty else { return relocations }
        // パスを揃えるだけ(メインから呼ばれる。`URL(fileURLWithPath:)` は向きを渡さないとパスを lstat する ―― 2026-10-11 の規約監査)。
        let openPaths = openBookIDs.map { URL(filePath: $0).path }
        return relocations.filter { relocation in
            FileBrowserOperations.openBookConflict(among: [relocation.from, relocation.to], openBookPaths: openPaths) == nil
        }
    }

    init(bookSavedData: BookSavedData?) {
        self.bookSavedData = bookSavedData
    }

    /// 付け替える。返す Task は付け替えが済むまで(呼び出し側はその後で実体確認をやり直す。テストも待つ)。
    @discardableResult
    func apply(_ change: FileSystemChange) -> Task<Void, Never> {
        // メタデータ生成が覚えている本のパスも付け替える(MetadataGenerator.relocate。テストの中ではアプリの 1 つが無い)。
        MetadataGenerator.appWide?.relocate(using: change)
        let previous = tail
        // 付け替えが済むまで自分を持っておく(途中で手放されると、知らせを受けたのに付け替えが消える)。
        let task = Task { @MainActor [self] in
            await previous?.value
            // 「置き換える」で置き換えられた本の保存データは、置いた本へ引き継がせない(2026-09-22 の監査)。残すと、置き換えた新しい本が
            // そのパスで古い本の読書位置・ブックマーク・メタデータを引き継ぎ、移してきた本の保存データは「移った先に行がある」で
            // 付け替わらず実在しないパスに取り残された。
            // - 置き換えられた本が**ゴミ箱へ行った**なら、保存データもゴミ箱の中のパスへ付け替える(2026-09-23 の 3 回目の監査の中 1)。
            //   ゴミ箱の中の本は「無い」扱い(FileIdentityChecks.isInTrash)だが消えてはいないので、⌘Z で項目を戻せば
            //   `returnedFromTrash` で保存データも戻る。以前はここで一式(コレクションの所属・ブックマーク・ロック)を消していて、
            //   フォルダを置き換えると配下の全冊のデータが戻らなかった。
            // - ゴミ箱へ行かなかった(ゴミ箱の無い場所ですぐに消した・隠し項目として残した)ものだけ、ここで消す。
            let trashed = Set(change.replacedIntoTrash.map { MountTable.normalized($0.from.path) })
            self.eraseReplaced(change.replaced.filter { !trashed.contains(MountTable.normalized($0.path)) })
            // 置き換えられた本が先にゴミ箱へ出て、そこへ移してきた本が入る(起きた順につなぐ。FileSystemChange.relocatedPath)。
            let relocations = change.replacedIntoTrash + change.relocations + change.returnedFromTrash
            guard !relocations.isEmpty else { return }
            var ordered = FileSystemChange(relocations: relocations)
            ordered.relocationsAreSimultaneous = change.relocationsAreSimultaneous
            // 付け替え終えた(または付け替える行が無かった)ことを、画面の側の bookID のために知らせる(BookRelocationNotice の
            // 型コメント。2026-10-04 の監査 §1-7)。行の無い本にも出す ―― インスペクタで初めて打っている本も付いていく。
            let planned = ordered
            defer { BookRelocationNotice.post(planned) }
            var known = self.knownBookIDs()
            guard !known.isEmpty else { return }
            var plan = await Self.makePlan(knownBookIDs: known, change: planned)
            await self.afterPlanningForTesting?()
            // 計画を作っている間(メインの外で待つ間)に、移った本の**古い bookID へ**行が書かれていたら、それも運ぶ(2026-10-04 の
            // レビューの R4-1)。インスペクタは付け替えの知らせ(下の defer)が届くまで古い bookID へ書く ―― 打ちかけの欄が消えた
            // (一覧が選択を新しいパスへ書き換えた)ときの書き込みが、行の無かった本の行を古い bookID に作ることがある。拾わないと、
            // その行は実在しないパスに取り残された。足した行のぶんだけ計画を足し、待つ間にまた増えたら繰り返す(当てる直前の確かめ
            // からストアへ当てるまでは同じメインアクターの番の中なので、その間には書かれない)。
            while true {
                let added = self.knownBookIDs().subtracting(known)
                known.formUnion(added)
                let moving = added.filter { planned.relocatedPath(for: $0) != nil }
                guard !moving.isEmpty else { break }
                plan = plan.merging(await Self.makePlan(knownBookIDs: moving, change: planned))
            }
            guard !plan.isEmpty else { return }
            // 5 つの窓口と表紙の抽出の控え(本を開いて見つかった移動と同じ 1 本の道 ―― BookSavedData.relocate、V4)。
            self.bookSavedData?.relocate(plan)
        }
        tail = task
        return task
    }

    /// 付け替えの計画を作る(手がかりの取り直しはファイルに触るので、メインアクターの外で)。
    private static func makePlan(knownBookIDs: Set<String>, change: FileSystemChange) async -> BookRelocationPlan {
        // 手がかりの取り直しはボリュームに触るので FileIO の上で(2026-10-06 の応答性の点検 R7。以前は `Task.detached`)。
        await FileIO.perform(qos: .utility) {
            BookRelocationPlan.make(knownBookIDs: knownBookIDs, change: change)
        }
    }

    /// テスト用: 計画を作り終えた直後(ストアへ当てる前)に呼ぶ。計画を作っている間にほかの画面が古い bookID へ書いた、を
    /// 起こすため(`BookRecordRelocatorTests`)。アプリでは nil。
    var afterPlanningForTesting: (@MainActor () async -> Void)?

    private func eraseReplaced(_ replaced: [URL]) {
        guard !replaced.isEmpty, let bookSavedData else { return }
        let paths = replaced.map { MountTable.normalized($0.path) }
        let targets = knownBookIDs().filter { bookID in
            let path = MountTable.normalized(bookID)
            return paths.contains { MountTable.path(path, isAtOrUnder: $0) }
        }
        guard !targets.isEmpty else { return }
        bookSavedData.deleteAllData(forBookIDs: targets.sorted())
    }

    /// 行のある本(読みだけのメタデータの行の本も ―― 付け替えはどの行も運ぶ。BookSavedData.bookIDsWithRows)。
    private func knownBookIDs() -> Set<String> {
        bookSavedData?.bookIDsWithRows ?? []
    }
}
