import AppKit
import SwiftUI

/// 設計コンセプト9節: bookID(拡張子を含むフルパス)から導出する、ファイル形式を示す小さな
/// バッジ。フォルダ(拡張子なし)は「フォルダ」、それ以外は拡張子を大文字にしたラベル
/// (CBZ/EPUB/ZIP/RAR/CBR/7Z/CB7)。
///
/// EPUB書き出し機能(7節)により、同じ作品のcbz版とepub版が両方存在する(別々のbookIDとして、
/// ブックマーク・レイアウトにそれぞれ登録されうる)ケースが増える。
/// BookmarkBookGroup.displayNameなどは拡張子を除いた名前を保持・
/// 表示しており、同名のcbz/epubが並ぶと区別が付かないため、「ブックマーク・レイアウトの編集」
/// ウインドウ(4節)・EPUB出力ウインドウ(7節)の一覧行で、タイトルと並べてこれを表示する。
struct FormatBadgeView: View {
    let bookID: String

    @Environment(\.locale) private var locale

    var body: some View {
        Text(verbatim: Self.label(bookID: bookID, locale: locale))
        .font(.caption2)
        .fontWeight(.semibold)
        // 狭い一覧では名前の方を省く(「StackNest」が「S」に折り返した。2026-12-30 実測)。
        .fixedSize()
        .padding(.horizontal, Self.horizontalPadding)
        .padding(.vertical, 1)
        .background(Color.secondary.opacity(0.15))
        .foregroundStyle(.secondary)
        .clipShape(Capsule())
    }

    /// ファイルを指さない鍵の本(StackNest から渡された本)は形式が分からないので、渡したアプリの名前(2026-12-30、利用者の要望。履歴に
    /// 載るようになり、同じ題名のファイルの本と見分けられなかった。以前は何も出さなかった)。
    /// 書庫・PDF・EPUB・画像の拡張子だけ(フォルダの名前の「.3」を形式と取り違えない。BookFileName)。拡張子の無い本はフォルダ。
    private static func label(bookID: String, locale: Locale) -> String {
        guard PlaceKey.pointsToFile(bookID) else { return StackNestText.senderName }
        let pathExtension = BookFileName.bookExtension(forBookID: bookID)
        return pathExtension.isEmpty ? locale.text("Folder") : pathExtension.uppercased()
    }

    private static let horizontalPadding: CGFloat = 5

    /// このバッジが実際に占めるおおよその幅。
    ///
    /// ファイル名とこのバッジを横に並べた行の幅を実測から決めたい箇所(ウェルカム画面の
    /// 「最近開いたファイル」の列幅。WelcomeQuickOpenWidth参照)で使う。
    /// バッジの文字列は形式ごとに長さが違う(「7Z」と「EPUB」と「フォルダ」)ため、
    /// 一律の固定値ではなく実際に表示する文字列を測る。
    ///
    /// - Parameter locale: 「フォルダ」の訳語を引くロケール。アプリ内の表示言語設定は
    ///   OSのロケールとは独立しているため(.claude/rules/concurrency-io-sandbox-localization.md 参照)、呼び出し側が
    ///   @Environment(\.locale)を渡すこと。
    static func estimatedWidth(bookID: String, locale: Locale) -> CGFloat {
        let font = NSFont.systemFont(
            ofSize: NSFont.preferredFont(forTextStyle: .caption2).pointSize, weight: .semibold
        )
        // 2 は、カプセルの丸みでテキストの端が詰まって見えないようにするためのわずかな余裕。
        return label(bookID: bookID, locale: locale).width(in: font) + horizontalPadding * 2 + 2
    }

    /// NSMenuItem/プレーンテキストのButtonタイトルなど、このView自体を埋め込めない場所
    /// (AppKitネイティブのメニュー項目はカスタムViewを表示できない)向けの、拡張子付き
    /// ファイル名のプレーンテキスト版。
    ///
    /// ユーザー要望: 「ファイル名 (CBZ)」のように括弧書きで拡張子を添えるより、素直に
    /// 「ファイル名.cbz」と拡張子付きのファイル名として表示したほうが分かりやすい。
    /// 以前は" (CBZ)"のような大文字の括弧書きサフィックスを末尾に付けていたが、実際の
    /// ファイル名の見た目に近い「baseName.拡張子」(拡張子は小文字)の形に変更する。
    /// 「Folder」は元々拡張子が無く区別の必要が無いためbaseNameをそのまま返す
    /// (メニュー項目・ウインドウのタイトルなど、文字だけでタイトルを表示する箇所で使う)。
    /// ファイルを指さない鍵の本(StackNest から渡された本)は、バッジと同じく渡したアプリの名前を、ウインドウのタイトルと同じ
    /// 「(StackNest) 題名」の形で付ける(2026-12-30)。
    static func plainTextTitle(baseName: String, bookID: String, locale: Locale) -> String {
        guard PlaceKey.pointsToFile(bookID) else { return locale.text("(%@) %@", StackNestText.senderName, baseName) }
        let pathExtension = BookFileName.bookExtension(forBookID: bookID)
        guard !pathExtension.isEmpty else { return baseName }
        return "\(baseName).\(pathExtension.lowercased())"
    }
}
