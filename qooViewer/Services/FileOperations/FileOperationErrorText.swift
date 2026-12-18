import Foundation

// ファイル操作の失敗(`FileOperationError`。値の型は利用者の項目の部品 Services/FileItems/FileOperationTypes.swift)を利用者に見せる文言。
// 表 1 の 2: 値の型は窓口へ、Finder と同じ言い回しの説明は機能の側のファイルへ分けて残す(段 5、2026-12-18)。

extension FileOperationError: LocalizedError {
    nonisolated var errorDescription: String? {
        let locale = AppLanguage.currentLocale
        switch self {
        case let .conflictResolutionRequired(destination), let .alreadyExists(destination):
            return String(format: String(localized: "An item named “%@” already exists in this location.", language: locale),
                          destination.lastPathComponent)
        case let .itemMissing(url):
            return String(format: String(localized: "“%@” could not be found.", language: locale), url.lastPathComponent)
        case let .posixFailure(item, code):
            return String(format: String(localized: "The operation couldn’t be completed for “%1$@”. %2$@", language: locale),
                          item.lastPathComponent, PosixFailure.reason(code))
        case let .failedWithReason(item, reason):
            return String(format: String(localized: "The operation couldn’t be completed for “%1$@”. %2$@", language: locale),
                          item.lastPathComponent, reason)
        case let .insufficientFreeSpace(required, available, destination):
            let formatter = ByteCountFormatter()
            return String(
                format: String(localized: "There isn’t enough free space on “%1$@”. %2$@ is needed, but only %3$@ is available.", language: locale),
                destination.lastPathComponent, formatter.string(fromByteCount: required), formatter.string(fromByteCount: available)
            )
        case let .destinationInsideSource(source, _):
            // Finder の文(それ自身へペーストしようとしたときのアラート。2026-10-24 に揃えた)。
            return String(
                format: String(localized: "You can’t paste “%@” at this location because you can’t paste an item into itself.", language: locale),
                source.lastPathComponent
            )
        case let .destinationIsReadOnly(destination):
            return String(format: String(localized: "“%@” is on a read-only volume.", language: locale), destination.lastPathComponent)
        case let .destinationNotWritable(destination, _):
            return String(format: String(localized: "You don’t have permission to write to “%@”.", language: locale), destination.lastPathComponent)
        case let .trashUnavailable(url):
            return String(format: String(localized: "The volume containing “%@” doesn’t have a Trash.", language: locale), url.lastPathComponent)
        case let .timedOut(seconds):
            let shown = seconds < 1 ? String(format: "%.1f", seconds) : String(Int(seconds))
            return String(format: String(localized: "The volume didn’t respond within %@ seconds.", language: locale), shown)
        case let .invalidName(_, reason):
            return reason.errorDescription
        case let .pathTooLong(item, resultingBytes, limitBytes):
            return String(
                format: String(localized: "The path of “%1$@” would be too long at the destination (%2$lld bytes; the limit is %3$lld).", language: locale),
                item.lastPathComponent, resultingBytes, limitBytes
            )
        case .itemReplacedSinceOperation:
            return String(localized: "The item at this location was replaced after the operation, so it was left as it is.", language: locale)
        case let .sourceChangedDuringOperation(url):
            return String(format: String(localized: "“%@” changed while it was being copied, so the operation was stopped.", language: locale), url.lastPathComponent)
        case let .nameTooLongForDestination(name, lengthBytes, limitBytes):
            return String(
                format: String(localized: "The name “%1$@” is too long for the destination (%2$lld bytes; the limit is %3$lld).", language: locale),
                name, lengthBytes, limitBytes
            )
        case let .fileTooLargeForDestination(item, _, _):
            // Finder の文(FAT32 へ 4GB を超えるファイルを写そうとしたとき。2026-10-24 に揃えた)。
            return String(
                format: String(localized: "The item “%@” can’t be copied because it is too large for the volume’s format.", language: locale),
                item.lastPathComponent
            )
        case let .replaceBackupOrphaned(backup, target):
            return String(
                format: String(localized: "The original “%1$@” couldn’t be put back. It was kept as the hidden item “%2$@” in the same folder.", language: locale),
                target.lastPathComponent, backup.lastPathComponent
            )
        case let .itemLocked(url):
            return String(format: String(localized: "“%@” is locked.", language: locale), url.lastPathComponent)
        case let .volumeCannotBeMoved(url):
            return String(format: String(localized: "“%@” is a volume, so it can’t be moved.", language: locale), url.lastPathComponent)
        case let .volumeCannotBeDeleted(url):
            return String(
                format: String(localized: "“%@” can’t be deleted because it’s a volume.", language: locale), url.lastPathComponent
            )
        case let .replacingOpenBook(url):
            return String(format: String(localized: "“%@” is open in qooViewer, so it wasn’t replaced.", language: locale), url.lastPathComponent)
        case let .removalNotPermitted(_, folder):
            return String(
                // Finder の文(親のフォルダを名指しする。2026-10-24)。
                format: String(localized: "The operation can’t be completed because you don’t have permission to modify “%@”.", language: locale),
                folder.lastPathComponent
            )
        case let .protectedLocation(url):
            return String(
                // Finder の文(2026-10-24)。
                format: String(localized: "“%@” can’t be modified or deleted because it’s required by macOS.", language: locale),
                // Finder と同じく表示名で(「アプリケーション」「ムービー」…。lastPathComponent では “Applications” と出た ―― 2026-10-24 の
                // 実機確認)。
                Self.protectedLocationName(url, locale: locale)
            )
        case let .duplicateArchiveEntryName(name, _):
            return String(
                format: String(localized: "Two of the selected items would be stored as “%@”, so they can’t be put into one archive.", language: locale),
                name
            )
        case let .replacedItemKept(backup, target):
            return String(
                format: String(localized: "“%1$@” was replaced, but the original couldn’t be moved to the Trash. It was kept as the hidden item “%2$@” in the same folder.", language: locale),
                target.lastPathComponent, backup.lastPathComponent
            )
        case let .sourceRemainsAfterMove(item, reason):
            return String(
                format: String(localized: "“%1$@” was copied to the destination, but the original couldn’t be removed, so both were kept. %2$@", language: locale),
                item.lastPathComponent, reason
            )
        }
    }
}

/// errno を表示言語の短い文へ。**strerror の英語を本文に混ぜない**(表示言語と食い違う)。
/// 言い分けて意味のあるものだけを持ち、残りは Foundation の説明(OS の言語)に任せる。
nonisolated enum PosixFailure {
    static func reason(_ code: Int32) -> String {
        let locale = AppLanguage.currentLocale
        switch code {
        case ENOSPC, EDQUOT:
            return String(localized: "There isn’t enough free space.", language: locale)
        case EACCES, EPERM:
            return String(localized: "You don’t have permission.", language: locale)
        case EROFS:
            return String(localized: "The volume is read-only.", language: locale)
        case ENAMETOOLONG:
            return String(localized: "The name or path is too long.", language: locale)
        case EEXIST:
            return String(localized: "An item with the same name already exists.", language: locale)
        case EFBIG:
            return String(localized: "The file is too large for the destination volume.", language: locale)
        case ENOENT:
            return String(localized: "The item could not be found.", language: locale)
        case ENOTEMPTY, EBUSY:
            return String(localized: "The item is in use. An app may have a file inside it open.", language: locale)
        default:
            return NSError(domain: NSPOSIXErrorDomain, code: Int(code)).localizedDescription
        }
    }
    /// 窓口の答えから(表 2 の 21、段 6): 名前の付いた場合はその代表の errno の文、`other` は OS の説明のまま、期限はその文。
    static func reason(_ problem: ItemProblem) -> String {
        switch problem {
        case .other(let message): message
        case .timedOut: problem.localizedDescription
        default: reason(problem.representativeErrno)
        }
    }

    /// 窓口の答えならそれから、ほかの失敗はその説明(`FileItems.failureReason` と同じ)。
    static func reason(_ error: any Error) -> String {
        if let problem = error as? ItemProblem { return reason(problem) }
        return error.localizedDescription
    }
}


extension FileOperationError {
    /// macOS が必要とするフォルダ(`FileItems.isProtectedLocation`)の、Finder が見せる名前を**表示言語で**返す。
    /// `FileManager.displayName(atPath:)` は OS の言語でディスクに問い合わせる(メインで呼ばれうる・表示言語と混ざる ―― 2026-10-24 の
    /// レビュー)ので、守る場所の決まった名前を自分で訳す。ホーム(ユーザ名)など一覧に無い名前はそのまま。
    nonisolated static func protectedLocationName(_ url: URL, locale: Locale) -> String {
        switch url.lastPathComponent {
        case "Applications": String(localized: "Applications", language: locale)
        case "Desktop": String(localized: "Desktop", language: locale)
        case "Documents": String(localized: "Documents", language: locale)
        case "Downloads": String(localized: "Downloads", language: locale)
        case "Library": String(localized: "Library", language: locale)
        case "Movies": String(localized: "Movies", language: locale)
        case "Music": String(localized: "Music", language: locale)
        case "Pictures": String(localized: "Pictures", language: locale)
        case "Public": String(localized: "Public", language: locale)
        case "System": String(localized: "System", language: locale)
        case "Users": String(localized: "Users", language: locale)
        default: url.lastPathComponent
        }
    }
}
