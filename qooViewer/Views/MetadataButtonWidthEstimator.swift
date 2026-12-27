import SwiftUI
import AppKit

/// 同じ行に並べるボタンの幅を揃えるための、ラベル文字列からの幅の見積もり
/// (ユーザー要望: 「ボタンの幅は３つとも揃えること」「ボタン幅は初期化ボタンと揃えること」)。
///
/// 前者の「3つとも揃えること」はメタデータ編集ウインドウ上部に並べていた3つのボタンへの要望
/// だった(そのボタン群と、3つのフォーマット編集ダイアログは 2026-09-21 に qooMeta の規則の窓へ置き換えて廃止)。
/// 今はほかの一覧ウインドウ・シートのボタンの組が使う。
///
/// `.frame(maxWidth: .infinity)`で揃える方法もあるが、それだと親の幅いっぱいまで
/// 引き伸ばされてしまい、ウインドウ幅によってボタンが不自然に間延びする。
/// ExportColumnWidthEstimatorと同じくNSStringの実測を使い、「一番長いラベルが
/// 収まる幅」を求めて全ボタンへ同じ値を指定する。
enum MetadataButtonWidthEstimator {
    /// ボタンのラベル以外に必要な左右の余白(macOSの標準ボタンのパディング相当)。
    static let chrome: CGFloat = 34
    /// `.controlSize(.small)`のボタン用の余白。標準サイズよりベゼルの左右が詰まる
    /// (実機のスクリーンショットを実測して合わせた値)。
    static let smallChrome: CGFloat = 16

    /// フォントと余白を差し替えられるようにしてあるのは、小さいサイズのボタン
    /// (メタデータ編集ウインドウの登録/削除ボタン)の列幅も同じ見積もりで求めるため。
    static func equalWidth(
        for labels: [String],
        minWidth: CGFloat = 120,
        font: NSFont = .systemFont(ofSize: NSFont.systemFontSize),
        chrome: CGFloat = MetadataButtonWidthEstimator.chrome
    ) -> CGFloat {
        max(minWidth, (labels.widest(in: font) + chrome).rounded(.up))
    }
}

/// シートの最下段の、閉じるだけの 1 つのボタン(「OK」「完了」)。揃える相手はいないので、2 文字だけの小さすぎるボタンにしない
/// 下限の幅だけを `SheetButtons` と同じくラベルに与える。Return のほか Esc でも閉じる(ダイアログの作法 ―― docs/09)。
struct SheetCloseButton: View {
    var title: String.LocalizationValue = "OK"
    /// Esc を受けるか(本を足している途中など、キーで閉じさせない間は false)。
    var acceptsEscape = true
    let action: () -> Void
    @Environment(\.locale) private var locale

    var body: some View {
        let title = locale.text(title)
        Button(action: action) {
            Text(verbatim: title).frame(width: MetadataButtonWidthEstimator.equalWidth(for: [title], minWidth: 60, chrome: 0))
        }
        .keyboardShortcut(.defaultAction)
        .background {
            Button("", action: action)
                .keyboardShortcut(.cancelAction)
                .disabled(!acceptsEscape)
                .hidden()
                .accessibilityHidden(true)
        }
    }
}

/// シートの最下段の、取り消しと確定のボタン。幅は長い方の文言に揃える。
///
/// **幅はボタンではなくラベルに与える。** `Button(...).frame(width:)`では、与えた幅は
/// レイアウト上の枠にしか効かず、実際に描かれるベゼルは文字列の長さのまま枠の中央に
/// 置かれる(実測)。ラベル側を同じ幅にすれば、ベゼルもその幅+左右のインセットで揃う。余白(chrome)を0にしているのはそのため。
///
/// Esc は明示して割り当てる(2026-09-27、監査 38)。シートの中の `role: .cancel` だけでは割り当たらない(アラートと違う)。
/// 消す・外す確定(`isDestructive`)は Return では押せない。
struct SheetButtons: View {
    var cancel: String.LocalizationValue = "Cancel"
    let confirm: String.LocalizationValue
    var isDestructive = false
    var isDisabled = false
    var minWidth: CGFloat = 60
    let onCancel: () -> Void
    let onConfirm: () -> Void
    @Environment(\.locale) private var locale

    var body: some View {
        let titles = [locale.text(cancel), locale.text(confirm)]
        let width = MetadataButtonWidthEstimator.equalWidth(for: titles, minWidth: minWidth, chrome: 0)
        HStack(spacing: 12) {
            Spacer(minLength: 0)
            Button(role: .cancel, action: onCancel) { Text(verbatim: titles[0]).frame(width: width) }
                .keyboardShortcut(.cancelAction)
            Button(role: isDestructive ? .destructive : nil, action: onConfirm) { Text(verbatim: titles[1]).frame(width: width) }
                .keyboardShortcut(isDestructive ? nil : .defaultAction)
                .disabled(isDisabled)
        }
    }
}
