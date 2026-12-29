import SwiftUI

/// メニューの項目 1 つ。右クリックのメニュー・中身が場面で変わるサブメニューを、AppKit の一覧(`NSMenu.add(_:)`)と SwiftUI の画面
/// (`MenuNodeItems`)が同じ並びから描く。**閉包は、画面より長生きするメニューに渡るものを weak で持つ**(FileBrowserActions の型コメント)。
enum MenuNode {
    case item(title: String, image: NSImage? = nil, isEnabled: Bool = true, action: @MainActor () -> Void)
    /// チェックの付く項目(自動リネームの規則・列の出し入れなど)。押すと `action`(値の反転は受け取る側が決める)。
    /// 一部だけに当てはまる `.mixed` を描けるのは AppKit のメニューだけ。
    case toggle(title: String, state: NSControl.StateValue, isEnabled: Bool = true, action: @MainActor () -> Void)
    case submenu(title: String, isEnabled: Bool = true, children: [MenuNode])
    case separator
}

extension NSMenu {
    convenience init(nodes: [MenuNode]) {
        self.init()
        add(nodes)
    }

    /// 項目の淡色は `MenuNode` の `isEnabled` で決める。既定の autoenablesItems = true は、対象がアクションに応答するだけで項目を
    /// 有効にし、`isEnabled` を無視する(ファイルブラウザの段階3から、淡色にしたはずの項目がすべて押せる状態だった。実機検証 2026-09-13)。
    func add(_ nodes: [MenuNode]) {
        autoenablesItems = false
        for node in nodes {
            switch node {
            case .separator:
                addItem(.separator())
            case .item(let title, let image, let isEnabled, let action):
                let item = NSMenuItem(title: title, isEnabled: isEnabled, action: action)
                if let image {
                    item.image = image
                    // 画像を必ず表示させる。`MenuNode.item`の画像(「このアプリケーションで開く」のアプリアイコン)用。
                    //
                    // ■ macOS 27 SDK でリンクするとメニューの画像が既定で隠れる(2026-09-18、実機で確認)
                    // macOS 27 から、メニューバーと右クリックメニューの項目の画像は AppKit が表示するかどうかを決め、
                    // 既定では隠す。SF Symbols は 26 SDK 以降でリンクしたアプリから、アプリアイコンのような普通の画像も
                    // **27 SDK でリンクしたアプリから**隠れる(macOS 27 リリースノート 170477566 / 179374305)。
                    // Finder の「このアプリケーションで開く」は 27 でもアイコン付きなので、それに揃えて表示を指定する。
                    // SF Symbols の項目(ほかのメニュー)は OS の新しい既定に任せ、ここは通さない。
                    //
                    // `preferredImageVisibility`は macOS 27 SDK にしかないので、`#if compiler`で 26 SDK(CI の Xcode 26.6)の
                    // ビルドから外す。26 SDK でリンクしたビルドは普通の画像が隠れないので、外れても見た目は変わらない。
                    #if compiler(>=6.4)
                    if #available(macOS 27.0, *) { item.preferredImageVisibility = .visible }
                    #endif
                }
                addItem(item)
            case .toggle(let title, let state, let isEnabled, let action):
                let item = NSMenuItem(title: title, isEnabled: isEnabled, action: action)
                item.state = state
                addItem(item)
            case .submenu(let title, let isEnabled, let children):
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.submenu = NSMenu(nodes: children)
                item.isEnabled = isEnabled
                addItem(item)
            }
        }
    }
}

/// 項目の閉包を NSMenuItem の target にするための箱。
///
/// **action を `perform(_:)` と名付けない**(段階 8 の実機検証 2026-09-14)。NSObject の `perform(_:)`(`performSelector:`)と
/// 名前がぶつかり、`#selector` がそちらを指して、項目を押しても何も起きなかった(テストはメニューを通らないので通っていた)。
private final class MenuNodeBox: NSObject {
    private let action: @MainActor () -> Void
    init(_ action: @escaping @MainActor () -> Void) { self.action = action }
    @objc func invokeAction(_ sender: NSMenuItem) { action() }
}

/// `MenuNode` の並び(SwiftUI 版)。
struct MenuNodeItems: View {
    let nodes: [MenuNode]

    var body: some View {
        ForEach(Array(nodes.enumerated()), id: \.offset) { _, node in
            switch node {
            case .separator:
                Divider()
            case .item(let title, let image, let isEnabled, let action):
                Button {
                    action()
                } label: {
                    if let image {
                        // macOS 27 SDK ではメニューの画像が既定で隠れる(NSMenuItem.showsImageOnMacOS27 のコメント)。
                        // SwiftUI 側は`.titleAndIcon`で表示を指定する(macOS 27 のリリースノートが示す方法)。
                        Label { Text(verbatim: title) } icon: { Image(nsImage: image) }
                            .labelStyle(.titleAndIcon)
                    } else {
                        Text(verbatim: title)
                    }
                }
                .disabled(!isEnabled)
            case .toggle(let title, let state, let isEnabled, let action):
                // Toggle の `set` は渡される値を使わない(HomeMenuItems の型コメント)。
                Toggle(isOn: Binding(get: { state == .on }, set: { _ in action() })) {
                    Text(verbatim: title)
                }
                .disabled(!isEnabled)
            case .submenu(let title, let isEnabled, let children):
                if isEnabled {
                    Menu {
                        MenuNodeItems(nodes: children)
                    } label: {
                        Text(verbatim: title)
                    }
                } else {
                    DisabledSubmenu(title: title)
                }
            }
        }
    }
}

/// 淡色のサブメニューの代わり。**SwiftUI の `.contextMenu` の中の `Menu` には `.disabled` が効かない**(2026-09-14、macOS 26.6 で実測。
/// `.disabled` を `Menu` / `Group` / `Section` に付ける・`\.isEnabled` を入れる・`menuStyle` を変える・`primaryAction` 付き、のどれも親項目は
/// 押せる見た目のままで、中の項目だけが淡色になった)。押せない `Button` は矢印が出ないが、項目の数は変わらない。
/// ファイルブラウザのアイコン表示は 2026-09-15 に AppKit のメニューへ移ったので、使うのはコレクションの中の右クリック。
///
/// **メニューバーの `Menu` も同じ**(2026-10-03 と 2026-10-04 の実機: 親は押せる見た目のまま、中の項目は淡色)。メニューバーでは
/// `MenuBarSubmenu` がこれで描き分ける(監査 X-1。淡色のときに中身を空にしていた「コレクションに登録」「このアプリケーションで開く」は、
/// 押せる見た目の親を開くと空のサブメニューが出た)。
struct DisabledSubmenu: View {
    private let label: Text

    init(title: String) {
        label = Text(verbatim: title)
    }

    /// 題が LocalizedStringKey のとき(メニューバー。`Text` の引き方は `Menu("…")` と同じ)。
    init(_ titleKey: LocalizedStringKey) {
        label = Text(titleKey)
    }

    var body: some View {
        Button {} label: { label }
            .disabled(true)
    }
}

extension NSMenuItem {
    /// 押すと `action` を呼ぶ項目。
    convenience init(title: String, isEnabled: Bool, action: @escaping @MainActor () -> Void) {
        self.init(title: title, action: #selector(MenuNodeBox.invokeAction(_:)), keyEquivalent: "")
        let box = MenuNodeBox(action)
        target = box
        // target は weak なので、箱は項目の representedObject に持たせて生かす。
        representedObject = box
        self.isEnabled = isEnabled
    }
}
