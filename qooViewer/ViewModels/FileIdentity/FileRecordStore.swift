import AppKit
import Combine
import Foundation
import os
import SwiftData

/// **同定の記録(`FileRecord`)の表の持ち主**(2026-12-06。仕様 docs/plans/file-identity-spec-2026-12-06.md、計画 docs/plans/file-identity-plan-2026-12-06.md §1)。
///
/// 共通の部品のうち、状態を持つ側: 登録(§2 の 4)・状況の公開(§3)・付け替え(§5)・掃除。ほかのストアと同じ 1 つの `ModelContext`
/// を使う(別の文脈を作らない ―― CLAUDE.md)。`AppStores` が 1 つ作り、テストは `AppStoresHarness` / `InMemoryLibrary` が自分の
/// コンテナで作る。
///
/// ■ 段 1(2026-12-06)の時点
/// 表を持ち(既存の行からの写し取りは、ストアを開く前の `StoreHintMigration`)、アプリの中の移動に付いていく(`relocate`)。**どの機能もまだ記録を読まない**ので、
/// アプリの動きは変わらない。判定(`scheduleJudgement`)は状況を覚えるだけで、外で見つけた移動は `onFoundRelocations` が nil の間は
/// 流さない(行の付け替えは今までの仕組みのまま。段 2 から AppStores がつなぐ)。
///
/// メニューバーは読まないので `AppStores.allObjectWillChangePublishers` には足さない。
@MainActor
final class FileRecordStore: ObservableObject {
    /// 保存先の部品(SwiftData ―― 全件の読み出しと、保存の失敗の記録。2026-12-07、保存データの読み書きの共通化の段 1)。
    /// 以前はここの保存がすべて `try?` で、失敗が黙って捨てられていた(仕様の V3)。
    private let storage: SwiftDataStorage
    private var modelContext: ModelContext { storage.context }
    /// 直近の保存が失敗したときの文(`SwiftDataStorage.lastSaveErrorMessage`。画面には出さない)。
    var lastSaveErrorMessage: String? { storage.lastSaveErrorMessage }
    /// パス → 記録。初めて要るときに表を 1 回読み、書き換えのたびに保つ。
    private var cachedIndex: [String: FileRecord]?
    /// パス → 判定の材料(パス・種類・ブックマーク)の値の写し。**索引と必ず一緒に保つ。** SwiftData の属性の読み出しは 1 回ごとに
    /// 重く、1 万冊の確かめの準備で記録の属性を毎回読むとメインアクターで秒単位になった(2026-12-06、段 2 の実機確認の sample)。
    /// 判定と、コレクションの確かめの準備はここから読む。
    private var cachedProbes: [String: FileJudgement.Probe] = [:]
    /// inode + ボリューム UUID → パス(`record(node:)` が全記録の属性を読まないための写し。**索引と必ず一緒に保つ**。本を開くたびに
    /// 引くので、全記録をなめると 2 万冊で 4 万回の属性の読み出しになる ―― メモリの main-thread-cost-check-per-function)。
    private var pathByNode: [FileIdentityChecks.PersistentNode: String] = [:]
    /// 上の逆(パス → 番号)。消す・動かすときに上の項目を探すため。
    private var nodeByPath: [String: FileIdentityChecks.PersistentNode] = [:]

    /// いまの状況(まだ確かめていないパスは入っていない)。画面はこれを読む(段 2 から)。
    @Published private(set) var statusByPath: [String: FileJudgement.Status] = [:]

    /// 判定が見つけた移動・綴りの直し(`FileSystemChange.foundOutsideTheApp`)の渡し先。アプリの中の移動と同じ知らせの道へ流す
    /// (段 2 で AppStores がつなぐ)。nil の間は流さず、状況だけ覚える。
    var onFoundRelocations: ((FileSystemChange) -> Void)?
    /// 利用者の「場所を指定…」(仕様 §6)の付け替えの渡し先(AppStores がつなぐ)。判定が見つけた移動と違い、「起動の間に 1 回」の
    /// 絞り込み(`AppStores.reportFoundRelocations`)を通さない ―― 利用者の操作なので、同じ本を何度指し直しても付け替える。
    /// nil の間(テストの中のアプリ・つなぐ前)は付け替えない(`relocateAtUserRequest` が false を返す)。
    var onUserRelocations: ((FileSystemChange) -> Bool)?
    /// 本でない記録のパス(フォルダの設定・書き出しの保存先・書き出し用のカバー画像。AppStores がつなぐ)。「場所を指定…」の
    /// 「ほかの見つからない本」の候補から外す(`notFoundPaths`)。nil の間(テスト・つなぐ前)は外さない。
    var nonBookPaths: (() -> Set<String>)?

    /// 判定の束の値(マウント表など)の作り方。テストはブックマークのオプションを替える(テストホストでスコープ付きを作れない場合 ――
    /// 計画 §14)。
    var makeJudgementContext: @Sendable () -> FileJudgement.Context = { FileJudgement.Context.current() }
    /// 1 件の判定(**テストのための口**。応答しない共有を、止まる判定で作る)。
    var judgeProbe: @Sendable (FileJudgement.Probe, FileJudgement.Context) -> FileJudgement.Status = FileJudgement.judge
    /// ネットワークのボリュームの記録を確かめる 1 束の期限(テストは短くする)。
    var remoteJudgementLimit: Duration = FileRecordStore.defaultRemoteJudgementLimit

    /// ネットワークのボリュームの 1 束の期限と大きさ。期限は応答しない共有の上の本の確かめの前例と同じ 5 秒
    /// (以前のメタデータ生成の在るかの確かめ `AppStores.existenceProbeLimit`)。束は 50 件(NAS で 200 件 34 ms の実測 ―― review §4 ―― なので、応答する共有なら期限に
    /// 遠く届かない)。
    nonisolated static let defaultRemoteJudgementLimit: Duration = .seconds(5)
    nonisolated static let remoteJudgementChunk = 50

    /// 期限を過ぎてもまだ戻っていない確かめがあるボリューム(マウント先)。**そこの記録は、戻るまで次の回も確かめない**(確かめられない
    /// と答える)。回のたびに確かめ直すと、アプリへ切り替えるたびに応答しない共有で止まった FileIO の糸が 1 本ずつ増える(ホームの
    /// インスペクタのタグの読みで同じことを直した前例 ―― HomeInspectorRemoteTagReads)。束を始める前に入れ、束の仕事が戻ったら外す
    /// (期限の後に入れると、先に戻った仕事が外した後に入って残りうる)。
    private let busyRemoteMounts = OSAllocatedUnfairLock<Set<String>>(initialState: [])

    /// 期限を過ぎた確かめがまだ戻っていないボリュームか(**テストのための口**)。
    func isJudgementStillWaiting(onMount mountPoint: String) -> Bool {
        busyRemoteMounts.withLock { $0.contains(mountPoint) }
    }

    private var judgementTask: Task<Void, Never>?
    /// 次の回が確かめる分。**判定の回がメインアクターで始まる(材料を写す)までに頼まれた分は、その回にまとめる** ―― 同じ契機
    /// (アプリへ切り替えた、など)で全部とコレクションの本の分が続けて頼まれても、ファイルを 2 度なめない(2026-12-06、段 3d。判定を
    /// 全記録へ広げたとき、コレクションの確かめが頼む分が、走り出す前の全部の回の後にもう 1 回走っていた)。回が始まった後の頼みは
    /// 次の回へ(その回の材料は、頼まれる前の写しなので)。
    private var queuedJudgement: JudgementScope?
    /// 判定の 1 回が確かめる分。
    private enum JudgementScope {
        case all
        case paths(Set<String>)

        func merged(with other: JudgementScope) -> JudgementScope {
            switch (self, other) {
            case (.paths(let a), .paths(let b)): return .paths(a.union(b))
            default: return .all
            }
        }
    }

    /// 判定の列が空になるたびに 1 回届く(手放した後は届かない)。判定の答え(`statusByPath`)から自分の表示を組む側(コレクションの
    /// 確かめ)が、自分で頼んでいない回 ―― アプリへ切り替えた・ボリュームを着脱した・起動 ―― の後にも組み直すため。
    let judgementFinished = PassthroughSubject<Void, Never>()

    /// 契機の購読(`startAutomaticJudgement`)。
    private var automaticJudgementObservers: [(center: NotificationCenter, token: NSObjectProtocol)] = []

    /// 判定がファイルをなめた回数(**テストのための口**。同じ契機の頼みが 1 回にまとまるかを数える ―― `queuedJudgement` のコメント)。
    private(set) var judgementPassCount = 0
    /// 最後の判定の回で、メインアクターに載った仕事の時間(材料の写し + 答えの反映。FileIO の上の時間は入らない)。**計測の口**
    /// (2026-12-06。メインの負担は見積もりでなくテストで上限を見る ―― FileIdentityScaleTests)。付け替えの知らせを流した先の仕事
    /// (`onFoundRelocations` の受け手)は入らない。
    private(set) var lastJudgementMainCost: Duration = .zero
    /// 「場所を指定…」のパネルが渡したブックマーク(**元のパスと新しいパスの組** → データ)。その組の付け替えが届いたら記録へ書き、
    /// 流せなかったら捨てる(`relocateAtUserRequest`)。**判定が見つけた移動では控えない**(2026-12-07、PR #5 の振り分け
    /// docs/plans/pr5-review-triage-2026-12-07.md: 判定の控えは、付け替えが見送られた ―― 開いている本・同じパスは 1 回だけ ―― ときに残り、
    /// 後で別の物へ渡りえた。安全側に倒して削った。付け替えた記録は今のブックマークのまま(ブックマークは動いても解ける)で、新しい場所で
    /// 作り直せればそれ ―― `refreshBookmarks`)。
    private var refreshedBookmarks: [RelocationKey: Data] = [:]
    /// 「場所を指定…」で選んだ物の番号(元と先の組 → 番号。**番号が無い、も持つ**)。付け替えた記録に、元の(見つからない)物の番号を
    /// 残さない(2026-12-07、PR #5 のレビュー: 書き出しの識別子・番号で引く照合が別の物に当たった。番号を持たないディスクの写しを選んだ
    /// ときは番号を消す)。
    private var chosenNodes: [RelocationKey: ChosenNode] = [:]

    private struct ChosenNode {
        let node: FileIdentityChecks.PersistentNode?
    }

    private struct RelocationKey: Hashable {
        let from: String
        let to: String
    }

    /// 許可の印(`FileRecord.keepsAccessOpen`)の付いた記録のパスの写し(段 10)。索引を作るときに属性から作り、印・付け替え・削除の
    /// たびに書き換える(許可の一覧のために全記録の属性を読み直さない)。
    private var grantPaths: Set<String> = []

    /// `releaseResources()` を通ったか。通った後は、裏の仕事(判定の反映・ブックマークの取り直し)が表に触らない。
    private var didRelease = false

    init(modelContext: ModelContext) {
        self.storage = SwiftDataStorage(context: modelContext, ownerName: "FileRecordStore")
    }

    /// 裏の仕事が、手放した後のコンテナを読み書きしないようにする(**テストのための口**。AppStores.releaseResources から。
    /// 閉じたコンテナを後から読んで SwiftData がトラップした件 ―― 2026-12-06、このストアの最初の配線のテスト)。
    func releaseResources() {
        didRelease = true
        onFoundRelocations = nil
        nonBookPaths = nil
        stopAutomaticJudgement()
        queuedJudgement = nil
        cachedIndex = [:]
        cachedProbes = [:]
        pathByNode = [:]
        nodeByPath = [:]
        grantPaths = []
    }

    // MARK: - 引く

    private var index: [String: FileRecord] {
        if let cachedIndex { return cachedIndex }
        let records = storage.all(FileRecord.self)
        var built: [String: FileRecord] = [:]
        for record in records {
            // 1 パス 1 行を保つ(万一重なっていたら、新しいほうを残して古いほうを消す)。消すほうが許可なら、残すほうへ印を移す。
            if let existing = built[record.path] {
                let (keep, drop) = existing.updatedAt >= record.updatedAt ? (existing, record) : (record, existing)
                if drop.keepsAccessOpen { keep.keepsAccessOpen = true }
                modelContext.delete(drop)
                built[record.path] = keep
            } else {
                built[record.path] = record
            }
        }
        cachedIndex = built
        // 許可の印の写し(段 10。記録を作り直す 1 回だけ属性を読む ―― 許可の一覧はこの写しから引く)。
        grantPaths = Set(built.filter { $0.value.keepsAccessOpen }.keys)
        cachedProbes = built.mapValues { FileJudgement.Probe(path: $0.path, isDirectory: $0.isDirectory, bookmark: $0.bookmarkData) }
        pathByNode = [:]
        nodeByPath = [:]
        for (path, record) in built {
            if let inode = record.inodeNumber, let uuid = record.volumeUUID {
                setNode(FileIdentityChecks.PersistentNode(inodeNumber: inode, volumeUUID: uuid), for: path)
            }
        }
        return built
    }

    var isEmpty: Bool { index.isEmpty }
    var allPaths: Set<String> { Set(index.keys) }

    /// その場所の記録の値(写し ―― 2026-12-08、段 5f)。
    func record(forPath path: String) -> FileRecordValue? {
        recordRow(forPath: path).map(recordValue)
    }

    /// 記録の値を作った回数(**テストのための口** ―― 段 5f のレビュー R5f-1。何冊もまとめて登録する道が値を作らないことを数で確かめる)。
    private(set) var recordValueBuildCount = 0

    private func recordValue(_ row: FileRecord) -> FileRecordValue {
        recordValueBuildCount += 1
        return row.value
    }

    /// その場所に記録が在るか(値を作らない ―― 段 5f)。
    func hasRecord(forPath path: String) -> Bool {
        recordRow(forPath: path) != nil
    }

    /// その場所の記録の行(窓口の中だけ ―― 段 5f)。
    private func recordRow(forPath path: String) -> FileRecord? {
        index[MountTable.normalized(path)]
    }

    /// 判定の材料の写し(記録の属性を読まない。`cachedProbes` のコメント)。
    func probe(forPath path: String) -> FileJudgement.Probe? {
        _ = index
        return cachedProbes[MountTable.normalized(path)]
    }

    /// その記録の番号(inode + ボリューム UUID)の写し(記録の属性を読まない)。番号が永続するボリュームの記録だけが持つ。
    /// 保存データの書き出しが本ごとの識別子に使う(段 8)。
    func node(forPath path: String) -> FileIdentityChecks.PersistentNode? {
        _ = index
        return nodeByPath[MountTable.normalized(path)]
    }

    /// 番号から記録のパスを引く(値の写し。保存データの読み込みが JSON の識別子で引く ―― 段 8)。
    func path(forNode node: FileIdentityChecks.PersistentNode) -> String? {
        _ = index
        return pathByNode[node]
    }

    /// そのファイルノードの記録の値(写し ―― 2026-12-08、段 5f)。
    func record(node: FileIdentityChecks.PersistentNode) -> FileRecordValue? {
        recordRow(node: node).map(recordValue)
    }

    /// 目の前の物(inode + ボリューム UUID)から記録の行を引く(窓口の中だけ ―― 段 5f。外へは上の値の口)。番号が永続するボリュームの記録だけが
    /// 持つ値なので、ほかでは当たらない。
    private func recordRow(node: FileIdentityChecks.PersistentNode) -> FileRecord? {
        _ = index
        return pathByNode[node].flatMap { cachedIndex?[$0] }
    }

    /// 記録の番号の写しを書き換える(このパスの古い番号の項目は外す)。nil なら番号を持たない記録にする。
    private func setNode(_ node: FileIdentityChecks.PersistentNode?, for path: String) {
        if let previous = nodeByPath.removeValue(forKey: path), pathByNode[previous] == path { pathByNode[previous] = nil }
        guard let node else { return }
        pathByNode[node] = path
        nodeByPath[path] = node
    }

    /// 記録が動いた・消えたときの番号の写し(`to` が nil なら消えた)。
    private func moveNode(from path: String, to destination: String?) {
        guard let node = nodeByPath.removeValue(forKey: path) else { return }
        if pathByNode[node] == path { pathByNode[node] = nil }
        if let destination { setNode(node, for: destination) }
    }

    // MARK: - 登録

    /// 登録(仕様 §2 の 4)。`FileIO` の上で `FileRegistration.inspect` した結果を受け、記録を作る(在ればそれを今の値で更新する)。
    ///
    /// - Parameter saving: 保存するか。**何冊もまとめて登録する所は false を渡し、最後に 1 回だけ保存する**(呼び出し側の保存か
    ///   `save()`)。1 冊ごとに保存すると、同じ文脈に溜まった行ごと書き直すので冊数の 2 乗になる ―― 実機で 1 万冊のコレクションを
    ///   作ったら 10 分を超えた(2026-12-06、段 2 の実機確認。以前の登録の保存は 1 回だった)。
    ///
    /// 値は返さない(2026-12-08、段 5f のレビュー R5f-1 ―― 何冊もまとめて登録するループ(コレクションを作る・足す、保存データの読み込み)が戻り値を
    /// 捨てるのに、1 冊ごとに値を作って 7 欄を読んでいた)。登録した記録が要るときは `record(forPath:)` で引く。
    func register(_ facts: FileRegistration.Facts, saving: Bool = true) {
        registerRow(facts, saving: saving)
    }

    /// 登録して行を返す(窓口の中だけ ―― 段 5f。上の `register` の説明)。
    @discardableResult
    private func registerRow(_ facts: FileRegistration.Facts, saving: Bool = true) -> FileRecord {
        let path = MountTable.normalized(facts.path)
        touchedThisSession.insert(path)
        if let existing = index[path] {
            // ブックマークが作れなかった回(許可が無い)は、前のものを残す。番号も同じく、確かめずに足す経路(フォルダの許可の追加
            // ―― `grantAccess` はパネルの URL だけで番号を求めない)では前のものを残す(2026-12-07、PR #5 のレビュー: 以前は消していた)。
            if let bookmark = facts.bookmark { existing.bookmarkData = bookmark }
            if let node = facts.node {
                setNode(node, for: path)
                existing.inodeNumber = node.inodeNumber
                existing.volumeUUID = node.volumeUUID
            }
            existing.isDirectory = facts.isDirectory
            cachedProbes[path] = FileJudgement.Probe(
                path: path, isDirectory: facts.isDirectory, bookmark: facts.bookmark ?? cachedProbes[path]?.bookmark)
            existing.updatedAt = Date()
            if saving { save() }
            return existing
        }
        let record = FileRecord(path: path, bookmarkData: facts.bookmark, inodeNumber: facts.node?.inodeNumber,
                                volumeUUID: facts.node?.volumeUUID, isDirectory: facts.isDirectory)
        modelContext.insert(record)
        cachedIndex?[path] = record
        cachedProbes[path] = FileJudgement.Probe(path: path, isDirectory: facts.isDirectory, bookmark: facts.bookmark)
        setNode(facts.node, for: path)
        if saving { save() }
        return record
    }

    /// 保存データの行に手がかり(ブックマーク・識別子)を書いた所が、同じ値で記録を作る(記録が無ければ作り、あれば欠けている番号・
    /// ブックマークだけを足す)。本を開かずに行を作る経路(メタデータの編集・カバーの指定・保存データの読み込み)の本も、後で Finder で
    /// 移したときに開いて付いていけるように(2026-12-06、計画の段 3。以前はその行の識別子をストアが自分で探していた ――
    /// reconcileBookIDIfMoved)。ファイルには触らない(呼ぶ側がメインの外で求めた値)。保存は呼ぶストアの保存で 1 回(同じ文脈)。
    /// 番号は UUID を持つ識別子だけ(デバイス番号は使わない ―― 仕様 §1)。
    /// - Returns: 記録を作った・書き足したか(呼ぶストアが、行を書かなかったときにも保存するため ―― 段 8b から行へ手がかりを書かない)。
    @discardableResult
    func adoptIfMissing(path: String, bookmark: Data?, identifier: FileNodeIdentifier?) -> Bool {
        let path = MountTable.normalized(path)
        let node = identifier.flatMap { id in
            id.volumeUUID.map { FileIdentityChecks.PersistentNode(inodeNumber: id.inodeNumber, volumeUUID: $0) }
        }
        if let existing = recordRow(forPath: path) {
            var changed = false
            if nodeByPath[path] == nil, let node {
                existing.inodeNumber = node.inodeNumber
                existing.volumeUUID = node.volumeUUID
                setNode(node, for: path)
                changed = true
            }
            if cachedProbes[path]?.bookmark == nil, let bookmark {
                existing.bookmarkData = bookmark
                cachedProbes[path]?.bookmark = bookmark
                changed = true
            }
            return changed
        }
        guard bookmark != nil || node != nil else { return false }
        registerRow(FileRegistration.Facts(
            path: path, isDirectory: BookFileName.bookExtension(forBookID: path).isEmpty, bookmark: bookmark, node: node),
                 saving: false)
        return true
    }

    // MARK: - フォルダの設定(段 5)

    /// フォルダの設定(自動登録・スマートライブラリの対象・シークレットフォルダ・よく使う項目)を書く入口の確かめ(仕様 §2)。
    /// システムが渡した URL(パネル・ドロップ・右クリックの項目)を FileIO の上で `FileRegistration.inspect` し、受けた物を記録へ登録して、
    /// 設定へ書く**実体のパス**を返す。リンク・エイリアスそのもの・ゴミ箱の中は断る(`refused`。知らせは呼ぶ側 ――
    /// `CollectionStore.refusedRegistrationMessage` と同じ文)。在らない物(打ち込んだパスなど)は、そのパスのまま受ける(記録は作らない。
    /// 次の起動の `registerFolderSettings` が作る)。保存はまとめて 1 回。
    struct FolderSettingPreparation: Sendable {
        /// 受けた物(渡された URL と、設定へ書く実体のパス。渡された順)。
        var accepted: [(url: URL, path: String)] = []
        var refused: [FileRegistration.Refusal] = []
    }

    /// - Parameter records: 登録する記録の表(nil なら確かめと実体のパスだけ ―― 表を持たずに組んだストアのテスト)。
    static func prepareFolderSettings(_ urls: [URL], registeringIn records: FileRecordStore?) async -> FolderSettingPreparation {
        let outcomes = await FileIO.perform {
            urls.map { url in (url, FileRegistration.inspect(url, makesBookmark: true)) }
        }
        var result = FolderSettingPreparation()
        let records = records.flatMap { $0.didRelease ? nil : $0 }
        var registered = false
        for (url, outcome) in outcomes {
            switch outcome {
            case .accepted(let facts):
                if let records {
                    records.register(facts, saving: false)
                    registered = true
                }
                result.accepted.append((url, MountTable.normalized(facts.path)))
            case .refused(let refusal):
                result.refused.append(refusal)
            case .notFound:
                result.accepted.append((url, MountTable.normalized(url.path)))
            }
        }
        if registered { records?.save() }
        return result
    }

    /// 記録の無いフォルダの設定を登録する(起動時に 1 回。写し取りより後に足した設定・以前の版で足した設定)。**記録するパスは設定に
    /// 書いてあるパスのまま**: 利用者の綴り(リンク越し・大小文字)で入っている古い設定は、判定の 1 段目が「綴り違い」として実体のパスへ
    /// 付け替える(仕様 §9 ―― 設定の側も共通の付け替えで揃う)。ブックマークは、作れればその場で(許可がある)、作れなければ以前の控え
    /// (`legacyBookmarks`、`FolderSettingBookmarks` の名残)を使う。在らない・リンクそのものでも、パスだけの記録を作る(判定が「見つからない」
    /// 「綴り違い」と答えられるように)。登録した記録は確かめに掛ける。
    ///
    /// **ネットワークのボリュームの上の設定は、パスだけで登録する**(以前の控えのブックマークは使う)。確かめは判定に任せる ―― 判定は
    /// マウントごとに期限を付けるが、ここで共有に触ると期限が無く、電源の切れた NAS の上の設定が 1 つあると(SMB で 30 秒、ハードマウントの
    /// NFS では戻らない)同じ回のローカルの設定も登録されず、起動時の後続の仕事(以前のブックマークの引き取り・記録の掃除)まで止まった
    /// (2026-12-07、PR #5 のレビュー)。マウントの見分けは判定と同じマウント表の文字列だけ(`makeJudgementContext`。パスには触らない)。
    func registerFolderSettings(_ paths: some Sequence<String>, legacyBookmarks: [String: Data] = [:]) async {
        let pending = Array(Set(paths.map(MountTable.normalized)).filter { !$0.isEmpty && index[$0] == nil })
        guard !pending.isEmpty else { return }
        let makeContext = makeJudgementContext
        let facts = await FileIO.perform { () -> [FileRegistration.Facts] in
            let mounts = makeContext().mounts
            return pending.map { path in
                // **範囲外(意図してこのまま)**: マウントの見分けはパスの文字列だけなので、リンクの綴り(`~/nas → /Volumes/NAS`)で保存
                // された設定はローカル扱いになり、ここで期限なしに `inspect` する。以前の版のリンクの綴りの設定と、つながったまま応答しない
                // 共有が重なったときだけで、最初の判定で綴り違い(`respelled`)として実体のパスへ直れば以後はネットワーク扱いになる。まれな
                // 重なりのために、ここへリンクの解決を足さない(2026-12-07、PR #5 の振り分け docs/plans/pr5-review-triage-2026-12-07.md の 8 回目。ネットワーク
                // の扱いの指摘の 2 回目として利用者へ報告済み)。
                if let entry = mounts.entry(containing: path), !entry.isLocal {
                    return FileRegistration.Facts(path: path, isDirectory: true, bookmark: legacyBookmarks[path], node: nil)
                }
                let url = URL(filePath: path, directoryHint: .isDirectory)
                if case .accepted(let found) = FileRegistration.inspect(url, makesBookmark: true) {
                    return FileRegistration.Facts(
                        path: path, isDirectory: true, bookmark: found.bookmark ?? legacyBookmarks[path], node: found.node)
                }
                return FileRegistration.Facts(path: path, isDirectory: true, bookmark: legacyBookmarks[path], node: nil)
            }
        }
        guard !didRelease else { return }
        var registered: Set<String> = []
        for fact in facts where index[fact.path] == nil {
            registerRow(fact, saving: false)
            registered.insert(fact.path)
        }
        guard !registered.isEmpty else { return }
        save()
        scheduleJudgement(paths: registered)
    }

    // MARK: - 判定

    /// 確かめを頼む(契機は仕様 §3: 起動・アプリへ切り替えたとき・ボリュームの着脱・アプリ自身のファイル操作の後・使うとき)。
    /// `paths` が nil なら全部。回が始まる前の頼みはその回へ、始まった後の頼みは次の回へまとめる(`queuedJudgement` のコメント)。
    func scheduleJudgement(paths: Set<String>? = nil) {
        guard !didRelease else { return }
        let requested: JudgementScope = paths.map { .paths(Set($0.map(MountTable.normalized))) } ?? .all
        queuedJudgement = queuedJudgement.map { $0.merged(with: requested) } ?? requested
        guard judgementTask == nil else { return }
        startJudgement()
    }

    /// 起動のほか、アプリへ切り替えたとき・ボリュームを着脱したときに、**全部の記録**を確かめる(仕様 §3。2026-12-06、段 3d)。
    /// 見つけた移動は `onFoundRelocations` からアプリの中の移動と同じ知らせへ流れるので、保存データだけの本(読書位置・ブックマーク・
    /// メタデータ)も、アプリの外で名前を変えた・移したら付いていく。以前は起動時に 1 回だけ、別の見回り(ExternalMoveSweeper)が
    /// 行ごとのブックマークを解いて探していた。
    ///
    /// AppStores が起動時の仕事として呼ぶ(テストの中では AppStores は呼ばない)。
    ///
    /// メインに載る仕事(2 万件で見積もり): 回の始めに材料の写しを配列へ(記録の属性は読まない ―― `cachedProbes`)、終わりに答えを
    /// 辞書へ写して前の答えと比べる。どちらも辞書の引き・写しだけで数 ms〜十数 ms(`lastJudgementMainCost` で測れる ――
    /// FileIdentityScaleTests が上限を見る)。保存は見つけた移動があるときだけ(付け替えの側で)。
    /// ファイルに触るのは FileIO の上だけ(在る物は lstat と実体のパスで 1 件 10 µs ほど、無い物だけブックマークを解く)。
    ///
    /// - Parameters:
    ///   - appCenter / workspaceCenter: 契機の知らせを受ける箱。**テストの口**(テストは自分の箱を渡して知らせを送る ―― 共有の箱へ
    ///     アプリへの切り替え・着脱の知らせを送ると、テストホストのほかのストアまで動く)。既定はアプリの本物の箱。
    func startAutomaticJudgement(
        appCenter: NotificationCenter = .default,
        workspaceCenter: NotificationCenter = NSWorkspace.shared.notificationCenter
    ) {
        guard automaticJudgementObservers.isEmpty, !didRelease else { return }
        let schedule: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleJudgement() }
        }
        let center = appCenter
        automaticJudgementObservers = [
            (center, center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main,
                                        using: schedule)),
            (workspaceCenter, workspaceCenter.addObserver(forName: NSWorkspace.didMountNotification, object: nil,
                                                          queue: .main, using: schedule)),
            (workspaceCenter, workspaceCenter.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil,
                                                          queue: .main, using: schedule)),
        ]
        scheduleJudgement()
    }

    private func stopAutomaticJudgement() {
        for observer in automaticJudgementObservers { observer.center.removeObserver(observer.token) }
        automaticJudgementObservers = []
    }

    /// **使うときの判定**(仕様 §3「その物を使うとき(開く・表示する)」。2026-12-06、段 3d の 2)。並べた本の在る・無いを画面に出す所
    /// (メタデータの編集・保存データの掃除のウインドウ・メタデータ生成の「行の無い本は記録どおりの場所に在るか」)が通る。
    ///
    /// - 記録の在るパスは、ふだんの判定の列に並ぶ(見つけた移動は `onFoundRelocations` から流れ、付け替えの知らせで画面の行が動く)。
    /// - 記録の無いパス(ブックマークも番号も持たない行 ―― ファイル名から読んだだけのメタデータの行など)は、パスだけの材料で同じ判定に
    ///   かけ、答えを返すだけ(記録は作らない・`statusByPath` に出さない)。ブックマークが無いので、答えは在る / 未接続 / 見つからない /
    ///   確かめられないのどれか。
    ///
    /// 以前は画面ごとに 4 つの表の行のブックマークを集めて自前で確かめ(`BookExistenceProbe`)、メタデータの編集は見つけた移動を自分で
    /// 付け替えていた。
    ///
    /// - Returns: 渡したパス(綴りはそのまま)→ 状況。答えの無いパス(確かめている間に付け替わった記録)は入らない。
    func judgeForUse(paths: some Sequence<String>) async -> [String: FileJudgement.Status] {
        let split = splitByRecord(paths)
        var recordedPaths = split.recorded
        var unrecordedProbes = split.unrecorded
        let recorded = Set(split.recorded.values)
        if !recorded.isEmpty {
            scheduleJudgement(paths: recorded)
            await waitForJudgement()
            // 待つ間に記録がそのパスを離れた(判定が「動いた」と見つけて付け替えた ―― アプリへ切り替えたときの回など)パスは、答えが
            // 残らない。記録の無いパスと同じくパスだけで確かめ直す(そのパスには無い、と答える)。以前は答えの無いまま返し、呼ぶ側が
            // 「分からない」と読んで、Finder で名前を変えた本の「直前の本へ戻る」が押せたままになった(2026-12-07、PR #5 のレビュー)。
            for (given, normalized) in split.recorded where statusByPath[normalized] == nil && cachedProbes[normalized] == nil {
                recordedPaths[given] = nil
                unrecordedProbes[given] = FileJudgement.Probe(
                    path: normalized, isDirectory: BookFileName.bookExtension(forBookID: normalized).isEmpty, bookmark: nil)
            }
        }
        let unrecorded = unrecordedProbes.isEmpty ? [:] : await judgeWithoutPublishing(Array(unrecordedProbes.values))
        guard !didRelease else { return [:] }
        var result: [String: FileJudgement.Status] = [:]
        for (given, normalized) in recordedPaths { result[given] = statusByPath[normalized] }
        for (given, probe) in unrecordedProbes { result[given] = unrecorded[probe.path] }
        return result
    }

    /// **流さない判定**: 答えを返すだけで、見つけた移動を流さず、`statusByPath` も書き換えない。アプリの中の変更の直後に、その変更が
    /// 関わる本を確かめ直す所(メタデータの編集。2026-10-04 のレビューの R4-3)が使う ―― 旧 → 新が分かっていて付け替えは
    /// `AppStores` が起きた順に当てるのに、ここで「外での移動」として流すと、調べている間に次の操作(⌘Z で戻すなど)の付け替えが先に
    /// 並んだとき、古い写しが後から当たる。
    func judgeWithoutFollowing(paths: some Sequence<String>) async -> [String: FileJudgement.Status] {
        let split = splitByRecord(paths)
        var probes = split.unrecorded
        for (given, normalized) in split.recorded {
            if let probe = cachedProbes[normalized] { probes[given] = probe }
        }
        let judged = await judgeWithoutPublishing(Array(probes.values))
        guard !didRelease else { return [:] }
        return probes.compactMapValues { judged[$0.path] }
    }

    /// 渡したパスを、記録の在るもの(渡した綴り → 正規化したパス)と無いもの(渡した綴り → パスだけの材料)に分ける。メインで 1 件
    /// あたり正規化と辞書の引きだけ(記録の属性は読まない ―― `cachedProbes`)。
    private func splitByRecord(_ paths: some Sequence<String>)
        -> (recorded: [String: String], unrecorded: [String: FileJudgement.Probe]) {
        _ = index
        var recorded: [String: String] = [:]
        var unrecorded: [String: FileJudgement.Probe] = [:]
        for given in paths {
            let normalized = MountTable.normalized(given)
            if cachedProbes[normalized] != nil {
                recorded[given] = normalized
            } else {
                unrecorded[given] = FileJudgement.Probe(
                    path: normalized, isDirectory: BookFileName.bookExtension(forBookID: normalized).isEmpty, bookmark: nil)
            }
        }
        return (recorded, unrecorded)
    }

    /// 材料を、ふだんの判定と同じ 1 回ぶんの手順(ネットワークのボリュームの期限つき)で確かめ、正規化したパス → 状況で返す。
    private func judgeWithoutPublishing(_ probes: [FileJudgement.Probe]) async -> [String: FileJudgement.Status] {
        guard !probes.isEmpty, !didRelease else { return [:] }
        let results = await Self.judgePass(
            probes, makeContext: makeJudgementContext, judge: judgeProbe, remoteLimit: remoteJudgementLimit,
            busyMounts: busyRemoteMounts)
        return Dictionary(results, uniquingKeysWith: { first, _ in first })
    }

    /// 判定の回が走っている(または頼まれて待っている)か。待ち合わせる側(`AutoRenameService.waitUntilIdle`)が読む。
    var isJudging: Bool { judgementTask != nil }

    /// 走っている判定(頼まれて待っている分も)が済むまで待つ。テストと、使う前に確かめる入口のため。
    func waitForJudgement() async {
        while let task = judgementTask {
            await task.value
            // 済んだ Task が残っていたら(外し忘れ)、待ち直さずに抜ける(上の外し方のコメント)。
            if judgementTask == task { break }
        }
    }

    /// 列が空になるまで回す 1 本の Task。回ごとに、その時点で頼まれている分の材料を写してから FileIO へ渡す。
    private func startJudgement() {
        let makeContext = makeJudgementContext
        let judge = judgeProbe
        let remoteLimit = remoteJudgementLimit
        let busyMounts = busyRemoteMounts
        judgementTask = Task { @MainActor [weak self] in
            let clock = ContinuousClock()
            while true {
                let takeStart = clock.now
                guard let probes = self?.takeQueuedProbes() else { break }
                let takeCost = clock.now - takeStart
                let results = await Self.judgePass(
                    probes, makeContext: makeContext, judge: judge, remoteLimit: remoteLimit, busyMounts: busyMounts)
                guard let self, !self.didRelease else { break }
                self.judgementPassCount += 1
                let applyStart = clock.now
                let found = self.applyJudgement(results)
                // 付け替えの知らせを流した先(onFoundRelocations)の仕事は測らない(`lastJudgementMainCost` のコメント)。
                self.lastJudgementMainCost = takeCost + (clock.now - applyStart)
                if let found { self.deliverFoundRelocations(found) }
            }
            // **待っている側(waitForJudgement)のため、どの道でも外す。** 手放した後に早く返る道で外し忘れると、待つ側が済んだ Task を
            // 待ち直し続けてメインアクターを占有した(2026-12-06、段 2 の全体テストで止まった)。ここまでの間に await は無いので、列が
            // 空と分かってから外すまでの間に頼みが割り込むことはない。
            guard let self else { return }
            self.judgementTask = nil
            guard !self.didRelease else { return }
            self.judgementFinished.send()
        }
    }

    /// 1 回ぶんの判定(仕様 §3 の「応答しない共有で待つのは期限つき」。2026-12-06、段 3d)。
    ///
    /// ローカルの記録は 1 回の FileIO でまとめて確かめる。ネットワークのボリュームの記録は、マウントごとに束に分け、束ごとに期限を
    /// 付けて確かめる。期限を過ぎたら、そのボリュームの残り(過ぎた束を含む)は**確かめられない**(仕様 §9: 期限まで待って
    /// 「確かめられない」)にして、ほかの記録の答えを待たせない。以前は全部を 1 回の FileIO で順に確かめ、応答しない共有の上の記録が
    /// 1 件あると、その回の答え ―― コレクションの淡色や、外で動いた本の付け替え ―― がまるごと止まった(コレクションの本だけを確かめて
    /// いた頃からの穴で、全部の記録を確かめるようにして範囲が広がった)。
    ///
    /// マウントの見分けはマウント表の文字列だけ(`entry(containing: path)`。パスには触らない)。取り外したボリュームのパスは起動
    /// ボリュームの上に見えるのでローカルの側(lstat はすぐ「無い」と答える)。
    nonisolated private static func judgePass(
        _ probes: [FileJudgement.Probe], makeContext: @escaping @Sendable () -> FileJudgement.Context,
        judge: @escaping @Sendable (FileJudgement.Probe, FileJudgement.Context) -> FileJudgement.Status,
        remoteLimit: Duration, busyMounts: OSAllocatedUnfairLock<Set<String>>
    ) async -> [(String, FileJudgement.Status)] {
        struct LocalPass: Sendable {
            var context: FileJudgement.Context
            var results: [(String, FileJudgement.Status)]
            var remote: [(mountPoint: String, probes: [FileJudgement.Probe])]
        }
        let local = await FileIO.perform(qos: .utility) { () -> LocalPass in
            let context = makeContext()
            var results: [(String, FileJudgement.Status)] = []
            results.reserveCapacity(probes.count)
            var remote: [String: [FileJudgement.Probe]] = [:]
            for probe in probes {
                if Cancellation.isRequestedInCurrentScope { break }
                if let entry = context.mounts.entry(containing: probe.path), !entry.isLocal {
                    remote[entry.mountPoint, default: []].append(probe)
                    continue
                }
                results.append((probe.path, judge(probe, context)))
            }
            return LocalPass(context: context, results: results,
                             remote: remote.sorted { $0.key < $1.key }.map { ($0.key, $0.value) })
        }
        var results = local.results
        let context = local.context
        for group in local.remote {
            // 前の回の確かめがまだ戻っていない(上の busyRemoteMounts のコメント)。
            let isBusy = busyMounts.withLock { busy in
                if busy.contains(group.mountPoint) { return true }
                busy.insert(group.mountPoint)
                return false
            }
            guard !isBusy else {
                results += group.probes.map { ($0.path, .unverifiable) }
                continue
            }
            // この束の仕事が、期限を過ぎた後もまだ走っているか(過ぎた後に戻ったら、その仕事が印を外す)。
            enum ChunkState { case running, finished, abandoned }
            var keepsMark = false
            var start = 0
            while start < group.probes.count {
                let chunk = Array(group.probes[start ..< min(start + remoteJudgementChunk, group.probes.count)])
                let mountPoint = group.mountPoint
                let state = OSAllocatedUnfairLock(initialState: ChunkState.running)
                do {
                    let judged = try await FileIO.withDeadline(remoteLimit) {
                        let judged = await FileIO.perform(qos: .utility) { () -> [(String, FileJudgement.Status)] in
                            var judged: [(String, FileJudgement.Status)] = []
                            for probe in chunk {
                                if Cancellation.isRequestedInCurrentScope { break }
                                judged.append((probe.path, judge(probe, context)))
                            }
                            return judged
                        }
                        let wasAbandoned = state.withLock { current -> Bool in
                            defer { current = .finished }
                            return current == .abandoned
                        }
                        if wasAbandoned { _ = busyMounts.withLock { $0.remove(mountPoint) } }
                        return judged
                    }
                    results += judged
                    start += chunk.count
                } catch {
                    // 期限切れ。過ぎた束の仕事は戻るまで走り続ける(期限は待つのをやめるだけ ―― FileIO.withDeadline)。まだ走って
                    // いれば印を残し、戻ったときにその仕事が外す。もう戻っていれば、ここで外す。
                    keepsMark = state.withLock { current -> Bool in
                        guard current == .running else { return false }
                        current = .abandoned
                        return true
                    }
                    results += group.probes[start...].map { ($0.path, .unverifiable) }
                    break
                }
            }
            if !keepsMark { _ = busyMounts.withLock { $0.remove(group.mountPoint) } }
        }
        return results
    }

    /// 列から 1 回ぶんを取り出し、その材料の写しを返す(列が空、または手放した後なら nil)。
    private func takeQueuedProbes() -> [FileJudgement.Probe]? {
        guard !didRelease, let scope = queuedJudgement else {
            queuedJudgement = nil
            return nil
        }
        queuedJudgement = nil
        _ = index
        switch scope {
        case .all: return Array(cachedProbes.values)
        case .paths(let paths): return paths.compactMap { cachedProbes[$0] }
        }
    }

    /// 答えを `statusByPath` へ写す。見つけた移動(綴り直しと「動いた」)を返す(流すのは呼ぶ側 ―― `deliverFoundRelocations`)。
    private func applyJudgement(_ results: [(String, FileJudgement.Status)]) -> FileSystemChange? {
        var statuses = statusByPath
        var found: [FileSystemChange.Relocation] = []
        for (path, status) in results {
            // 判定の最中に付け替わった記録(そのパスにもう記録が無い)には、この回の結果を当てない。
            guard index[path] != nil else { continue }
            statuses[path] = status
            switch status {
            case .respelled(let canonical):
                found.append(.init(from: URL(filePath: path), to: URL(filePath: canonical)))
            case .moved(let destination):
                // **判定の側でブックマークを控えない(意図して)**: 控えると、付け替えが見送られた(開いている本・同じパスは 1 回だけ)
                // ときに残り、後で同じパスへ動いた別の物へ渡りえた。まれな場面だが保存データに触れるので、安全側に倒して控えを削り、判定も
                // ブックマークを取り直さなくした(2026-12-07、PR #5 の振り分け docs/plans/pr5-review-triage-2026-12-07.md の 6・8 回目)。
                // 付け替えた記録は今のブックマークのまま(ブックマークは動いても解ける)で、新しい場所で作り直せれば `refreshBookmarks` が書く。
                found.append(.init(from: URL(filePath: path), to: URL(filePath: destination)))
            default:
                break
            }
        }
        if statuses != statusByPath { statusByPath = statuses }
        return found.isEmpty ? nil : .foundOutsideTheApp(found)
    }

    /// 判定が見つけた移動を、アプリの中の移動と同じ知らせへ流す(`onFoundRelocations`)。
    private func deliverFoundRelocations(_ change: FileSystemChange) {
        onFoundRelocations?(change)
    }

    /// 本を開いたときに見つけた外での移動(`AppState.open`。目の前の本の番号で記録を引き、記録が別のパスにあった)。記録はその場で
    /// 付け替え(続く登録・開く処理が新しいパスで記録を引く)、ほかの受け手(履歴・アプリの控え・自動登録フォルダ・メタデータ生成の母体・
    /// 外部のカバー画像…)へは、判定が見つけた移動と同じ道で流す(`onFoundRelocations` → `AppStores.handleFileSystemChange`)。以前は
    /// 記録だけを付け替え、知らせを流さなかったので、古いパスの履歴の行は記録もブックマークも失って開けなくなった(2026-12-07、PR #5 の
    /// レビュー)。届いた知らせで記録をもう一度付け替えても、もう動いた後なので何もしない。
    func relocateFoundOnOpen(_ change: FileSystemChange) {
        relocate(change)
        onFoundRelocations?(change)
    }

    // MARK: - フォルダのアクセス許可(段 10)

    /// 許可 1 件(印の付いた記録の写し。記録の属性は読まない ―― `cachedProbes`)。
    struct AccessGrant: Equatable, Sendable {
        /// 記録のパス(許可の鍵。付け替えで変わる)。
        let path: String
        /// 開くときに解決するブックマーク(記録のもの)。作れなかった記録は nil で、開けない。
        let bookmark: Data?
    }

    /// 許可の一覧(パスの順)。メインで許可の数だけの辞書の引き。
    var accessGrants: [AccessGrant] {
        _ = index
        return grantPaths.sorted().map { AccessGrant(path: $0, bookmark: cachedProbes[$0]?.bookmark) }
    }

    func isAccessGrant(_ path: String) -> Bool {
        _ = index
        return grantPaths.contains(MountTable.normalized(path))
    }

    /// 許可する(`FolderAccessStore.add`)。記録を登録し(在れば今の値で更新)、印を付けて保存する。
    func grantAccess(_ facts: FileRegistration.Facts) {
        guard !didRelease else { return }
        let record = registerRow(facts, saving: false)
        record.keepsAccessOpen = true
        grantPaths.insert(record.path)
        save()
    }

    /// 許可を取り消す(印を外すだけ。記録はほかの機能が指していれば残り、指されていなければ次の起動時の掃除が消す)。
    func revokeAccess(paths: some Sequence<String>) {
        guard !didRelease else { return }
        var changed = false
        for path in paths.map(MountTable.normalized) where grantPaths.remove(path) != nil {
            index[path]?.keepsAccessOpen = false
            changed = true
        }
        if changed { save() }
    }

    /// 以前の版が UserDefaults に持っていた許可の一覧を、記録へ写して印を付ける(段 10 の決定 1。起動時、許可を開く前に 1 回 ――
    /// `FolderAccessStore.init`。「すべてのデータを削除」の後も同じ手順で取り込み直す)。パスはブックマークの中身から読む(ファイルに
    /// 触らない)。保存は 1 回。
    ///
    /// 記録は 1 フォルダ 1 つなので、**同じフォルダの許可が何件もあれば、開けるもの(`isUsable`)を後から足したほうから選ぶ**。どれも
    /// 開けなければ後から足したもの。記録が在り、どの許可も開けないときは、記録のブックマークが開けるならそれを残す。以前の一覧は同じ
    /// フォルダを重ねて持てたので、先に写したほうをそのまま残すと、解けない古い許可だけが残って許可が効かなくなった(2026-12-07、
    /// Debug の保存データ ―― 別のアプリの入れ物から写した許可が並んでいた ―― で実際に起きた)。
    /// - Parameter isUsable: そのブックマークで開けるか(`FolderAccessStore.legacyBookmarkIsUsable`。ローカルはその場で解く)。
    /// - Returns: 印を付けた記録の数。
    @discardableResult
    func adoptLegacyAccessGrants(_ bookmarks: [Data], isUsable: (Data) -> Bool = { _ in true }) -> Int {
        guard !didRelease, !bookmarks.isEmpty else { return 0 }
        var order: [String] = []
        var candidatesByPath: [String: [Data]] = [:]
        for data in bookmarks {
            guard let recorded = FolderAccessStore.recordedPath(of: data) else { continue }
            let path = MountTable.normalized(recorded)
            guard !path.isEmpty else { continue }
            if candidatesByPath[path] == nil { order.append(path) }
            candidatesByPath[path, default: []].append(data)
        }
        for path in order {
            guard let candidates = candidatesByPath[path], let latest = candidates.last else { continue }
            let existing = index[path]
            // 開けるかを解いて確かめるのは、同じフォルダの許可が重なっているとき(許可が何件も、または記録のブックマークも在る)だけ。
            // 1 件だけなら解かずにそれを使う(ローカルの許可をメインで解く回数を、選ぶ必要のある場面に絞る ―― 2026-12-07、PR #5 の振り分け)。
            let chosen: Data
            if candidates.count == 1, existing?.bookmarkData == nil {
                chosen = latest
            } else {
                chosen = candidates.reversed().first(where: isUsable)
                    ?? existing?.bookmarkData.flatMap { isUsable($0) ? $0 : nil }
                    ?? latest
            }
            let record: FileRecord
            if let existing {
                record = existing
                if record.bookmarkData != chosen {
                    record.bookmarkData = chosen
                    cachedProbes[path] = FileJudgement.Probe(path: path, isDirectory: record.isDirectory, bookmark: chosen)
                }
            } else {
                record = registerRow(FileRegistration.Facts(path: path, isDirectory: true, bookmark: chosen, node: nil), saving: false)
            }
            record.keepsAccessOpen = true
            grantPaths.insert(path)
        }
        save()
        return order.count
    }

    /// 「すべてのデータを削除」でストアを消す前に、許可のブックマークを書き出す(段 10 の決定 1。次の起動で `adoptLegacyAccessGrants`
    /// が取り込み直す)。ブックマークを持たない許可は書き出せない(開けない許可なので、失っても読めるものは変わらない)。
    func accessGrantBookmarksForReset() -> [Data] {
        accessGrants.compactMap(\.bookmark)
    }

    // MARK: - 場所を指定…

    /// 「場所を指定…」で選ばれた先へ付け替える(仕様 §6。流れは `FileLocating`)。付け替えそのものは、アプリの中の移動・判定が
    /// 見つけた移動と同じ 1 本の入口(`FileSystemChangeCenter` → `relocate(_:)`)を通る。
    ///
    /// 選んだ先のブックマークは、パネルが渡した URL から作ったもの(`FileRegistration.inspect`)を記録へ書く(パネルの許可がある
    /// うちに作ったもの。パスから組み立てた URL では、許可したフォルダの外で作れない)。古いパスに記録があれば、付け替わった記録へ
    /// (`refreshedBookmarks`)。**記録の無いパス(ファイル名から読んだだけのメタデータの行など)は、付け替えを流した後で選んだ先を
    /// 登録する** ―― 以前は持たせずに捨てていたので、許可したフォルダの外の本は付け替えた後に開けなかった(`StoredBookLocator` は
    /// 記録のブックマークで開く。2026-12-07、PR #5 のレビュー)。登録した記録は付け替わった行が指すので、起動時の掃除にも残る。
    /// - Returns: 付け替えを流せたか(つなぐ先が無い・開いている本だけだった、なら false)。
    @discardableResult
    func relocateAtUserRequest(_ moves: [(from: String, to: FileRegistration.Facts)]) -> Bool {
        guard let onUserRelocations, !moves.isEmpty else { return false }
        var relocations: [FileSystemChange.Relocation] = []
        var unrecorded: [FileRegistration.Facts] = []
        for move in moves {
            let from = MountTable.normalized(move.from), to = MountTable.normalized(move.to.path)
            if index[from] != nil {
                if let bookmark = move.to.bookmark { refreshedBookmarks[RelocationKey(from: from, to: to)] = bookmark }
                chosenNodes[RelocationKey(from: from, to: to)] = ChosenNode(node: move.to.node)
            } else {
                unrecorded.append(move.to)
            }
            let hint: URL.DirectoryHint = move.to.isDirectory ? .isDirectory : .notDirectory
            relocations.append(.init(from: URL(filePath: from, directoryHint: hint), to: URL(filePath: to, directoryHint: hint)))
        }
        guard onUserRelocations(.foundOutsideTheApp(relocations)) else {
            // 流せなかった付け替えのブックマークは残さない(RelocationKey のコメント)。
            for move in moves {
                let key = RelocationKey(from: MountTable.normalized(move.from), to: MountTable.normalized(move.to.path))
                refreshedBookmarks[key] = nil
                chosenNodes[key] = nil
            }
            return false
        }
        // 記録の無い物の選んだ先を登録する。付け替えの知らせは少し後(FileSystemChangeCenter のまとめる間隔の後)に届くので、登録が先に
        // なる。古いパスに記録が無いので、付け替えで動く記録は無く、先に登録しても困らない(先に在る記録は、移った先の記録として残る ――
        // `relocate` の「移った先に既に記録があれば」)。同じパスに記録が在れば `registerRow` は今の値で更新するだけ。
        guard !didRelease, !unrecorded.isEmpty else { return true }
        for facts in unrecorded { registerRow(facts, saving: false) }
        save()
        return true
    }

    /// 自分の確かめで「見つからない」とした本に「場所を指定…」を出してよいか(`FileJudgement.Status.offersLocating`)。最後の判定が
    /// ゴミ箱の中なら出さない。最後の判定が無い・別の答え(画面の確かめのほうが新しい)なら、画面の答えに従って出す。
    func offersLocating(forMissingPath path: String) -> Bool {
        statusByPath[MountTable.normalized(path)] != .inTrash
    }

    /// `path` と同じフォルダに在った、いま「見つからない」本の記録のパス(仕様 §6 の「ほかの見つからない本」の候補)。判定の答えの写し
    /// (`statusByPath`)だけをなめる ―― ファイルにも記録の属性にも触らない(2 万件で文字列の比べ 2 万回)。
    ///
    /// 候補は**「場所を指定…」を出す物だけ**(`offersLocating` ―― ゴミ箱の中は戻せば付いていくので動かさない)で、**本でない記録**
    /// (フォルダの設定・書き出し先・書き出し用のカバー画像 ―― `nonBookPaths`)は入れない。指した物が本でない(フォルダの設定の
    /// 「場所を指定…」)なら、ほかの本は探さない。以前はゴミ箱の中の本や、同じ名前の物が新しいフォルダに在ったフォルダの設定まで
    /// 「ほかの本」として並べ、OK 1 回で無関係な物へ付け替えた(2026-12-07、PR #5 のレビュー)。
    func notFoundPaths(besides path: String) -> [String] {
        let normalized = MountTable.normalized(path)
        let nonBooks = nonBookPaths?() ?? []
        guard !nonBooks.contains(normalized) else { return [] }
        let parent = (normalized as NSString).deletingLastPathComponent
        return statusByPath.compactMap { candidate, status in
            guard status.offersLocating, candidate != normalized, !nonBooks.contains(candidate),
                  (candidate as NSString).deletingLastPathComponent == parent else { return nil }
            return candidate
        }.sorted()
    }

    // MARK: - 付け替え

    /// 付け替えの入口(仕様 §5)。アプリの操作・判定・「場所を指定…」のすべてがここを通る(`AppStores.handleFileSystemChange` の先頭)。
    /// フォルダを付け替えれば、その下の記録もまとめて付け替わる(前方一致 ―― `FileSystemChange.Relocator`)。
    ///
    /// - 移った先に既に記録があれば 1 つにまとめ(1 パス 1 行)、**同定の値(ブックマーク・番号・フォルダか)は動いてきた記録のもの**に
    ///   する(移った先に今在るのは動いてきた物。先の判定の答えは捨てる ―― 下の「移った先に、動かない記録がある」の枝)。行の側の決まり
    ///   (移った先に行がある表は付け替えない)は `BookRelocationPlan` のまま。
    /// - 「置き換える」でゴミ箱へ行かずに消えた物の記録は消す(そのパスの新しい物は、使われたときに登録される)。
    func relocate(_ change: FileSystemChange) {
        let trashed = Set(change.replacedIntoTrash.map { MountTable.normalized($0.from.path) })
        var changed = false
        // 判定の答えは写しで書き換えて 1 回で戻す(pruneUnreferenced と同じ理由)。
        var replacedStatuses = statusByPath
        for url in change.replaced where !trashed.contains(MountTable.normalized(url.path)) {
            let path = MountTable.normalized(url.path)
            if let record = index[path] {
                modelContext.delete(record)
                cachedIndex?[path] = nil
                cachedProbes[path] = nil
                moveNode(from: path, to: nil)
                replacedStatuses[path] = nil
                grantPaths.remove(path)
                changed = true
            }
        }
        if replacedStatuses.count != statusByPath.count { statusByPath = replacedStatuses }
        // 置き換えられた物が先にゴミ箱へ出て、そこへ移してきた物が入る(BookRecordRelocator.apply と同じ並べ方)。
        let relocations = change.replacedIntoTrash + change.relocations + change.returnedFromTrash
        if !relocations.isEmpty {
            var ordered = FileSystemChange(relocations: relocations)
            ordered.relocationsAreSimultaneous = change.relocationsAreSimultaneous
            let relocator = ordered.relocator()
            var moves: [(record: FileRecord, from: String, to: String)] = []
            for (path, record) in index {
                guard let destination = relocator.relocatedPath(for: path), destination != path else { continue }
                moves.append((record, path, MountTable.normalized(destination)))
            }
            if !moves.isEmpty {
                changed = true
                // 動く記録を一度すべて外し、動かない記録だけの索引へ順に置いていく。
                var rebuilt = index
                var probes = cachedProbes
                var statuses = statusByPath
                var moving: [String: FileJudgement.Probe] = [:]
                // 番号の写しも、動くものを先にすべて外してから置き直す(A → B と B → C が同じ知らせにあると、1 つずつ動かしたのでは
                // A の番号が B の番号を上書きした後に B が動く)。
                var movingNodes: [String: FileIdentityChecks.PersistentNode] = [:]
                // 許可の印も同じく、動くものを先に外してから置き直す。
                var movingGrants: Set<String> = []
                for move in moves {
                    rebuilt[move.from] = nil
                    statuses[move.from] = nil
                    moving[move.from] = probes.removeValue(forKey: move.from)
                    if let node = nodeByPath[move.from] { movingNodes[move.from] = node }
                    moveNode(from: move.from, to: nil)
                    if grantPaths.remove(move.from) != nil { movingGrants.insert(move.from) }
                }
                var refreshNeeded: [(path: String, isDirectory: Bool)] = []
                for move in moves {
                    let isGrant = movingGrants.contains(move.from)
                    let key = RelocationKey(from: move.from, to: move.to)
                    let isDirectory = moving[move.from]?.isDirectory ?? move.record.isDirectory
                    // 「場所を指定…」のパネルが渡したブックマークと、選んだ物の番号(どちらも移った先の物のもの)。
                    let refreshed = refreshedBookmarks.removeValue(forKey: key)
                    let chosen = chosenNodes.removeValue(forKey: key)
                    if let destination = rebuilt[move.to] {
                        // **移った先に、動かない記録がある(または先に同じ先へ動いた記録がある)**: 記録は 1 パス 1 つなので、移った先の
                        // 記録へまとめ、**同定の値はすべて動いてきた記録のものにする**(2026-12-07、PR #5 の 9 回目のレビュー・利用者の
                        // 判断)。付け替えの出どころのどれでも、移った先に今在るのは動いてきた物だから: アプリの操作(先は空いていた ――
                        // 埋まっていれば「置き換え」が先に記録を外す)・判定の「動いた」(動いた記録のブックマークが先へ解けた)・綴り直し
                        // (同じ物)・「場所を指定…」(パネルで今そこに在る物を選んだ)。移った先の記録の値は、そこから消えた前の物の
                        // ものか、パスだけの記録の空の値。以前はブックマークと番号を移った先の記録のまま残し、消えた巻の記録が在る所へ新しい
                        // 写しの名前を変えて置くと、写しのブックマークを捨てて開けなくなり、番号で引くと消えた巻を指した。
                        // 残すのは移った先の記録の側の印だけ(許可は、どちらかに付いていれば付ける)。本ごとの保存データの行は
                        // `BookRelocationPlan` の決まり(移った先に行があるストアでは付け替えない ―― 仕様 §5)のまま。
                        let bookmark = refreshed ?? (moving[move.from].map(\.bookmark) ?? move.record.bookmarkData)
                        let node = chosen.map(\.node) ?? movingNodes[move.from]
                        modelContext.delete(move.record)
                        destination.bookmarkData = bookmark
                        destination.inodeNumber = node?.inodeNumber
                        destination.volumeUUID = node?.volumeUUID
                        destination.isDirectory = isDirectory
                        destination.updatedAt = Date()
                        if isGrant { destination.keepsAccessOpen = true }
                        probes[move.to] = FileJudgement.Probe(path: move.to, isDirectory: isDirectory, bookmark: bookmark)
                        setNode(node, for: move.to)
                    } else {
                        // 記録そのものを動かす(属性は変わるものだけ書く ―― フォルダごと動かすと何千件にもなる)。
                        move.record.path = move.to
                        move.record.updatedAt = Date()
                        var bookmark = moving[move.from]?.bookmark
                        if let refreshed {
                            move.record.bookmarkData = refreshed
                            bookmark = refreshed
                        }
                        rebuilt[move.to] = move.record
                        probes[move.to] = FileJudgement.Probe(path: move.to, isDirectory: isDirectory, bookmark: bookmark)
                        // 「場所を指定…」で選んだ物の番号があればそれ(元の見つからない物の番号は別の物のもの)。無ければ動いた物の番号のまま。
                        if let chosen {
                            setNode(chosen.node, for: move.to)
                            move.record.inodeNumber = chosen.node?.inodeNumber
                            move.record.volumeUUID = chosen.node?.volumeUUID
                        } else if let node = movingNodes[move.from] {
                            setNode(node, for: move.to)
                        }
                    }
                    // ここからは、どちらの形でも同じ: 新しい場所でブックマークと番号を取り直す(パネルのブックマークがあれば要らない)。
                    // 判定の答えは、移った先の前の物についてのものかもしれないので捨てる(次の判定で決まる ―― アプリの操作の後は
                    // AppStores が確かめ直しを頼む)。
                    if refreshed == nil { refreshNeeded.append((move.to, isDirectory)) }
                    if isGrant { grantPaths.insert(move.to) }
                    touchedThisSession.insert(move.to)
                    statuses[move.to] = nil
                }
                cachedIndex = rebuilt
                cachedProbes = probes
                statusByPath = statuses
                refreshBookmarks(refreshNeeded)
            }
        }
        if changed { save() }
    }

    /// 付け替えた記録のブックマークを取り直す(仕様 §5)。取り直せなければ前のものを残す(APFS では古いブックマークも新しい場所へ
    /// 解ける ―― review §4-1)。スコープを開けている間は、パスから組み立てた URL からでも作れる(§4-8)。
    private func refreshBookmarks(_ targets: [(path: String, isDirectory: Bool)]) {
        guard !targets.isEmpty else { return }
        Task { @MainActor [weak self] in
            // 番号も取り直す(別のボリュームへ移した物は inode もボリュームも変わる。段 8b ―― 以前はここを行ごとの手がかりの
            // 取り直し(BookRelocationPlan.locators)が受け持っていた)。
            let made = await FileIO.perform(qos: .utility) { () -> [String: (Data?, FileIdentityChecks.PersistentNode?)] in
                var made: [String: (Data?, FileIdentityChecks.PersistentNode?)] = [:]
                for target in targets {
                    let url = URL(filePath: target.path, directoryHint: target.isDirectory ? .isDirectory : .notDirectory)
                    let data = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
                    let node = FileIdentityChecks.persistentNode(of: url)
                    if data != nil || node != nil { made[target.path] = (data, node) }
                }
                return made
            }
            guard let self, !self.didRelease, !made.isEmpty else { return }
            for (path, value) in made {
                // 取り直している間にまた動いた記録には当てない(そのパスの記録だけに書く)。
                guard let record = self.index[path] else { continue }
                if let data = value.0 {
                    record.bookmarkData = data
                    self.cachedProbes[path]?.bookmark = data
                }
                if let node = value.1, self.nodeByPath[path] != node {
                    record.inodeNumber = node.inodeNumber
                    record.volumeUUID = node.volumeUUID
                    self.setNode(node, for: path)
                }
            }
            self.save()
        }
    }

    // MARK: - 掃除

    /// この起動の間に登録・付け替えた記録のパス。起動時の掃除(`pruneUnreferenced`)は消さない ―― 本を開いた直後は、読書位置の行
    /// (400 ms の遅延保存)や履歴(裏で書く)がまだ無く、掃除から見ると「どこからも指されていない」に見える。
    private var touchedThisSession: Set<String> = []

    /// どこからも指されていない記録を消す(起動時に 1 回 ―― 仕様 §1。`AppStores.pruneUnreferencedFileRecords` が、起動の仕事の最後に
    /// 本の一覧 `KnownBooks`・フォルダの設定・履歴・前回の本・書き出し先・外部のカバー画像を集めて渡す)。2026-12-06 のブランチのレビューまで
    /// 呼ばれておらず、保存データを消した本・コレクションから外した本の記録(ブックマーク)が残り続けた。この起動で登録・付け替えた記録は
    /// 消さない(`touchedThisSession`)。辞書をなめるだけで、記録の属性は読まない。
    func pruneUnreferenced(keeping paths: Set<String>) {
        _ = index
        // 許可の印の付いた記録は残す(段 10。許可は記録そのもの ―― ほかの何にも指されていなくても消さない)。
        let keep = Set(paths.map(MountTable.normalized)).union(touchedThisSession).union(grantPaths)
        var removed = false
        // 判定の答えは写しを書き換えて最後に 1 回だけ戻す(`@Published` の辞書を 1 件ずつ書くと、そのたびに全体を写して知らせる ――
        // 数千件を消す起動で 2 万件の辞書を数千回。2026-12-07、PR #5 のレビュー)。
        var statuses = statusByPath
        for (path, record) in index where !keep.contains(path) {
            modelContext.delete(record)
            cachedIndex?[path] = nil
            cachedProbes[path] = nil
            moveNode(from: path, to: nil)
            statuses[path] = nil
            removed = true
        }
        if statuses.count != statusByPath.count { statusByPath = statuses }
        if removed { save() }
    }

    /// 保存する(`register(_:saving: false)` でまとめて登録した後に呼ぶ)。
    func save() {
        saveCount += 1
        storage.save("save()")
    }

    /// このストアが保存した回数(**テストのための口**。何冊もまとめて扱う経路が 1 冊ごとに保存していないかを数える ――
    /// `register` の saving のコメントの件)。
    private(set) var saveCount = 0
}
