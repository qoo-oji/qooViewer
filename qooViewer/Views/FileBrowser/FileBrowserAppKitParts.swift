import AppKit
import Combine
import UniformTypeIdentifiers

// ファイルブラウザのAppKit部品(リスト = NSTableView、ツリー = NSOutlineView、アイコン = NSCollectionView)が共有する小物
// (改善要望7 段階3、2026-09-13)。
//
// ■ すりガラス面の決まりごと(.claude/rules/text-tooltips-surfaces.md)をAppKitで守る
// ウェルカム画面は`PanelSurface.welcome`で、面を文字色で塗りつぶされうる。SwiftUIの
// `.panelOutlinedContent()`はAppKitのセルには届かないので、同じ輪郭(反対色の形を上下左右へ
// ずらして後ろに敷く。PanelContentShadow)をセルの描画で行う:
// - 行の文字 → `FileBrowserOutlinedTextFieldCell`(選択中はアクセント地の上なので掛けない)
// - 選択の地 → `FileBrowserRowView`が強調中はアクセント色・そうでなければ灰色で塗り(`SelectionEmphasis`)、
//   どちらにも反対色の縁を付ける(`.panelOutlinedAccent(in:)`相当)
// - アイコン → ファイルの種類のアイコン(色付きの絵)なので掛けない(「画像・サムネイルには掛けない」)
// - 列の見出し → `NSTableHeaderView`のまま(不透明な地を持つ)

/// 輪郭の色。文字色の反対色(ダークなら黒、ライトなら白)。PanelContentOutline.outlineColorと同じ。
@MainActor
func fileBrowserOutlineColor(for view: NSView) -> NSColor {
    view.effectiveAppearance.isDark ? .black : .white
}

extension NSAppearance {
    /// 暗い外観か(高コントラストなどの派生も、近いほうで決める)。
    var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}

extension NSView {
    /// 面の色に溶けないよう、角丸の地の内側に反対色の縁を付ける(輪郭の太さが 0 なら付けない)。
    func strokeFileBrowserOutline(around rect: NSRect, radius: CGFloat, width: CGFloat) {
        guard width > 0 else { return }
        fileBrowserOutlineColor(for: self).setStroke()
        let border = NSBezierPath(
            roundedRect: rect.insetBy(dx: width / 2, dy: width / 2), xRadius: radius, yRadius: radius
        )
        border.lineWidth = width
        border.stroke()
    }
}

extension CGRect {
    /// 形の後ろに敷く輪郭を描く枠(`PanelContentShadow.outlineDirections` の向きに `width` だけずらしたもの)。
    func outlineRects(width: CGFloat) -> [CGRect] {
        PanelContentShadow.outlineDirections.map { offsetBy(dx: $0.x * width, dy: $0.y * width) }
    }
}

/// 輪郭を持つ文字のセル。
final class FileBrowserOutlinedTextFieldCell: NSTextFieldCell {
    /// 輪郭の太さ(pt)。0なら何もしない(環境設定「外観」の「文字の影」が既定の0なら従来どおり)。
    var outlineWidth: CGFloat = 0

    /// 展開ツールチップ(省略された名前を指したときに出る全体)を描いている最中か。
    private var isDrawingExpansion = false

    /// 展開ツールチップは不透明なツールチップの地の上に出るので、輪郭を掛けない(不透明な地を持つ部品と同じ扱い)。
    override func draw(withExpansionFrame cellFrame: NSRect, in view: NSView) {
        isDrawingExpansion = true
        defer { isDrawingExpansion = false }
        super.draw(withExpansionFrame: cellFrame, in: view)
    }

    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        // 選択中の行(アクセント色・灰色の不透明な地の上)には掛けない ―― 不透明な地を持つ部品と同じ扱い。
        // 灰色の地のときは文字の強調(`backgroundStyle`)が .normal なので、行が選ばれているかを見る。
        if outlineWidth > 0, !isDrawingExpansion, backgroundStyle != .emphasized {
            let isInSelectedRow: Bool
            isInSelectedRow: do {
                var current = controlView.superview
                while let candidate = current {
                    if let row = candidate as? NSTableRowView { isInSelectedRow = row.isSelected; break isInSelectedRow }
                    current = candidate.superview
                }
                isInSelectedRow = false
            }
            if !isInSelectedRow,
               !attributedStringValue.string.isEmpty {
                let outlined = NSMutableAttributedString(attributedString: attributedStringValue)
                let whole = NSRange(location: 0, length: outlined.length)
                outlined.addAttribute(.foregroundColor, value: fileBrowserOutlineColor(for: controlView), range: whole)
                let paragraph = NSMutableParagraphStyle()
                paragraph.lineBreakMode = lineBreakMode
                paragraph.alignment = alignment
                outlined.addAttribute(.paragraphStyle, value: paragraph, range: whole)
                let rect = drawingRect(forBounds: cellFrame)
                for back in rect.outlineRects(width: outlineWidth) {
                    outlined.draw(with: back, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
                }
            }
        }
        super.drawInterior(withFrame: cellFrame, in: controlView)
    }
}

/// 行の地。選択は角丸で塗り(強調中はアクセント色、ウインドウが後ろ・一覧が操作先でなければ灰色)、
/// 面の色に溶けないよう反対色の縁を付ける。
final class FileBrowserRowView: NSTableRowView {
    var outlineWidth: CGFloat = 0 {
        didSet { if outlineWidth != oldValue { needsDisplay = true } }
    }
    /// リストの交互の地(面の色に追従するよう、不透明な色ではなく文字色のごく薄い重ねで描く)。
    var isStriped = false {
        didSet { if isStriped != oldValue { needsDisplay = true } }
    }

    override func drawBackground(in dirtyRect: NSRect) {
        guard isStriped else { return }
        NSColor.labelColor.withAlphaComponent(0.04).setFill()
        bounds.fill()
    }

    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        fillRoundedRow(with: SelectionEmphasis.selectionBackground(isEmphasized: isEmphasized))
    }

    /// 行の上へのドロップの強調(フォルダの行)。AppKit 標準の強調は縁を持たず面の色に溶けるので、アイコン表示のセル
    /// (`FileBrowserIconCellView`)と同じ「アクセント色の薄い地 + 反対色の縁」で描く(2026-09-19 の総点検)。
    /// 受け口はウインドウが後ろにあっても出すものなので、常にアクセント色(`SelectionEmphasis` の型コメント)。
    override func drawDraggingDestinationFeedback(in dirtyRect: NSRect) {
        fillRoundedRow(with: NSColor.controlAccentColor.withAlphaComponent(0.35))
    }

    private func fillRoundedRow(with color: NSColor) {
        let rect = bounds.insetBy(dx: 4, dy: 1)
        let path = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
        color.setFill()
        path.fill()
        strokeFileBrowserOutline(around: rect, radius: 5, width: outlineWidth)
    }

    // 文字の強調(`interiorBackgroundStyle`)は AppKit の既定に任せる: 選択中かつ強調中(キーウインドウで一覧が
    // ファーストレスポンダ)なら白い文字、それ以外はふつうの文字。以前は選択中なら常に白にしていたが、地が
    // アクセント色のまま変わらなかったからで、いまは地も`isEmphasized`で灰色になる(`SelectionEmphasis`)。
    override var isEmphasized: Bool {
        didSet { if isEmphasized != oldValue { needsDisplay = true } }
    }
}

/// 名前などを1行で出すセル(アイコンは任意)。
final class FileBrowserCellView: NSTableCellView {
    let label: NSTextField
    let icon: NSImageView?

    /// 名前の欄(編集できるのは`editingName`を入れたセルだけ)。
    var nameField: FileBrowserNameField {
        // init が必ず FileBrowserNameField を作る。
        label as! FileBrowserNameField // swiftlint:disable:this force_cast
    }

    init(identifier: NSUserInterfaceItemIdentifier, showsIcon: Bool, iconSize: CGFloat = 16) {
        let cell = FileBrowserOutlinedTextFieldCell(textCell: "")
        cell.lineBreakMode = .byTruncatingMiddle
        cell.truncatesLastVisibleLine = true
        cell.isEditable = false
        cell.isSelectable = false
        cell.drawsBackground = false
        let field = FileBrowserNameField(frame: .zero)
        field.cell = cell
        field.isBordered = false
        field.drawsBackground = false
        field.translatesAutoresizingMaskIntoConstraints = false
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // 列の幅に収まらず省略された名前は、指したときに全体を出す(Finder のリストと同じ展開ツールチップ。2026-10-12)。
        // 既定は OFF で、view-based の NSTableView / NSOutlineView では文字欄ごとに入れる必要がある(NSControl.h の注記)。
        // ファイルブラウザのリスト・ツリーとスマートライブラリのリストがこのセルを使う。
        field.allowsExpansionToolTips = true
        label = field
        if showsIcon {
            let imageView = NSImageView(frame: .zero)
            imageView.imageScaling = .scaleProportionallyUpOrDown
            imageView.translatesAutoresizingMaskIntoConstraints = false
            icon = imageView
        } else {
            icon = nil
        }
        super.init(frame: .zero)
        self.identifier = identifier
        textField = field
        addSubview(field)
        if let icon {
            imageView = icon
            addSubview(icon)
            NSLayoutConstraint.activate([
                icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
                icon.centerYAnchor.constraint(equalTo: centerYAnchor),
                icon.widthAnchor.constraint(equalToConstant: iconSize),
                icon.heightAnchor.constraint(equalToConstant: iconSize),
                field.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 5),
            ])
        } else {
            field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2).isActive = true
        }
        fieldTrailing = field.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2)
        NSLayoutConstraint.activate([
            fieldTrailing,
            field.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    /// 右端のボタンの右端と、行(`NSTableRowView`)の右端の間(2026-10-25 実測)。ふつうの行のセルは行の右端より 16pt 内側で終わる
    /// (行 220pt・セル 25〜204pt)ので、ボタンはセルの右端に置く。`.sourceList` の選択の帯は AppKit が行の左右 10pt 内側に描くので
    /// (この一覧では `FileBrowserRowView.drawSelection` は呼ばれない)、その内側に収まる(利用者の指摘「ハイライトの青がボタン全体を
    /// 覆っていない」 ―― 行の右端から 4pt に置いた版では帯からはみ出た)。見出しの「＋」(`FileBrowserTreeView.GroupCellView`)も
    /// 同じ列に置く。
    static let accessoryTrailingInset: CGFloat = 16

    /// 名前の右端の制約(右端のボタンを出すと、名前はボタンの左までになる)。
    private var fieldTrailing: NSLayoutConstraint!
    private var accessoryConstraints: [NSLayoutConstraint] = []
    /// 行の右端のボタン(ツリーのボリュームの行のアンマウント。2026-10-25)。出していなければ nil か隠れている。
    private(set) var accessoryButton: FileBrowserOutlinedIconButton?

    /// 行の右端に記号だけのボタンを出す / 消す(`symbol` が nil なら消す)。見出しの「＋」(ツリーの `GroupCellView`)と同じ作り:
    /// 輪郭も後ろのウインドウでの薄さも、ボタン自身が受け持つ(`FileBrowserOutlinedIconButton`)。
    ///
    /// **ボタンはセルの中に置く**: 行(`NSTableRowView`)に付けるとセルの外の行の右端まで寄せられるが、アクセシビリティの木に出なくなり
    /// (AppKit は行の下のセルの中身しかたどらない。セルの `accessibilityChildren` を上書きしても載らなかった)、VoiceOver から押せなかった
    /// (2026-10-25 実測)。
    func setAccessory(symbol: String?, help: String, outlineWidth: CGFloat, target: AnyObject?, action: Selector?) {
        guard let symbol else {
            if let accessoryButton, !accessoryButton.isHidden {
                accessoryButton.isHidden = true
                NSLayoutConstraint.deactivate(accessoryConstraints)
                fieldTrailing.isActive = true
            }
            return
        }
        let button = accessoryButton ?? {
            let button = FileBrowserOutlinedIconButton()
            addSubview(button)
            accessoryButton = button
            accessoryConstraints = [
                label.trailingAnchor.constraint(lessThanOrEqualTo: button.leadingAnchor, constant: -4),
                button.trailingAnchor.constraint(equalTo: trailingAnchor),
                button.centerYAnchor.constraint(equalTo: centerYAnchor),
                button.widthAnchor.constraint(equalToConstant: 18),
                button.heightAnchor.constraint(equalToConstant: 18),
            ]
            return button
        }()
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: help)
        button.toolTip = help
        button.setAccessibilityLabel(help)
        button.outlineWidth = outlineWidth
        button.target = target
        button.action = action
        if button.isHidden || !(accessoryConstraints.first?.isActive ?? false) {
            button.isHidden = false
            fieldTrailing.isActive = false
            NSLayoutConstraint.activate(accessoryConstraints)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// 行の子を読んでいる間、アイコンの位置に小さな回転表示を出す(ファイルブラウザのツリー。2026-10-06 の応答性の点検 R5-2 ――
    /// 以前は三角を開いてから子を読み終えるまで、行が空のまま何も出なかった)。アイコンの無いセルでは何もしない。
    /// 輪郭は付けない: 置き換えるアイコン(画像)と同じ扱い(.claude/rules/text-tooltips-surfaces.md の面の決まりの「image/thumbnail → leave it alone」)。
    func setBusy(_ busy: Bool) {
        guard let icon else { return }
        if busy {
            let spinner = busyIndicator ?? {
                let indicator = NSProgressIndicator()
                indicator.style = .spinning
                indicator.controlSize = .small
                indicator.isDisplayedWhenStopped = false
                indicator.translatesAutoresizingMaskIntoConstraints = false
                addSubview(indicator)
                NSLayoutConstraint.activate([
                    indicator.centerXAnchor.constraint(equalTo: icon.centerXAnchor),
                    indicator.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
                ])
                busyIndicator = indicator
                return indicator
            }()
            icon.isHidden = true
            spinner.startAnimation(nil)
        } else {
            busyIndicator?.stopAnimation(nil)
            icon.isHidden = false
        }
    }
    private var busyIndicator: NSProgressIndicator?

    func configure(text: String, color: NSColor = .labelColor, font: NSFont = .systemFont(ofSize: 13), outlineWidth: CGFloat) {
        label.stringValue = text
        label.textColor = color
        label.font = font
        if let cell = label.cell as? FileBrowserOutlinedTextFieldCell, cell.outlineWidth != outlineWidth {
            cell.outlineWidth = outlineWidth
            label.needsDisplay = true
        }
    }
}

/// ファイルの種類ごとのアイコン。**ファイルシステムに触らない**(拡張子と種類だけで引く)。
///
/// `NSWorkspace.icon(forFile:)`は、到達できない共有上のパスで30秒ブロックして「返る」(qooLibrary 実測)うえ、
/// フォルダのカスタムアイコンを読みにデスクトップ・書類の中へ触れると**TCCのダイアログが出る**
/// (検討メモ §3.3 の「勝手に出さない」)。種類のアイコンなら I/O が無い。フォルダのカスタムアイコンと
/// アプリ固有のアイコンは出ない ―― 本と画像の中身の絵は段階7のサムネイルで出す。
///
/// 記号リンク・エイリアスは、自分の名前の種類のアイコンに矢印のバッジを重ねる(2026-09-29。それまでは拡張子の無い名前なので
/// 白紙の書類だった)。先の項目のアイコンは `FileBrowserSystemIcon.renderAlias` が FileSystem の上で作って差し替える ――
/// ここに出るのは読み終わるまでの間と、先を読まない場所(ネットワーク越し・保護下)のもの。バッジは CoreTypes の絵
/// (システムのバンドルの中の 1 ファイル。利用者の場所にもネットワークにも触らない)を 1 回だけ読む。
@MainActor
enum FileBrowserIconProvider {
    /// 鍵は種類(拡張子)ごと。**上限を超えたら丸ごと忘れる**(2026-10-25 のリークの点検。拡張子の無い名前に点があると ――
    /// 「… Vol.12 (2019)」の形 ―― 名前ごとに別の鍵になり、上限が無いので起動の間ずっと増えた。引き直すだけで害は無い)。
    private static var cache: [String: NSImage] = [:]
    private static let cacheLimit = 1000

    static func icon(for entry: FileBrowserEntry) -> NSImage {
        let key: String
        let type: () -> UTType
        if entry.isVolume {
            key = "volume"
            type = { .volume }
        } else if entry.isNavigableFolder {
            key = "folder"
            type = { .folder }
        } else {
            (key, type) = fileKind(entry.url, isPackage: entry.isPackage)
        }
        if entry.isLink {
            // 種類のアイコンに矢印のバッジを重ねたもの(型コメント)。バッジが読めなければ種類のアイコンのまま。
            let aliasIcon: NSImage
            let aliasKey = "alias." + key
            if let cached = cache[aliasKey] {
                aliasIcon = cached
            } else {
                let base = NSWorkspace.shared.icon(for: type())
                let badge = aliasBadgeImage
                let image = NSImage(size: base.size, flipped: false) { rect in
                    base.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
                    badge?.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
                    return true
                }
                // バッジを読み終える前(起動の直後)の絵は覚えない ―― 読み終えた後に引き直すとバッジ付きになる。
                if FileBrowserSystemIcon.loadedAliasBadgeData != nil { cache.remember(image, forKey: aliasKey, limit: cacheLimit) }
                aliasIcon = image
            }
            return aliasIcon
        }
        return cached(key) { NSWorkspace.shared.icon(for: type()) }
    }

    /// 項目の種類のアイコン(ファイルに触らない)。
    static func icon(for url: URL, isDirectory: Bool, isPackage: Bool) -> NSImage {
        if isDirectory, !isPackage { return folderIcon }
        let (key, type) = fileKind(url, isPackage: isDirectory)
        return cached(key) { NSWorkspace.shared.icon(for: type()) }
    }

    /// 種類は控えに無いときだけ引く(鍵は拡張子だけで決まる。2026-10-05 の効率の監査 C15 ―― 以前は行を出すたびに引いていた)。
    private static func fileKind(_ url: URL, isPackage: Bool) -> (key: String, type: () -> UTType) {
        let ext = url.pathExtension.lowercased()
        return ((isPackage ? "package." : "file.") + ext, { .registered(forExtension: ext) ?? (isPackage ? .package : .data) })
    }

    private static func cached(_ key: String, make: () -> NSImage) -> NSImage {
        if let cached = cache[key] { return cached }
        let image = make()
        cache.remember(image, forKey: key, limit: cacheLimit)
        return image
    }

    private static var aliasBadge: NSImage?
    private static var aliasBadgeRequested = false

    /// アイコン表示のセルが、記号リンク・エイリアスの**先の絵**(本のページ・表紙など)の上に重ねる矢印のバッジ(アイコンと同じ枠に描く)。
    ///
    /// バッジの絵のファイルはメインの外で読む(2026-12-17、依頼者の判断 ―― ファイルシステムの共通部品化の計画の表 2 の 18。以前は
    /// 最初に使うときにメインの上で読んでいた)。読み終えるまでは nil(バッジ無し)で、最初に頼まれたときに FileSystem の上で読み始める。
    static var aliasBadgeImage: NSImage? {
        if let aliasBadge { return aliasBadge }
        if let loaded = FileBrowserSystemIcon.loadedAliasBadgeData {
            aliasBadge = loaded.flatMap { NSImage(data: $0) }
            return aliasBadge
        }
        if !aliasBadgeRequested {
            aliasBadgeRequested = true
            FileSystem.submit { access in _ = FileBrowserSystemIcon.aliasBadgeData(access: access) }
        }
        return nil
    }

    static var folderIcon: NSImage { cached("folder") { NSWorkspace.shared.icon(for: .folder) } }

    static var volumeIcon: NSImage { cached("volume") { NSWorkspace.shared.icon(for: .volume) } }

    /// ツリーの「ネットワーク」の「ローカルネットワークへのアクセスが許可されていません」(テンプレート画像なので文字色で描かれる)。
    static let networkNoticeIcon = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)?
        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .regular))

    /// ツリーの「ネットワーク」のサーバ(Finder のサイドバーが SMB のサーバに使う汎用の機器の絵)。
    static var networkServerIcon: NSImage {
        cached("networkServer") { NSWorkspace.shared.icon(for: UTType("public.generic-pc") ?? .volume) }
    }
}

/// 線画のアイコン(テンプレート画像)だけのボタン。**アイコンに輪郭を掛ける**(ツリーの「＋」)。
/// SwiftUIの`.panelIconButtonLabel()`が内側で輪郭を掛けるのと同じ扱い。
final class FileBrowserOutlinedIconButton: NSButton {
    var outlineWidth: CGFloat = 0 {
        didSet { if outlineWidth != oldValue { needsDisplay = true } }
    }

    convenience init() {
        self.init(frame: .zero)
        imagePosition = .imageOnly
        isBordered = false
        bezelStyle = .regularSquare
        translatesAutoresizingMaskIntoConstraints = false
    }

    // 後ろのウインドウでは薄くする(InactiveWindowDimming)。`.sourceList` の一覧は、後ろのウインドウでセルの
    // `textField` / `imageView`(行の名前とアイコン、見出しの文字)を自分で 50% にするが、セルに足したボタンには
    // 手を出さないので、見出しの「＋」だけが濃いまま残った(実機 2026-09-30)。AppKit が薄くする契機はキーウインドウの出入り。
    private var observers: [AnyCancellable] = []

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers = window.map { window in
            [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification].map {
                NotificationCenter.default.onMain($0, object: window) { [weak self] _ in self?.applyWindowDimming() }
            }
        } ?? []
        applyWindowDimming()
    }

    private func applyWindowDimming() {
        alphaValue = window?.isKeyWindow ?? true ? 1 : InactiveWindowDimming.opacity
    }

    override func draw(_ dirtyRect: NSRect) {
        if outlineWidth > 0, let image, image.size.width > 0, image.size.height > 0 {
            let tinted = image.filled(with: fileBrowserOutlineColor(for: self))
            let size = image.size
            let origin = NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2)
            let base = NSRect(origin: origin, size: size)
            for back in base.outlineRects(width: outlineWidth) {
                tinted.draw(in: back, from: .zero, operation: .sourceOver, fraction: isEnabled ? 1 : 0.5)
            }
        }
        super.draw(dirtyRect)
    }
}

private extension NSImage {
    /// 形はそのまま、`color` の 1 色で塗った絵。
    func filled(with color: NSColor) -> NSImage {
        NSImage(size: size, flipped: false) { rect in
            self.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }
}

/// 列の見出し。**不透明な地を自分で敷く。** 既定の見出しは半透明のマテリアルで、ウェルカム画面の面を
/// 文字色で塗りつぶすと(ダーク+白100%)見出しの文字ごと面に溶けて消えた(実測 2026-09-13)。
/// 地があれば輪郭は要らない(.claude/rules/text-tooltips-surfaces.md)。
final class FileBrowserTableHeaderView: NSTableHeaderView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlBackgroundColor.setFill()
        dirtyRect.fill()
        super.draw(dirtyRect)
    }
}

extension NSTableView {
    /// ホームの面の上の、列のあるリスト(ファイルブラウザ・スマートライブラリ)の見た目。
    func styleAsHomeList() {
        style = .plain
        backgroundColor = .clear
        usesAlternatingRowBackgroundColors = false
        allowsMultipleSelection = true
        allowsEmptySelection = true
        allowsColumnReordering = true
        allowsColumnResizing = true
        columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        rowHeight = 22
        intercellSpacing = NSSize(width: 6, height: 0)
        gridStyleMask = []
        focusRingType = .none
        // 不透明な地を持つ見出しに差し替える(FileBrowserTableHeaderViewのコメント)。高さは既定のものを引き継ぐ。
        let headerHeight = headerView?.frame.height ?? 28
        headerView = FileBrowserTableHeaderView(frame: NSRect(x: 0, y: 0, width: 0, height: headerHeight))
    }

    /// ホームのリストの行の地(使い回す)。
    func homeListRowView(row: Int, outlineWidth: CGFloat) -> FileBrowserRowView {
        let identifier = NSUserInterfaceItemIdentifier("home.row")
        let rowView = makeView(withIdentifier: identifier, owner: nil) as? FileBrowserRowView ?? FileBrowserRowView()
        rowView.identifier = identifier
        rowView.outlineWidth = outlineWidth
        rowView.isStriped = row >= 0 && row % 2 == 1
        return rowView
    }

    /// 右クリックされた行に効く行: 選択の中ならまとめて、外ならその 1 行だけ(Finder と同じ)。
    var contextRows: IndexSet {
        selectedRowIndexes.contains(clickedRow) ? selectedRowIndexes : IndexSet(integer: clickedRow)
    }

    /// 行の選択を `rows` に揃える。同じなら触らない(選択の知らせを起こさない)。
    func setSelectedRows(_ rows: IndexSet) {
        if selectedRowIndexes != rows { selectRowIndexes(rows, byExtendingSelection: false) }
    }

    /// ダブルクリックした行(行の外なら nil)。**選択の外なら、先にその行を選ぶ**(2026-09-27、利用者の報告)。後ろにあるウインドウの一覧を
    /// ダブルクリックすると、1 回目のクリックはウインドウを前に出すのに使われて表へ届かず、2 回目(clickCount == 2)だけが届く。
    /// 表はそのクリックで選択を変えずに doubleAction を送るので、選択のまま開くと**前に選んでいた別の行が開いた**(行から開いても、
    /// 選択が前の行に残り、ホームへ戻ると前の行へ寄せた)。選択の知らせで、画面の側の選択も揃う。
    func doubleClickedRow() -> Int? {
        guard clickedRow >= 0 else { return nil }
        if !selectedRowIndexes.contains(clickedRow) { setSelectedRows(IndexSet(integer: clickedRow)) }
        return clickedRow
    }

    /// 見出しの右クリック: 列を並んでいる順に、表示中はチェック付きで。
    /// - Parameter isHideable: その列を隠せるか(false なら淡色)。nil の列は並べない。
    func columnMenuNodes(
        isHideable: (NSTableColumn) -> Bool?, toggle: @escaping @MainActor (NSTableColumn) -> Void
    ) -> [MenuNode] {
        tableColumns.compactMap { column in
            isHideable(column).map { isEnabled in
                .toggle(title: column.title, state: column.isHidden ? .off : .on, isEnabled: isEnabled) { toggle(column) }
            }
        }
    }

    /// 捨てる前に、相手(Coordinator)への参照をまとめて切る。
    func disconnect() {
        dataSource = nil
        delegate = nil
        target = nil
        action = nil
        doubleAction = nil
        unregisterDraggedTypes()
        menu?.delegate = nil
        menu = nil
        headerView?.menu?.delegate = nil
        headerView?.menu = nil
    }
}

/// 開閉の三角に輪郭を付ける`NSOutlineView`。
///
/// 三角はAppKitが作るボタン(`disclosureButtonIdentifier`)で、灰色の線画。面を文字色で塗ると
/// (ダーク+白100%)**選ばれていない行の三角が跡形もなく消えた**(実測 2026-09-13)。作られた
/// ボタンの絵を、反対色の輪郭を焼き込んだ絵に差し替える。
/// スマートライブラリのリスト表示(`SmartLibraryOutlineView`)も、この三角と当たり判定を受け継ぐ(2026-09-22)。
class FileBrowserOutlineView: NSOutlineView {
    var outlineWidth: CGFloat = 0
    /// 出し口が移動を許すかを尋ねる相手(読み取り専用モード。`fileBrowserDragSourceMask`)。
    weak var editResponder: (any FileBrowserEditResponding)?
    /// Tab / ⇧Tab を押した(ファイルブラウザのツリーでは右ペインへ焦点を移す。`isFileBrowserPaneSwitchKey`)。
    /// nil なら `NSOutlineView` の標準のまま(スマートライブラリのリスト表示)。
    var onTabKey: (() -> Void)?
    /// Return / Enter を押した(ファイルブラウザのツリーでは行の開閉。`NSEvent.isReturnKey`)。nil なら標準のまま。
    var onReturnKey: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if let onTabKey, isFileBrowserPaneSwitchKey(event) {
            onTabKey()
            return
        }
        if let onReturnKey, event.isReturnKey {
            onReturnKey()
            return
        }
        super.keyDown(with: event)
    }

    override func draggingSession(
        _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        // よく使う項目の並べ替えは、この一覧の中だけで動かす(ファイルではないので読み取り専用モードとは関係しない)。
        if session.draggingPasteboard.types?.contains(fileBrowserFavoriteLocationPasteboardType) == true {
            return context == .withinApplication ? .move : []
        }
        return fileBrowserDragSourceMask(allowsFileChanges: editResponder?.allowsFileChanges ?? false)
    }

    /// いまこの一覧の上でドラッグを受けているか(ドラッグ中に行を開かないため。TreeView の shouldExpandItem)。
    /// 入ったら立て、出たら・落とされたら(`noteDropAccepted`)下ろす。**`draggingEnded` / `concludeDragOperation` は
    /// 上書きしない** ―― 上書きすると、この一覧へ落としたときにドラッグ元(リスト)の
    /// `draggingSession(_:endedAt:operation:)` が呼ばれなくなり、アプリの中のドラッグの記録
    /// (FileBrowserDragTracker)が残り続けた(実機 2026-09-13)。下ろし忘れても、マウスのボタンが離れていれば
    /// ドラッグ中とは見なさない(`isReceivingDrag` の読み出し側)。
    private var dragInside = false

    var isReceivingDrag: Bool {
        dragInside && NSEvent.pressedMouseButtons & 1 != 0
    }

    /// 行の名前の欄(編集しないラベル)を当たり先にしない。リストの `FileBrowserTableView.hitTest` と同じ理由
    /// (2026-09-14。アイコン表示の右クリックでサブメニューを開いて閉じたあと、ツリーの右クリックのメニューが開かなくなった)。
    override func hitTest(_ point: NSPoint) -> NSView? {
        resolvedHit(super.hitTest(point))
    }

    /// `hitTest` の結果を確かめ直す(テストはここを直に呼ぶ)。
    func resolvedHit(_ hit: NSView?) -> NSView? {
        hit is NSTextField ? self : hit
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        dragInside = true
        return super.draggingEntered(sender)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        dragInside = false
        super.draggingExited(sender)
    }

    func noteDropAccepted() {
        dragInside = false
    }

    override func makeView(withIdentifier identifier: NSUserInterfaceItemIdentifier, owner: Any?) -> NSView? {
        let view = super.makeView(withIdentifier: identifier, owner: owner)
        if identifier == NSOutlineView.disclosureButtonIdentifier, let button = view as? NSButton {
            decorate(button)
        }
        return view
    }

    /// 外観(ライト/ダーク)が変わったら、出ている三角の絵を焼き直す。輪郭の色(反対色)は焼いた時点の外観で決まるので、
    /// 焼き直さないと行が作り直されるまで逆の色の輪郭が残る(2026-09-19 の総点検)。
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        guard outlineWidth > 0 else { return }
        enumerateAvailableRowViews { rowView, _ in
            for case let button as NSButton in rowView.subviews
            where button.identifier == NSOutlineView.disclosureButtonIdentifier {
                self.decorate(button)
            }
        }
    }

    private var originalImages: [ObjectIdentifier: (NSImage?, NSImage?)] = [:]

    private func decorate(_ button: NSButton) {
        let key = ObjectIdentifier(button)
        if originalImages[key] == nil { originalImages[key] = (button.image, button.alternateImage) }
        guard let (image, alternate) = originalImages[key] else { return }
        guard outlineWidth > 0 else {
            button.image = image
            button.alternateImage = alternate
            return
        }
        let outline = fileBrowserOutlineColor(for: self)
        button.image = image.map { Self.outlined($0, width: outlineWidth, outline: outline) }
        button.alternateImage = alternate.map { Self.outlined($0, width: outlineWidth, outline: outline) }
    }

    /// テンプレートの絵を「反対色の輪郭 + 文字色(副)の本体」で焼き直す。
    private static func outlined(_ image: NSImage, width: CGFloat, outline: NSColor) -> NSImage {
        let result = NSImage(size: image.size, flipped: false) { rect in
            let back = image.filled(with: outline)
            for shifted in rect.outlineRects(width: width) { back.draw(in: shifted) }
            image.filled(with: .secondaryLabelColor).draw(in: rect)
            return true
        }
        result.isTemplate = false
        return result
    }
}

/// ファイルブラウザの左のツリーの `NSOutlineView`。編集メニューのコピー・カット・ペースト(⌘C / ⌘X / ⌘V)と ⌘⌫ / ⌥⌘⌫ を受ける
/// (2026-10-04、ユーザー報告 ―― それまではツリーに焦点があると受け手が無く、⌘V が鳴るだけだった。右ペインへ焦点を移すと貼れた)。
/// 相手は選ばれている行(`FileBrowserActions.canPerformInTree`)。
///
/// **`FileBrowserOutlineView` に直に足さない**: 受け継ぐスマートライブラリのリスト表示(`SmartLibraryOutlineView`)は自分で `copy:` を
/// 受け、カット・ペーストは持たない。基底に足すと、そこで編集メニューの問い合わせが止まって外側の受け手へ流れなくなる。
final class FileBrowserTreeOutlineView: FileBrowserOutlineView, NSMenuItemValidation {
    /// 選ばれている行へ効かせてよいか / 効かせる(ツリーの Coordinator)。nil なら淡色。
    var canPerformEdit: ((FileBrowserEditCommand) -> Bool)?
    var onEdit: ((FileBrowserEditCommand) -> Void)?
    /// 作り直されても焦点を引き継ぐ(`FileBrowserPaneFocusKeeper`)。
    var focusKeeper: FileBrowserPaneFocusKeeper?

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        focusKeeper?.viewWillMove(self, toWindow: newWindow)
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        focusKeeper?.viewDidMoveToWindow(self)
    }

    @objc func copy(_ sender: Any?) { performEdit(.copy) }
    @objc func cut(_ sender: Any?) { performEdit(.cut) }
    @objc func paste(_ sender: Any?) { performEdit(.paste) }

    /// ⌘⌫「ゴミ箱に入れる」・⌥⌘⌫「すぐに削除…」(2026-10-04、利用者の要望。根の行は除く ―― `canPerformInTree`)。この 2 つは
    /// ファイルメニューの項目のキーで、項目は右ペインの選択に効き、焦点がツリーにあるキーでは何もしない(`HomeMenuKeyRouting`)。
    /// メニューより先にキーウインドウのビューへ届く `performKeyEquivalent` で、焦点がこのツリーにあるときだけ引き受ける。できない行
    /// (根・開いている本など)では鳴らす(メニューへ流すと、右ペインの選択次第で黙って何も起きない)。
    ///
    /// ⌥⌘V「ここに項目を移動」も同じ形で引き受け、選ばれている行のフォルダへ移す(⌘V がその行へ貼るのと揃える。2026-10-04 の監査 FBA-7 ――
    /// 以前は編集メニューの項目が有効の見た目のまま、キーが `HomeMenuKeyRouting` で黙って捨てられた)。
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, let command = FileBrowserEditCommand.forKey(event),
           command == .moveToTrash || command == .deleteImmediately || command == .moveItemHere, canPerformEdit != nil {
            if canPerformEdit?(command) == true {
                onEdit?(command)
            } else {
                UserFeedback.beep()
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    private func performEdit(_ command: FileBrowserEditCommand) {
        guard canPerformEdit?(command) == true else { return }
        onEdit?(command)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(copy(_:)): canPerformEdit?(.copy) ?? false
        case #selector(cut(_:)): canPerformEdit?(.cut) ?? false
        case #selector(paste(_:)): canPerformEdit?(.paste) ?? false
        default: true
        }
    }
}

/// Tab / ⇧Tab(修飾キーは ⇧ だけ)か。ファイルブラウザの左右のペインの間で焦点を移すキー(2026-09-30、ユーザー要望。
/// docs/15「Tab でのペインの行き来」)。AppKit の一覧は Tab を「次のキービューへ」に使うが、SwiftUI に載せた
/// `NSViewRepresentable` の間ではどこへも移らず、何も起きなかった。
nonisolated func isFileBrowserPaneSwitchKey(_ event: NSEvent) -> Bool {
    guard event.type == .keyDown, event.keyCode == 48 else { return false }
    return event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.shift).isEmpty
}

/// 一覧(リスト・アイコン・ツリー)が作り直されても焦点を引き継ぐ(`FileBrowserState.paneToRefocus`。2026-10-07)。
/// ホームは本を開いている間は畳まれる(ContentView が WelcomeView をビューアと差し替える)ので、本を閉じて戻った一覧には焦点が無く、
/// 開くときにアクセント色だった選択が灰色で戻った。一覧の AppKit のビューが、ウインドウから外れる時点(まだ焦点を持っている)で
/// 控え、ウインドウへ入ったら取り戻す。取り戻すのは SwiftUI の更新が済んだ後(古い一覧が外れて控えを書いた後)で、文字の入力中
/// (検索欄・名前の欄)からは奪わない。
@MainActor
final class FileBrowserPaneFocusKeeper {
    private weak var state: FileBrowserState?
    private let pane: FileBrowserState.FocusPane

    init(state: FileBrowserState, pane: FileBrowserState.FocusPane) {
        self.state = state
        self.pane = pane
    }

    /// `viewWillMove(toWindow:)` から呼ぶ。
    func viewWillMove(_ view: NSView, toWindow newWindow: NSWindow?) {
        guard newWindow == nil, let window = view.window, let state else { return }
        // ビューか、その中の欄(名前の編集中のフィールドエディタ)が焦点を持っているか。
        state.notePaneLeavingWindow(pane, heldFocus: window.firstResponder === view || window.editedField?.isDescendant(of: view) == true)
    }

    /// `viewDidMoveToWindow()` から呼ぶ。
    func viewDidMoveToWindow(_ view: NSView) {
        guard view.window != nil else { return }
        DispatchQueue.main.async { [weak self, weak view] in
            guard let self, let view, let window = view.window, let state = self.state,
                  state.takeFocusToRestore(for: self.pane) else { return }
            guard window.editedField == nil else { return }
            window.makeFirstResponder(view)
        }
    }
}

extension NSWindow {
    /// フィールドエディタが編集している欄。
    var editedField: NSView? {
        guard let editor = firstResponder as? NSTextView, editor.isFieldEditor else { return nil }
        return editor.delegate as? NSView
    }
}

extension NSView {
    /// このビューの中の、フィールドエディタが編集している欄。
    var editedField: NSView? {
        guard let field = window?.editedField, field.isDescendant(of: self) else { return nil }
        return field
    }
}

nonisolated extension NSEvent {
    /// Return / Enter(修飾キー無し。テンキーの Enter の `numericPad` / `function` は修飾と見ない)か。
    var isReturnKey: Bool {
        type == .keyDown && (keyCode == 36 || keyCode == 76)
            && modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function]).isEmpty
    }

    /// 一覧の選択を開くキー(Return / Enter と、Finder の「開く」の ⌘↓)か。ツリーの Return は行の開閉なので、そちらは `isReturnKey`。
    var isOpenSelectionKey: Bool { isReturnKey || type == .keyDown && keyCode == 125 && modifierFlags.contains(.command) }
}

/// 名前の欄。`editingName`を入れると編集できる欄になり、編集を始めた瞬間に**表示名ではなく実際の名前**へ
/// 差し替えて、拡張子を除いた部分を選ぶ(Finder と同じ。フォルダは全体)。
final class FileBrowserNameField: NSTextField {
    /// 編集に使う名前(`url.lastPathComponent`)。nil なら編集させない。
    var editingName: String? {
        didSet {
            let editable = editingName != nil
            if isEditable != editable {
                isEditable = editable
                isSelectable = editable
            }
        }
    }

    /// フォルダなら名前全体を選ぶ(`.` 以降も名前の一部)。
    var selectsWholeName = false
    /// 編集を始めるときに入れる文字(断った名前の変更から編集へ戻すとき。nil なら実際の名前)。一度使ったら捨てる。
    var retryText: String?

    override func becomeFirstResponder() -> Bool {
        let text = retryText ?? editingName
        retryText = nil
        if let text, isEditable { stringValue = text }
        let accepted = super.becomeFirstResponder()
        if accepted, let text, let editor = currentEditor() {
            editor.selectedRange = selectsWholeName
                ? NSRange(location: 0, length: (text as NSString).length)
                : Self.baseNameRange(of: text)
        }
        return accepted
    }

    /// 拡張子を除いた部分の範囲(UTF-16)。先頭の . だけの名前(`.hidden`)と拡張子の無い名前は全体。
    static func baseNameRange(of name: String) -> NSRange {
        let ns = name as NSString
        let dot = ns.range(of: ".", options: .backwards)
        guard dot.location != NSNotFound, dot.location > 0 else { return NSRange(location: 0, length: ns.length) }
        return NSRange(location: 0, length: dot.location)
    }
}
