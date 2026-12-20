import Foundation

/// rar の書庫を 1 回だけ読み通してページの寸法を求める(下調べ。呼ぶのは `PageLoader.startRarScanIfNeeded`)。
extension PageLoader {
    nonisolated struct RarPageSize: Sendable {
        let width: Int
        let height: Int
    }

    /// `url` の rar を書庫順に 1 回だけ読み通し、`wanted` のエントリの寸法を求める(`startRarScanIfNeeded`)。**ブロッキングする**
    /// (FileSystem の上で)。分かった寸法は `report` へ 16 件ずつも渡す。止めるのは `Cancellation`(FileSystem の旗)。
    nonisolated static func readRarPageSizes(
        url: URL, wanted: Set<String>, report: @escaping @Sendable ([String: RarPageSize]) -> Void
    ) throws -> [String: RarPageSize] {
        final class State {
            var sizes: [String: RarPageSize] = [:]
            var batch: [String: RarPageSize] = [:]
            var seen = Set<String>()
            /// 読んでいる途中のエントリ(寸法がまだ分からないもの)。
            var pending: (path: String, buffer: Data)?
            var nextProbe = 0

            func record(_ path: String, _ size: (width: Int, height: Int), report: ([String: RarPageSize]) -> Void) {
                let value = RarPageSize(width: size.width, height: size.height)
                sizes[path] = value
                batch[path] = value
                if batch.count >= 16 {
                    report(batch)
                    batch = [:]
                }
            }

            /// 前のエントリを読み終えた: まだ分かっていなければ全体から求める。
            func finishPending(report: ([String: RarPageSize]) -> Void) {
                guard let pending else { return }
                self.pending = nil
                if let size = ImageDecoder.pixelSize(of: pending.buffer) { record(pending.path, size, report: report) }
            }
        }
        let state = State()
        let reader = try makeArchiveReader(kind: .rar, url: url)
        do {
            try reader.readEntriesInArchiveOrder { path in
                state.finishPending(report: report)
                if Cancellation.isRequestedInCurrentScope { throw CancellationError() }
                guard wanted.contains(path), state.seen.insert(path).inserted else { return nil }
                state.pending = (path, Data())
                state.nextProbe = headerProbeByteCount
                return { chunk in
                    if Cancellation.isRequestedInCurrentScope { throw CancellationError() }
                    guard var pending = state.pending else { return }
                    state.pending = nil
                    pending.buffer.append(chunk)
                    if pending.buffer.count >= state.nextProbe {
                        if let size = ImageDecoder.pixelSize(of: pending.buffer) {
                            // 分かった。残りのチャンクは捨てる(`pending` を空にしておく)。
                            state.record(pending.path, size, report: report)
                            return
                        }
                        state.nextProbe = pending.buffer.count * 2
                    }
                    state.pending = pending
                }
            }
            state.finishPending(report: report)
        } catch {
            // 途中まで分かった寸法は使う(止めた・壊れた書庫。残りのページは `pageSize(at:)`)。
            state.finishPending(report: report)
        }
        if !state.batch.isEmpty { report(state.batch) }
        return state.sizes
    }
}
