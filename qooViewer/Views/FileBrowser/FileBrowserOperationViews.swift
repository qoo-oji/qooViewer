import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 書く操作の確認と報告(改善要望7 段階4、2026-09-13。2026-10-24 に Finder の形へ揃えた)。
///
/// ■ 何をどこへ出すか(Finder の実測に合わせた ―― docs/15「操作の問い合わせ」)
/// - 操作の途中の問い合わせと、操作の結果の報告 → `FileOperationPromptCenter` の行(Finder の「コピー」「ゴミ箱」ウインドウの行と同じ形)。
///   同じ名前の項目・ロックされた項目・取り消せない移動・名前が長すぎる項目・空き不足や失敗の報告。
/// - 始める前に断る理由と「すぐに削除」の確認 → ウインドウのシートの NSAlert(Finder もこの 2 つはアラートで出す。それ自身への
///   ペースト・すぐに削除の確認を実測)。
/// 文面は、Finder と同じ働きのものは Finder の文(DesktopServicesPriv の Localizable)をそのまま使う。
///
/// **相手のウインドウは weak で引く**(AppState.hostWindow)。答えを待つ閉包がウインドウより長生きしても、閉じたウインドウを
/// 掴まない(CLAUDE.md のリークの件)。行は持ち主のウインドウが閉じたら「中止」で答えて消える(`FileOperationPrompt.answerWhenOwnerCloses`)。
@MainActor
final class FileBrowserSheetPresenter: FileBrowserOperationPresenting {
    weak var appState: AppState?
    private let prompts: FileOperationPromptCenter

    /// - Parameter prompts: 行を出す相手(nil ならアプリに 1 つの `FileOperationPromptCenter.shared`)。
    init(appState: AppState?, prompts: FileOperationPromptCenter? = nil) {
        self.appState = appState
        self.prompts = prompts ?? .shared
    }

    private var locale: Locale { AppLanguage.currentLocale }

    /// Finder の「すぐに削除」の確認と同じ文と並び(左「キャンセル」、右の赤い「削除」)。**既定のボタンは無い**: Finder も
    /// どちらも青くせず、Return では何も起きない。Esc は「キャンセル」(実測)。ゴミ箱の無い場所(SMB)でも Finder は同じ文を出す
    /// (以前は「ゴミ箱の無いボリュームにあるため…」と理由を変えていた)。
    func confirmImmediateDeletion(of urls: [URL], reason: ImmediateDeletionReason) async -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = urls.count == 1
            ? locale.text("Are you sure you want to delete “%@”?", urls[0].lastPathComponent)
            : locale.text("Are you sure you want to delete the %lld selected items?", urls.count)
        alert.informativeText = urls.count == 1
            ? locale.text("This item will be deleted immediately. You can’t undo this action.")
            : locale.text("%lld items will be deleted immediately. You can’t undo this action.", urls.count)
        let delete = alert.addButton(withTitle: locale.text("Delete"))
        delete.hasDestructiveAction = true
        delete.keyEquivalent = ""
        let cancel = alert.addButton(withTitle: locale.text("Cancel"))
        cancel.keyEquivalent = "\u{1b}"
        return WindowSheet.runAsFinderDialog(alert) == .alertFirstButtonReturn
    }

    /// Finder の「項目“名前”はロックされています。ゴミ箱に入れますか?」に当たる確認(ゴミ箱へ入れる 1 件は Finder の文そのまま)。
    /// 並びは左から「(ロックされた項目をスキップ)/ 中止 / 続ける」。一部だけがロックされているときは「ロックされた項目をスキップ」も出す
    /// (2026-09-14。以前は「続ける / 中止」の 2 択で、ロックされていない項目だけを送る手が無かった ―― 計画 §4.11)。
    func confirmLockedItems(_ urls: [URL], totalCount: Int, action: LockedItemAction) async -> LockedItemsDecision {
        let single = urls.count == 1
        let name = urls.first?.lastPathComponent ?? ""
        let message: String
        // 文言は 1 つずつ String(localized:) に書く(String Catalog が文字列リテラルから拾えるように)。問いの 1 文だけにする(以前は
        // 「移動するあいだだけロックを外し…」などの説明を続けていたが、Finder のロックの確認も問いだけ ―― 2026-10-24、ダイアログの作法)。
        switch action {
        case .trash:
            message = single
                ? locale.text("Item “%@” is locked. Do you want to move it to the Trash anyway?", name)
                : locale.text("%lld items are locked. Do you want to move them to the Trash anyway?", urls.count)
        case .deleteImmediately:
            message = single
                ? locale.text("“%@” is locked. Do you want to delete it anyway?", name)
                : locale.text("%lld items are locked. Do you want to delete them anyway?", urls.count)
        case .move:
            message = single
                ? locale.text("“%@” is locked. Do you want to move it anyway?", name)
                : locale.text("%lld items are locked. Do you want to move them anyway?", urls.count)
        case .rename:
            // 複数は一括リネーム(段階 5)。
            message = single
                ? locale.text("“%@” is locked. Do you want to rename it anyway?", name)
                : locale.text("%lld items are locked. Do you want to rename them anyway?", urls.count)
        case .replace:
            message = locale.text("“%@” is locked. Do you want to replace it anyway?", name)
        }
        let offersSkip = urls.count < totalCount
        var buttons: [String] = []
        if offersSkip { buttons.append(locale.text("Skip Locked Items")) }
        buttons.append(locale.text("Stop"))
        buttons.append(locale.text("Continue"))
        let stopIndex = buttons.count - 2
        // ゴミ箱へ入れる確認は Finder と同じくゴミ箱のアイコン、ほかは項目のアイコン。
        let icon = action == .trash ? Self.trashIcon : await Self.icon(for: urls.first)
        let answer = await prompts.ask(FileOperationPrompt(
            icon: icon, message: message, buttons: buttons, checkboxTitle: nil,
            answerWhenOwnerCloses: stopIndex, windowTitle: windowTitle(for: action)
        ), owner: appState?.hostWindow)
        switch answer.button {
        case buttons.count - 1: return .proceed
        case 0 where offersSkip: return .skipLocked
        default: return .stop
        }
    }

    /// 元のフォルダへ書けない項目の移動(Finder などでコピーした項目の ⌥⌘V、外からのドロップ)。Finder に同じ問い合わせは無いので、
    /// 行の形だけ揃える。並びは左から「コピー / 中止 / 移動」(右端がその操作を進める答え ―― Finder の行の並び)。
    func confirmIrreversibleMove(of urls: [URL], totalCount: Int) async -> IrreversibleMoveDecision {
        let message = totalCount == 1
            ? locale.text("Moving “%@” can’t be undone.", urls[0].lastPathComponent)
            : locale.text("Moving these %lld items can’t be undone.", totalCount)
        let information = urls.count == totalCount
            ? locale.text("The original folder can’t be written to. If you copy instead, the originals stay where they are.")
            : locale.text("%lld of them can’t be put back. If you choose Copy, only those are copied.", urls.count)
        let answer = await prompts.ask(FileOperationPrompt(
            icon: await Self.icon(for: urls.first), message: Self.joined(message, information),
            buttons: [locale.text("Copy"), locale.text("Stop"), locale.text("Move")],
            checkboxTitle: nil, answerWhenOwnerCloses: 1, windowTitle: locale.text("Move")
        ), owner: appState?.hostWindow)
        switch answer.button {
        case 2: return .move
        case 0: return .copy
        default: return .stop
        }
    }

    /// 同じ名前の項目。Finder の行と同じ文とボタン(実測 2026-10-24):
    /// - ファイル(と、型の違う項目): 「両方とも残す / 中止 / 置き換える」。
    /// - フォルダ同士のコピー: 「中止 / 置き換える / 結合」(「両方とも残す」は出ない)。文に結合の説明が続く。
    /// - フォルダ同士の移動: 「中止 / 置き換える」(結合も両方とも残すも出ない)。文はファイルと同じ。
    /// 文は宛先の項目のほうが新しい・古いで変わる(変更日で比べる。1 項目だけを運ぶときだけ ―― Finder も複数のときは書き分けない)。
    /// 「すべてに適用」は後にも項目が残っているときだけ。ゴミ箱の無い場所(SMB)でも文は足さない(Finder も足さない。以前は
    /// 「置き換えると元の項目はすぐに削除されます」と続けていた ―― 2026-10-24 に Finder に揃えて外した)。
    /// 既定のボタンは無い(Finder の行と同じ。以前の「両方を残す」を既定にした安全側の決めは、Finder に揃える決定で外した ―― 2026-10-24)。
    func resolveConflict(_ conflict: FileConflict, replacingDeletesImmediately: Bool, cancellation: Cancellation) async -> ConflictDecision {
        let facts = await FileSystem.run { access in ConflictFacts(conflict, access: access) }
        let age = conflict.isSingleItem ? facts.age : .same
        let name = conflict.destination.lastPathComponent
        let message: String
        let stop = locale.text("Stop")
        let replace = locale.text("Replace")
        var buttons: [String]
        var policies: [ConflictPolicy?]
        if facts.isFolderPair, !conflict.isMove {
            switch age {
            case .same:
                message = locale.text("A folder named “%@” already exists in this location. Do you want to merge or replace it with the one you’re copying?", name)
                    + "\n\n" + mergeDescription(facts.keptByMerge)
            case .destinationNewer:
                message = locale.text("A newer folder named “%@” already exists in this location. Do you want to merge or replace it with the older one you’re copying?", name)
                    + "\n\n" + mergeDescription(facts.keptByMerge)
            case .destinationOlder:
                message = locale.text("An older folder named “%@” already exists in this location. Do you want to merge or replace it with the newer one you’re copying?", name)
                    + "\n\n" + mergeDescription(facts.keptByMerge)
            }
            buttons = [stop, replace, locale.text("Merge Folders")]
            policies = [nil, .replace, .merge]
        } else {
            switch (age, conflict.isMove) {
            case (.same, false):
                message = locale.text("An item named “%@” already exists in this location. Do you want to replace it with the one you’re copying?", name)
            case (.destinationNewer, false):
                message = locale.text("A newer item named “%@” already exists in this location. Do you want to replace it with the older one you’re copying?", name)
            case (.destinationOlder, false):
                message = locale.text("An older item named “%@” already exists in this location. Do you want to replace it with the newer one you’re copying?", name)
            case (.same, true):
                message = locale.text("An item named “%@” already exists in this location. Do you want to replace it with the one you’re moving?", name)
            case (.destinationNewer, true):
                message = locale.text("A newer item named “%@” already exists in this location. Do you want to replace it with the older one you’re moving?", name)
            case (.destinationOlder, true):
                message = locale.text("An older item named “%@” already exists in this location. Do you want to replace it with the newer one you’re moving?", name)
            }
            if facts.isFolderPair {
                buttons = [stop, replace]
                policies = [nil, .replace]
            } else {
                buttons = [locale.text("Keep Both"), stop, replace]
                policies = [.keepBoth, nil, .replace]
            }
        }
        let stopIndex = buttons.firstIndex(of: stop) ?? 0
        let answer = await prompts.ask(FileOperationPrompt(
            icon: Self.icon(for: conflict.source, isDirectory: facts.sourceIsDirectory, isPackage: facts.sourceIsPackage),
            message: message, buttons: buttons,
            checkboxTitle: conflict.hasMoreItems ? locale.text("Apply to All") : nil,
            answerWhenOwnerCloses: stopIndex,
            windowTitle: conflict.isMove ? locale.text("Move") : locale.text("Copy")
        ), owner: appState?.hostWindow)
        guard answer.button < policies.count, let policy = policies[answer.button] else {
            // 中止: 残りを止める。この項目はスキップとして返す(エンジンは次の区切りで止まる)。
            cancellation.request()
            return ConflictDecision(.skip)
        }
        return ConflictDecision(policy, applyToRemaining: answer.checkboxIsOn)
    }

    /// Finder の結合の説明(「新しい方の項目(“名前”など)がすべて保持されます」)。名前は運ぶ側で残る項目の 1 つ目。
    private func mergeDescription(_ kept: ConflictFacts.KeptItems) -> String {
        switch kept.count {
        case 0:
            return locale.text("Merge will combine the two folders, preserving all the newer items.")
        case 1:
            return locale.text("Merge will combine the two folders, preserving all the newer items such as “%@”.", kept.firstName)
        case 2:
            return locale.text("Merge will combine the two folders, preserving all the newer items such as “%1$@” and %2$lld other item.", kept.firstName, 1)
        default:
            return locale.text("Merge will combine the two folders, preserving all the newer items such as “%1$@” and %2$lld other items.", kept.firstName, kept.count - 1)
        }
    }

    /// Finder の「これらの項目の一部はコピーできません。コピー先ボリュームで使用するには名前が長すぎます。…」(「中止 / スキップ」)。
    func confirmSkippingLongNames(_ urls: [URL]) async -> Bool {
        let answer = await prompts.ask(FileOperationPrompt(
            icon: await Self.icon(for: urls.first),
            message: locale.text(
                "You can’t copy some of these items because their names are too long for the destination volume. Do you want to skip these items and continue copying the other items?"
            ),
            buttons: [locale.text("Stop"), locale.text("Skip")],
            checkboxTitle: nil, answerWhenOwnerCloses: 0, windowTitle: locale.text("Copy")
        ), owner: appState?.hostWindow)
        return answer.button == 1
    }

    // MARK: - インラインの名前の変更の確認(Finder と同じ文とボタン。2026-10-24)

    /// Finder の「“.”(ドット)で始まる名前を使ってもよろしいですか?」。左「キャンセル」(Esc)、右「ドットを使用」(Return)。
    /// 隠しファイルを出していないときは、Finder と同じく「“.”(ドット)で始まる名前はシステムだけが使用できます。…」(OK)で断る。
    func confirmLeadingDot(allowsUse: Bool) async -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        guard allowsUse else {
            alert.messageText = locale.text(
                "You can’t use a name that begins with a dot “.”, because these names are reserved for the system. Please choose another name."
            )
            alert.addButton(withTitle: locale.text("OK"))
            _ = WindowSheet.runAsFinderDialog(alert)
            return false
        }
        alert.messageText = locale.text("Are you sure you want to use a name that begins with a dot “.”?")
        alert.informativeText = locale.text("The system treats items with these names as invisible files.")
        alert.addButton(withTitle: locale.text("Use Dot"))
        let cancel = alert.addButton(withTitle: locale.text("Cancel"))
        cancel.keyEquivalent = "\u{1b}"
        return WindowSheet.runAsFinderDialog(alert) == .alertFirstButtonReturn
    }

    /// Finder の「拡張子を“.zip”から“.cbz”に変更してもよろしいですか?」(消すときは「拡張子“.zip”を削除してもよろしいですか?」)。
    /// 右の「“.zip”を保持」が既定(Return。何も変わらない側)、左が「“.cbz”を使用」/「削除」。
    func confirmExtensionChange(from oldExtension: String, to newExtension: String) async -> ExtensionChangeDecision {
        let old = "." + oldExtension
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = newExtension.isEmpty
            ? locale.text("Are you sure you want to remove the extension “%@”?", old)
            : locale.text("Are you sure you want to change the extension from “%1$@” to “%2$@”?", old, "." + newExtension)
        alert.informativeText = locale.text("If you make this change, your document may open in a different application.")
        alert.addButton(withTitle: locale.text("Keep %@", old))
        alert.addButton(withTitle: newExtension.isEmpty
            ? locale.text("Remove")
            : locale.text("Use %@", "." + newExtension))
        return WindowSheet.runAsFinderDialog(alert) == .alertFirstButtonReturn ? .keep : .use
    }

    /// Finder の「名前“…”はすでに使用されています。別の名前を選んでください。」(OK)。拡張子のある名前は Finder と同じく
    /// 「拡張子“.txt”を含む名前“…”は…」(実測)。閉じたら名前の編集へ戻る(呼ぶ側)。
    func reportNameTaken(_ name: String) async {
        let alert = NSAlert()
        alert.alertStyle = .warning
        let pathExtension = (name as NSString).pathExtension
        alert.messageText = pathExtension.isEmpty
            ? locale.text("The name “%@” is already taken. Please choose a different name.", name)
            : locale.text(
                "The name “%1$@” with extension “%2$@” is already taken. Please choose a different name.",
                (name as NSString).deletingPathExtension,
                "." + pathExtension
            )
        alert.addButton(withTitle: locale.text("OK"))
        _ = WindowSheet.runAsFinderDialog(alert)
    }

    func requestBulkRename(_ request: BulkRenameRequest) async -> BulkRenameSettings? {
        await BulkRenamePanel.run(request, on: appState?.hostWindow, locale: locale)
    }

    /// 「保存先を選んで圧縮…」「展開先を選んで展開…」。**NSOpenPanel で選ばせる**(NSSavePanel ではない): 保存パネルで選んだ場所には
    /// そのファイル 1 つぶんの許可しか付かず、同じフォルダに一時ファイルを書いてから置く形(ZipCompressor)が取れない。
    /// フォルダを選べばその中へ書く許可が付き、名前は「ここに圧縮」と同じ規則で決まる(塞がっていれば `name 2`)。
    func chooseDestinationFolder(for purpose: ArchiveDestinationPurpose, startingAt folder: URL) async -> URL? {
        let panel = ChoosingPanel.open(.folders, canCreateFolders: true, startingAt: folder)
        switch purpose {
        case .compress:
            panel.prompt = locale.text("Compress")
            // 何項目でも書庫は 1 つ(以前は複数のとき「%lld 項目を圧縮したファイル」で、書庫がいくつもできるように読めた)。
            panel.message = locale.text("Choose where to save the compressed file.")
        case let .extract(count):
            panel.prompt = locale.text("Extract")
            panel.message = count == 1
                ? locale.text("Choose where to extract the archive.")
                : locale.text("Choose where to extract the %lld archives.", count)
        }
        return await WindowSheet.chooseURLs(panel, for: appState?.hostWindow)?.first
    }

    func showProblem(_ problem: FileBrowserProblem) {
        switch problem.presentation {
        case .finderDialog:
            // Finder と同じ働きの断り(それ自身へのペースト・macOS が必要とするフォルダなど)は Finder と同じ独立したダイアログ。
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = problem.title
            alert.informativeText = problem.message
            alert.addButton(withTitle: locale.text("OK"))
            Task { @MainActor in _ = WindowSheet.runAsFinderDialog(alert) }
        case .alert:
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = problem.title
            alert.informativeText = problem.message
            alert.addButton(withTitle: locale.text("OK"))
            Task { _ = await run(alert) }
        case let .row(item):
            let owner = appState?.hostWindow
            let text = Self.joined(problem.title, problem.message)
            let title = locale.text("File Operations")
            let ok = locale.text("OK")
            Task { [prompts] in
                let icon = await Self.icon(for: item)
                prompts.report(FileOperationPrompt(
                    icon: icon, message: text, buttons: [ok], checkboxTitle: nil, answerWhenOwnerCloses: nil, windowTitle: title
                ), owner: owner)
            }
        }
    }

    private func run(_ alert: NSAlert) async -> NSApplication.ModalResponse {
        await WindowSheet.run(alert, for: appState?.hostWindow)
    }

    private func windowTitle(for action: LockedItemAction) -> String {
        switch action {
        case .trash: locale.text("Move to Trash")
        case .deleteImmediately: locale.text("Delete")
        case .move: locale.text("Move")
        case .rename: locale.text("Rename")
        case .replace: locale.text("Replace")
        }
    }

    /// 行の本文。題と説明を空行で分ける(Finder の結合の行と同じ形)。空のほうは付けない。
    static func joined(_ title: String, _ message: String?) -> String {
        guard let message, !message.isEmpty else { return title }
        return title.isEmpty ? message : title + "\n\n" + message
    }

    /// ゴミ箱(中身あり)のアイコン ―― Finder の「ゴミ箱」ウインドウの行と同じ。
    static var trashIcon: NSImage {
        NSImage(named: NSImage.trashFullName) ?? NSWorkspace.shared.icon(for: .folder)
    }

    /// 項目のアイコン。フォルダかどうかだけ FileSystem で確かめる(**メインで stat しない** ―― 応答しない共有で止まる。CLAUDE.md)。
    static func icon(for url: URL?) async -> NSImage {
        guard let url else { return NSWorkspace.shared.icon(for: .data) }
        let info = await FileSystem.run { access in
            try? access.info(url, followingLinks: false, [.kind, .package]).get()
        }
        return icon(for: url, isDirectory: info?.kind == .folder, isPackage: info?.isPackage == true)
    }

    /// 型から引くアイコン(ファイルに触らない)。Finder の行は項目そのもののアイコンだが、テキスト・フォルダでは型のアイコンと
    /// 同じ絵になる(画素で確かめた)。独自のアイコンを付けた項目だけが違う。
    static func icon(for url: URL, isDirectory: Bool, isPackage: Bool) -> NSImage {
        let pathExtension = url.pathExtension
        if isDirectory, !isPackage { return NSWorkspace.shared.icon(for: .folder) }
        if !pathExtension.isEmpty, let type = UTType(filenameExtension: pathExtension) {
            return NSWorkspace.shared.icon(for: type)
        }
        return NSWorkspace.shared.icon(for: isDirectory ? .package : .data)
    }
}

/// 衝突の文とボタンを決めるために、両方の項目を 1 回だけ見る(FileSystem の上で)。
nonisolated struct ConflictFacts: Sendable {
    enum Age: Sendable { case same, destinationNewer, destinationOlder }

    /// 結合で運ぶ側から残る項目(宛先に無い・宛先より新しいファイル)。多ければ上限まで見て止める。
    struct KeptItems: Sendable {
        var firstName = ""
        var count = 0
    }

    let isFolderPair: Bool
    let sourceIsDirectory: Bool
    let sourceIsPackage: Bool
    let age: Age
    var keptByMerge = KeptItems()

    init(_ conflict: FileConflict, access: borrowing FileAccess) {
        // リンクは辿らない(以前の `resourceValues` の isDirectory・isPackage・contentModificationDate と同じ ―― リンクそのものの値)。
        let fields: ItemFields = [.kind, .package, .dates]
        let source = try? access.info(conflict.source, followingLinks: false, fields).get()
        let destination = try? access.info(conflict.destination, followingLinks: false, fields).get()
        sourceIsDirectory = source?.kind == .folder
        sourceIsPackage = source?.isPackage == true
        isFolderPair = FileItems.isMergeableFolder(conflict.source, access: access) && FileItems.isMergeableFolder(conflict.destination, access: access)
        if let a = source?.modified, let b = destination?.modified, a != b {
            age = b > a ? .destinationNewer : .destinationOlder
        } else {
            age = .same
        }
        if isFolderPair, !conflict.isMove {
            keptByMerge = Self.keptItems(merging: conflict.source, into: conflict.destination, access: access)
        }
    }

    /// 数える上限(大きなフォルダで尋ねるのを待たせない)。
    static let visitLimit = 10_000

    /// 結合で運ぶ側から残る項目(`FileItems.merge` と同じ決め方)。
    static func keptItems(merging source: URL, into destination: URL, access: borrowing FileAccess) -> KeptItems {
        var kept = KeptItems()
        var visited = 0
        func note(_ name: String) {
            if kept.count == 0 { kept.firstName = name }
            kept.count += 1
        }
        // 再帰しない(以前は入れ子の関数の再帰。取っ手を入れ子の関数に持ち込まず、積み上げで同じ順に辿る ―― 各フォルダの中は名前の順、
        // 両方にあるフォルダはその場で中へ。`FileItems.merge` と同じ形)。読めないフォルダは以前と同じく飛ばす。
        var stack: [(from: URL, to: URL, names: [String], next: Int)] = []
        if let names = try? FileItems.directoryEntryNames(source, access: access) { stack.append((source, destination, names.sorted(), 0)) }
        while var frame = stack.popLast() {
            guard frame.next < frame.names.count else { continue }
            let name = frame.names[frame.next]
            frame.next += 1
            stack.append(frame)
            visited += 1
            guard visited <= visitLimit else { return kept }
            let child = frame.from.appendingPathComponent(name)
            let target = frame.to.appendingPathComponent(name)
            if !access.exists(target, followingLinks: false) {
                note(name)
            } else if FileItems.isMergeableFolder(child, access: access), FileItems.isMergeableFolder(target, access: access) {
                if let names = try? FileItems.directoryEntryNames(child, access: access) { stack.append((child, target, names.sorted(), 0)) }
            } else if FileItems.isNewer(child, than: target, access: access) {
                note(name)
            }
        }
        return kept
    }
}

/// 進捗の帯(決定事項 Q10。右ペインの下、パスバーの上)。
/// 「12 件中 3 件目 — 1.49 GB / 4.29 GB — 残り約 2 分」+ 中止。
///
/// 地は`controlBackgroundColor`(パスバーと同じ不透明な帯)なので、すりガラス面の輪郭は掛けない。
struct FileBrowserProgressBar: View {
    @ObservedObject var operations: FileBrowserOperations
    @Environment(\.locale) private var locale

    var body: some View {
        if let activity = operations.activity {
            VStack(spacing: 0) {
                Divider()
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(activity.title)
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                                .truncationMode(.middle)
                                // 題には項目の名前が入り、中間が省略されうる(2026-10-12)。
                                .help(activity.title)
                            // 後ろに並んでいる操作(2026-10-06 の応答性の点検 R6-1)。
                            if operations.queuedOperationCount > 0 {
                                Text(locale.text("%lld more waiting", operations.queuedOperationCount))
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .layoutPriority(1)
                            }
                        }
                        if let fraction = activity.progress.fraction {
                            ProgressView(value: fraction)
                                .progressViewStyle(.linear)
                        } else {
                            ProgressView()
                                .progressViewStyle(.linear)
                        }
                        // 残り時間は 1 秒ごとに見積もり直す。
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(detail(for: activity, now: context.date))
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .monospacedDigit()
                        }
                    }
                    if activity.isCancellable {
                        Button {
                            operations.cancelActivity()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 14))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Stop")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
            .background(Color(nsColor: .controlBackgroundColor))
        }
    }

    private func detail(for activity: FileBrowserActivity, now: Date) -> String {
        let progress = activity.progress
        var parts: [String] = []
        if progress.totalItems > 0 {
            parts.append(locale.text("%1$lld of %2$lld", min(progress.completedItems + 1, progress.totalItems), progress.totalItems))
        }
        if progress.totalBytes > 0 {
            parts.append("\(progress.completedBytes.byteCountText(locale: locale)) / \(progress.totalBytes.byteCountText(locale: locale))")
        }
        if let remaining = activity.estimatedSecondsRemaining(now: now) {
            let formatter = DateComponentsFormatter()
            formatter.unitsStyle = .full
            formatter.maximumUnitCount = 1
            formatter.allowedUnits = remaining >= 3600 ? [.hour, .minute] : remaining >= 60 ? [.minute] : [.second]
            var calendar = Calendar.current
            calendar.locale = locale
            formatter.calendar = calendar
            if let text = formatter.string(from: max(1, remaining)) {
                parts.append(locale.text("About %@ remaining", text))
            }
        }
        return parts.joined(separator: " — ")
    }
}
