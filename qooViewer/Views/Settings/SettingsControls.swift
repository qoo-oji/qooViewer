import SwiftUI
import AppKit

/// 環境設定ウインドウの全画面で共有する行コンポーネント。
///
/// ■ これまでの問題
/// 各画面が `Form` + `.formStyle(.grouped)` に `Picker("長い説明文", selection:)` や
/// `Toggle("長い説明文", isOn:)` を直接置いていたため、以下の2点が同時に起きていた。
///
/// 1. ラベルが折り返す
///    grouped Formの1行は「左=ラベル / 右=コントロール」の2カラムで、幅が足りないと
///    **左のラベルが優先的に折り返す**。ラベルが文章(「以前開いたことのある本を再度開いたとき」)
///    なので、480ptの幅ではほぼ必ず2行になっていた。
///
/// 2. ドロップダウンだと分からない
///    左が折り返して縦に伸びるぶん、右のポップアップは最小幅まで潰れ、
///    「値のテキスト」と「シェブロン」が横に大きく離れる。人はこの2つが近接して初めて
///    1つのコントロールとして認識するので、離れた瞬間に「ただの説明文と飾り」に見える。
///    つまり折り返しと境界の不明瞭さは別々の問題ではなく、**同じ原因の表と裏**。
///
/// ■ ここでの解決方針
/// - ラベルは**短い語句**にする(長い文章はSectionヘッダとホバーの吹き出しに逃がす)
/// - ポップアップには**背景と境界線を自分で描いて**境界をはっきりさせる
///   (`SettingsPopUp` 参照。AppKitのセマンティックカラーを使うので、
///    ダークモードでは行の中でいちばん明るい要素になる)
/// - ポップアップの幅は内容幅に固定し、値とシェブロンを密着させる
/// - それでも幅が足りない言語・ウインドウ幅では `ViewThatFits` が
///   「ラベル上 / コントロール下(全幅)」の縦積みへ自動で切り替える(折り返しは起こさない)
///
/// ■ 説明文を常時表示するのをやめた(重要な方針転換)
/// 以前は「ラベルは短い名詞句にして、説明は行の下の caption に常時出す」という方針だった。
/// その結果ほぼすべての行が「項目名 / コントロール / 説明文」の3要素になり、
/// **画面が説明文で埋まって認知コストが高い**という指摘を受けた(ユーザーからの指摘)。
/// 1行ぶんの情報を読むのに必ず2行読まされるうえ、目的の項目を探すときには
/// 説明文がすべて雑音になる。
///
/// そこで優先順位を次のように決め直した。
///   1. **項目名に吸収できる説明は、項目名を伸ばして消す**
///      「前回の本を開く」+「前回終了したときに読んでいた本を開き直します」ではなく、
///      「前回読んでいた本を開き直す」の1行にする。ラベルが多少長くなっても、
///      読む量は半分以下になり、走査もしやすい。
///      (`SettingRow` は幅が足りなければ自動で段替えするので、多少の長さは吸収できる)
///   2. **吸収できないものだけホバーの吹き出しへ**(`help:`)
///      閾値の定義や、副作用・例外の注意書きなど、項目名に入れると長すぎるもの。
///      補足があることは項目名の右のⓘで示す。
///   3. **Pickerの選択肢に説明は付けない**
///      以前は選択肢ごとに1文の説明(`detailKey`)を持たせ、選ばれている項目のぶんを
///      行の下に出していた。整理にあたって一度これをメニューの中へ移したが、
///      最終的に説明そのものを廃止した。このアプリを使う人には選択肢名だけで十分であり、
///      説明が要るということは選択肢名のほうが悪い、という判断(ユーザーの指示)。
///      `SettingsOption` から `detailKey` ごと削除してある。
///
/// したがって新しい行を足すときは、**まず項目名だけで済ませられないかを試すこと**。
/// `help:` は最後の手段であって、既定の置き場所ではない。
///
/// ■ 2文以上の説明は、日本語だけ文ごとに改行を入れる(`Localizable.xcstrings` 側)
/// 英語は語のあいだで折り返せるので、放っておいても行末が語の切れ目になる。
/// 日本語にはその手がかりが無く、macOSのテキスト描画は**語の途中でも平気で折り返す**。
/// 実機では「開いている本1冊あたりの上限で / す。」「ファイルその / もの」
/// 「にだけ使ってください。す / べてを削除して」のように、
/// 文末や単語が真っ二つになっていた(スクリーンショットで確認)。
///
/// そこで、2文以上ある説明文の**日本語訳にだけ**、文の切れ目(「。」の後ろ)へ改行を入れてある。
/// 1文が1行から始まるので、上のような割れ方はしなくなる。改行位置は文の切れ目なので、
/// 環境設定ウインドウの幅を変えても、吹き出し(幅320pt固定)で見ても正しいままになる。
/// **読点(「、」)では改行しないこと。** 一度試したが、「ページ一覧で、」「オフにすると、」の
/// ような短い断片が1行を占めてしまい、かえって読みにくくなった。
///
/// 英語側には改行を入れない。語で折り返せるうえ、文ごとに改行すると右端が不揃いになるだけで
/// 得るものが無いため。

// MARK: - 項目名

/// 設定行の項目名。補足(`help`)があるときは末尾にⓘを添える。
/// ⓘにカーソルを合わせると吹き出しが、クリックするとポップオーバーが出る。
///
/// ■ なぜⓘを**ボタン**にしてあるのか(重要。素の記号に戻さないこと)
/// 最初は「押せない、印だけの記号」にして、当時の `.help()` を項目名とⓘを含む `HStack` 全体に付けていたが、
/// 実機で吹き出しが出なかったのでボタンにした(今のツールチップは `.toolTip`。`ToolTip.swift`)。
///
/// ボタンなら、押したときの動作も与えられる。押すと同じ文がポップオーバーで開く。
/// ホバーで読めるものをクリックでも読めるようにするのは重複ではなく、
/// 「カーソルを止めて1〜2秒待つ」という操作を知らない/できない人への経路になる
/// (トラックパッドの操作中や、拡大表示を使っている場合など)。
///
/// ■ ⓘを出す条件
/// `help` があるときだけ。無い行に空の場所を確保して縦位置を揃える、といったことはしない。
/// ⓘが並んでいるかどうか自体が「補足のある行はどれか」の一覧になるほうが役に立つ。
struct SettingsRowLabel: View {
    let title: LocalizedStringKey
    let help: String.LocalizationValue?
    /// 項目名を1行に保つか。横並びの行(`SettingRow`)では1行を保ち、
    /// 幅が足りなければ呼び出し側の `ViewThatFits` が段替えする。
    /// トグルのように右のコントロールが固定幅の行では、折り返しを許す。
    var allowsWrapping: Bool = false

    /// 行が `.disabled(...)` になっているか。SwiftUIはコントロール(トグル・スライダー・
    /// ⓘのボタン)を自分で薄くしてくれるが、**素の `Text` には何もしない**ため、項目名だけが
    /// 濃いまま取り残される(実機で確認)。macOSのシステム設定では無効な行は行ぜんたいが
    /// 薄くなり、そうでないと「押せないのは右のコントロールだけ」に見えてしまうので、
    /// ここで項目名も一緒に沈める。
    ///
    /// **`Text` にだけ掛けること。** この `HStack` ごと薄くすると、ⓘのボタン(下で自分で薄くしている)に
    /// 二重にかかり、補足のある行だとほとんど見えなくなる。
    /// 濃さは `SettingsPopUp` の無効時と同じ値にしてあり、行の中で見え方が揃う。
    ///
    /// **ⓘは行が無効でも押せる**(2026-10-04 のレビューの R8b-4)。淡色の行の補足は「なぜ淡色か」の説明であることが多い
    /// (「前回読んでいた本を開き直す」「表示中のサムネイルの拡大画像を先に用意」)のに、`.disabled` が行全体に掛かると
    /// ⓘのボタンも無効になり、クリックのポップオーバーで読めなかった。`.disabled(false)` は外側の `.disabled(true)` を
    /// 打ち消さない(SwiftUI の決まり)ので、ⓘにだけ `isEnabled` の環境を戻し、見た目は行に合わせて自分で薄くする。
    /// 実機ではまだ確かめていない(吹き出しとポップオーバーが淡色の行で出ること)。
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.locale) private var locale

    @State private var isShowingHelp = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(title)
                .lineLimit(allowsWrapping ? nil : 1)
                .fixedSize(horizontal: false, vertical: allowsWrapping)
                .opacity(isEnabled ? 1 : 0.4)

            if let help {
                IconOnlyButton(systemImage: "info.circle", help: help, name: "More Information") { isShowingHelp = true } icon: {
                    // 最初は .caption + .tertiary にしていたが、暗い下地でほとんど見えず、
                    // 「補足がある行」に気づけなかった(ユーザーからの指摘)。
                    // .tertiary は本来「あってもなくてもよい装飾」の濃さで、
                    // このⓘのように**気づかれなければ意味が無い**印には弱すぎる。
                    // 項目名(13pt)より少し小さい12ptに留めつつ、濃さは .secondary まで上げてある。
                    $0.font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                // 行が無効でも押せるように(上の `isEnabled` のコメント)。薄さは無効なボタンの見た目に合わせる。
                .opacity(isEnabled ? 1 : 0.5)
                .environment(\.isEnabled, true)
                .popover(isPresented: $isShowingHelp, arrowEdge: .bottom) {
                    // ■ 幅は `maxWidth` ではなく固定の `width` にしてある(重要)
                    // 以前は `.frame(maxWidth: 320)` だった。macOS 26 では問題なかったが、
                    // macOS 15 (Sequoia) で「ポップオーバーの窓だけが縦に異常に伸び、本文が
                    // 下端に張り付いて上が巨大な空白になる」という報告があった(ユーザー報告。
                    // こちらの26環境では再現せず)。本文の大きさは正しく、窓の高さだけが
                    // 外れているので、SwiftUIの中身ではなく NSPopover に渡る contentSize の
                    // 高さが誤っている形。`maxWidth` だけだと幅が「提案待ち」のまま高さを
                    // 測ることになり、提案が無い段階で測られると高さが定まらない。
                    // 幅を固定すれば折り返し位置が決まり高さが一意になるので、どのOSでも
                    // 同じ大きさに落ち着く。短い補足でも幅320ptの箱になるが、それは許容する。
                    Text(verbatim: locale.text(help))
                        .font(.subheadline)
                        .multilineTextAlignment(.leading)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: 320, alignment: .leading)
                        .padding(12)
                }
            }
        }
    }
}

// MARK: - 汎用の1行

/// 設定1行の共通レイアウト。項目名 + コントロール(+ ホバーで出る補足)。
///
/// 幅が足りる間は「左ラベル / 右コントロール」、足りなくなると自動的に
/// 「上ラベル / 下コントロール」へ切り替わる。どちらの場合もラベルは1行を保つ。
struct SettingRow<Control: View>: View {
    private let title: LocalizedStringKey
    private let help: String.LocalizationValue?
    private let control: Control

    /// - Parameters:
    ///   - title: 項目名。**まずこれだけで意味が通るか試すこと**(ファイル冒頭の方針を参照)。
    ///   - help: 項目名に入れると長すぎる補足。ホバーの吹き出しで出る。
    init(
        _ title: LocalizedStringKey,
        help: String.LocalizationValue? = nil,
        @ViewBuilder control: () -> Control
    ) {
        self.title = title
        self.help = help
        self.control = control()
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            // 通常: 左ラベル / 右コントロール(macOS標準の見た目)
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                label
                Spacer(minLength: 12)
                control
            }
            // 幅が足りないとき: 上ラベル / 下コントロール(折り返しではなく段替え)
            VStack(alignment: .leading, spacing: 6) {
                label
                control
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, 2)
    }

    private var label: some View {
        SettingsRowLabel(title: title, help: help)
            .layoutPriority(1)
    }
}

// MARK: - ポップアップ本体

/// 設定用ポップアップの見た目そのもの。
///
/// ■ なぜ `Picker(.menu)` をそのまま使わないのか
/// `.formStyle(.grouped)` の中では、`Picker` は macOS のシステム設定に合わせて
/// **ベゼルのない平坦な見た目**で描かれる。値のテキストとシェブロンが置いてあるだけなので、
/// 周囲の説明文と地続きに見えてしまい、押せる要素だと気づきにくい。
///
/// ■ システムのボタンスタイルには任せられない
/// 最初は `Menu` + `.menuStyle(.button)` + `.buttonStyle(.bordered)` で
/// macOS標準のプッシュボタンのベゼルを借りようとしたが、**grouped Formは行の中の
/// ボタンスタイルを自前のもので上書きしてしまい**、結局インジケータだけが描かれて
/// 見た目はほとんど変わらなかった(実機で確認済み)。
///
/// ■ したがって chrome は自分で描く
/// `.menuStyle(.borderlessButton)` でシステムの装飾を完全に外し、背景と境界線を明示的に重ねる。
///
/// ■ 面の色は「白を薄く重ねる」(重要)
/// 最初は `NSColor.controlColor` を使ったが、「リセット」画面のボタンより明らかに明るくなった
/// (実機で確認済み)。あちらも同じセクションカードの上に載っているので、下地の違いではなく
/// 単に `controlColor` のほうが濃い、というだけだった。
///
/// macOSのボタンのベゼルは「下地の上にごく薄い白を重ねたもの」に近い。そこで同じ考え方で塗る。
/// - ダークモード … カードの上に**ごく薄い白**。カードよりわずかに明るくなり、ボタンと揃う
/// - ライトモード … 白。カード自体がほぼ白なので、実際に見えるのは境界線だけになる
///   (「枠線のみ」の見た目。これも標準ボタンと同じ振る舞い)
///
/// 濃さの数値は下の `faceOpacity` 1箇所だけ。ボタンとの見え方がずれたらここを触れば
/// 全画面のポップアップに一度に反映される。
/// 境界線は `NSColor.separatorColor` に任せてあり、こちらは両モードとも自動で適切な濃さになる。
///
/// ■ クリック領域と枠が一致するようにしてある
/// 余白は `Menu` の外側ではなく**ラベルの内側**に入れてある。`.borderlessButton` では
/// ラベル全体がボタンの当たり判定になるため、こうすることで
/// 「枠線の内側はどこを押しても開く」状態になる(枠だけ描いて外側に余白を付けると、
/// 枠の縁が反応しない不感帯になってしまう)。
///
/// ■ 中身は `Picker(.inline)`
/// メニューの中身を素の `Button` で並べるとチェックマークが出ず、いまどれが選ばれているのか
/// メニューを開いても分からない。`Picker` を `.inline` スタイルでメニューに入れると、
/// 選択中の項目にシステム標準のチェックマークが付く。
private struct SettingsPopUp<Options: View, Label: View>: View {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme

    let width: CGFloat?
    @ViewBuilder let options: () -> Options
    @ViewBuilder let label: () -> Label

    private let cornerRadius: CGFloat = 6

    /// 下地に重ねる白の濃さ。「リセット」画面のボタンと同じ明るさになるよう合わせてある。
    /// ポップアップの明るさを調整したいときは、この2つの値だけを触ればよい。
    private var faceOpacity: Double {
        colorScheme == .dark ? 0.07 : 0.85
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    var body: some View {
        // macOS 26以降は、grouped Formの中でも標準のメニューボタンにベゼル(シェブロンの丸い
        // 台座)が付くようになった(検証アプリで実測)。押せることがシステム標準の描画で伝わる
        // ため、自前の枠は不要になる。macOS 15では従来どおり自前で描く(下のcustomDrawnの
        // コメント参照。当時はベゼルが無く、値の文字とシェブロンが説明文と地続きに見えていた)。
        if #available(macOS 26.0, *) {
            standardPopUp
        } else {
            customDrawnPopUp
        }
    }

    /// macOS 26以降。システムのメニューボタンの見た目をそのまま使う。
    @available(macOS 26.0, *)
    private var standardPopUp: some View {
        Menu {
            options()
        } label: {
            label()
        }
        .menuStyle(.button)
        .modifier(PopUpWidth(width: width))
    }

    /// macOS 15向け。背景と境界線を自前で描く(このファイル上部のコメント参照)。
    private var customDrawnPopUp: some View {
        Menu {
            options()
        } label: {
            HStack(spacing: 6) {
                label()
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.leading, 9)
            .padding(.trailing, 7)
            .padding(.vertical, 4)
            // 文字のない余白部分を押しても開くようにする。
            .contentShape(shape)
        }
        .menuStyle(.borderlessButton)
        // 自前のシェブロンを置いているので、システム側のインジケータは消す。
        .menuIndicator(.hidden)
        .modifier(PopUpWidth(width: width))
        .background(shape.fill(Color.white.opacity(faceOpacity)))
        .overlay(shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
        // 無効時はベゼルごと沈ませる(ラベルだけが薄くなって枠が濃いまま残るのを避ける)。
        .opacity(isEnabled ? 1 : 0.4)
    }
}

/// 固定幅が指定されていればその幅、なければ内容幅(`fixedSize`)にする。
///
/// ■ 固定幅は**右寄せ**で置く(2026-09-14、ユーザー報告)
/// macOS 26 の `.menuStyle(.button)` は、枠を広げてもボタン自体は内容の幅のままで、既定の `alignment`(中央)だと
/// 220pt の枠の真ん中に置かれた ―― 環境設定「ファイルブラウザ」の「よく使う項目」だけが、上の行(内容幅で右端に付く)
/// より左へずれて見えた(検証アプリで実測)。右寄せにすると右端がほかの行と揃い、長い名前は枠の幅で切れる。
/// macOS 15 の自前の描画はラベルが枠いっぱいに広がるので、寄せ方は見た目に影響しない。
private struct PopUpWidth: ViewModifier {
    let width: CGFloat?

    func body(content: Content) -> some View {
        if let width {
            content.frame(width: width, alignment: .trailing)
        } else {
            content.fixedSize()
        }
    }
}

// MARK: - ポップアップ行

/// `SettingsOption` に適合したenumを選ばせるポップアップ行。
///
/// 閉じた状態にもメニューの中にも出るのは `shortTitleKey`(短い名前)だけ。
/// 選択肢ごとの説明は持たない(ファイル冒頭の方針3を参照)。
///
/// ■ メニュー項目に副題を出すのは断念した経緯(再挑戦する人向け)
/// 一時期、選択肢の説明をメニュー項目の副題(`NSMenuItem.subtitle`)として出そうとした。
/// SwiftUIには「`Button` のラベルに `Text` を2つ並べると、1つ目が題・2つ目が副題になる」
/// という橋渡しがあり、`Picker` の中でも `.tag` による選択反映と併用できる。
/// **しかし実機では、同じ書き方をした4つの選択肢のうち1つにしか副題が描かれず、
/// しかもその1つも文末が欠けた**(条件分岐の有無に関わらず再現。macOS 26で確認)。
/// この橋渡しはAppleも「発見的で、構成によって結果が変わる」と認めている挙動なので、
/// 見た目が安定しないまま使うことはできない。
/// 結果としてこの機能自体が不要と判断されたため追わなかったが、将来また副題を出したくなったら、
/// ここは**素直にAppKitでNSMenuを組む**べきところで、SwiftUIのTextの並べ方で粘る場所ではない。
struct SettingsPicker<Value: SettingsOption>: View {
    private let title: LocalizedStringKey
    private let help: String.LocalizationValue?
    @Binding private var selection: Value
    /// いちばん長い選択肢の幅(`widthProbe`が測る)。選ぶたびにボタンの幅が動かないように使う。
    @State private var widestTitleWidth: CGFloat?
    /// 並べる選択肢(既定はすべて)。いまの状態では選べない選択肢を外すのに使う(2026-09-24、「形の合わせ方」の
    /// 「向きで切り替える」は正方形の枠では選べない)。**外した値が選ばれたままにならないよう、呼び出し側が値を直す。**
    private let isOptionShown: (Value) -> Bool

    /// - Parameters:
    ///   - title: 項目名(例: 「開始ページ」)。
    ///   - help: 補足。ホバーの吹き出しで出る。
    ///   - isOptionShown: 並べる選択肢(既定はすべて)。
    init(
        _ title: LocalizedStringKey,
        selection: Binding<Value>,
        help: String.LocalizationValue? = nil,
        isOptionShown: @escaping (Value) -> Bool = { _ in true }
    ) {
        self.title = title
        self._selection = selection
        self.help = help
        self.isOptionShown = isOptionShown
    }

    var body: some View {
        // macOS 15 では選ぶたびにボタンの幅が動かないよう、いちばん長い選択肢の幅を下限にしておく
        // (NSPopUpButtonと同じ振る舞い。幅を測るのはwidthProbe)。26 以降は下限を付けない
        // (理由は reservesWidestTitleWidth のコメント)。
        SettingsPickerRow(
            title, selection: $selection, currentTitle: selection.shortTitleKey, help: help,
            titleWidth: .atLeast(reservesWidestTitleWidth ? widestTitleWidth : nil)
        ) {
            ForEach(Array(Value.allCases).filter(isOptionShown)) { option in
                Text(option.shortTitleKey).tag(option)
            }
        }
        .background(alignment: .topLeading) {
            if reservesWidestTitleWidth { widthProbe }
        }
    }

    /// ボタンの幅をいちばん長い選択肢に揃えるか。macOS 15(自前で枠を描く経路)だけ揃える。
    ///
    /// ■ macOS 26 以降で揃えない理由(2026-09-18、利用者からの報告)
    /// Xcode 27(macOS 27 SDK)で組んで macOS 27 で走らせると、`Menu`はラベルのビューを**そのまま**描くように
    /// なった(widthProbeのコメントにあるリリースノートの "better label customization")。すると26では無視されて
    /// いた`minWidth`が効き、ボタンがいちばん長い選択肢の幅になって、**短い選択肢の文字がその枠の左端へ寄る** ――
    /// 右端に付いたシェブロンとの間が大きく空き、行の右端に揃ったほかのコントロールより文字だけ左へずれて見えた。
    /// システム設定のポップアップは選択中の文字の幅に合わせて伸び縮みし、右端で揃う。26 では下限がそもそも
    /// 効いていなかった(下の実測)ので、26 以降は下限を付けずに内容幅へ任せるのが、見た目も振る舞いも純正と揃う。
    private var reservesWidestTitleWidth: Bool {
        if #available(macOS 26.0, *) { false } else { true }
    }

    /// いちばん長い選択肢の幅を測るだけの、見えないビュー。
    ///
    /// ■ なぜ`Menu`のラベルの中で幅を確保しないのか(2026-09-16、利用者からの報告)
    /// 以前はラベルの中で全選択肢の`Text`を`ZStack`で重ね、選択中のもの以外を`.hidden()`にして
    /// いちばん長い項目の幅を確保していた。ところが **macOS 27 で、閉じたボタンに常に「先頭の選択肢」の
    /// 名前が出る**ようになった ―― 設定そのものは変わる(背景色なら実際の背景は変わる)ので、
    /// **見た目だけが嘘をつく**という分かりにくい壊れ方をする。
    ///
    /// 原因はアプリではなくOS側で、macOS 27 のリリースノートに
    /// "Bordered `Menu` and `Picker` buttons now support better label customization and no longer use
    /// `NSPopUpButton` in their implementation." とある。壊れるのは
    /// **macOS 26 SDK で組んだアプリが macOS 27 で走るときの旧経路**だけで、Xcode 27(macOS 27 SDK)で
    /// 組み直せば直る(報告者が実測)。旧経路はラベルのビューをそのまま描かず、**先頭の`Text`を題として
    /// 抜き出す**ため、`.hidden()`が失われて先頭の選択肢が出ていた(SwiftUIがメニューの`Text`を
    /// 題・副題へ写す既知の平坦化規則と同じ形。`Text`が1つだけの`SettingsPickerRow`は無事だった)。
    ///
    /// 組むSDKで直るとはいえ、**ラベルに`Text`を2つ以上置かない**作りにしておけば、この手の
    /// 「ラベルから文字列を抜き出す」経路に振り回されない。そこで幅の確保だけを`Menu`の**外**(背景)へ
    /// 追い出してある ―― 背景はラベルではないので抜き出しの対象にならず、レイアウトの大きさにも
    /// 影響しない。`.fixedSize()`で親の提案を無視させ、理想の幅(=いちばん長い選択肢の幅)を測る。
    ///
    /// ■ ただし macOS 26 では幅の確保そのものが効かない(2026-09-16、実測)
    /// `Menu`は**ラベルに付けた幅指定を無視して中身の幅で描く**。最小の再現アプリで測ると、
    /// いちばん長い選択肢が133ptあるのにボタンは80pt(`.button`)/39pt(`.borderlessButton`)だった。
    /// 実アプリの「背景色」でも、選ぶ項目に応じて60〜120ptの間で動く ―― これは**この変更の前から
    /// 同じ**で(旧実装と新実装で同じ値を測った)、以前のZStackによる確保も26では効いていなかった。
    /// それでもこの測定を残してあるのは、自前で枠を描く macOS 15 の経路では効く可能性があり、
    /// 効かないOSでも害が無いため。「幅が動く」ことを直しにいくなら、ここではなく
    /// `SettingsPopUp`(`PopUpWidth`)側で固定幅を渡す話になる。
    private var widthProbe: some View {
        ZStack(alignment: .leading) {
            ForEach(Array(Value.allCases)) { option in
                Text(option.shortTitleKey)
                    .lineLimit(1)
            }
        }
        .fixedSize()
        .hidden()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            // 表示言語を切り替えると選択肢の文字列ごと変わるので、測り直しに追従する。
            widestTitleWidth = width
        }
    }
}

/// `SettingsOption` に適合していない値を選ばせるためのポップアップ行。
///
/// 選択肢が実行時に決まる場合(キー・マウス設定の操作一覧)や、`Optional` を扱う場合など、
/// `SettingsPicker` の型制約に収まらないケース用。見た目と余白は `SettingsPicker` と揃う。
///
/// `SettingsPicker` と違って選択肢を型から列挙できないため、閉じた状態に出す文字列は
/// `currentTitle` で明示的に渡す。
///
/// - Note: `controlWidth` を指定しないとポップアップは内容幅になる。
///   選択肢が数十個あって長い文字列を含むとき(操作一覧など)は内容幅が過大になるため、
///   固定幅を渡してコントロールの境界を一定に保つこと。
struct SettingsPickerRow<Selection: Hashable, Options: View>: View {
    private let title: LocalizedStringKey
    private let currentTitle: LocalizedStringKey
    private let help: String.LocalizationValue?
    private let controlWidth: CGFloat?
    private let titleWidth: TitleWidth
    @Binding private var selection: Selection
    private let options: Options

    /// 閉じた状態の文字に取る幅。
    enum TitleWidth {
        /// ボタンいっぱい。
        case filling
        /// 文字の幅(下限つき。`SettingsPicker`)。
        case atLeast(CGFloat?)
    }

    init(
        _ title: LocalizedStringKey,
        selection: Binding<Selection>,
        currentTitle: LocalizedStringKey,
        help: String.LocalizationValue? = nil,
        controlWidth: CGFloat? = nil,
        titleWidth: TitleWidth = .filling,
        @ViewBuilder options: () -> Options
    ) {
        self.title = title
        self._selection = selection
        self.currentTitle = currentTitle
        self.help = help
        self.controlWidth = controlWidth
        self.titleWidth = titleWidth
        self.options = options()
    }

    var body: some View {
        SettingRow(title, help: help) {
            SettingsPopUp(width: controlWidth) {
                Picker(selection: $selection) {
                    options
                } label: {
                    EmptyView()
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                // **ラベルに置く`Text`は1つだけ**(理由は`SettingsPicker.widthProbe`のコメント)。
                let text = Text(currentTitle).lineLimit(1).truncationMode(.tail)
                switch titleWidth {
                case .filling: text.frame(maxWidth: .infinity, alignment: .leading)
                case .atLeast(let width): text.frame(minWidth: width, alignment: .leading)
                }
            }
            .accessibilityLabel(Text(title))
            .accessibilityValue(Text(currentTitle))
        }
    }
}

// MARK: - トグル

/// オン/オフ行。スイッチは幅が変わらないので常に右端固定で、ラベル側が幅を譲る。
///
/// スイッチの幅が固定で段替えの必要が無いぶん、ここのラベルは他の行より長くできる。
/// 「何がオンになるのか」が1行で言い切れるなら、`help` を使わずラベルに書いてしまうこと
/// (ファイル冒頭の方針を参照)。長くなれば折り返して縦に伸びるだけで、レイアウトは崩れない。
struct SettingsToggle: View {
    private let title: LocalizedStringKey
    private let help: String.LocalizationValue?
    @Binding private var isOn: Bool

    init(_ title: LocalizedStringKey, isOn: Binding<Bool>, help: String.LocalizationValue? = nil) {
        self.title = title
        self._isOn = isOn
        self.help = help
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            SettingsRowLabel(title: title, help: help, allowsWrapping: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            Toggle(isOn: $isOn) { EmptyView() }
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityLabel(Text(title))
        }
        .padding(.vertical, 2)
    }
}

// MARK: - スライダー

/// 数値スライダー行。
///
/// これまでは `Text("Interval: ") + Text("\(Int(v))") + Text(" sec")` のように
/// 文字列連結でラベルを組み立てていたが、これは
/// (a) 語順が固定されるためローカライズに弱く、
/// (b) ラベルと現在値が混ざって走査しづらい。
/// ここでは「左=項目名 / 右=現在値」に分け、値は等幅数字にして
/// ドラッグ中に桁数で行がガタつかないようにしている。
struct SettingsSlider: View {
    private let title: LocalizedStringKey
    private let help: String.LocalizationValue?
    @Binding private var value: Double
    private let range: ClosedRange<Double>
    private let step: Double
    private let sliderStep: Double
    private let showsStepper: Bool
    private let commitsOnRelease: Bool
    private let format: (Double) -> String
    /// `commitsOnRelease`のとき、ドラッグの途中の値(離すまで`value`へ書かない)。
    @State private var draft: Double?

    /// - Parameters:
    ///   - step: 値の刻み。ステッパー(⬆⬇)はこの刻みで動く。
    ///   - unit: 値の後ろに付ける単位。値は整数で出す(小数で出すなら`decimals`、ほかの書き方は`format`で渡す)。
    ///   - decimals: 小数の桁数。刻みが小数の設定で渡す。整数のときも「1.0」と書いて桁数を揃える
    ///     (ドラッグ中に小数点が出たり消えたりして行が揺れるのを防ぐ)。
    ///   - showsStepper: 現在値の右に⬆⬇のステッパーを添える。
    ///     刻みが細かい設定でだけ使うこと ―― スライダーの1ステップが1pt未満になると
    ///     ドラッグでは狙った値に止められなくなるため(スライダーの実効幅はおよそ300pt
    ///     しかないので、`(range幅 / step)`が300を超えたら添えると考えてよい)。
    ///     刻みが粗い設定にまで付けると、押す必要のないボタンが全画面に並ぶことになる。
    ///   - sliderStep: **スライダーをドラッグしたときだけ**の刻み。省略すると`step`と同じ。
    ///
    ///     ドラッグで狙えない細かさの刻み(スライダーの実効幅はおよそ300ptしかない)を
    ///     そのまま渡すと、つまみが値の間をさまよって狙った値に止められない。そういう設定では
    ///     こちらに止まりやすい粗さを渡し、細かい調整はステッパーへ任せる。
    ///
    ///     **目盛りの本数はここでは決まらない**。以前はSwiftUIの`Slider`が刻みの数だけ
    ///     目盛りを描いていたため、粗くする理由の半分は目盛りが潰れて1本の直線に見えることだった
    ///     (ユーザー報告: スライドショーの間隔。0.5〜30秒を0.1秒刻みにしていたため296本あった)。
    ///     いまは`TickMarkSlider`が刻みとは別に読み取れる本数を決めるので、
    ///     刻みを粗くするかどうかは「ドラッグで止まれるか」だけで判断してよい。
    ///   - commitsOnRelease: ドラッグの途中の値を`value`へ書かず、マウスを離したときに最後の値だけを書く
    ///     (2026-10-04 の監査 ST-6、決定 15(a))。下げると保存済みのデータをその場で取り消せない形で消す設定に使う
    ///     ―― 「保持する履歴の件数」を左端までドラッグして戻すと、通り過ぎた 10 件で履歴を切り詰めて保存していた。
    init(
        _ title: LocalizedStringKey,
        value: Binding<Double>,
        in range: ClosedRange<Double>,
        step: Double,
        help: String.LocalizationValue? = nil,
        showsStepper: Bool = false,
        sliderStep: Double? = nil,
        commitsOnRelease: Bool = false,
        unit: String = "",
        decimals: Int = 0,
        format: ((Double) -> String)? = nil
    ) {
        self.title = title
        self._value = value
        self.range = range
        self.step = step
        self.sliderStep = sliderStep ?? step
        self.help = help
        self.showsStepper = showsStepper
        self.commitsOnRelease = commitsOnRelease
        self.format = format ?? { (decimals == 0 ? "\(Int($0))" : String(format: "%.\(decimals)f", $0)) + unit }
    }

    /// 表示する値(ドラッグの途中ならその値)。
    private var shownValue: Double { draft ?? value }

    /// スライダーへ渡す値。`commitsOnRelease`なら途中の値は`draft`へ入れ、離したときに`value`へ移す。
    private var sliderValue: Binding<Double> {
        guard commitsOnRelease else { return $value }
        return Binding(get: { draft ?? value }, set: { draft = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                SettingsRowLabel(title: title, help: help, allowsWrapping: true)
                Spacer(minLength: 12)
                Text(format(shownValue))
                    .monospacedDigit()
                    .fontWeight(.semibold)
                if showsStepper {
                    // ラベルはすぐ左の現在値が担っているので、ステッパー自身は矢印だけにする。
                    // 範囲を`Slider`と同じ`range`で与えているため、端まで来た側は自動的に
                    // 押せなくなる(スライダーと食い違って範囲外の値を作ることはない)。
                    Stepper(value: $value, in: range, step: step) {
                        EmptyView()
                    }
                    .labelsHidden()
                    .accessibilityLabel(Text(title))
                    .accessibilityValue(Text(format(value)))
                }
            }

            // 両端の数値は「いまどのくらいの位置にいるのか」を読み取るための目盛りで、
            // 飾りではない。当初の .caption2 + .tertiary では暗い下地に埋もれて読めず、
            // .caption + .secondary へ上げてもまだ見づらいという再指摘を受けた。
            //
            // 色を薄くして順位を付けるのをやめ、**3つの数値すべてを地の文と同じ濃さで描く**。
            // 順位は色ではなく大きさと太さで示す ―― 現在値は本文サイズの太字、
            // 両端は一段小さい通常の太さ。薄い文字は「読めるが目立たない」ではなく
            // 単に「読めない」になりやすく、目盛りとしては役に立たない。
            //
            // `.foregroundStyle(.primary)` は**省略できない**。SwiftUIの`Slider`の
            // `minimumValueLabel`/`maximumValueLabel`に載せていた頃は`Slider`が独自の淡い色を
            // 当ててしまうのが理由だった(実機で確認済み。濃さを2度上げても直らなかった原因は
            // これ)。両端のラベルを自前のHStackへ移した今も、上の現在値と濃さを揃える意思表示
            // として残してある。
            HStack(spacing: 8) {
                Text(format(range.lowerBound))
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.primary)

                // 目盛りの本数は刻みとは別に決める(TickMarkSlider参照)。
                // SwiftUIの`Slider`は刻みの数だけ目盛りを描くため、細かい刻みの設定では
                // 目盛りが潰れて1本の直線に見えていた。
                TickMarkSlider(
                    value: sliderValue, in: range, step: sliderStep,
                    onEditingEnded: commitsOnRelease ? {
                        guard let pending = draft else { return }
                        draft = nil
                        if pending != value { value = pending }
                    } : nil
                )
                    .accessibilityLabel(Text(title))
                    .accessibilityValue(Text(format(shownValue)))

                Text(format(range.upperBound))
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.primary)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - 初期設定に戻す

/// 環境設定の各画面の末尾に置く「初期設定に戻す」セクション(ユーザー要望)。
///
/// ■ 文言は全画面で同じ「初期設定に戻す」に統一すること
/// 以前は画面ごとに違っていた(「Reset to Defaults」と「Reset This Mode to Defaults」)。
/// 同じ役割のボタンが画面によって別の名前で出てくると、押す前に「これは他と同じものか」を
/// 毎回考えることになる(ユーザーからの指摘)。**何が戻るのかの違いはラベルではなく
/// `help` で説明する** ―― 例えば「表示モード別の操作」は選択中の表示モードだけが対象で、
/// その但し書きはラベルに入れるには長すぎる。
///
/// ■ 置かない画面
/// 「フォルダのアクセス権」と「リセット」には置かない(ユーザーの指示)。前者はアクセス許可の
/// 一覧で、戻すべき「設定」を持たない。後者は画面そのものが削除操作の集まりで、
/// そこへ「初期設定に戻す」を足しても意味が重なるだけになる。
struct SettingsResetSection: View {
    /// 何が戻るのか(および何が戻らないのか)の説明。ラベルは全画面共通なので、
    /// 画面ごとの違いはここだけで表す。
    let help: String.LocalizationValue
    let action: () -> Void

    var body: some View {
        Section {
            Button("Reset to Defaults", role: .destructive, action: action)
                .toolTip(help)
        }
    }
}

// MARK: - 色見本

/// 色を1つ選ばせる行。項目名の右に現在の色の見本を置き、押すと色の指定ダイアログ
/// (`CustomColorPickerSheet`)を開く。
///
/// ■ なぜ`ColorPicker`(SwiftUI標準)を使わないのか
/// 標準のカラーウェルはmacOSのカラーパネルを開く。あれはアプリ全体で1枚しか無く、
/// 環境設定ウインドウより前面に居座るうえ、選んだ色は`Color`として返るため、
/// このアプリがUserDefaultsへ保存している形式(sRGBのRGB各8bit。RGBColorValue参照)へ
/// 落とすときに色空間の解釈がOS任せになる。既にパレット+RGB数値のダイアログを持っている
/// (背景色用に作った`CustomColorPickerSheet`)ので、色を選ぶ体験を1つに揃えている。
///
/// ■ ダイアログ自体はこの行が持たない
/// `.sheet`は行ではなく画面の土台側に付ける必要がある(Formのセクション内のViewに付けると、
/// スクロールによる行の再生成に表示状態が引きずられうる。RenderingSettingsView/
/// AppearanceSettingsViewの`.sheet`のコメント参照)。そのためこの行は「押された」ことを
/// `action`で伝えるだけにして、どのダイアログを開くかは画面側が決める。
///
/// ■ 「既定に戻す」は、未指定の状態を持つ設定にだけ付く(`reset`)
/// 色の設定はたいてい常に具体的な値を持つ(面に重ねる色・枠の色)ので、戻す先は画面末尾の
/// 「初期設定に戻す」だけでよい。「未指定 = 既定」を別の状態として持つ設定
/// (札の地の色。AppPreferences.collectionTileBackgroundColor参照)だけ、その1つを未指定へ
/// 戻す道がここに要る。**未指定のときは渡さない**(nil)ことで、押しても何も起きない
/// ボタンが並ばないようにする。
struct SettingsColorRow: View {
    private let title: LocalizedStringKey
    private let help: String.LocalizationValue?
    private let color: Color
    private let reset: (() -> Void)?
    private let action: () -> Void

    init(
        _ title: LocalizedStringKey,
        color: Color,
        help: String.LocalizationValue? = nil,
        reset: (() -> Void)? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.color = color
        self.help = help
        self.reset = reset
        self.action = action
    }

    /// 「未指定 = 既定」を持つ色の行。未指定のまま開いたときは`startingColor`から始める(既定の見た目に近い色。真っ黒から
    /// 始めると、少し変えたいだけの人が毎回遠回りになる)。
    init(
        _ title: LocalizedStringKey, color: Binding<RGBColorValue?>, shown: Color,
        startingColor: RGBColorValue = RGBColorValue(red: 128, green: 128, blue: 128),
        help: String.LocalizationValue, sheetTitle: LocalizedStringKey, picking: Binding<ColorPicking?>
    ) {
        self.init(title, color: shown, help: help, reset: color.wrappedValue == nil ? nil : { color.wrappedValue = nil }) {
            picking.wrappedValue = ColorPicking(titleKey: sheetTitle, initialColor: color.wrappedValue ?? startingColor) {
                color.wrappedValue = $0
            }
        }
    }

    var body: some View {
        SettingRow(title, help: help) {
            HStack(spacing: 8) {
                Button(action: action) {
                    HStack(spacing: 8) {
                        ColorSwatch(color: color, width: 36, height: 16)
                        Text("Change…")
                    }
                }
                .accessibilityLabel(Text(title))
                // 文字ではなくアイコンにする。「見本 + 変更… + 既定に戻す」を文字で並べると
                // 行が長くなり、幅の足りない環境設定ウインドウでSettingRowが段替えする。
                if let reset {
                    IconOnlyButton(systemImage: "arrow.counterclockwise", help: "Reset", action: reset)
                }
            }
        }
    }
}

// MARK: - フォルダの行

/// アイコンだけのボタン。名前はツールチップと読み上げで伝える(読み上げの名前は明示する ―― 付けないと「ボタン」としか読まれない絵がある。
/// 2026-09-22 の実機検証)。**絵だけのボタンはすべてこれで作る**。押せる範囲や輪郭など、絵に掛けるものは `icon` で渡す。
struct IconOnlyButton<Icon: View>: View {
    let systemImage: String
    let help: String.LocalizationValue
    /// 読み上げの名前(nil なら `help`)。
    var name: String.LocalizationValue?
    let action: () -> Void
    @ViewBuilder let icon: (Image) -> Icon
    @Environment(\.locale) private var locale

    var body: some View {
        Button(action: action) { icon(Image(systemName: systemImage)) }
            .toolTip(help)
            .accessibilityLabel(Text(verbatim: locale.text(name ?? help)))
    }
}

extension IconOnlyButton where Icon == Image {
    init(systemImage: String, help: String.LocalizationValue, action: @escaping () -> Void) {
        self.init(systemImage: systemImage, help: help, action: action) { $0 }
    }
}

/// 登録したフォルダの行(シークレットフォルダ・アクセス許可)。名前・パス・添え書きと、右端のボタン。
struct SettingsFolderRow<Buttons: View>: View {
    let name: String
    let path: String
    var isDimmed = false
    var note: Text?
    @ViewBuilder let buttons: Buttons

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name).foregroundStyle(isDimmed ? .secondary : .primary)
                TruncatedText(path).secondaryNote(.subheadline)
                note.secondaryNote(.subheadline)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            buttons.buttonStyle(.plain)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - 押すと進む行

/// 押すと詳しい設定を開く行。右端に「押すと進む」印を置く(システム設定の一覧の行と同じ)。
struct SettingsDisclosureRow<Content: View>: View {
    let action: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                content
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 画面の土台

/// 環境設定の各画面(サイドバーで選ぶ1項目分)の外枠。
/// `Form` のスタイル・余白・スクロールの扱いを1か所に集約する。
///
/// 画面ごとに `.formStyle(.grouped).padding()` を書き写していると、
/// 画面が増えるたびに微妙な差異が生まれる。ここを通すことで見た目が必ず揃い、
/// 将来「全画面に検索フィールドを足す」「全画面の余白を変える」といった変更も1か所で済む。
///
/// この分離は実際に効いた。環境設定を `TabView` の8タブから、システム設定と同じ
/// サイドバー方式(`SettingsView` / `SettingsPane`)へ作り替えたとき、
/// 8画面のどれも中身を書き換えずに済んでいる。
/// (型名は当時 `SettingsTabContainer` だったが、もうタブではないので改名した。)
struct SettingsPaneContainer<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Form {
            content
        }
        .formStyle(.grouped)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 別のウインドウを開くだけのボタンの並び(「読み込みと書き出し」「リセット」)。`Section` の中に置く。
///
/// 似た操作が縦に並んでいるのに、文言の長さのぶんだけ幅が違うと不揃いに見える(ユーザー指摘)ので、`widthOf` のうちいちばん長い
/// 文言が収まる幅を実測して、全部に与える。
struct SettingsWindowButtons: View {
    struct Item {
        let title: String.LocalizationValue
        let systemImage: String
        let windowID: String
        var isDisabled = false
    }

    let items: [Item]
    /// 幅を揃える相手(同じ画面の別の節のボタンも)。
    let widthOf: [Item]

    @Environment(\.openWindow) private var openWindow
    /// 幅の実測に使う表示言語。環境設定で切り替わるので、OSのロケールではなくこれを見る。
    @Environment(\.locale) private var locale

    var body: some View {
        // chrome は、Labelの先頭に付くSFシンボルとその右の間隔ぶん(実機のスクリーンショットを実測。`.frame`を当てるのはラベルなので、
        // ボタン自身の左右の余白は足さない)。小さすぎると、長いほうの文言が省略される。
        let width = MetadataButtonWidthEstimator.equalWidth(for: widthOf.map { locale.text($0.title) }, minWidth: 0, chrome: 40)
        ForEach(items, id: \.windowID) { item in
            Button {
                openWindow(id: item.windowID)
            } label: {
                Label(locale.text(item.title), systemImage: item.systemImage).frame(width: width, alignment: .leading)
            }
            .disabled(item.isDisabled)
        }
    }
}

/// 色の見本(色の行・すりガラス面の一覧・色を選ぶシート)。
struct ColorSwatch: View {
    let color: Color
    var cornerRadius: CGFloat = 4
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape.fill(color)
            // 白・白に近い色・透明が背景に溶けないよう、常に薄い枠線を敷く。
            .overlay(shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
            .frame(width: width, height: height)
    }
}
