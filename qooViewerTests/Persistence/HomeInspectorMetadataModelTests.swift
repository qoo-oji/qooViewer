import Foundation
import QooMetaKit
import Testing

@testable import qooViewer

/// ホームのインスペクタのメタデータの欄の下書き・読み込み・書き込み(`HomeInspectorMetadataModel`。2026-12-08、保存データの読み書きの共通化の
/// 段 5g でビューから**そのまま**移した ―― 作業表 docs/plans/db-access-stage5-worktable-2026-12-08.md §7 の g4、§7.4 の A)を、欄が呼ぶ口から確かめる。
///
/// - 表 E の「移動に付いていく画面」のインスペクタの欄(S1・S3〜S7・S9): 付け替えの知らせで書く相手を移し、打ちかけが無ければ移った先の行で
///   見せ直し、打ちかけは移った先へ書く。
/// - 移した欄の決まり(ビューの型コメント「いつ書くか」「ほかの画面で変わったとき」): 変えた欄だけを直した欄にする・鍵・数に読めない巻数
///   (並べ替え用)は書かずにほかの欄は書く・ほかの画面で鍵が変わったら書かずに読み直す・打ちかけが無ければ DB の変化で読み直す・シークレット
///   フォルダの本とシークレットウインドウでは書かない。
///
/// 書く 3 つのきっかけ(欄を離れた・ウインドウを閉じる・アプリを終える)はビューに残り、`commit` を 1 行で呼ぶだけ(段 10 の実機で確かめる)。
/// 本の名前はすべて架空(docs/02「個人情報の流出防止」)。
@MainActor
struct HomeInspectorMetadataModelTests {
    private func makeModel(_ library: InMemoryLibrary, bookID: String, allowsEditing: Bool = true) -> HomeInspectorMetadataModel {
        let model = HomeInspectorMetadataModel(bookID: bookID, sourceURL: URL(filePath: bookID), allowsEditing: allowsEditing)
        model.attach(.init(metadataStore: library.metadata, rulesStore: library.metadataRules, secretFolders: library.secretFolders))
        model.load()
        return model
    }

    /// アプリの中の移動と同じ順: 付け替え役が保存先を書き換えてから、付け替えの知らせを出す。
    private func relocate(_ library: InMemoryLibrary, from old: String, to new: String) {
        library.metadata.applyBookRelocation(BookRelocationPlan(bookIDs: [old: new], directoryBookIDs: []))
        BookRelocationNotice.post(FileSystemChange(relocations: [.init(from: URL(filePath: old), to: URL(filePath: new))]))
    }

    // MARK: - 移動に付いていく(表 E の S1・S3〜S7・S9)

    @Test("表 E の「移動に付いていく画面」のインスペクタの欄: 打ちかけが無ければ、付け替えの知らせで移った先の行を見せ直す")
    func aCleanFieldReloadsTheMovedRow() throws {
        let library = try InMemoryLibrary(label: "inspector-model-move-clean")
        defer { library.close() }
        let old = "/架空/inspector-model-move-clean/old.zip"
        let new = "/架空/inspector-model-move-clean/new.zip"
        library.metadata.upsertAll([.init(bookID: old, values: BookMetadataValues(title: "前の題"), state: .locked)])
        let model = makeModel(library, bookID: old)
        #expect(model.draft.title == "前の題")

        // 付け替えの間に、移った先の行がほかの所で書き換わった(付け替えの後の読み直しなど)。
        library.metadata.applyBookRelocation(BookRelocationPlan(bookIDs: [old: new], directoryBookIDs: []))
        library.metadata.upsertAll([.init(bookID: new, values: BookMetadataValues(title: "移った先の題"), state: .locked)])
        BookRelocationNotice.post(FileSystemChange(relocations: [.init(from: URL(filePath: old), to: URL(filePath: new))]))

        #expect(model.targetBookID == new)
        #expect(model.draft.title == "移った先の題", "打ちかけが無いのに移った先の行で見せ直さない")
        #expect(!model.isDirty)
    }

    @Test("表 E の「移動に付いていく画面」のインスペクタの欄: 打ちかけは付け替えで残り、書くと移った先の行へ書く(古いパスに行を作らない)")
    func aDirtyFieldIsWrittenToTheMovedBook() throws {
        let library = try InMemoryLibrary(label: "inspector-model-move-dirty")
        defer { library.close() }
        let old = "/架空/inspector-model-move-dirty/old.zip"
        let new = "/架空/inspector-model-move-dirty/new.zip"
        library.metadata.upsertAll([.init(bookID: old, values: BookMetadataValues(title: "前の題"), state: .locked)])
        let model = makeModel(library, bookID: old)
        // ロックを外した状態で打つ(ロックした行の欄は変えられない)。
        model.toggleLock(keeping: nil)
        #expect(!model.isLocked)
        model.draft.title = "打ちかけの題"

        relocate(library, from: old, to: new)
        #expect(model.draft.title == "打ちかけの題", "付け替えで打ちかけを捨てた")

        model.commit(keeping: nil)
        #expect(!library.metadata.isRegistered(bookID: old), "古いパスに行を作った")
        #expect(library.metadata.values(forBookID: new)?.title == "打ちかけの題")
    }

    // MARK: - 移した欄の決まり

    @Test("欄の決まり: 変えた欄だけを直した欄にして、ロックせずに書く。何も変えていなければ書かない")
    func onlyChangedFieldsBecomeEdits() throws {
        let library = try InMemoryLibrary(label: "inspector-model-edits")
        defer { library.close() }
        let bookID = "/架空/inspector-model-edits/[架空工房] 月の庭 1.zip"
        let model = makeModel(library, bookID: bookID)
        #expect(!library.metadata.isRegistered(bookID: bookID))

        model.commit(keeping: nil)
        #expect(!library.metadata.isRegistered(bookID: bookID), "何も変えていないのに行を作った")

        model.draft.genre = "架空のジャンル"
        model.commit(keeping: nil)
        let state = try #require(library.metadata.rowState(forBookID: bookID))
        #expect(!state.isLocked)
        #expect(state.edits == .fields(ConfirmedFields([.genre: ["架空のジャンル"]])), "変えた欄だけを直した欄にしていない")
        #expect(!model.isDirty, "書いた値を新しい基準にしていない")
    }

    @Test("欄の決まり: 鍵を掛けると値ごとロックし、読み込んだ後にほかの画面で鍵が変わっていたら書かずに読み直す")
    func lockingAndAnotherWindowsLock() throws {
        let library = try InMemoryLibrary(label: "inspector-model-lock")
        defer { library.close() }
        let bookID = "/架空/inspector-model-lock/[架空工房] 月の庭 1.zip"
        let model = makeModel(library, bookID: bookID)
        model.draft.title = "鍵を掛ける題"
        #expect(model.canLock)
        model.toggleLock(keeping: nil)
        #expect(library.metadata.isLocked(forBookID: bookID))
        #expect(library.metadata.values(forBookID: bookID)?.title == "鍵を掛ける題")

        // もう 1 つの欄(別のウインドウ)が読み込んだ後、こちらで鍵を外し、あちらで打って書く。
        let other = makeModel(library, bookID: bookID)
        model.toggleLock(keeping: nil)
        #expect(!library.metadata.isLocked(forBookID: bookID))
        other.draft.title = "古い鍵のまま打った題"
        other.commit(keeping: nil)
        #expect(library.metadata.values(forBookID: bookID)?.title == "鍵を掛ける題", "ほかの画面で鍵が変わったのに書いた")
        #expect(other.draft.title == "鍵を掛ける題", "書かずに読み直していない")
    }

    @Test("欄の決まり: 数に読めない巻数(並べ替え用)は書かずに欄に残し、ほかの欄は書く")
    func anUnreadableVolumeSortIsKeptButNotWritten() throws {
        let library = try InMemoryLibrary(label: "inspector-model-volume-sort")
        defer { library.close() }
        let bookID = "/架空/inspector-model-volume-sort/[架空工房] 月の庭 1.zip"
        let model = makeModel(library, bookID: bookID)
        model.draft.series = "架空のシリーズ"
        model.volumeSortText = "いち"
        #expect(model.isVolumeSortInvalid)

        model.commit(keeping: nil)
        let written = try #require(library.metadata.values(forBookID: bookID))
        #expect(written.series == "架空のシリーズ", "読めない巻数のためにほかの欄まで捨てた")
        #expect(written.volumeSort == nil)
        #expect(model.volumeSortText == "いち", "読めない巻数を欄から消した")
    }

    @Test("欄の決まり: 打ちかけが無ければ DB の変化で読み直し、打ちかけがあれば残す")
    func storeChangesReloadOnlyACleanField() throws {
        let library = try InMemoryLibrary(label: "inspector-model-store-change")
        defer { library.close() }
        let bookID = "/架空/inspector-model-store-change/book.zip"
        library.metadata.upsertAll([.init(bookID: bookID, values: BookMetadataValues(title: "初めの題"), state: .locked)])
        let model = makeModel(library, bookID: bookID)

        library.metadata.upsertAll([.init(bookID: bookID, values: BookMetadataValues(title: "ほかで直した題"), state: .locked)])
        model.storeDidChange()
        #expect(model.draft.title == "ほかで直した題")

        model.toggleLock(keeping: nil)
        model.draft.genre = "打ちかけ"
        library.metadata.upsertAll([.init(bookID: bookID, values: BookMetadataValues(title: "もう一度直した題"), state: .locked)])
        model.storeDidChange()
        #expect(model.draft.genre == "打ちかけ", "打ちかけを読み直しで捨てた")
    }

    @Test("欄の決まり: シークレットフォルダの本・シークレットウインドウ(書けない欄)では書かない。焦点のある空の入力欄は書かずに片付けるときも残す")
    func secretAndReadOnlyFieldsDoNotWrite() throws {
        let library = try InMemoryLibrary(label: "inspector-model-secret")
        defer { library.close() }
        let folder = "/架空/inspector-model-secret/秘密"
        let secretBook = "\(folder)/book.zip"
        library.secretFolders.add(paths: [folder])
        let secret = makeModel(library, bookID: secretBook)
        secret.draft.title = "書かない題"
        secret.commit(keeping: nil)
        #expect(!library.metadata.isRegistered(bookID: secretBook), "シークレットフォルダの本に書いた")

        let readOnlyBook = "/架空/inspector-model-secret/book.zip"
        let readOnly = makeModel(library, bookID: readOnlyBook, allowsEditing: false)
        readOnly.draft.title = "書かない題"
        readOnly.commit(keeping: nil)
        #expect(!library.metadata.isRegistered(bookID: readOnlyBook), "書けない欄(シークレットウインドウ)で書いた")

        // 足しただけの空の入力欄は「変えていない」ので書かず、焦点のある所だけ残して片付ける。
        let lines = makeModel(library, bookID: "/架空/inspector-model-secret/lines.zip")
        lines.lines[.authors] = ["", ""]
        lines.commit(keeping: (key: .authors, index: 1))
        #expect(!library.metadata.isRegistered(bookID: "/架空/inspector-model-secret/lines.zip"))
        #expect(lines.lines[.authors] == [""], "焦点のある空の入力欄を消した、または焦点の無い空の入力欄を残した")
    }
}
