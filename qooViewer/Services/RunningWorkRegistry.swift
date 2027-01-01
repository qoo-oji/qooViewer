import AppKit

/// 途中で終了すると失われる仕事(確定した変更の保存と、利用者が終わりを待っている作業)を数える(2026-09-26)。⌘Q(と、環境設定で最後の
/// ウインドウを閉じたときの終了)は、残っていれば確認を出す(`AppDelegate.applicationShouldTerminate`)。以前は確認なしで終わり、コピー・
/// 圧縮・書き出しが途中で切れた(macOS の標準では、走っている作業があれば終了の前に尋ねる)。
///
/// **数える口は `start` だけ**(2027-01-01、要求 Q54。以前は、列の指定・文書の保存・手書きの「始め」と「終わり」・StackNest 専用の登録が
/// それぞれ数え、どれも通らない書き込みは終了で黙って消えた)。違いは渡す値(種類・まとめ待ちを打ち切る方法)だけで、仕事の側は終了を知らない。
/// 書き込む処理の中で始める(呼ぶ画面の側に任せると、入り口が増えたときに漏れる)。
///
/// 数えないのは、次の起動でやり直せる裏の仕事(自動リネーム・表紙の抽出・スマートライブラリの集め直し・孤児の掃除)と、画面のための読み取り。
@MainActor
final class RunningWorkRegistry {
    /// 終了がその仕事をどう待つか。
    enum Kind {
        /// 確定した変更の書き込み。終わりしだい、確認を自分で閉じて終了する。
        case save
        /// 利用者が始めて、終わりを待っている作業(ファイルの操作・書き出し・読み込み)。途中で止めるかを利用者に尋ねる。
        case operation
    }

    /// 数える先。**テストでは既定が nil**(アプリ全体で 1 つの状態に触れない)で、数えるのを見るテストは自分のものを差し込む
    /// (`$current.withValue`)。無くても仕事はする。
    @TaskLocal static var current: RunningWorkRegistry? = RuntimeEnvironment.isRunningTests ? nil : RunningWorkRegistry()

    nonisolated init() {}

    private var running: [UUID: (kind: Kind, sendNow: (@MainActor () -> Void)?)] = [:]
    private let changeWaiters = ResultWaiters<Void>()

    /// 仕事を始める。頼んだこの時点から、`body` が戻るまで数える。返す Task は `body` が戻るまで。
    /// - Parameter sendNow: 仕事がまとめ待ちをするとき、待つのをやめて今すぐ始めさせる方法(終了の前に呼ぶ)。
    @discardableResult
    static func start<Value: Sendable>(
        _ kind: Kind, sendNow: (@MainActor () -> Void)? = nil, _ body: @escaping @MainActor () async -> Value
    ) -> Task<Value, Never> {
        let (registry, id) = (current, UUID())
        registry?.running[id] = (kind, sendNow)
        return Task {
            let value = await body()
            registry?.running[id] = nil
            registry?.changeWaiters.resumeAll(returning: ())
            return value
        }
    }

    /// 終わっていない仕事があるか(`kind` が nil なら、どの種類でも)。
    func isRunning(_ kind: Kind? = nil) -> Bool {
        running.values.contains { kind == nil || $0.kind == kind }
    }

    /// 終わっていない仕事が無くなるまで待つ(終了の確認・断られた終了の頼み直し・履歴の行の確かめ直し)。取り消されたら、残っていても戻る。
    func waitUntilIdle(_ kind: Kind? = nil) async {
        while isRunning(kind), !Task.isCancelled { await changeWaiters.wait() }
    }

    /// まとめ待ちをしている仕事を、今すぐ始めさせる。
    func sendNow() {
        for work in running.values { work.sendNow?() }
    }
}

extension NSApplication {
    /// 走っている仕事の中から終了を頼む(**アプリの中で終了を頼む所はどれもこれを使う**)。メインの Task・メインキューの仕事の中で `terminate` を
    /// 呼ぶと、終了の確認を出している間メインキューが回らず、保存の終わりを受け取れない(2027-01-01 の実測)。今の仕事を抜けてから頼む。
    /// - Parameter refused: 終了が断られたとき(終えるときは戻らない)。
    func terminateAfterCurrentWork(ifRefused refused: @escaping @MainActor () -> Void = {}) {
        RunLoop.main.perform {
            MainActor.assumeIsolated {
                self.terminate(nil)
                refused()
            }
        }
    }
}
