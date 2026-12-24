import CoreGraphics
import Foundation
import os

/// **厳密なLRU**メモリキャッシュ。PageLoaderの3つのメモリキャッシュ(ページ画像・進捗バー用サムネイル・拡大サムネイル)・
/// ファイルブラウザの絵(`PagePixelCache` = `PagePixelBuffer` を持つもの)と、コレクションの焼いた札の絵・表紙
/// (`CollectionTileImageCache` = `CGImage` を持つもの)はすべてこれで持つ。2026-12-18 までは CGImage 用に同じ作りの写しを
/// 別のクラスとして持っていた(.claude/plans/duplicate-implementations-audit-2026-12-18.md の B4)。
///
/// 札の絵のキャッシュが要る理由(ユーザー報告 2026-09-09:「スクロール時にカバー画像の読み込みがランダムに発生する」):
/// ウェルカム画面のグリッドは、画面外セルの保持物を手放すために予算超過で`.id(epoch)`ごと作り直す(LazyCellImageBudget参照)。
/// コレクションのカバーにはメモリキャッシュが一つも無く、作り直しのたびに画面内の全セルがディスクから読み直しになり、
/// 絵が消えてから出てくるのが見えていた。ここに残しておけば、作り直しの直後でも同期で描ける(CollectionTile.sheetImage(for:)参照)。
/// 札の大きさはスライダーで変わるので、鍵は「署名 + 復号した画素数」(CollectionTileImageStore.cacheKey)。
///
/// ■ なぜNSCacheをやめたのか(リソースモニタの実測に基づく)
/// 以前は`NSCache`(+出し入れの帳簿)だった。NSCacheは上限に達したときに**どれを追い出すかを
/// 約束しない**。実際に、上限いっぱい(1000MB・47MBのページ×21枚)でページを送っていくと、
/// 先読みしたばかりの隣のページが追い出されて、遠くの古いページが残る(モニタの表示で
/// 「前 18・後 1」)状態になった。ページ送りの直後に必要なのは隣のページなので、これでは
/// 先読みの意味が無い。
///
/// ここでは「最後に触ってから最も時間が経ったもの」から順に追い出す。`prefetch(around:)`が
/// ページ送りのたびに前後の範囲を`object(forKey:)`で触るので、いま読んでいる場所の周りが
/// 常に最新になり、追い出されるのは読み終えて遠ざかったページになる。
///
/// NSCacheが持っていた「メモリが逼迫したら自動的に空ける」は、`DispatchSource`の
/// メモリ圧迫通知で自前に行う(`.warning`で半分まで、`.critical`で全部)。NSCacheのそれは
/// いつ・どれだけ空けるかが不明だったので、むしろ動作が明確になった。
///
/// ■ 上限
/// - `totalCostLimit`: 合計バイト数(`PagePixelBuffer.byteCount`の和)。入れた直後に超えていれば
///   その場で古いものから追い出すので、**瞬間的にも超えない**(入れる1枚が上限より大きい
///   場合だけは、その1枚は残す。追い出しても意味が無いため)。
/// - `countLimit`: 枚数。同じく超えない。
///
/// ■ スレッド
/// 使うのはPageLoader(actor)の中だけだが、メモリ圧迫通知は別スレッドから来るため、状態は
/// ロックで守る。操作はどれも辞書と配列の出し入れで、ロックを握る時間は無視できる。
///
/// ■ リソースモニタ向け
/// `snapshot()`で合計バイト・枚数・キーの集合を返す。帳簿を別に持たなくても、自分自身が
/// 中身を知っている。
nonisolated final class MemoryLRUCache<Value: AnyObject>: @unchecked Sendable {
    typealias Snapshot = MemoryLRUCacheSnapshot

    private struct State {
        var entries: [String: Value] = [:]
        /// 最後に触った順(先頭が最も古い)。`entries`と同じキーを持つ。
        /// 配列の先頭削除・中間削除はO(n)だが、nは最大でも数百(countLimit)で、
        /// ページ送り1回あたり数回しか動かないので問題にならない。
        var recency: [String] = []
        var totalBytes = 0
        var countLimit: Int
        var totalCostLimit: Int
        /// 1 件が占めるバイト数(`PagePixelBuffer.byteCount`・CGImage の `bytesPerRow × height`)。
        let cost: (Value) -> Int

        mutating func touch(_ key: String) {
            if let index = recency.firstIndex(of: key) {
                recency.remove(at: index)
            }
            recency.append(key)
        }

        mutating func remove(_ key: String) {
            guard let value = entries.removeValue(forKey: key) else { return }
            totalBytes -= cost(value)
            if let index = recency.firstIndex(of: key) {
                recency.remove(at: index)
            }
        }

        /// 上限に収まるまで古いものから追い出す。`keep`は追い出してはならないキー
        /// (入れたばかりの1枚)。
        mutating func evictToFit(keeping keep: String?) {
            while (totalBytes > totalCostLimit && totalCostLimit > 0) || entries.count > countLimit {
                guard let oldest = recency.first(where: { $0 != keep }) else { return }
                remove(oldest)
            }
        }

        mutating func trim(toBytes target: Int) {
            while totalBytes > target, let oldest = recency.first {
                remove(oldest)
            }
        }
    }

    private let state: OSAllocatedUnfairLock<State>
    private let memoryPressureSource: DispatchSourceMemoryPressure

    fileprivate init(countLimit: Int, totalCostLimit: Int, cost: @escaping (Value) -> Int) {
        state = OSAllocatedUnfairLock(uncheckedState: State(countLimit: countLimit, totalCostLimit: totalCostLimit, cost: cost))
        memoryPressureSource = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical], queue: .global(qos: .utility)
        )
        memoryPressureSource.setEventHandler { [weak self] in
            guard let self else { return }
            let event = self.memoryPressureSource.data
            if event.contains(.critical) {
                self.removeAll()
            } else if event.contains(.warning) {
                self.state.withLock { $0.trim(toBytes: $0.totalBytes / 2) }
            }
        }
        memoryPressureSource.activate()
    }

    deinit {
        memoryPressureSource.cancel()
    }

    var totalCostLimit: Int {
        get { state.withLock { $0.totalCostLimit } }
        set {
            state.withLock { state in
                state.totalCostLimit = newValue
                state.evictToFit(keeping: nil)
            }
        }
    }

    /// 取り出すと「最後に触った」扱いになる。
    func object(forKey key: String) -> Value? {
        state.withLock { state in
            guard let value = state.entries[key] else { return nil }
            state.touch(key)
            return value
        }
    }

    /// 「最後に触った」扱いに**しない**取り出し。PageLoaderが、サムネイルを作る材料として
    /// 表示用のページ画像を覗くときに使う ―― サムネイルの要求で遠いページを新しい扱いに
    /// してしまうと、いま読んでいる場所の周りを残すというLRUの並びが乱れる(型コメント参照)。
    func peek(forKey key: String) -> Value? {
        state.withLock { $0.entries[key] }
    }

    /// この接頭辞で始まる鍵のうち、**最後に触ったもの**を返す(「最後に触った」扱いにはしない)。
    ///
    /// 札の大きさを変えている最中に、ちょうどの復号サイズがまだ無いとき、**同じ絵の別の大きさ**で
    /// つないで描くために使う(CollectionTile.sheetImage(forKey:)参照。ユーザー報告 2026-09-13
    /// 「スライダーで大きさを変えると表紙が一瞬消えて点滅して見える」)。ちょうどの鍵で
    /// 見つからなかったときにだけ呼ばれるので、全件の走査(上限400件)で足りる。
    /// 使った絵を「触った」ことにしないのは、つなぎに使っただけの古い大きさをLRUの手前へ
    /// 引き戻さないため。
    func mostRecent(withPrefix prefix: String) -> Value? {
        state.withLock { state in
            guard let key = state.recency.last(where: { $0.hasPrefix(prefix) }) else { return nil }
            return state.entries[key]
        }
    }

    /// コストは実際に占めているバイト数(`cost`)。
    func store(_ value: Value, forKey key: String) {
        state.withLock { state in
            state.remove(key)
            state.entries[key] = value
            state.totalBytes += state.cost(value)
            state.touch(key)
            state.evictToFit(keeping: key)
        }
    }

    /// この接頭辞で始まる鍵を全部捨てる。札の絵の鍵の先頭はコレクションのidなので、
    /// 「このコレクションの焼いた絵を作り直す」ときに、復号サイズ違いをまとめて落とせる。
    func removeAll(withPrefix prefix: String) {
        state.withLock { state in
            // 走査中に辞書を触らないよう、消す鍵を先に集める。
            let keys = state.entries.keys.filter { $0.hasPrefix(prefix) }
            for key in keys {
                state.remove(key)
            }
        }
    }

    func removeAll() {
        state.withLock { state in
            state.entries.removeAll()
            state.recency.removeAll()
            state.totalBytes = 0
        }
    }

    /// リソースモニタの「メモリ」の内訳(MemoryUsageRegistry)へ答える使用量。`snapshot()` と違い鍵の一覧を写さない。
    func memoryUsage(_ kind: MemoryUsageKind) -> MemoryUsageItem {
        state.withLock { state in
            MemoryUsageItem(kind: kind, usedBytes: state.totalBytes, limitBytes: state.totalCostLimit,
                            count: state.entries.count)
        }
    }

    func snapshot() -> Snapshot {
        state.withLock { state in
            Snapshot(totalBytes: state.totalBytes, count: state.entries.count, keys: Set(state.entries.keys))
        }
    }
}

/// ページの画素のキャッシュ(PageLoader・ファイルブラウザの絵)。
typealias PagePixelCache = MemoryLRUCache<PagePixelBuffer>
/// 焼いた札の絵・コレクションの表紙の、復号済みのキャッシュ。
typealias CollectionTileImageCache = MemoryLRUCache<CGImage>

nonisolated extension MemoryLRUCache where Value == PagePixelBuffer {
    convenience init(countLimit: Int, totalCostLimit: Int = 0) {
        self.init(countLimit: countLimit, totalCostLimit: totalCostLimit, cost: { $0.byteCount })
    }
}

nonisolated extension MemoryLRUCache where Value == CGImage {
    convenience init(countLimit: Int, totalCostLimit: Int) {
        self.init(countLimit: countLimit, totalCostLimit: totalCostLimit, cost: { $0.bytesPerRow * $0.height })
    }
}

/// キャッシュの中身の写し(リソースモニタ向け。`MemoryLRUCache.snapshot()`)。
nonisolated struct MemoryLRUCacheSnapshot: Equatable, Sendable {
    var totalBytes: Int
    var count: Int
    var keys: Set<String>

    static let empty = MemoryLRUCacheSnapshot(totalBytes: 0, count: 0, keys: [])
}
