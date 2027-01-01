import Combine
import AppKit
import UniformTypeIdentifiers

/// ファイルブラウザの右クリック「このアプリケーションで開く」の候補(改善要望7 段階 8、2026-09-14)。
///
/// ■ 候補は LaunchServices が返したものだけ
/// `NSWorkspace.urlsForApplications(toOpen:)`(適合順)。サンドボックスからは、その種類を宣言していないアプリで
/// 開こうとすると `kLSAppDoesNotClaimTypeErr` になる(FB9878055。検討メモ §12)ので、一覧に無いアプリを候補に足さない。
/// 「その他…」で選んだアプリはこの制限に当たりうる(失敗は報告する)。
///
/// ■ 引くのは種類ごとに 1 回
/// アイコン表示の右クリックメニューは SwiftUI の `.contextMenu` で、中身は右クリックの瞬間ではなく**セルの本体評価の
/// 一部として**組み立てられる(SidePanelView のフォルダブラウザの行のコメント)。そこで毎回 LaunchServices とアプリの
/// Info.plist を引くと、スクロールや選択のたびに見えているセルの数だけ走る。拡張子(とフォルダかどうか)ごとに覚え、
/// アプリが入れ替わりうる契機(qooViewer が前面に戻ったとき)に捨てる。
///
/// ■ ファイルに触らずに引く(2026-09-14 の監査 11)
/// これはメインアクターの上で走る。以前は `urlsForApplications(toOpen: URL)` にファイルの URL を渡していて、LaunchServices が
/// その項目を調べに行くので、応答しない共有の上の項目ではメインが待たされえた(拡張子の無いファイルはパスごとに引くので、
/// セルの数だけ)。いまは**種類(`UTType`)で引く** ―― 拡張子から決め、フォルダは `.folder`、拡張子の無いファイルは `.data`。
/// 失うもの: 1 つのファイルだけに付けた「このアプリケーションで開く」の既定(Finder の「情報を見る」で 1 件だけ変えたもの)が
/// 「(既定)」に反映されないことと、拡張子の無い実行ファイル・テキストを中身で見分けないこと。候補から開くこと自体は変わらない。
@MainActor
final class OpenWithApplications {
    static let shared = OpenWithApplications()

    struct Application: Equatable {
        let url: URL
        let name: String
        let bundleIdentifier: String?
        /// この種類の既定のアプリ(一覧の先頭に置き、名前に「(既定)」を添える)。
        let isDefault: Bool
    }

    private var cache: [String: [Application]] = [:]
    private var iconCache: [String: NSImage] = [:]
    /// 前にアプリが前面へ来るまでの絵(読み直しが済むまでの間、代わりに出す)。
    private var staleIcons: [String: NSImage] = [:]
    /// メインの外で読んでいる最中のアプリ(同じアプリを重ねて読まない)。
    private var iconsLoading: Set<String> = []
    /// メインの外で読んだ手元のアプリの名前と bundle id(パスごと)。アプリが入れ替わりうる契機に捨てる。
    private var details: [String: Candidate] = [:]
    /// メインの外で名前を読んでいる最中のアプリ。
    private var detailsLoading: Set<String> = []
    private var activationObserver: AnyCancellable?

    /// 1 つはアプリ全体の `shared`。テストは自分のものを作る(共有の控えに触らない)。
    init() {
        activationObserver = NotificationCenter.default.onMain(NSApplication.didBecomeActiveNotification) { [weak self] _ in
            // アイコンも読み直す(2026-10-25 のリークの点検。アプリを入れ替えたら絵も変わるのに、起動の間ずっと最初の絵を持っていた)。
            // 読み直しが済むまでは前の絵を出す(読むのはメインの外なので、忘れるだけだと前面へ来るたびに汎用の絵へ戻る)。
            guard let self else { return }
            self.cache.removeAll()
            self.details.removeAll()
            self.staleIcons = self.iconCache
            self.iconCache.removeAll()
        }
    }

    /// `url`を開けるアプリ。既定のアプリが先頭、残りは名前順。qooViewer 自身は入れない(「開く」がそれにあたる)。
    func applications(for url: URL, isDirectory: Bool, isPackage: Bool) -> [Application] {
        let key = Self.cacheKey(for: url, isDirectory: isDirectory, isPackage: isPackage)
        if let cached = cache[key] { return cached }
        let workspace = NSWorkspace.shared
        let type = Self.contentType(for: url, isDirectory: isDirectory, isPackage: isPackage)
        let all = workspace.urlsForApplications(toOpen: type)
        let defaultApp = workspace.urlForApplication(toOpen: type)
        // LaunchServices はネットワーク・外付けのボリュームの上のアプリも返す。名前と bundle id はアプリの中(Info.plist)を読むので、
        // 応答しない共有の上のアプリではメインがそこで止まった(2026-10-25 のハング・クラッシュの監査 A3-5)。ネットワーク上の
        // アプリ・繋がっていないボリュームのアプリには触らず、ファイル名から名前を作る(bundle id は無し。自分自身を除く照合にしか
        // 使わない)。マウント表は MNT_NOWAIT で読むので止まらない。
        // 手元のアプリの名前と bundle id もアプリの中を読むので、**メインの外で読む**(2026-12-18、依頼者の判断 ―― ファイルシステムの
        // 共通部品化の段 6、アイコンと同じ扱い)。読み終えるまではネットワーク上のアプリと同じくファイル名から名前を作り、読み終えたら
        // 覚えて種類ごとの控え(`cache`)を捨てる ―― 次にメニューを開いたときから読んだ名前になる。
        let mounts = FileSystem.volumes()
        func readsDetails(_ appURL: URL) -> Bool {
            !mounts.mayStall(at: appURL)
        }
        // 手元のアプリの名前(Finder に見えている名前)と bundle id を FileSystem の上でまとめて読み、メインで覚える。読み終えたら
        // 種類ごとの控えを捨てる(名前だけで組んだ一覧を次に使わないように)。
        let appURLs = all.filter(readsDetails)
        let pending = appURLs.filter { self.details[$0.path] == nil && detailsLoading.insert($0.path).inserted }
        if !pending.isEmpty {
            Task { @MainActor [weak self] in
                let read = await FileSystem.run { access in
                    pending.map { appURL in
                        let name = (try? access.info(appURL, followingLinks: true, [.localizedName]).get())?.localizedName
                        return Candidate(
                            url: appURL,
                            name: name.flatMap { $0.isEmpty ? nil : $0 } ?? Self.nameFromFileName(appURL),
                            bundleIdentifier: Bundle(url: appURL)?.bundleIdentifier
                        )
                    }
                }
                guard let self else { return }
                for candidate in read {
                    self.detailsLoading.remove(candidate.url.path)
                    self.details[candidate.url.path] = candidate
                }
                self.cache.removeAll()
            }
        }
        func candidate(for appURL: URL) -> Candidate {
            if readsDetails(appURL), let details = details[appURL.path] { return details }
            return Candidate(url: appURL, name: Self.nameFromFileName(appURL), bundleIdentifier: nil)
        }
        // 名前だけの候補(ネットワーク上のアプリと、まだ読んでいない手元のアプリ)は bundle id が無いので、`arrange` の bundle id での
        // 重複の除去が効かない。qooViewer 自身と同じ名前のもの、ネットワーク上のアプリで手元に同じ名前のアプリがあるものは、名前で落とす
        // (同じアプリの共有の上の写しが 2 度並ばないように)。
        let localNames = Set(all.filter(readsDetails).map(\.lastPathComponent))
        let ownName = Bundle.main.bundleURL.lastPathComponent
        let candidates = all.filter { appURL in
            if readsDetails(appURL) {
                return details[appURL.path] != nil || appURL.lastPathComponent != ownName
            }
            return !localNames.contains(appURL.lastPathComponent) && appURL.lastPathComponent != ownName
        }.map(candidate(for:))
        let defaultCandidate = defaultApp.map { appURL in
            // パスの文字列で比べる(`standardizedFileURL` は `/private` の判定でファイルに触る)。どちらも LaunchServices が
            // 返した同じ形のパス。
            candidates.first { PlaceKey($0.url) == PlaceKey(appURL) } ?? candidate(for: appURL)
        }
        let result = Self.arrange(candidates, default: defaultCandidate, excludingBundleIdentifier: Bundle.main.bundleIdentifier)
        cache[key] = result
        return result
    }

    /// メニューに添えるアイコン(16pt)。
    ///
    /// アプリの絵はアプリの中を読むので、**メインの外で読む**(2026-12-17、依頼者の判断 ―― ファイルシステムの共通部品化の計画の表 2 の 18。
    /// 以前はメインの上で `NSWorkspace.icon(forFile:)` を呼んでいた)。読み終えるまでは前の絵か種類の絵(`applicationBundle`)を返し、
    /// 読み終えたら覚える ―― 次にメニューを開いたときからアプリの絵になる。
    func icon(for application: Application) -> NSImage {
        let path = application.url.path
        if let cached = iconCache[path] { return cached }
        // ネットワーク上のアプリの絵はアプリの中を読むので、種類の絵で代える(applications(for:) と同じ理由)。
        let mounts = FileSystem.volumes()
        if mounts.mayStall(at: application.url) {
            let generic = Self.sized(NSWorkspace.shared.icon(for: .applicationBundle))
            iconCache[path] = generic
            return generic
        }
        // アプリの絵を FileSystem の上で 32 画素四方(16pt の 2 倍)に描き、メインで覚える。
        do {
            let url = application.url
            let path = url.path
            if iconsLoading.insert(path).inserted {
                Task { @MainActor [weak self] in
                    let pixels = await FileSystem.run { _ in FileBrowserSystemIcon.render(at: url, pixelSize: 32) }
                    guard let self else { return }
                    self.iconsLoading.remove(path)
                    guard let image = pixels?.makeImage() else { return }
                    self.iconCache[path] = NSImage(cgImage: image, size: NSSize(width: 16, height: 16))
                    self.staleIcons[path] = nil
                }
            }
        }
        return staleIcons[path] ?? Self.sized(NSWorkspace.shared.icon(for: .applicationBundle))
    }

    /// ファイル名から作る名前(拡張子を外す)。アプリの中を読まない。
    nonisolated static func nameFromFileName(_ appURL: URL) -> String {
        appURL.deletingPathExtension().lastPathComponent
    }

    private static func sized(_ icon: NSImage) -> NSImage {
        NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            icon.draw(in: rect)
            return true
        }
    }

    // MARK: - メニューと開く処理(ファイルブラウザとコレクションの右クリックで共有)

    /// 「このアプリケーションで開く」のサブメニューの中身。既定のアプリ・区切り・残り・区切り・「その他…」。
    /// **閉包は呼び出し側が weak で包んだものを渡す**(MenuNode の型コメント)。
    func menuNodes(
        for applications: [Application], locale: Locale,
        open: @escaping @MainActor (URL) -> Void, chooseOther: @escaping @MainActor () -> Void
    ) -> [MenuNode] {
        var nodes: [MenuNode] = applications.map { application in
            let title = application.isDefault
                ? locale.text("%@ (default)", application.name)
                : application.name
            let url = application.url
            return .item(title: title, image: icon(for: application), isEnabled: true, action: { open(url) })
        }
        if let first = applications.first, first.isDefault, applications.count > 1 {
            nodes.insert(.separator, at: 1)
        }
        if !nodes.isEmpty { nodes.append(.separator) }
        nodes.append(.item(
            title: locale.text("Other…"), action: { chooseOther() }
        ))
        return nodes
    }

    /// 「その他…」。アプリケーションフォルダでアプリを選んでもらい、選ばれたら`then`へ渡す。LaunchServices の候補に無いアプリは
    /// サンドボックスから開けないことがある(型コメント)。パネルは右クリックされたウインドウのシート(2026-09-27。WindowSheet)。
    /// - Parameter itemNames: 開く項目の名前(パネルの文に入れる。Finder の「書類“…”を開くアプリケーションを選択します。」と同じ文)。
    static func chooseApplication(locale: Locale, itemNames: [String], then: @escaping (URL) -> Void) {
        let panel = ChoosingPanel.open(
            .files([.applicationBundle]),
            prompt: locale.text("Open"),
            startingAt: URL(fileURLWithPath: "/Applications", isDirectory: true)
        )
        panel.message = locale.text(
            count: itemNames.count, name: itemNames[0], one: "Choose an application to open the document “%@”.",
            many: "Choose an application to open the %lld items.")
        let choosingPanel = panel
        WindowSheet.beginChoosing(choosingPanel) { urls in
            guard let url = urls?.first else { return }
            then(url)
        }
    }

    /// 選んだアプリで開く。スコープを開けたまま渡し(ホームの本の許可はブックマークが持つことがある)、アプリが受け取り終えてから閉じる。
    /// - Parameter onFailure: 開けなかったことを知らせる(題と説明)。アプリの起動を待つ間に、頼んだ画面が消えていることがある。
    static func open(
        _ urls: [URL], withApplicationAt application: URL, locale: Locale, onFailure: @escaping @MainActor (String, String) -> Void
    ) {
        let scope = FileSystem.beginAccess(urls)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        Task {
            defer { scope.end() }
            do {
                _ = try await NSWorkspace.shared.open(urls, withApplicationAt: application, configuration: configuration)
            } catch {
                // 名前はメインの外で読んで覚えたもの、無ければファイル名から(アプリの中をメインで読まない。
                // `applications(for:isDirectory:isPackage:)` と同じ扱い)。
                let name = shared.details[application.path]?.name ?? nameFromFileName(application)
                onFailure(locale.text("The items couldn’t be opened with “%@”.", name), error.localizedDescription)
            }
        }
    }

    /// 並べ方の本体(テストのための口)。
    struct Candidate: Equatable {
        let url: URL
        let name: String
        let bundleIdentifier: String?
    }

    /// - 同じアプリの複製(同じ bundle id)は、LaunchServices の適合順で先に来たもの 1 つにまとめる
    ///   (/Applications と外付けの複製が並ぶ。検討メモ §12)。既定のアプリと同じ bundle id の複製は消す。
    /// - `excludingBundleIdentifier`(qooViewer 自身。Debug と Release は bundle id が違うので、互いに候補に出る)は除く。
    nonisolated static func arrange(
        _ candidates: [Candidate], default defaultCandidate: Candidate?, excludingBundleIdentifier excluded: String?
    ) -> [Application] {
        var seenIDs = Set<String>()
        var seenPlaces = Set<PlaceKey>()
        var result: [Application] = []
        func accept(_ candidate: Candidate) -> Bool {
            if let id = candidate.bundleIdentifier {
                if id == excluded || seenIDs.contains(id) { return false }
                seenIDs.insert(id)
            }
            return seenPlaces.insert(PlaceKey(candidate.url)).inserted
        }
        if let defaultCandidate, accept(defaultCandidate) {
            result.append(Application(
                url: defaultCandidate.url, name: defaultCandidate.name,
                bundleIdentifier: defaultCandidate.bundleIdentifier, isDefault: true
            ))
        }
        let others = candidates.filter(accept).sortedByName(\.name)
        result += others.map {
            Application(url: $0.url, name: $0.name, bundleIdentifier: $0.bundleIdentifier, isDefault: false)
        }
        return result
    }

    /// 引く種類が決まる単位で覚える(`contentType(for:isDirectory:isPackage:)` と同じ分け方)。
    nonisolated static func cacheKey(for url: URL, isDirectory: Bool, isPackage: Bool) -> String {
        if isDirectory, !isPackage { return "d:" }
        return (isDirectory ? "p:" : "f:") + url.pathExtension.lowercased()
    }

    /// 引く種類。**名前だけで決める**(ファイルに触らない。型コメント)。中へ入れるフォルダは名前に `.` があっても `.folder`、
    /// パッケージ(`.app` など)とファイルは拡張子の種類、拡張子の無いファイルは `.data`。
    nonisolated static func contentType(for url: URL, isDirectory: Bool, isPackage: Bool) -> UTType {
        if isDirectory, !isPackage { return .folder }
        let ext = url.pathExtension
        guard !ext.isEmpty,
              let type = UTType(filenameExtension: ext, conformingTo: isDirectory ? .package : .data)
        else { return isDirectory ? .package : .data }
        return type
    }
}
