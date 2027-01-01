import Foundation

/// 圧縮・展開の段取り(改善要望7 段階 6、2026-09-14)。ブロッキングする仕事は ZipCompressor / ArchiveExtractor に追い出してあり、
/// どれも `FileSystem.run` の中で走る(FileItems の型コメント)。
extension FileItems {
    /// `items`(同じフォルダの項目)を `folder` に zip で固める。中止なら `CancellationError`。
    ///
    /// **1 バイトも書く前に**、書けるか・空き容量(入れるファイルの合計。無圧縮で入れるものがほとんどなので上限の見積りになる)を見る。
    func compress(
        _ items: [URL], into folder: URL, baseName: String, fileExtension: String,
        progress: ProgressSink?, cancellation: Cancellation
    ) async throws -> TransferReceipt {
        guard let first = items.first else { throw CancellationError() }
        let environment = environment
        let receipt = try await FileSystem.run(cancellation: cancellation) { access in
            let sources = try ZipCompressor.collect(items, access: access)
            let name = baseName + "." + fileExtension
            let target = folder.appendingPathComponent(name)
            let load = PlaceLoad(target, bytes: sources.reduce(0) { $0 + $1.size })
            try FileOperationPreflight.checkBeforePlacing(load, access: access)
            let tracker = ProgressTracker(sink: progress, load: load, totalItems: sources.filter { $0.kind == .file }.count)
            tracker.begin()
            let placing = Placing.numbered(for: name, isDirectory: false)
            let zip = try Self.beginPlacing(target, placing, access: access) {
                try ZipCompressor.compress(sources, into: $0, tracker: tracker, access: access)
            }
            return try Self.finishPlacing(
                zip, placing, from: first, written: .zip(entryCount: sources.count), environment: environment, access: access
            )
        }
        changeObserver?(FileSystemChange(created: [receipt.destination]))
        return receipt
    }

    /// `archives` を 1 つずつ `folder` へ展開する。1 冊が失敗しても残りは続ける(失敗は結果に並べる)。
    ///
    /// 全部を先に開いて一覧と限度を確かめ、合計の空き容量を見てから書き始める。1 冊しか無く、それが開けなければ投げる。
    func extract(
        _ archives: [URL], into folder: URL, placement: ArchiveExtractor.Placement,
        limits: ArchiveExtractionLimits = .standard, progress: ProgressSink?, cancellation: Cancellation
    ) async throws -> ArchiveExtractionOutcome {
        var outcome = ArchiveExtractionOutcome()
        guard !archives.isEmpty else { return outcome }
        let prepared = try await FileSystem.run(cancellation: cancellation) { (access: borrowing FileAccess) -> [Result<ArchiveExtractor.Prepared, any Error>] in
            var results: [Result<ArchiveExtractor.Prepared, any Error>] = []
            for archive in archives {
                if Cancellation.isRequestedInCurrentScope { throw CancellationError() }
                do {
                    results.append(.success(try ArchiveExtractor.prepare(archive, limits: limits, access: access)))
                } catch {
                    results.append(.failure(error))
                }
            }
            var load = PlaceLoad(folder: folder)
            for (archive, result) in zip(archives, results) {
                guard case let .success(item) = result else { continue }
                for entry in item.plan.items {
                    load.note(size: Int64(clamping: entry.uncompressedSize), item: archive)
                    load.note(relativePath: ArchiveExtractor.destinationPath(entry.relativePath, of: archive, placement: placement), item: archive)
                }
            }
            if !limits.checksFreeSpace { load.bytes = nil }
            try FileOperationPreflight.checkBeforePlacing(load, access: access)
            return results
        }
        if archives.count == 1, case let .failure(error) = prepared[0] { throw error }

        let ready = prepared.compactMap { try? $0.get() }
        let tracker = ProgressTracker(
            sink: progress,
            load: PlaceLoad(folder: folder, bytes: Int64(clamping: ready.reduce(UInt64(0)) { $0 &+ $1.plan.declaredTotalBytes })),
            totalItems: ready.reduce(0) { $0 + $1.plan.fileCount }
        )
        tracker.begin()
        let environment = environment
        var firstError: (any Error)?
        for (index, result) in prepared.enumerated() {
            let archive = archives[index]
            if cancellation.isRequested || Task.isCancelled {
                outcome.wasCancelled = true
                break
            }
            let item: ArchiveExtractor.Prepared
            switch result {
            case let .success(value):
                item = value
            case let .failure(error):
                firstError = firstError ?? error
                outcome.failures.append(FailedItem(url: archive, reason: Self.failureReason(error)))
                continue
            }
            do {
                outcome.receipts += try await FileSystem.run(cancellation: cancellation) { access in
                    try ArchiveExtractor.extract(
                        item, into: folder, placement: placement, limits: limits, tracker: tracker, environment: environment, access: access
                    )
                }
                outcome.rejections += item.plan.rejections.map { (archive, $0) }
            } catch is CancellationError {
                outcome.wasCancelled = true
                break
            } catch {
                firstError = firstError ?? error
                outcome.failures.append(FailedItem(url: archive, reason: Self.failureReason(error)))
            }
        }
        if outcome.receipts.isEmpty, !outcome.wasCancelled, outcome.failures.count == archives.count, let firstError {
            throw firstError
        }
        changeObserver?(FileSystemChange(created: outcome.receipts.map(\.destination)))
        return outcome
    }
}

/// 展開の結果。**部分的な成功を捨てない**(TransferOutcome と同じ考え)。
nonisolated struct ArchiveExtractionOutcome: Sendable {
    /// 置いた項目(`source` は書庫)。
    var receipts: [TransferReceipt] = []
    /// 開けなかった・書けなかった書庫。
    var failures: [FailedItem] = []
    /// 展開しなかったエントリ(危険なパス・記号リンク)。
    var rejections: [(archive: URL, rejection: ArchiveExtractionPlan.Rejection)] = []
    var wasCancelled = false
}
