import Foundation
import SwiftData

/// アプリ自身が移した・名前を変えた本の保存データを付け替える窓口(アプリで 1 つ。AppStores)。段取りと決まりは `BookRelocationPlan`。
///
/// `FileSystemChange` を受けるたびに、(1) どれかのストアに行のある `bookID` を集め、(2) **メインアクターの外で**移った先を求めて
/// (別ボリュームなら手がかりも取り直して)、(3) 4 つのストアと読書位置(`BookReadingState`)へ当てはめる。知らせは起きた順に
/// 1 つずつ片付ける(A → B、B → C と続いたとき、先の付け替えが済んでから次を当てる)。
@MainActor
final class BookRecordRelocator {
    private weak var bookmarkStore: BookmarkStore?
    private weak var layoutStore: LayoutStore?
    private weak var metadataStore: BookMetadataStore?
    private weak var collectionStore: CollectionStore?
    /// 保存データの行の窓口(読書位置。2026-12-14 の段 1。同定の記録も ―― 段 6)。
    private let records: Records
    /// 済んでいない付け替えの最後のもの(無ければ nil)。履歴の確かめが、付け替えの済む前の行を消さないために見る(AppStores)。
    private(set) var tail: Task<Void, Never>?
    private var applyCount = 0

    init(
        bookmarkStore: BookmarkStore?, layoutStore: LayoutStore?,
        metadataStore: BookMetadataStore?, collectionStore: CollectionStore?,
        records: Records
    ) {
        self.bookmarkStore = bookmarkStore
        self.layoutStore = layoutStore
        self.metadataStore = metadataStore
        self.collectionStore = collectionStore
        self.records = records
    }

    /// 付け替える。返す Task は付け替えが済むまで(呼び出し側はその後で実体確認をやり直す。テストも待つ)。
    @discardableResult
    func apply(_ change: FileSystemChange) -> Task<Void, Never> {
        // メタデータ生成が覚えている本のパスも付け替える(MetadataGenerator.relocate。テストの中ではアプリの 1 つが無い)。
        MetadataGenerator.appWide?.relocate(using: change)
        let previous = tail
        applyCount += 1
        let number = applyCount
        // 付け替えが済むまで自分を持っておく(途中で手放されると、知らせを受けたのに付け替えが消える)。
        let task = Task { @MainActor [self] in
            defer { if number == applyCount { tail = nil } }
            await previous?.value
            // 「置き換える」で置き換えられた本の保存データは、置いた本へ引き継がせない(2026-09-22 の監査)。残すと、置き換えた新しい本が
            // そのパスで古い本の読書位置・ブックマーク・メタデータを引き継ぎ、移してきた本の保存データは「移った先に行がある」で
            // 付け替わらず実在しないパスに取り残された。
            // - 置き換えられた本が**ゴミ箱へ行った**なら、保存データもゴミ箱の中のパスへ付け替える(2026-09-23 の 3 回目の監査の中 1)。
            //   ゴミ箱の中の本は「無い」扱い(ItemStatus.isInTrash)だが消えてはいないので、⌘Z で項目を戻せば
            //   `returnedFromTrash` で保存データも戻る。以前はここで一式(コレクションの所属・ブックマーク・ロック)を消していて、
            //   フォルダを置き換えると配下の全冊のデータが戻らなかった。
            // - ゴミ箱へ行かなかった(ゴミ箱の無い場所ですぐに消した・隠し項目として残した)ものだけ、ここで消す。
            let trashed = Set(change.replacedIntoTrash.map { PlaceKey($0.from) })
            self.eraseReplaced(change.replaced.filter { !trashed.contains(PlaceKey($0)) })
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
            Self.relocate(plan, bookmarkStore: self.bookmarkStore, layoutStore: self.layoutStore,
                          metadataStore: self.metadataStore, collectionStore: self.collectionStore, records: self.records)
            // 本ごとの 3 つの一覧(履歴・ライブラリ機能が OFF の間に表紙の指定が変わった本・メタデータ生成の母体の記録)も同じ計画で
            // (2026-12-16、DB 段 11。以前は 3 つのストアが自分でパスを付け替えていた)。動かす組は表ごとに決める(どれも保存データの
            // 4 つの表とは別の一覧で、移った先に行があるかは一覧ごとに違う)。履歴の手がかりは上の `ItemRecords.rekey` が動かす。
            for kind in Self.bookListKinds { self.records.rekeyBooks(plan.bookIDs, in: [kind]) }
        }
        tail = task
        return task
    }

    /// 計画のとおりに、保存データの表をまとめて付け替える(段 7。アプリの中の移動の `apply` と、開いたときに見つけた移動の
    /// `BookOpening.open` が呼ぶ ―― 以前は 2 か所に同じ並びを書いていた)。4 つのストアは自分の表を窓口の `rekeyBooks` で動かして知らせ、
    /// 読書位置は窓口が付け替え(新しいパスに行が既にあれば付け替えない・フォルダの本はページの鍵も・更新日は進めない)、居場所の
    /// 手がかりの記録(窓口 C)も同じ先へ(別ボリュームへ移した本は取り直した手がかりで置き換える)。保存は窓口が書いた回の終わりに
    /// まとめて送る。
    static func relocate(
        _ plan: BookRelocationPlan, bookmarkStore: BookmarkStore?, layoutStore: LayoutStore?,
        metadataStore: BookMetadataStore?, collectionStore: CollectionStore?, records: Records?
    ) {
        bookmarkStore?.applyBookRelocation(plan)
        layoutStore?.applyBookRelocation(plan)
        metadataStore?.applyBookRelocation(plan)
        collectionStore?.applyBookRelocation(plan)
        // 窓口が無い(AppState の窓口が設定されていない ―― アプリでは ContentView の connectWindowState が必ず設定する)なら、読書位置と記録は動かさない。
        guard let records else { return }
        records.rekeyBooks(plan.bookIDs, in: [ReadingStateRow.self])
        ItemRecords(records: records).rekey(plan.bookIDs, locators: plan.locators)
    }

    /// 付け替えの計画を作る(手がかりの取り直しはファイルに触るので、メインアクターの外で)。
    private static func makePlan(knownBookIDs: Set<String>, change: FileSystemChange) async -> BookRelocationPlan {
        // 手がかりの取り直しはボリュームに触るので FileSystem の上で(2026-10-06 の応答性の点検 R7。以前は `Task.detached`)。
        await FileSystem.run(urgency: .soon) { access in
            BookRelocationPlan.make(knownBookIDs: knownBookIDs, change: change, access: access)
        }
    }

    /// テスト用: 計画を作り終えた直後(ストアへ当てる前)に呼ぶ。計画を作っている間にほかの画面が古い bookID へ書いた、を
    /// 起こすため(`BookRecordRelocatorTests`)。アプリでは nil。
    var afterPlanningForTesting: (@MainActor () async -> Void)?

    private func eraseReplaced(_ replaced: [URL]) {
        guard !replaced.isEmpty, let collectionStore, let bookmarkStore, let layoutStore, let metadataStore
        else { return }
        let replacedKeys = Set(replaced.map { PlaceKey($0) })
        let targets = knownBookIDs().filter { PlaceKey(path: $0).isAtOrUnder(anyOf: replacedKeys) }
        guard !targets.isEmpty else { return }
        BookSavedDataEraser(
            collectionStore: collectionStore, bookmarkStore: bookmarkStore,
            layoutStore: layoutStore, metadataStore: metadataStore, records: records
        ).deleteAllData(forBookIDs: targets.sorted())
    }

    /// 本ごとの 3 つの一覧の表(`apply` が付け替える。段 11)。
    private static let bookListKinds: [any RecordRow.Type] = [RecentBookRow.self, CoverRedoRow.self, CorpusBookRow.self]

    private func knownBookIDs() -> Set<String> {
        var ids = Set<String>()
        ids.formUnion(bookmarkStore?.knownBookIDs ?? [])
        ids.formUnion(layoutStore?.knownBookIDs ?? [])
        ids.formUnion(metadataStore?.knownBookIDs ?? [])
        ids.formUnion(collectionStore?.knownBookIDs ?? [])
        ids.formUnion(records.all(ReadingStateRow.self).map(\.row.bookID))
        ids.formUnion(records.all(RecentBookRow.self).map(\.row.bookID))
        ids.formUnion(records.all(CoverRedoRow.self).map(\.row.bookID))
        ids.formUnion(records.all(CorpusBookRow.self).map(\.row.bookID))
        return ids
    }
}
