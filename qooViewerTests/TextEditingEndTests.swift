import AppKit
import SwiftUI
import Testing
@testable import qooViewer

/// 打った値を、焦点が入ったことがまだ SwiftUI に伝わっていない間に離れても失わないこと(2026-12-31)。
///
/// 焦点を入れる・打つ・離れるを **1 回のうちに** 済ませる。メインが込み合うと、人の操作の間でも同じことが起きる。
@Suite("欄の編集の終わり") @MainActor
struct TextEditingEndTests {
    /// 欄に焦点を入れて打つ。戻ってから順番を譲らない ―― 並んで走るテストが自分の欄に焦点を入れると、AppKit がこちらの編集も終わらせる
    /// (焦点の枠の部品がアプリに 1 つで、外されるため。2027-01-01、呼び出しの記録で確認)。
    private func type(_ text: String, in window: WindowHarness) async throws -> NSTextField {
        func field() -> NSTextField? { window.views(NSTextField.self).first { $0.isEditable && $0.isEnabled } }
        try #require(await eventuallyHere { field() != nil })
        await turnMainOnce()
        let target = try #require(field())
        try window.type(text, into: target)
        return target
    }

    /// 閉じたことを受ける部品は、載っているウインドウをメインの順番が 1 回回ってから覚える(`WindowAccessor`)。利用者の操作はその後にしか
    /// 届かないので、テストも 1 回回してから操作する(回さずに閉じると、必ず取りこぼした。2027-01-01)。
    private func turnMainOnce() async {
        await withCheckedContinuation { turned in DispatchQueue.main.async { turned.resume() } }
    }

    @Test("載っているウインドウの知らせ: 頼まれたときにまだ載っていなくても、載ったときに知らせる")
    func windowIsReportedWhenTheViewIsAttachedLater() async throws {
        let window = try WindowHarness()
        defer { window.close() }
        var reported: [NSWindow?] = []
        let host = NSHostingView(rootView: Color.clear.background(WindowAccessor { reported.append($0) }))
        host.frame = NSRect(x: 0, y: 0, width: 100, height: 100)
        host.layoutSubtreeIfNeeded()
        try #require(await eventuallyHere { !reported.isEmpty })
        #expect(reported.allSatisfy { $0 == nil })
        window.window.contentView = host
        #expect(await eventuallyHere { reported.last == window.window })
    }

    private struct Number: View {
        @State var value = 3
        let received: (Int) -> Void
        var body: some View {
            IntField(title: "Volume", value: value, range: 1...20) { value = $0; received($0) }.padding(40)
        }
    }

    @Test("規則の数の欄: 焦点を外すと当たる")
    func number() async throws {
        let window = try WindowHarness()
        defer { window.close() }
        var received: [Int] = []
        window.show(Number { received.append($0) })
        try #require(await eventuallyHere { window.views(NSTextField.self).contains { $0.isEditable && $0.stringValue == "3" } })
        _ = try await type("7", in: window)
        window.window.makeFirstResponder(nil)
        #expect(await eventuallyHere { received == [7] })
    }

    @Test("インスペクタのメタデータ: 焦点を外すと書く")
    func metadata() async throws {
        let window = try WindowHarness()
        defer { window.close() }
        let book = try FixtureFolder.make(at: window.app.temporary.file("books/Sample Book"), pages: [.init("1.png", number: 1)])
        window.show(HomeInspectorMetadataSection(bookID: book.path, sourceURL: book, allowsEditing: true, home: WelcomeLibraryState())
            .environmentObject(AppState(isPrivateWindow: false)).frame(width: 320))
        _ = try await type("Zed", in: window)
        window.window.makeFirstResponder(nil)
        #expect(await eventuallyHere { window.stores.metadataStore.metadata(forBookID: book.path)?.values.title == "Zed" })
    }

    /// アプリを終える。AppKit は終了の知らせの後で、開いているウインドウを閉じる(`commitsBeforeClosing` のコメント)。
    private func quit(_ window: WindowHarness) {
        window.stores.records.finishWritesBeforeTermination()
        window.window.close()
    }

    @Test("規則の数の欄: 打ちかけのままウインドウを閉じると当たり、アプリを終えると元の値が残る", arguments: [false, true])
    func numberLeftInTheMiddle(quits: Bool) async throws {
        let window = try WindowHarness()
        defer { window.close() }
        var received: [Int] = []
        window.show(Number { received.append($0) })
        try #require(await eventuallyHere { window.views(NSTextField.self).contains { $0.isEditable && $0.stringValue == "3" } })
        _ = try await type("7", in: window)
        if quits { quit(window) } else { window.window.close() }
        #expect(received == (quits ? [] : [7]))
    }

    @Test("インスペクタのメタデータ: 打ちかけのままウインドウを閉じると書き、アプリを終えると元の値が残る", arguments: [false, true])
    func metadataLeftInTheMiddle(quits: Bool) async throws {
        let window = try WindowHarness()
        defer { window.close() }
        let book = try FixtureFolder.make(at: window.app.temporary.file("books/Sample Book"), pages: [.init("1.png", number: 1)])
        window.show(HomeInspectorMetadataSection(bookID: book.path, sourceURL: book, allowsEditing: true, home: WelcomeLibraryState())
            .environmentObject(AppState(isPrivateWindow: false)).frame(width: 320))
        _ = try await type("Zed", in: window)
        if quits { quit(window) } else { window.window.close() }
        #expect(window.stores.metadataStore.metadata(forBookID: book.path)?.values.title == (quits ? nil : "Zed"))
    }

    enum Leaving: CaseIterable { case focus, closing, quitting, closingThenQuitting }

    @Test("インスペクタのタグ: 焦点を外す・ウインドウを閉じる・閉じてすぐ終えると打ちかけの名前を足し、打ちかけのままアプリを終えると足さない", arguments: Leaving.allCases)
    func tag(_ leaving: Leaving) async throws {
        let window = try WindowHarness()
        defer { window.close() }
        window.preferences.fileBrowserFeatureEnabled = true
        window.preferences.fileBrowserReadOnly = false
        let file = window.app.temporary.file("item.txt")
        try Data("a".utf8).write(to: file)
        func tags() -> [String]? { try? URL(filePath: file.path).resourceValues(forKeys: [.tagNamesKey]).tagNames }
        window.show(HomeInspectorTagsSection(target: HomeInspectorTagTarget(url: file), allowsEditing: true, width: 300)
            .environmentObject(AppState(isPrivateWindow: false)))
        let field = try await type("Zed", in: window)
        switch leaving {
        case .focus: window.window.makeFirstResponder(nil)
        case .closing: window.window.close()
        case .quitting:
            quit(window)
            // 本物の終了ではここでアプリが終わる。編集を残したまま順番を譲ると、ほかのテストに終わらされて書く(`type`)。
            field.abortEditing()
            try await Task.sleep(for: .seconds(1)) // 待ち: 起きないこと(打ちかけの名前が付く)を見る
            #expect(tags() ?? [] == [])
            return
        case .closingThenQuitting:
            // 「すべてのウインドウを閉じたら終了」では、閉じたときの書き込みがまだ並んだだけの間に終わりうる。
            let saves = RunningWorkRegistry()
            RunningWorkRegistry.$current.withValue(saves) { window.window.close() }
            #expect(saves.isRunning(.save))
            // 終了はここまで待つ。
            await saves.waitUntilIdle(.save)
            #expect(tags() == ["Zed"])
        }
        #expect(await eventuallyHere { tags() == ["Zed"] })
    }

    /// 自動登録フォルダを持ち、同期はしていないコレクション。
    private func syncableCollection(in window: WindowHarness) async throws -> CollectionRow {
        let store = window.stores.collectionStore
        try #require(await eventuallyHere { !store.libraries.isEmpty })
        let group = try #require(store.libraries.first)
        let book = try FixtureFolder.make(at: window.app.temporary.file("books/Sample Book"), pages: [.init("1.png", number: 1)])
        store.createCollection(name: "Shelf A", in: group, items: [try #require(CollectionStore.makePendingItem(for: book))])
        let collection = try #require(store.collections(in: group).first)
        store.setAutoFolder(await CollectionStore.AutoFolder.canonical(book.deletingLastPathComponent()), for: collection)
        #expect(store.collection(withID: collection.id)?.autoFolderSyncs == false)
        return collection
    }

    @Test("コレクションの設定: 出したままアプリを終えると、選んだだけの同期は書かれず、元の設定が残る")
    func collectionSettingsAtTermination() async throws {
        let window = try WindowHarness()
        defer { window.close() }
        let store = window.stores.collectionStore
        let collection = try await syncableCollection(in: window)
        window.show(CollectionSettingsPopover(collectionID: collection.id))
        try await window.press("Sync with This Folder")
        #expect(store.collection(withID: collection.id)?.autoFolderSyncs == false)
        await turnMainOnce()
        quit(window)
        try await Task.sleep(for: .seconds(1)) // 待ち: 起きないこと(閉じたときの書き込みが同期を変える)を見る
        #expect(store.collection(withID: collection.id)?.autoFolderSyncs == false)
        #expect(store.collection(withID: collection.id)?.autoFolderURL?.lastPathComponent == "books")
    }

    @Test("コレクションの設定: 出したままウインドウごと閉じても、選んだ同期が残る")
    func collectionSettingsClosedWithTheWindow() async throws {
        let window = try WindowHarness()
        defer { window.close() }
        let store = window.stores.collectionStore
        let collection = try await syncableCollection(in: window)
        window.show(CollectionSettingsPopover(collectionID: collection.id))
        try await window.press("Sync with This Folder")
        await turnMainOnce()
        window.window.close()
        #expect(await eventuallyHere { store.collection(withID: collection.id)?.autoFolderSyncs == true })
    }

    @Test("コレクションの設定: Return で決めたフォルダを書き終えるまでは、終了の前に待つ保存に入る")
    func collectionFolderQueuedAtTermination() async throws {
        let window = try WindowHarness()
        defer { window.close() }
        let store = window.stores.collectionStore
        try #require(await eventuallyHere { !store.libraries.isEmpty })
        let group = try #require(store.libraries.first)
        let book = try FixtureFolder.make(at: window.app.temporary.file("books/Sample Book"), pages: [.init("1.png", number: 1)])
        store.createCollection(name: "Shelf A", in: group, items: [try #require(CollectionStore.makePendingItem(for: book))])
        let collection = try #require(store.collections(in: group).first)
        // 前に選んだフォルダが応答せず、列が進まない。
        let responds = OneShotSignal()
        store.folderChanges.add { _ = await responds.wait() }
        window.show(CollectionSettingsPopover(collectionID: collection.id))
        let path = book.deletingLastPathComponent().path
        let field = try await type(path, in: window)
        // 打ったパスが下書きに入った(在ると分かったときだけ押せる)。
        try await window.waitForScreen("打ったパスが入らない") { $0.button("Grant Access")?.isEnabled == true }
        // 面は出たときに焦点を自分へ移すので、欄に入り直して決める。
        let saves = RunningWorkRegistry()
        try RunningWorkRegistry.$current.withValue(saves) { try window.type(path, into: field).insertNewline(nil) }
        try #require(await eventuallyHere { store.folderChanges.tasks.count > 1 })
        #expect(store.collection(withID: collection.id)?.autoFolderPath == nil)
        #expect(saves.isRunning(.save))
        responds.fire()
        await saves.waitUntilIdle(.save)
        #expect(store.collection(withID: collection.id)?.autoFolderURL?.lastPathComponent == "books")
    }

    private struct Search: View {
        @State var text = ""
        let clearsOnEscape: Bool
        var body: some View {
            WelcomeSearchField(text: $text, prompt: "Search", onEscape: clearsOnEscape ? { text = "" } : nil).padding(40)
        }
    }

    @Test("検索欄: Return・Esc で焦点が外れる。文字は、Esc で消す欄(ファイルブラウザ)のほかは残る",
          arguments: [("\r", 36, false), ("\u{1b}", 53, false), ("\u{1b}", 53, true)])
    func search(key: String, code: UInt16, clears: Bool) async throws {
        let window = try WindowHarness()
        defer { window.close() }
        window.show(Search(clearsOnEscape: clears))
        let field = try await type("abc", in: window)
        NSApp.sendEvent(try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
            isARepeat: false, keyCode: code)))
        #expect(await eventuallyHere { field.currentEditor() == nil })
        #expect(await eventuallyHere { field.stringValue == (clears ? "" : "abc") })
    }
}
