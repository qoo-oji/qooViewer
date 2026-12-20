import AppKit
import Combine

/// ツリーの「ネットワーク」のサーバを探す・繋ぐ(`FileBrowserTreeView` の型コメント「ネットワーク」)。行には触らない(見つかった一覧と、
/// 繋いでいるサーバの変化を渡すだけ)。
@MainActor
final class FileBrowserTreeServers {
    weak var directory: NetworkServerDirectory?
    /// 繋いだ先へ移す右ペイン。ツリーが捨てられたら nil になる。
    weak var state: FileBrowserState?
    var locale = Locale.current
    private let onServersChange: (_ names: [String], _ isDenied: Bool) -> Void
    private let onConnectingChange: () -> Void
    /// `NetworkServerDirectory.activate(client:)` に渡す、このツリーの番号。
    private let clientID = UUID()
    private var subscriptions: [AnyCancellable] = []
    /// 探させている一覧(`start` が印を付けた相手)。deinit の保険が外すためだけに持つ。
    nonisolated(unsafe) private weak var activatedDirectory: NetworkServerDirectory?

    init(
        onServersChange: @escaping (_ names: [String], _ isDenied: Bool) -> Void, onConnectingChange: @escaping () -> Void
    ) {
        self.onServersChange = onServersChange
        self.onConnectingChange = onConnectingChange
    }

    /// 後始末は `stop`(dismantleNSView から)が正。それが来ないまま手放されたときの保険として、探索の印だけは外す(2026-10-25 の
    /// リークの点検。印が残ると、ツリーが無いのに Bonjour の探索が XPC で続く)。購読は自分の後始末で止まる(閉包は weak)。
    /// deinit はメインの上とは限らないので、外すのはメインへ回す。
    deinit {
        guard let directory = activatedDirectory else { return }
        let id = clientID
        Task { @MainActor in directory.deactivate(client: id) }
    }

    /// 見つかっているサーバの購読を始める。ツリーが画面にある間だけ探す。
    func start() {
        guard let directory, subscriptions.isEmpty else { return }
        subscriptions = [
            directory.$servers.combineLatest(directory.$isLocalNetworkDenied)
                .removeDuplicates { $0 == $1 }
                .sink { [weak self] names, denied in
                    MainActor.assumeIsolated { self?.onServersChange(names, denied) }
                },
            directory.$connectingServers.removeDuplicates().dropFirst().sink { [weak self] _ in
                // 回転表示は次のランループで(publish は値が入る前に届く)。
                DispatchQueue.main.async { self?.onConnectingChange() }
            },
        ]
        directory.activate(client: clientID)
        activatedDirectory = directory
    }

    /// 購読をやめ、サーバの行を引っ込める(環境設定で OFF にした・ツリーが消える)。
    func stop() {
        guard !subscriptions.isEmpty else { return }
        subscriptions.removeAll()
        directory?.deactivate(client: clientID)
        activatedDirectory = nil
        onServersChange([], false)
    }

    /// ローカルネットワークの許可の戻し方を案内し、望めばシステム設定を開く。「ローカルネットワーク」の画面を直接開く URL は
    /// 無い(2026-10-25 実測: どの書き方でも「プライバシーとセキュリティ」の最初の画面まで)ので、その先は文で案内する。
    /// 戻して qooViewer へ戻れば、探し直して並ぶ(`NetworkServerDirectory.refreshOnActivation`)。
    func explainLocalNetworkAccess(in window: NSWindow?) {
        let alert = NSAlert()
        alert.messageText = String(localized: "qooViewer can’t look for devices on your local network.", language: locale)
        alert.informativeText = String(
            localized: "To allow it, open System Settings, choose Privacy & Security, then Local Network, and turn on qooViewer.",
            language: locale
        )
        alert.addButton(withTitle: String(localized: "Open System Settings", language: locale))
        alert.addButton(withTitle: String(localized: "Cancel", language: locale))
        Task {
            guard await WindowSheet.run(alert, for: window) == .alertFirstButtonReturn,
                  let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension")
            else { return }
            NSWorkspace.shared.open(url)
        }
    }

    /// サーバに繋ぐ(macOS が認証と共有の選択のダイアログを出す)。マウントされたら右ペインをそのボリュームへ移す。
    /// 取り消したら何もしない。繋げなかったら理由を出す(CLAUDE.md「断る・失敗した入口は言う」)。
    func connect(to server: String) {
        guard let directory = directory else { return UserFeedback.beep() }
        Task { [weak self] in
            guard let result = await directory.connect(serverName: server) else {
                // 同じサーバへ繋いでいる最中(認証や共有の選択のダイアログが出ている)。
                return UserFeedback.beep()
            }
            guard let self else { return }
            switch result {
            case .mounted(let mountPoints):
                guard let first = mountPoints.first else { return }
                self.state?.navigate(to: URL(filePath: first, directoryHint: .isDirectory))
            case .cancelled:
                break
            case .failed(let status) where status == EEXIST:
                // もうマウントしてある共有だけを選んだ。そのボリュームへ移る(2026-10-25 のレビュー)。
                // マウント先が見つからなければ何もしない(失敗の知らせは下の `.failed` と同じく macOS が出す)。
                if let existing = NetworkMountLookup.mountPoints(ofServer: server, in: FileSystem.volumes()).first {
                    self.state?.navigate(to: URL(filePath: existing, directoryHint: .isDirectory))
                }
            case .failed(let status) where status == NetworkVolumeConnectorPolicy.refusedStatus:
                // サービスが送らずに断った(一覧に無い名前など)。macOS は何も出していないので、ここで知らせる。
                self.showProblem(
                    title: String(format: String(localized: "Couldn’t connect to “%@”.", language: self.locale), server),
                    message: Self.message(forNetFSStatus: status)
                )
            case .failed:
                // 認証・共有の選択のダイアログを許して頼んだ(`kNAUIOptionAllowUI`)ので、接続・マウントの失敗は macOS の
                // NetAuthAgent が自分のダイアログ(「サーバ“…”への接続で問題が起きました。」)で知らせ終えている。重ねて出さない
                // (2026-10-25 の実機: 共有の選択を 4 分待たせたらマウントが EPIPE で失敗し、macOS と qooViewer のアラートが続けて出た)。
                break
            case .unavailable:
                self.showProblem(
                    title: String(format: String(localized: "Couldn’t connect to “%@”.", language: self.locale), server),
                    message: String(localized: "The network connection service isn’t available.", language: self.locale)
                )
            }
        }
    }

    /// NetFS の値(正 = errno、負 = OSStatus)を文にする(OS の言語。システムの文言)。
    private static func message(forNetFSStatus status: Int32) -> String {
        let domain = status > 0 ? NSPOSIXErrorDomain : NSOSStatusErrorDomain
        return NSError(domain: domain, code: Int(status)).localizedDescription
    }

    private func showProblem(title: String, message: String) {
        guard let presenter = state?.operations.presenter else { return UserFeedback.beep() }
        presenter.showProblem(FileBrowserProblem(title: title, message: message))
    }
}
