import Foundation
import Synchronization

// **応答しないかもしれない場所の読み取り**(2026-12-27。計画 .claude/plans/stalled-reads-plan-2026-12-27.md)。
//
// マウントされたまま応答しない共有(電源を落とした NAS など)への読み取りは、いつまでも戻らないことがあり、止める手段も無い。以前は
// 期限・止まった場所を飛ばすこと・重ねないことを所ごとに書いていて、待つ長さが 2〜60 秒の 9 通りあり、無い所では 1 冊のために全部の本の
// 確かめが止まった。決まりはここにだけ置く:
//
// - **場所ごとに分けて同時に読む**。止まった場所は、ほかの場所の答えを待たせない。
// - **「応答しない」と見切るのは、1 件も進まない時間が `stallLimit` を過ぎたとき**。遅くても進んでいる間は切らない(進んだ印は
//   `FileAccess` の読み取りが返るたびに付く ―― `Cancellation.noteProgress`)。
// - **答えが無い(nil)は「応答しなかった」で、「無い」ではない**。呼ぶ側は前に分かっていた状態を残す。共有が戻らない代わりに失敗を返した
//   (`EIO`・`ETIMEDOUT` など。`ItemProblem.init(errno:)`)ときも nil。**接続が切れた失敗なら、止まったのと同じに扱う**(残りを 1 件ずつ
//   失敗するまで待たない)。**頼んだフォルダの中の 1 件だけの失敗は数えない**(読めた残りまで捨てない ―― `ReadProgress.note`)。
// - **止まった読み取りが残っている場所を、裏の仕事(`.soon`)は読み直さない**(止まったスレッドを積まない)。戻るか、ボリュームの付け外しで
//   忘れる。利用者が押した操作は、直っているかもしれないので読む。

nonisolated extension FileSystem {
    /// 「応答しない」と見切るまでの、1 件も進まない時間。macOS の SMB が、サーバーから何の返事も無いときに接続が切れたとみなす時間と同じ
    /// (`man nsmb.conf` の `max_resp_timeout` の既定)。
    static let stallLimit: Duration = .seconds(30)

    /// テストだけが入れる。
    @TaskLocal static var stalling: (any ReadStalling)?

    /// 1 つの場所を同時に読む数。自動登録フォルダ 20 個の走査は、4 で 31 ms、8 で 23 ms、それより増やしても変わらない(2026-12-27 の実測、
    /// 10 コア)。止まったときに残るスレッドが少ないほうを採る。
    private static let readersPerPlace = 8

    /// `items` を 1 件ずつ読む。答えの並びは `items` のまま。応答しなかった・取り消されて読まなかったものは nil。
    static func each<Item: Sendable, Answer: Sendable>(
        _ items: [Item], at path: (Item) -> String, urgency: Urgency = .userIsWaiting,
        _ body: @escaping @Sendable (Item, borrowing FileAccess) -> Answer
    ) async -> [Answer?] {
        await readEach(items.map(path), urgency) { Boxed(value: body(items[$0], $1)) }.map { ($0 as! Boxed<Answer>?)?.value }
    }

    /// 1 か所だけを読む。応答しなければ nil。
    static func read<Answer: Sendable>(
        at url: URL, urgency: Urgency = .userIsWaiting, _ body: @escaping @Sendable (borrowing FileAccess) -> Answer
    ) async -> Answer? {
        (await readEach([url.path], urgency) { Boxed(value: body($1)) }[0] as! Boxed<Answer>?)?.value
    }

    /// 答えを包む(答えの型が Optional でも、「応答しなかった」の nil と混ざらない)。
    private struct Boxed<Value: Sendable>: Sendable {
        let value: Value
    }

    /// `each` の本体(結果の型を消す理由は `perform` と同じ)。
    @concurrent private static func readEach(
        _ paths: [String], _ urgency: Urgency, _ body: @escaping @Sendable (Int, borrowing FileAccess) -> any Sendable
    ) async -> [(any Sendable)?] {
        let mounts = volumes()
        // 場所は親フォルダごとに 1 回だけ引く(マウントの表と比べるのは、その場の 1 回の stat より重い)。マウント先そのものは自分で引く。
        let roots = Set(mounts.all.map(\.rootPath))
        var known: [Substring: Place.Key] = [:]
        let places = Dictionary(grouping: paths.indices) { index -> Place.Key in
            let path = paths[index]
            let folder = roots.contains(path) ? path[...] : path[..<(path.lastIndex(of: "/") ?? path.startIndex)]
            if let key = known[folder] { return key }
            let key = Place.Key(
                root: stalling?.root(of: path) ?? mounts.volume(containing: path)?.rootPath ?? "/",
                isNetwork: NetworkVolumeReading.isOnNetworkVolume(fileURL(path: path, isFolder: false), mounts: mounts))
            known[folder] = key
            return key
        }.map { Place(key: $0, indices: $1, paths: paths, urgency: urgency, mounts: mounts) }
        await withTaskGroup(of: Void.self) { readers in
            for place in places {
                for _ in 0..<min(place.indices.count, readersPerPlace) { readers.addTask { await place.read(body) } }
            }
        }
        var answers = [(any Sendable)?](repeating: nil, count: paths.count)
        for place in places { place.state.withLock { for (index, answer) in $0.answers { answers[index] = answer } } }
        return answers
    }

    /// 1 回の頼みのうち、同じ場所の分。読み手(`readersPerPlace` 人)が順に 1 件ずつ取る。
    private final class Place: Sendable {
        struct Key: Hashable {
            let root: String
            let isNetwork: Bool
        }

        struct State {
            var next = 0
            var answers: [(Int, any Sendable)] = []
            /// この頼みの中で止まったパス。
            var stalled: [String] = []
        }

        let key: Key
        let indices: [Int]
        let paths: [String]
        let urgency: Urgency
        let mounts: VolumeTable
        let state = Mutex(State())
        private let testing = FileSystem.stalling

        init(key: Key, indices: [Int], paths: [String], urgency: Urgency, mounts: VolumeTable) {
            (self.key, self.indices, self.paths, self.urgency, self.mounts) = (key, indices, paths, urgency, mounts)
        }

        func read(_ body: @escaping @Sendable (Int, borrowing FileAccess) -> any Sendable) async {
            while true {
                let turn = Turn()
                let finished: Void? = try? await FileSystem.withDeadline {
                    await FileSystem.run(urgency: self.urgency) { access in
                        let progress = Cancellation.currentProgress
                        var stalledShares = self.stalledShares(access)
                        // 次に読む 1 件。共有は、止まったら残りを読まない。この Mac のボリュームは止まった 1 件だけを飛ばす(ほかのアプリが中身を出すクラウドの
                        // フォルダも同じボリュームの上にある ―― 1 件でこの Mac の全部を「応答しない」にしない)が、リンクの先が止まった共有なら読まない。
                        while !Cancellation.isRequestedInCurrentScope {
                            guard let index = self.state.withLock({ state -> Int? in
                                guard state.next < self.indices.count, !self.key.isNetwork || state.stalled.isEmpty else { return nil }
                                defer { state.next += 1 }
                                return self.indices[state.next]
                            }) else { break }
                            let place = self.key.isNetwork ? self.key.root : self.paths[index]
                            if self.urgency == .soon, Turn.stuck.withLock({ $0.values.contains(place) }) { continue }
                            if !stalledShares.isEmpty, let share = self.share(of: self.paths[index], access),
                               stalledShares.contains(share) { continue }
                            turn.state.withLock { $0.index = index }
                            progress?.reading.withLock { $0 = (self.paths[index], self.mounts, .none) }
                            self.testing?.wait(at: self.paths[index])
                            let answer = body(index, access)
                            let failure = progress?.reading.withLock { $0?.failure } ?? ReadProgress.PlaceFailure.none
                            switch turn.finish(failed: failure != .none) {
                            case .inTime: break
                            case .late: return
                            case .placeResponds:
                                // 待っていた画面が読み直す(テストの止めた場所の分は、ほかのテストの画面へ知らせない)。
                                if let testing = self.testing { testing.noteResponding() } else { VolumeNotices.shared.noteResponding() }
                                return
                            }
                            if failure == .connection {
                                self.state.withLock { $0.stalled.append(self.paths[index]) }
                                stalledShares = self.stalledShares(access)
                            } else if failure == .none || !self.key.isNetwork {
                                self.state.withLock { $0.answers.append((index, answer)) }
                            }
                            Cancellation.noteProgress()
                        }
                    }
                }
                guard finished == nil else { return }
                // 止まった。残りは新しいスレッドで続ける(止まったスレッドは、戻ったときに自分の答えを捨てて終わる)。
                guard let index = turn.giveUp(as: key.isNetwork ? key.root : paths[turn.index]) else { continue }
                state.withLock { $0.stalled.append(paths[index]) }
            }
        }

        /// この Mac のボリュームの項目のうち、止まったものがリンクしていた共有(場所そのものが共有なら、`take` が残りを読まない)。
        private func stalledShares(_ access: borrowing FileAccess) -> Set<String> {
            key.isNetwork ? [] : Set(state.withLock(\.stalled).compactMap { share(of: $0, access) })
        }

        /// リンクを辿った先が共有なら、そのマウント先(共有には触らない)。
        private func share(of path: String, _ access: borrowing FileAccess) -> String? {
            let isLocal = { (url: URL) in !NetworkVolumeReading.isOnNetworkVolume(url, mounts: self.mounts) }
            let reached = ItemFacts.resolvingLinks(FileSystem.fileURL(path: path, isFolder: false), access: access, mayRead: isLocal).reached
            return isLocal(reached) ? nil : mounts.volume(containing: reached.path)?.rootPath
        }
    }

    /// 読み手 1 人が続けて読む間。見切られた後に戻ってきた読み取りの答えを捨て、止まっている場所の控えを下ろす。
    private final class Turn: Sendable {
        struct State {
            var index: Int?
            var stuck: UUID?
        }

        let state = Mutex(State())
        /// 止まったまま戻らない読み取りの場所。
        static let stuck = Mutex<[UUID: String]>([:])

        var index: Int { state.withLock { $0.index } ?? 0 }

        enum End { case inTime, late, placeResponds }

        /// 1 件を読み終えた。見切られた後なら `.late`。そのうち、失敗ではない答えがその場所から初めて戻ったものだけが `.placeResponds`
        /// (失敗で戻ったのを「戻った」と知らせると、画面が読み直してまた止まるのを繰り返す。同じ場所の残りの控えも下ろすので、知らせは 1 回)。
        func finish(failed: Bool) -> End {
            let id = state.withLock { state in
                state.index = nil
                return state.stuck
            }
            guard let id else { return .inTime }
            return Self.stuck.withLock { stuck in
                guard let place = stuck.removeValue(forKey: id), !failed else { return .late }
                stuck = stuck.filter { $0.value != place }
                return .placeResponds
            }
        }

        /// 待つのをやめる。止まっていた 1 件(ちょうど読み終えていれば nil)。
        func giveUp(as place: String) -> Int? {
            state.withLock { state in
                guard let index = state.index else { return nil }
                let id = UUID()
                state.stuck = id
                Self.stuck.withLock { $0[id] = place }
                return index
            }
        }
    }

    /// ボリュームが付いた・外れた。止まった読み取りの場所を忘れ、また読む(繋ぎ直して直っているかもしれない)。
    static func forgetStalledPlaces() { Turn.stuck.withLock { $0.removeAll() } }
}

/// 期限(`FileSystem.withDeadline`)が見る、読み取りの進んだ数。
nonisolated final class ReadProgress: Sendable {
    @TaskLocal static var current: ReadProgress?

    private let count = Atomic(0)
    /// `FileSystem.each` が読んでいる 1 件と、その読み取りに場所が返したいちばん重い失敗。
    let reading = Mutex<(item: String, mounts: VolumeTable, failure: PlaceFailure)?>(nil)
    private let outer = ReadProgress.current

    func note() {
        count.wrappingAdd(1, ordering: .relaxed)
        outer?.note()
    }

    var value: Int { count.load(ordering: .relaxed) }

    /// 場所が返した失敗。`item` はその 1 件だけのこともあるもの(壊れたファイルの `EIO` など)、`connection` は接続が切れたもの。
    enum PlaceFailure: Int { case none, item, connection }

    /// `path`(分からなければ nil)の読み取りに、場所が失敗を返した(`ItemProblem.init(errno:at:)`)。読んでいる 1 件の中の項目だけの失敗
    /// ―― 開けない子フォルダ、中にある別のマウント先の接続切れ ―― は、その 1 件の答えを捨てる理由にしない。
    func note(_ failure: PlaceFailure, at path: String?) {
        reading.withLock { reading in
            guard let (item, mounts, worst) = reading, failure.rawValue > worst.rawValue else { return }
            if let path {
                let (key, itemKey) = (PlaceKey(path: path), PlaceKey(path: item))
                let isInside = key != itemKey && key.isAtOrUnder(itemKey)
                if isInside, failure == .item || mounts.volume(containing: path)?.rootPath != mounts.volume(containing: item)?.rootPath { return }
            }
            reading?.failure = failure
        }
    }
}

/// 同じものの読み取りを重ねない(2026-12-27。以前は走っている旗と「もう一度」の旗を所ごとに持っていた)。
@MainActor
final class ReadTurns<Key: Hashable> {
    nonisolated enum WhenBusy {
        /// 走っているものの答えを使う。
        case join
        /// 走っているものが返ってから、いちばん新しい頼みだけを読む(読んでいる間の変化を拾う)。間の頼みは nil。
        case latestWins
    }

    private typealias Turn = (serial: Int, task: Task<any Sendable, Never>)
    private var running: [Key: Turn] = [:]
    private var waiting: [Key: Turn] = [:]
    private var serial = 0

    /// 読んでいるか、読み始めるところか。
    func isReading(_ key: Key) -> Bool { running[key] != nil || waiting[key] != nil }

    /// 読んでいる間に、もう 1 回頼まれているか。
    func isAskedAgain(_ key: Key) -> Bool { running[key] != nil && waiting[key] != nil }

    /// 頼む(答えは待たない)。
    @discardableResult
    func start<Value: Sendable>(
        _ key: Key, whenBusy: WhenBusy = .latestWins, _ work: @escaping @MainActor () async -> Value
    ) -> Task<any Sendable, Never> {
        if whenBusy == .join, let turn = running[key] ?? waiting[key] { return turn.task }
        serial += 1
        let mine = serial
        let task = Task<any Sendable, Never> {
            while waiting[key]?.serial == mine {
                if let busy = running[key] {
                    _ = await busy.task.value
                    continue
                }
                running[key] = waiting.removeValue(forKey: key)
                defer { if running[key]?.serial == mine { running[key] = nil } }
                if !Task.isCancelled { return await work() }
            }
            return ()
        }
        waiting[key] = (mine, task)
        return task
    }

    /// 頼んで、答えを待つ。`.latestWins` の頼みは、待つのをやめたら止める。
    func read<Value: Sendable>(_ key: Key, whenBusy: WhenBusy, _ work: @escaping @MainActor () async -> Value) async -> Value? {
        let task = start(key, whenBusy: whenBusy, work)
        return await withTaskCancellationHandler { await task.value as? Value } onCancel: { if whenBusy == .latestWins { task.cancel() } }
    }

    /// 走っているものを止めて忘れる(次の頼みは待たずに始まる)。
    func cancelAll() {
        for turn in [running, waiting].flatMap(\.values) { turn.task.cancel() }
        running = [:]
        waiting = [:]
    }

    /// `key`(省けば全部)の読み取りが、待っているものも含めて終わるまで待つ。
    func settle(_ key: Key? = nil) async {
        while let turn = key.map({ waiting[$0] ?? running[$0] }) ?? (waiting.values.first ?? running.values.first) { _ = await turn.task.value }
    }
}

/// テストが差し込む「応答しない場所」と時計(実体は qooViewerTests/Support/StallTesting.swift。止まる場所は実物では作れない)。
nonisolated protocol ReadStalling: Sendable {
    /// 止める場所のパスなら、その場所の名前。
    func root(of path: String) -> String?
    /// 1 件を読む直前に呼ぶ。止める場所なら戻らない。
    func wait(at path: String)
    /// 見切った後に応答が戻った(`VolumeNotices.noteResponding` の代わり)。
    func noteResponding()
    /// 期限の時計を預かる(`FileSystem.withDeadline`。時間では進めない)。
    func keep(_ tick: @escaping @Sendable () -> Void, of progress: ReadProgress)
}
