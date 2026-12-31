import AppKit
import SwiftUI

extension View {
    /// 補助ウインドウ(`Window` シーン)が**出た・閉じた**を知らせる(2026-10-04 の監査 .claude/plans/ui-state-consistency-audit-2026-10-04.md §1-3)。
    ///
    /// `Window` シーンは単一インスタンスで、**閉じてもビューの `@State` と、そこに入れた ViewModel をアプリを終えるまで保つ**
    /// (AutoRenameSettingsWindow の `panelStartDirectory` の実機の記録。Settings シーンでも同じ: FB21393010)。init も `@State` の
    /// 初期値も二度と走らないので、開き直した窓は前回閉じたときの一覧・判定・読み込んだファイル・結果をそのまま見せる。2026-10-04 の
    /// 監査では、それで古い「見つかりません」を信じて実在する本の保存データを消させる(TW-7)、新しく設定した表紙の欠けたバックアップを
    /// 黙って作る(TW-10)、前回の上書きの方針と中身で読み込める(TW-8)、閉じた後も ⌘Z で以前の削除が戻る(BE-11)などが出た。
    ///
    /// **補助ウインドウはこれで開き直しを知り、`true` で一覧と控え(実在の判定のキャッシュなど)を作り直し、`false` で一時的な状態
    /// (読み込んだファイル・結果・初回のパネルの番人・取り消しの積み場所)を捨てる**(docs/03「補助ウインドウ」)。書き出しの 3 窓が
    /// 2026-09-25 から `BookExportViewModel.setPresented` でしていた形を、どの補助ウインドウでも使える 1 つの部品にしたもの。
    ///
    /// - 最初に出たときも `true` が来る。ViewModel を作った直後なら、作ったときに読んでいるので何もしなくてよい(各 `setPresented` は
    ///   「出ている」から始めて、変化したときだけ動く)。
    /// - 閉じたことは `onDisappear` と、載っている `NSWindow` の `willCloseNotification` の**両方**で受け、先に来たほうで 1 回だけ知らせる。
    ///   ウインドウごと閉じられたときに `onDisappear` が呼ばれないことがある(BookmarkEditorView.body・ViewerView の
    ///   ViewerView.mainZStack のコメント)ので、onDisappear だけでは「閉じた」を落としうる。
    /// - 出たことは `onAppear` と、覚えている `NSWindow` の `didBecomeKeyNotification` の**両方**で受ける(2026-10-04 のレビューの R1-5)。
    ///   閉じても `onDisappear` が来ない窓(上)では、開き直しても `onAppear` が来ない恐れがあるため。書き出しの 3 窓は onAppear だけで
    ///   動いているので実際に落ちるかは確かめていない(実機で確かめていない予防の受け口)。閉じた窓はキーにならないので、キーになった
    ///   = 出ている。中身が外されたとき(窓は出たまま)はこの購読ごと外れるので、ほかの窓から戻っただけで「出た」にはならない。
    /// - 置き場所は、ViewModel を持つ中身のビュー(ViewModel を遅れて作る窓では、作った後に現れる子)。
    func auxiliaryWindowPresence(_ action: @escaping (_ isPresented: Bool) -> Void) -> some View {
        modifier(AuxiliaryWindowPresence(action: action))
    }

    /// 打ちかけの値を、ウインドウが閉じるときと、アプリの終了で窓口が保存を待つ前(`Records.willFinishWritesNotification` のコメント)に
    /// 書く。どちらか片方だけでは、打ちかけが黙って捨てられる。
    func commitsBeforeClosing(_ commit: @escaping () -> Void) -> some View {
        auxiliaryWindowPresence { isPresented in
            if !isPresented { commit() }
        }
        .onFinishingWrites(commit)
    }

    /// アプリの終了で、窓口が保存を待つ前(`Records.willFinishWritesNotification` のコメント)に呼ぶ。受けるのは**この画面の保存データの知らせ
    /// だけ** ―― テストは 1 つのプロセスに保存データをいくつも持ち、よそのテストの終了で書いていた(2027-01-01)。
    func onFinishingWrites(_ write: @escaping () -> Void) -> some View {
        modifier(FinishingWrites(write: write))
    }

    /// 機能のスイッチが OFF の間は出しておかない補助ウインドウ(自動リネームの設定・コレクションの管理。2026-12-30 に自動リネームから
    /// 移した)。入り口はどれも OFF の間は消えるので、残るのは「OFF にした時点で開いていた」場合だけ。シーンには `.commandsRemoved()` を付ける。
    ///
    /// - Parameter dropSheet: 出しているシートを下ろす。
    func closesWhileOff(
        _ feature: KeyPath<AppPreferences, Bool>, windowID: String, dropSheet: @escaping () -> Void
    ) -> some View {
        modifier(ClosesWhileOff(feature: feature, windowID: windowID, dropSheet: dropSheet))
    }
}

private struct FinishingWrites: ViewModifier {
    let write: () -> Void
    @Environment(\.records) private var records

    func body(content: Content) -> some View {
        content.onReceive(NotificationCenter.default.publisher(for: Records.willFinishWritesNotification, object: records)) { _ in write() }
    }
}

private struct ClosesWhileOff: ViewModifier {
    let feature: KeyPath<AppPreferences, Bool>
    let windowID: String
    let dropSheet: () -> Void

    @EnvironmentObject private var preferences: AppPreferences
    @Environment(\.dismissWindow) private var dismissWindow
    /// 載っている NSWindow(シートが下り切ったかを見る)。body からは読まない。
    @State private var hostWindow = WeakWindowBox()

    func body(content: Content) -> some View {
        content
            // `initial` は、何かの拍子に OFF のまま開いたときのため。
            .onChange(of: preferences[keyPath: feature], initial: true) { _, _ in
                // **シートが付いている間の `dismissWindow` は何も起こさない**(2026-09-21 の実機: 実行ログのシートを出したまま OFF にしたら、ウインドウも
                // シートも残った。`.sheet` の `onDismiss` から呼んでも、その時点ではまだ付いていて閉じなかった)。先にシートを下ろし、AppKit の側で
                // 下り切る(`attachedSheet == nil`)のを待ってから閉じる。待つのは長くて 5 秒 ―― 下りなければ諦める(害は無い。機能は止まっている)。
                guard !preferences[keyPath: feature] else { return }
                dropSheet()
                let box = hostWindow
                // 「フォルダを追加…」「アクセスを許可…」のパネルもこのウインドウのシート(2026-09-27。WindowSheet)。キャンセルとして下ろす
                // (パネルの続きは何もしない)。シートの中から出したパネルはそのシートに重なっている(WindowSheet.placement)ので、上まで辿る。
                var host = box.window
                while let sheet = host?.attachedSheet {
                    if sheet is NSSavePanel {
                        host?.endSheet(sheet, returnCode: .cancel)
                        break
                    }
                    host = sheet
                }
                Task { @MainActor in
                    await Task.poll(every: .milliseconds(50), limit: 100) { box.window?.attachedSheet == nil }
                    // 待っているあいだに ON へ戻されていたら閉じない。
                    guard !preferences[keyPath: feature] else { return }
                    dismissWindow(id: windowID)
                }
            }
            // シーンの `.commandsRemoved()`(QooViewerApp.body ―― 「ウインドウ」メニューに常に並ぶ「開く」項目を落とす)は、
            // **開いている間の、メニュー下端の「開いているウインドウの一覧」からもこのウインドウを外してしまう**(2026-09-21 の実機。シーンの
            // 項目がその一覧の行を兼ねていた)。一覧に載るかどうかは NSWindow の側の指定なので、自分の載っているウインドウへ直に戻す。
            // 載るのは開いている間だけで、閉じれば消える(実機で確認)ので、機能が OFF の間の入り口にはならない。
            .background(WindowAccessor { window in
                window?.isExcludedFromWindowsMenu = false
                hostWindow.window = window
            })
    }
}

private struct AuxiliaryWindowPresence: ViewModifier {
    let action: (Bool) -> Void

    /// 出ているか・どのウインドウに載っているか。body からは読まない(描き直しの契機にしない)ので参照型に入れる。
    @State private var tracker = Tracker()

    private final class Tracker {
        var isPresented = false
        weak var window: NSWindow?
    }

    func body(content: Content) -> some View {
        content
            .onAppear { markPresented() }
            .onDisappear { markClosed() }
            .background(WindowAccessor { window in
                // 外されたとき(nil)は覚えている窓のままにする。閉じた窓の willClose を受けるのに要る。
                if let window, tracker.window !== window { tracker.window = window }
            })
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
                guard let window = tracker.window, (note.object as? NSWindow) === window else { return }
                markClosed()
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
                guard let window = tracker.window, (note.object as? NSWindow) === window, window.isVisible else { return }
                markPresented()
            }
    }

    private func markPresented() {
        guard !tracker.isPresented else { return }
        tracker.isPresented = true
        action(true)
    }

    private func markClosed() {
        guard tracker.isPresented else { return }
        tracker.isPresented = false
        action(false)
    }
}
