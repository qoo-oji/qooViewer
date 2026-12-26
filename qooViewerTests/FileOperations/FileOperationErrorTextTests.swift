import Foundation
import Testing

@testable import qooViewer

/// ファイル操作の失敗を利用者に見せる文(Services/FileOperations/FileOperationErrorText.swift)。どの場合も、項目の名前(か数)を
/// 埋めた空でない文になり、場合ごとに違う文になること。文の中身(Finder と同じ言い回し)は String Catalog が持つので、ここでは
/// 書式の引数の取り違え・場合の書き落としを見る(表示言語を問わない形で)。
struct FileOperationErrorTextTests {
    private static let item = URL(fileURLWithPath: "/tmp/qoo-error-text/Item-Name.cbz")
    private static let other = URL(fileURLWithPath: "/tmp/qoo-error-text/Other-Name")

    private static let named: [(FileOperationError, [String])] = [
        (.conflictResolutionRequired(destination: item), ["Item-Name.cbz"]),
        (.itemMissing(item), ["Item-Name.cbz"]),
        (.posixFailure(item: item, errnoCode: EACCES), ["Item-Name.cbz", PosixFailure.reason(EACCES)]),
        (.failedWithReason(item: item, reason: "Reason-Text"), ["Item-Name.cbz", "Reason-Text"]),
        (.insufficientFreeSpace(required: 5_000_000_000, available: 1_000_000_000, destination: other),
         ["Other-Name", ByteCountFormatter().string(fromByteCount: 5_000_000_000), ByteCountFormatter().string(fromByteCount: 1_000_000_000)]),
        (.destinationInsideSource(source: item, destination: other), ["Item-Name.cbz"]),
        (.destinationIsReadOnly(other), ["Other-Name"]),
        (.destinationNotWritable(other, errnoCode: EACCES), ["Other-Name"]),
        (.trashUnavailable(item), ["Item-Name.cbz"]),
        (.timedOut(seconds: 30), ["30"]),
        (.pathTooLong(item: item, resultingBytes: 1100, limitBytes: 1024), ["Item-Name.cbz", "1100", "1024"]),
        (.sourceChangedDuringOperation(item), ["Item-Name.cbz"]),
        (.itemReplacedSinceOperation(item), []),
        (.nameTooLongForDestination(name: "Long-Name", lengthBytes: 300, limitBytes: 255), ["Long-Name", "300", "255"]),
        (.fileTooLargeForDestination(item: item, size: 5_000_000_000, limit: 4_294_967_295), ["Item-Name.cbz"]),
        (.replaceInterrupted(target: item, written: URL(filePath: "/v/Written-Name"), original: other), ["Item-Name.cbz", "Written-Name", "Other-Name"]),
        (.itemLocked(item), ["Item-Name.cbz"]),
        (.sourceRemainsAfterMove(item: item, reason: "Reason-Text"), ["Item-Name.cbz", "Reason-Text"]),
        (.replacedItemKept(target: item, reason: "Reason-Text"), ["Item-Name.cbz", "Reason-Text"]),
        (.volumeCannotBeMoved(other), ["Other-Name"]),
        (.volumeCannotBeDeleted(other), ["Other-Name"]),
        (.itemIsOpenBook(item), ["Item-Name.cbz"]),
        (.removalNotPermitted(item: item, folder: other), ["Other-Name"]),
        (.duplicateArchiveEntryName(name: "Entry-Name", item: item), ["Entry-Name"]),
    ]

    @Test("どの失敗も、名前・数を埋めた空でない文になる(書式の引数の取り違えが無い)")
    func everyCaseNamesItsSubject() {
        for (error, parts) in Self.named {
            let text = error.errorDescription ?? ""
            #expect(!text.isEmpty, "\(error)")
            #expect(!text.contains("%"), "書式が埋まっていない: \(text)")
            for part in parts { #expect(text.contains(part), "\(error) の文に \(part) が無い: \(text)") }
        }
    }

    @Test("場合ごとに文が違う(同じ文を返すのは、同じ意味の 2 つ ―― 置き先の名前の衝突 ―― だけ)")
    func casesHaveTheirOwnText() {
        var seen: [String: String] = [:]
        for (error, _) in Self.named {
            let text = error.errorDescription ?? ""
            if let earlier = seen[text] { Issue.record("\(error) と \(earlier) が同じ文") }
            seen[text] = "\(error)"
        }
        #expect(FileOperationError.alreadyExists(Self.item).errorDescription
                == FileOperationError.conflictResolutionRequired(destination: Self.item).errorDescription)
    }

    @Test("期限の秒数は 1 秒未満なら小数 1 桁、1 秒以上なら整数")
    func timeoutSecondsAreShownPlainly() {
        #expect(FileOperationError.timedOut(seconds: 0.5).errorDescription?.contains("0.5") == true)
        let whole = FileOperationError.timedOut(seconds: 12.7).errorDescription ?? ""
        #expect(whole.contains("12") && !whole.contains("12.7"))
    }

    @Test("名前の誤りは名前の確かめの文そのもの、守られた場所は表示名で名指す")
    func delegatedTexts() {
        let invalid = FileOperationError.invalidName("", reason: .empty)
        #expect(invalid.errorDescription == FileNameValidation.Failure.empty.errorDescription)
        let protected = FileOperationError.protectedLocation(URL(fileURLWithPath: "/Applications", isDirectory: true))
        let text = protected.errorDescription ?? ""
        #expect(text.contains(FileOperationError.protectedLocationName(URL(fileURLWithPath: "/Applications"), locale: AppLanguage.currentLocale)))
    }
}
