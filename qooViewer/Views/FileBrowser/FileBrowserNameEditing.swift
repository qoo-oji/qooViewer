import AppKit

/// 名前の編集(インラインの名前の変更)を**始めてよいか・続けてよいか**の決まり。リストとアイコン表示が同じものを使う(2026-09-19)。
///
/// ■ なぜ一か所にまとめたか
/// リストで、選ばれているファイルをフォルダへドラッグして移動したのに、**移動したファイルの名前の編集が始まった**(ユーザー報告
/// 2026-09-19)。編集中は一覧を取り込まない(添字ずれで別の項目の名前を変えないため。監査の 5)ので、もう無いファイルが一覧に残り、
/// 編集を終えるまで消えなかった。調べると、編集の始まり方と、始めた後の一覧との食い違いのどちらにも穴があった:
/// - リストの「選ばれている行をもう一度クリック」は `NSTableView` の標準に任せていた。実際に編集を始めるのは AppKit の内側の遅延実行
///   (`-[NSTableRowData _delayMakeFirstResponder:]`、ダブルクリックの間隔の後。実機のスタックで確認)で、アプリの状態を何も見ない。
///   押し直しがダブルクリック扱いになるとこの予約が取り消されず、操作の途中で編集が始まった(合成イベントで再現)
/// - 編集を始める時点で、その項目が今の一覧・今のディスクにあるかを誰も確かめていなかった
/// - 編集中にその項目が消えても(ドラッグでの移動・Finder・自動リネーム・他のウインドウ)、編集は残り続けた
/// そこで、(1) 名前の欄は**アプリが編集を始めるときだけ**編集できる欄にし(AppKit には始めさせない)、クリックからの予約は
/// `FileBrowserNameClickRename` が持つ、(2) 始める直前に `canBegin` で確かめる、(3) 編集中に届いた一覧から項目が消えていたら
/// `editedItemVanished` で編集を取りやめる、の 3 つをリスト・アイコンの両方に入れた。ツリーは名前を編集しない。
enum FileBrowserNameEditing {
    /// 名前の編集を始めてよいか(ディスクのほかの条件)。ディスクにまだあるかは `itemExists(at:)` で、メインの外で確かめる ―― 両方の
    /// 一覧は、この判定を通った後に確かめを待ち、答えが来てからもう一度この判定を通して始める(答えの前に一覧が変わった・ほかの操作が
    /// 入ったら始めない。計画 fs-commonization の表 2 の 3 ―― 以前はローカルのボリュームでだけメインで lstat し、ネットワークでは確かめなかった)。
    /// - Parameters:
    ///   - entry: 一覧(画面に出している写し)の項目。
    ///   - displayedFolder: 一覧が画面に出しているフォルダ(最後に取り込んだ時点の `state.currentFolder`)。
    ///   - allowsFileChanges: この項目を変えてよいか(一覧は `FileBrowserActions.canChange([entry])` を渡す ―― 読み取り専用モードと、
    ///     ビューアで開いている本を除く)。
    static func canBegin(
        _ entry: FileBrowserEntry, displayedFolder: URL?, state: FileBrowserState, allowsFileChanges: Bool
    ) -> Bool {
        // 読み取り専用モードの間は始めない(段階 8.5)。ボリュームの名前は変えない。
        guard allowsFileChanges, !entry.isVolume else { return false }
        // 画面が状態に追いついている(一覧の取り込みを待たせている間の古い行ではない)。
        return state.currentFolder == displayedFolder && state.entry(withID: entry.id) != nil
    }

    /// 項目がディスクにまだあるか(一覧の読み直しより先に、ディスクから消えた・移った ―― ドラッグで移した直後など)。リンクは辿らない
    /// (壊れたリンクもリンクとしてはある)。**メインの外で**確かめる(応答しない共有では答えが来ず、編集が始まらないだけ)。
    nonisolated static func itemExists(at url: URL) async -> Bool {
        await FileSystem.run { access in access.exists(url, followingLinks: false) }
    }

    /// 編集中に届いた一覧から、編集している項目が消えたか。**表示するフォルダが同じまま**のときだけ ―― フォルダが変わったときは
    /// 打った名前で確定する(それぞれの一覧の `update` のコメント)。消えていたら編集を取りやめる(打った名前で変えようとしても元が無い)。
    static func editedItemVanished(id: String, displayedFolder: URL?, state: FileBrowserState) -> Bool {
        state.currentFolder == displayedFolder && state.entry(withID: id) == nil
    }
}

/// 名前の編集を始める前の、ディスクにまだあるかの確かめ(リストとアイコン表示が 1 つずつ持つ。2026-12-18 の E8 ―― 2 つの表示が同じ
/// 確かめ方をそれぞれ書いていた)。確かめはメインの外で(`FileBrowserNameEditing.itemExists`)、答えの後に呼び出し側の判定を
/// もう一度通してから始める(答えの前に一覧が変わった・ほかの操作が入ったら始めない)。
@MainActor
final class FileBrowserNameEditCheck {
    /// 答えを待っている確かめ(テストが待つ)。
    private(set) var task: Task<Void, Never>?
    /// 項目がディスクにまだあるか(テストで差し替える)。
    var itemExists: @Sendable (URL) async -> Bool = FileBrowserNameEditing.itemExists(at:)

    /// - Parameters:
    ///   - recheck: 答えの後に、その項目の今の位置を判定し直す(始めてはいけなければ nil)。
    ///   - start: 位置を受けて編集を始める。
    func begin(_ entry: FileBrowserEntry, recheck: @escaping @MainActor (String) -> Int?, start: @escaping @MainActor (Int) -> Void) {
        let id = entry.id
        let itemExists = itemExists
        task = Task {
            guard await itemExists(entry.url), let index = recheck(id) else { return }
            start(index)
        }
    }
}

/// 選ばれている 1 件の名前をもう一度クリックしてから、ダブルクリックの間隔だけ待って名前の編集を始める予約(Finder と同じ)。
/// リストとアイコン表示が 1 つずつ持つ。
///
/// 待っている間に**アプリのどこかで**押す・キーを打つ(ダブルクリックの 2 回目、ツリーでの押し下げ、ドラッグの始まり)と取りやめる。
/// 一覧の中のクリックだけを数える作り(以前のアイコン表示)だと、ほかの部品で始めた操作を見落とす。待ち終わった時点でボタンが
/// 押されたまま(ドラッグの最中)なら始めない。何を確かめてから始めるかは呼び出し側の閉包(`FileBrowserNameEditing.canBegin` を通す)。
@MainActor
final class FileBrowserNameClickRename {
    private var pending: Task<Void, Never>?
    /// 押し下げ・キーで予約を取りやめる見張り。待っている間に持ち主が手放されると、Task の `guard let self` が `stop()` より先に抜け、
    /// モニタだけがアプリに残った(2026-10-25 のリークの点検)ので、持ち主と一緒に外れる EventMonitor に持たせる。
    private let monitor = EventMonitor()
    /// 待つ(ダブルクリックの間隔。テストはすぐ戻る待ちに差し替える)。
    var wait: @MainActor () async -> Void = { try? await Task.sleep(for: .seconds(NSEvent.doubleClickInterval)) }

    var isPending: Bool { pending != nil }

    /// - Returns: 待って始める(または取りやめる)までの Task(テストが待つ)。
    @discardableResult
    func schedule(_ begin: @escaping @MainActor () -> Void) -> Task<Void, Never> {
        cancel()
        monitor.install(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]) { [weak self] event in
            self?.cancel()
            return event
        }
        let wait = wait
        let task = Task { @MainActor [weak self] in
            await wait()
            guard let self, !Task.isCancelled else { return }
            self.stop()
            guard NSEvent.pressedMouseButtons & 1 == 0 else { return }
            begin()
        }
        pending = task
        return task
    }

    /// 予約を取りやめる(押し下げ・キー・ドラッグの始まり・編集の開始・ビューの片付け)。
    func cancel() {
        pending?.cancel()
        stop()
    }

    private func stop() {
        pending = nil
        monitor.remove()
    }
}
