import Foundation
import SwiftData

/// **既存の行から同定の記録を写す材料**(計画 docs/plans/file-identity-plan-2026-12-06.md §3 の 4。`FileRecordStore.seedIfEmpty` が受ける)。
///
/// ファイルには触らない(DB と設定の値だけ)。
/// - 本: `KnownBooks.collect` の全パス。ブックマークは、その本の行(コレクション → レイアウト → メタデータ → ブックマークの順)の
///   うち最初に在るもの。inode + UUID は、両方を持つ行から(同じ順)。
/// - フォルダ: 自動登録フォルダ・スマートライブラリの対象・シークレットフォルダ(ブックマークは `LegacyFolderSettingBookmarks`、以前の版の控え)、
///   よく使う項目(ブックマーク無し)、自動リネームの対象(自前のブックマークはスコープ無しなので写さない)。
/// - 履歴: パス・種類・ブックマーク。
@MainActor
enum FileRecordSeed {
    struct Item: Sendable, Equatable {
        var path: String
        var isDirectory: Bool
        var bookmark: Data?
        var node: FileIdentityChecks.PersistentNode?
    }

    struct Folder: Sendable, Equatable {
        var path: String
        var bookmark: Data?
    }

    struct HistoryEntry: Sendable, Equatable {
        var path: String
        var isDirectory: Bool
        var bookmark: Data
    }

    /// 行を読むのはメインアクター(ほかのストアと同じ 1 つの文脈)。**何万行でもメインを続けて塞がない**よう、`chunk` 行ごとに
    /// メインアクターを譲る(2026-12-06、メモリの main-thread-cost-check-per-function: 3,000 冊で約 90 ms ―― 2 万冊なら 0.6 秒を
    /// 起動直後に続けて塞いでいた)。
    static let chunk = 500

    static func items(knownBookIDs: Set<String>, modelContext: ModelContext,
                      folders: [Folder], history: [HistoryEntry]) async -> [Item] {
        var byPath: [String: Item] = [:]
        if !knownBookIDs.isEmpty {
            let clues = await bookClues(modelContext: modelContext)
            for bookID in knownBookIDs {
                let path = MountTable.normalized(bookID)
                guard !path.isEmpty else { continue }
                let clue = clues[bookID] ?? clues[path]
                byPath[path] = Item(
                    // ファイルに触らずに種類を決める: 書庫・PDF・EPUB の拡張子でなければフォルダの本(BookFileName の決まり)。
                    path: path, isDirectory: BookFileName.bookExtension(forBookID: path).isEmpty,
                    bookmark: clue?.bookmark, node: clue?.node
                )
            }
        }
        for folder in folders {
            let path = MountTable.normalized(folder.path)
            guard !path.isEmpty else { continue }
            if var existing = byPath[path] {
                if existing.bookmark == nil { existing.bookmark = folder.bookmark }
                byPath[path] = existing
            } else {
                byPath[path] = Item(path: path, isDirectory: true, bookmark: folder.bookmark, node: nil)
            }
        }
        for entry in history {
            let path = MountTable.normalized(entry.path)
            // 旧形式から移した直後の履歴はパスが空(RecentFilesStore.StoredEntry)。
            guard !path.isEmpty else { continue }
            var item = byPath[path] ?? Item(path: path, isDirectory: entry.isDirectory, bookmark: nil, node: nil)
            if item.bookmark == nil { item.bookmark = entry.bookmark }
            // 履歴の種類は記録したときに確かめた値なので、拡張子からの見当より確か。
            item.isDirectory = entry.isDirectory
            byPath[path] = item
        }
        return byPath.values.sorted { $0.path < $1.path }
    }

    private struct Clue {
        var bookmark: Data?
        var node: FileIdentityChecks.PersistentNode?
    }

    /// 4 つの表の行から、本ごとの最初のブックマークと inode + UUID を集める(表ごとに 1 回だけ読む)。
    private static func bookClues(modelContext: ModelContext) async -> [String: Clue] {
        var clues: [String: Clue] = [:]
        var read = 0
        func add(_ bookID: String, bookmark: Data?, inode: Int64?, uuid: String?) async {
            var clue = clues[bookID] ?? Clue()
            if clue.bookmark == nil, let bookmark, !bookmark.isEmpty { clue.bookmark = bookmark }
            if clue.node == nil, let inode, let uuid { clue.node = FileIdentityChecks.PersistentNode(inodeNumber: inode, volumeUUID: uuid) }
            clues[bookID] = clue
            read += 1
            if read % chunk == 0 { await Task.yield() }
        }
        for item in (try? modelContext.fetch(FetchDescriptor<CollectionItem>())) ?? [] {
            await add(item.bookID, bookmark: item.bookmarkData, inode: item.inodeNumber, uuid: item.volumeUUID)
        }
        for row in (try? modelContext.fetch(FetchDescriptor<BookLayoutSettings>())) ?? [] {
            await add(row.bookID, bookmark: row.bookmarkData, inode: row.inodeNumber, uuid: row.volumeUUID)
        }
        for row in (try? modelContext.fetch(FetchDescriptor<BookMetadata>())) ?? [] {
            await add(row.bookID, bookmark: row.bookmarkData, inode: row.inodeNumber, uuid: row.volumeUUID)
        }
        for row in (try? modelContext.fetch(FetchDescriptor<Bookmark>())) ?? [] {
            await add(row.bookID, bookmark: row.bookmarkData, inode: row.inodeNumber, uuid: row.volumeUUID)
        }
        return clues
    }
}
