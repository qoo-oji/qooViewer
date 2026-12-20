import Combine
import Foundation

extension NotificationCenter {
    /// メインスレッドで受ける購読。**アプリの知らせはこの口で聞く**(`addObserver(forName:…)` を直に書かない)。
    ///
    /// 戻り値を持っている間だけ届く(手放せば解ける。`deinit` で外す手間は要らない ―― 解除はスレッドセーフなので、持ち主がメイン以外で
    /// 解放されてもよい)。`queue: .main` の購読はメインで走るが、クロージャの型からは分からないので、ここで
    /// `MainActor.assumeIsolated` を通して伝える。`Task { @MainActor in }` で包まないのは、余分な 1 拍を挟まないため。
    func onMain(
        _ name: Notification.Name, object: Any? = nil, _ body: @escaping @MainActor (Notification) -> Void
    ) -> AnyCancellable {
        let token = addObserver(forName: name, object: object, queue: .main) { notification in
            nonisolated(unsafe) let notification = notification
            MainActor.assumeIsolated { body(notification) }
        }
        return AnyCancellable { self.removeObserver(token) }
    }
}

/// NotificationCenterの購読トークンをまとめて持ち、まとめて解除するための小さな箱。
///
/// ■ なぜ参照型を挟むのか(重要。ローカルのvarに戻さないこと)
/// このアプリには「ウインドウが閉じたら、その閉じるイベントの購読自身も含めて全部
/// removeObserverする」という後始末が何箇所かある(ContentView.observeMainWindowFrameChanges /
/// observeWindowBecameKey、ViewerView.setUpWindowObserversの末尾、AppDelegateの
/// 主ウインドウのフレーム記憶)。これを素直に書くと、
///
/// ```swift
/// var closeToken: NSObjectProtocol?
/// closeToken = NotificationCenter.default.addObserver(...) { _ in
///     if let closeToken { NotificationCenter.default.removeObserver(closeToken) }
/// }
/// ```
///
/// のように、ローカルの`var`をエスケープするクロージャがキャプチャして読み書きする形になる。
/// Swift 6の並行性チェックはこれを
/// 「'closeToken' mutated after capture by sendable closure」および
/// 「capture of 'closeToken' with non-Sendable type '(any NSObjectProtocol)?' in a '@Sendable'
/// closure」として警告する。クロージャが別スレッドで走らないことを型の上では否定できないためで、
/// 実際には`queue: .main`で登録しているので起こり得ないのだが、コンパイラにそれを伝える手段が
/// この形には無い。
///
/// 状態の持ち主を参照型へ移すと、クロージャがキャプチャするのは不変の参照1つだけになり、
/// 警告の前提そのものが消える。
///
/// ■ なぜ@MainActorなのか
/// 登録も解除もすべてメインスレッド(`queue: .main`)で行われる。@MainActorにしておくと
/// このクラス自体が暗黙にSendableになるため、`@Sendable`なクロージャから安全にキャプチャできる。
@MainActor
final class NotificationObserverTokens {
    private var tokens: [AnyCancellable] = []

    init() {}

    /// 購読トークンを預ける。`onMain`の戻り値をそのまま渡す。
    func add(_ token: AnyCancellable) {
        tokens.append(token)
    }

    /// 預かっているトークンをすべて解除して空にする。
    ///
    /// 「自分自身を解除する購読」からそのまま呼んでよい。先に配列を空にしてから解除するため、
    /// 解除の途中で再入しても二重解除にはならない。何度呼んでも安全(2回目以降は何もしない)。
    func removeAll() {
        let pending = tokens
        tokens = []
        pending.forEach { $0.cancel() }
    }
}
