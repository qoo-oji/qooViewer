import Foundation

// ファイル操作の失敗(`FileOperationError`。値の型は利用者の項目の部品 Services/FileItems/FileOperationTypes.swift)を利用者に見せる文言。
// 表 1 の 2: 値の型は窓口へ、Finder と同じ言い回しの説明は機能の側のファイルへ分けて残す(段 5、2026-12-18)。

extension FileOperationError: LocalizedError {
    nonisolated var errorDescription: String? {
        let locale = AppLanguage.currentLocale
        switch self {
        case let .conflictResolutionRequired(destination), let .alreadyExists(destination):
            return locale.text("An item named “%@” already exists in this location.", destination.lastPathComponent)
        case let .itemMissing(url):
            return locale.text("“%@” could not be found.", url.lastPathComponent)
        case let .posixFailure(item, code):
            return locale.text("The operation couldn’t be completed for “%1$@”. %2$@", item.lastPathComponent, PosixFailure.reason(code))
        case let .failedWithReason(item, reason):
            return locale.text("The operation couldn’t be completed for “%1$@”. %2$@", item.lastPathComponent, reason)
        case let .insufficientFreeSpace(required, available, destination):
            return locale.text(
                "There isn’t enough free space on “%1$@”. %2$@ is needed, but only %3$@ is available.",
                destination.lastPathComponent,
                required.byteCountText(locale: locale),
                available.byteCountText(locale: locale)
            )
        case let .destinationInsideSource(source, _):
            // Finder の文(それ自身へペーストしようとしたときのアラート。2026-10-24 に揃えた)。
            return locale.text(
                "You can’t paste “%@” at this location because you can’t paste an item into itself.", source.lastPathComponent
            )
        case let .destinationIsReadOnly(destination):
            return locale.text("“%@” is on a read-only volume.", destination.lastPathComponent)
        case let .destinationNotWritable(destination, _):
            return locale.text("You don’t have permission to write to “%@”.", destination.lastPathComponent)
        case let .trashUnavailable(url):
            return locale.text("The volume containing “%@” doesn’t have a Trash.", url.lastPathComponent)
        case let .timedOut(seconds):
            let shown = seconds < 1 ? String(format: "%.1f", seconds) : String(Int(seconds))
            return locale.text("The volume didn’t respond within %@ seconds.", shown)
        case let .invalidName(_, reason):
            return reason.errorDescription
        case let .pathTooLong(item, resultingBytes, limitBytes):
            return locale.text(
                "The path of “%1$@” would be too long at the destination (%2$lld bytes; the limit is %3$lld).",
                item.lastPathComponent,
                resultingBytes,
                limitBytes
            )
        case .itemReplacedSinceOperation:
            return locale.text("The item at this location was replaced after the operation, so it was left as it is.")
        case let .sourceChangedDuringOperation(url):
            return locale.text("“%@” changed while it was being copied, so the operation was stopped.", url.lastPathComponent)
        case let .nameTooLongForDestination(name, lengthBytes, limitBytes):
            return locale.text(
                "The name “%1$@” is too long for the destination (%2$lld bytes; the limit is %3$lld).", name, lengthBytes, limitBytes
            )
        case let .fileTooLargeForDestination(item, _, _):
            // Finder の文(FAT32 へ 4GB を超えるファイルを写そうとしたとき。2026-10-24 に揃えた)。
            return locale.text("The item “%@” can’t be copied because it is too large for the volume’s format.", item.lastPathComponent)
        case let .replaceBackupOrphaned(backup, target):
            return locale.text(
                "The original “%1$@” couldn’t be put back. It was kept as the hidden item “%2$@” in the same folder.",
                target.lastPathComponent,
                backup.lastPathComponent
            )
        case let .itemLocked(url):
            return locale.text("“%@” is locked.", url.lastPathComponent)
        case let .volumeCannotBeMoved(url):
            return locale.text("“%@” is a volume, so it can’t be moved.", url.lastPathComponent)
        case let .volumeCannotBeDeleted(url):
            return locale.text("“%@” can’t be deleted because it’s a volume.", url.lastPathComponent)
        case let .replacingOpenBook(url):
            return locale.text("“%@” is open in qooViewer, so it wasn’t replaced.", url.lastPathComponent)
        case let .removalNotPermitted(_, folder):
            return String(
                // Finder の文(親のフォルダを名指しする。2026-10-24)。
                format: locale.text("The operation can’t be completed because you don’t have permission to modify “%@”."),
                folder.lastPathComponent
            )
        case let .protectedLocation(url):
            return String(
                // Finder の文(2026-10-24)。
                format: locale.text("“%@” can’t be modified or deleted because it’s required by macOS."),
                // Finder と同じく表示名で(「アプリケーション」「ムービー」…。lastPathComponent では “Applications” と出た ―― 2026-10-24 の
                // 実機確認)。
                Self.protectedLocationName(url, locale: locale)
            )
        case let .duplicateArchiveEntryName(name, _):
            return locale.text("Two of the selected items would be stored as “%@”, so they can’t be put into one archive.", name)
        case let .replacedItemKept(backup, target):
            return locale.text(
                "“%1$@” was replaced, but the original couldn’t be moved to the Trash. It was kept as the hidden item “%2$@” in the same folder.",
                target.lastPathComponent,
                backup.lastPathComponent
            )
        case let .sourceRemainsAfterMove(item, reason):
            return locale.text(
                "“%1$@” was copied to the destination, but the original couldn’t be removed, so both were kept. %2$@",
                item.lastPathComponent,
                reason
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
            return locale.text("There isn’t enough free space.")
        case EACCES, EPERM:
            return locale.text("You don’t have permission.")
        case EROFS:
            return locale.text("The volume is read-only.")
        case ENAMETOOLONG:
            return locale.text("The name or path is too long.")
        case EEXIST:
            return locale.text("An item with the same name already exists.")
        case EFBIG:
            return locale.text("The file is too large for the destination volume.")
        case ENOENT:
            return locale.text("The item could not be found.")
        case ENOTEMPTY, EBUSY:
            return locale.text("The item is in use. An app may have a file inside it open.")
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
        case "Applications": locale.text("Applications")
        case "Desktop": locale.text("Desktop")
        case "Documents": locale.text("Documents")
        case "Downloads": locale.text("Downloads")
        case "Library": locale.text("Library")
        case "Movies": locale.text("Movies")
        case "Music": locale.text("Music")
        case "Pictures": locale.text("Pictures")
        case "Public": locale.text("Public")
        case "System": locale.text("System")
        case "Users": locale.text("Users")
        default: url.lastPathComponent
        }
    }
}
