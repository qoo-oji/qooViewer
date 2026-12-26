import Foundation

/// 圧縮・展開の段取り(改善要望7 段階 6、2026-09-14)。ブロッキングする仕事は ZipCompressor / ArchiveExtractor に追い出してあり、
/// どれも `FileSystem.run` の中で走る(FileItems の型コメント)。
extension FileItems {
    /// `items`(同じフォルダの項目)を `folder` に zip で固める。中止なら nil。
    ///
    /// **1 バイトも書く前に**、書けるか・空き容量(入れるファイルの合計。無圧縮で入れるものがほとんどなので上限の見積りになる)を見る。
    func compress(
        _ items: [URL], into folder: URL, baseName: String, fileExtension: String,
        progress: ProgressSink?, cancellation: Cancellation
    ) async throws -> TransferReceipt? {
        guard !items.isEmpty else { return nil }
        let placed: URL? = try await FileSystem.run(cancellation: cancellation) { (access: borrowing FileAccess) -> URL? in
            guard Self.itemExists(at: folder, access: access) else { throw FileOperationError.itemMissing(folder) }
            try FileOperationPreflight.checkWritable(folder, access: access)
            let sources = try ZipCompressor.collect(items, access: access)
            let total = sources.reduce(Int64(0)) { $0 + $1.size }
            // 見せる「必要な量」は余裕を足した値(FileItems.preflight のコメント)。
            let needed = total + FileOperationPreflight.freeSpaceMargin(at: folder, access: access)
            if let available = FileOperationPreflight.availableCapacity(at: folder, access: access), available < needed {
                throw FileOperationError.insufficientFreeSpace(required: needed, available: available, destination: folder)
            }
            let tracker = ProgressTracker(
                sink: progress, totalBytes: total, totalItems: sources.filter { $0.kind == .file }.count
            )
            tracker.begin()
            return try Self.compressPlacing(
                sources, into: folder, baseName: baseName, fileExtension: fileExtension, tracker: tracker, access: access
            )
        }
        guard let placed else { return nil }
        let identity = await FileSystem.run { access in FileIdentity.of(placed, access: access) }
        changeObserver?(FileSystemChange(created: [placed]))
        return TransferReceipt(source: items[0], destination: placed, replacedItemInTrash: nil, identity: identity)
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
            guard Self.itemExists(at: folder, access: access) else { throw FileOperationError.itemMissing(folder) }
            try FileOperationPreflight.checkWritable(folder, access: access)
            var results: [Result<ArchiveExtractor.Prepared, any Error>] = []
            for archive in archives {
                if Cancellation.isRequestedInCurrentScope { throw CancellationError() }
                do {
                    results.append(.success(try ArchiveExtractor.prepare(archive, limits: limits, access: access)))
                } catch {
                    results.append(.failure(error))
                }
            }
            let total = results.reduce(UInt64(0)) { sum, result in
                guard case let .success(item) = result else { return sum }
                let (added, overflow) = sum.addingReportingOverflow(item.plan.declaredTotalBytes)
                return overflow ? .max : added
            }
            let needed = total &+ UInt64(FileOperationPreflight.freeSpaceMargin(at: folder, access: access))
            if limits.checksFreeSpace, let available = FileOperationPreflight.availableCapacity(at: folder, access: access),
               UInt64(max(available, 0)) < needed {
                throw FileOperationError.insufficientFreeSpace(
                    required: Int64(clamping: needed), available: available, destination: folder
                )
            }
            return results
        }
        if archives.count == 1, case let .failure(error) = prepared[0] { throw error }

        let ready = prepared.compactMap { try? $0.get() }
        let tracker = ProgressTracker(
            sink: progress,
            totalBytes: Int64(clamping: ready.reduce(UInt64(0)) { $0 &+ $1.plan.declaredTotalBytes }),
            totalItems: ready.reduce(0) { $0 + $1.plan.fileCount }
        )
        tracker.begin()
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
                let placed = try await FileSystem.run(cancellation: cancellation) { access -> [TransferReceipt]? in
                    // 作業フォルダに全部書いてから置く(`ArchiveExtractor` の型コメント)。中止・失敗なら作業フォルダごと消す。
                    let work = try Self.makeWorkFolder(in: folder, .extracting, access: access)
                    do {
                        guard try ArchiveExtractor.extract(item, into: work, limits: limits, tracker: tracker, access: access) else {
                            try? access.remove(work.url, .recursively)
                            return nil
                        }
                        return try Self.placeExtracted(work, of: item.archive, into: folder, placement: placement, access: access)
                    } catch {
                        try? access.remove(work.url, .recursively)
                        throw error
                    }
                }
                guard let placed else {
                    outcome.wasCancelled = true
                    break
                }
                outcome.receipts += placed
                outcome.rejections += item.plan.rejections.map { (archive, $0) }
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

extension FileItems {
    /// `sources` を作業フォルダに固めてから `folder` へ置く(`ZipCompressor` の型コメント)。中止なら nil。中止・失敗なら作業フォルダごと消す。
    nonisolated static func compressPlacing(
        _ sources: [ZipCompressor.Source], into folder: URL, baseName: String, fileExtension: String, tracker: ProgressTracker,
        access: borrowing FileAccess
    ) throws -> URL? {
        let preferredName = baseName + "." + fileExtension
        let work = try makeWorkFolder(in: folder, .compressing, access: access)
        do {
            guard try ZipCompressor.compress(
                sources, into: work, reportingAs: folder.appendingPathComponent(preferredName), tracker: tracker, access: access
            ) else {
                try? access.remove(work.url, .recursively)
                return nil
            }
            let placed = try placeExclusively(
                try work.location(ZipCompressor.workArchiveName), into: folder, preferredName: preferredName, isDirectory: false, access: access
            )
            // 空になった作業フォルダを外す(`removeIfEmpty`。readdir で空と確かめてから)。
            work.removeIfEmpty(using: access)
            return placed
        } catch {
            try? access.remove(work.url, .recursively)
            throw error
        }
    }

    /// 展開し終えた作業フォルダから最終の場所へ(段 5 まで `ArchiveExtractor.place` が行っていたこと)。
    nonisolated static func placeExtracted(
        _ work: WorkFolder, of archive: URL, into folder: URL, placement: ArchiveExtractor.Placement, access: borrowing FileAccess
    ) throws -> [TransferReceipt] {
        switch placement {
        case .ownFolder:
            // 作業フォルダは 0700 で作った(書いている途中を他人に見せない)。見える名前にする前に普通のフォルダの権限へ。
            work.setPermissions("", 0o755, using: access)
            let name = ArchiveExtractor.folderName(for: archive)
            let placed = try placeExclusively(work.url, into: folder, preferredName: name, isDirectory: true, access: access)
            // 作業フォルダそのものが隠れた名前(`.qooViewer-extract-…`)だった。
            access.clearHiddenFlagLeftByTemporaryName(at: placed)
            return [TransferReceipt(source: archive, destination: placed, replacedItemInTrash: nil, identity: FileIdentity.of(placed, access: access))]
        case .contents:
            // 隠し項目も、`._*` は除いて(今までの `contentsOfDirectory(atPath:)` と同じ顔ぶれ ―― 下で `._*` を別に見る)。
            let children = ((try? access.list(work.url, ListOptions(includesHidden: true, childFailure: .fail)).map(\.name)) ?? [])
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            var receipts: [TransferReceipt] = []
            func placeChild(_ child: String, _ access: borrowing FileAccess) throws {
                let source = work.url.appendingPathComponent(child)
                let isDirectory = (try? access.info(source, followingLinks: false, [.kind]).get())?.kind == .folder
                let placed = try placeExclusively(source, into: folder, preferredName: child, isDirectory: isDirectory, access: access)
                receipts.append(TransferReceipt(source: archive, destination: placed, replacedItemInTrash: nil, identity: FileIdentity.of(placed, access: access)))
            }
            do {
                for child in children {
                    try placeChild(child, access)
                }
                // `contentsOfDirectory` は `._*` を黙って省くので、残りを `readdir` で見る(2026-10-11 の規約監査)。書庫の `._*` は計画の
                // 段階で除いてある(`ArchiveExtractionPlan` の `isAppleDoubleEntry`)ので、残っている `._*` は FAT/exFAT でカーネルが作った
                // AppleDouble ―― 消す。以前は作業フォルダに残り、`rmdir` が失敗して隠しの作業フォルダが出力先に残った。`._` で始まらない
                // 残り(上の一覧の後に現れたもの)は、ほかの項目と同じく置く。
                for name in (try? work.entryNames(using: access)) ?? [] {
                    if name.hasPrefix("._") {
                        try? work.remove(name, using: access)
                    } else {
                        try placeChild(name, access)
                    }
                }
            } catch {
                // 途中まで置いたものは受領書ごと返せないので、置いたものを作業フォルダへ戻してから失敗させる
                // (呼び出し側が作業フォルダごと消す。取り消しの手段の無い半端な展開を残さない)。
                for receipt in receipts {
                    try? access.move(receipt.destination, to: work.url.appendingPathComponent(UUID().uuidString), replacing: .never)
                }
                throw error
            }
            // 空になった作業フォルダを外す。**空のときだけ**(`removeIfEmpty` ―― `._` だけが残った exFAT のフォルダへの `rmdir` は
            // カーネルごと固まった。CLAUDE.md、2026-09-15 の実測)。
            work.removeIfEmpty(using: access)
            return receipts
        }
    }

    /// 作業の項目を `folder` へ `preferredName` で置く。塞がっていれば `name 2`…(確かめてから置くまでの間に塞がっても RENAME_EXCL が
    /// 断るので、次の名前で試し直す)。展開と圧縮で同じ(段 5 まで `ArchiveExtractor.moveExclusively` と `ZipCompressor.compress` の
    /// 末尾に同じ形が 2 つあった)。
    nonisolated static func placeExclusively(
        _ source: URL, into folder: URL, preferredName: String, isDirectory: Bool, access: borrowing FileAccess
    ) throws -> URL {
        var tried: Set<String> = []
        while true {
            let name = FileNameValidation.nextAvailableName(for: preferredName, isDirectory: isDirectory) { candidate in
                tried.contains(candidate) || itemExists(at: folder.appendingPathComponent(candidate), access: access)
            }
            let target = folder.appendingPathComponent(name, isDirectory: isDirectory)
            do {
                try access.move(source, to: target, replacing: .never)
                return target
            } catch ItemProblem.exists {
                tried.insert(name)
            } catch {
                throw failure(error, item: target)
            }
        }
    }

    /// 作業フォルダを作る(窓口の `makeWorkFolder`)。失敗は `folder` についての失敗として見せる(以前の `posixFailure(item: folder)` と同じ)。
    nonisolated static func makeWorkFolder(in folder: URL, _ purpose: WorkPurpose, access: borrowing FileAccess) throws -> WorkFolder {
        do {
            return try access.makeWorkFolder(in: folder, purpose)
        } catch {
            throw failure(error, item: folder)
        }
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
