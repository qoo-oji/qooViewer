import SwiftUI

/// 環境設定ウインドウのサイドバーに並ぶ1項目(=右側に表示される1画面)。
///
/// ■ この型が単一の情報源であること
/// 環境設定は当初 `TabView` の1タブ = 1画面で、タブの並び・ラベル・アイコン・中身が
/// すべて `SettingsView` の `body` に直書きされていた。項目が8つまで増えた時点で
/// macOSの横一列のタブバーが限界を迎え、システム設定と同じ2ペイン構成へ移した
/// (経緯は `SettingsView` のコメント参照)。
///
/// その移行にあたり、画面の一覧を **この列挙型1つに集約** してある。
/// サイドバーの行も、右ペインの中身も、ウインドウのタイトルも、すべてここから導出されるため、
/// 画面を1つ増やすときに触るのは「このファイルにcaseを1つ足す」だけでよい。
/// `titleValue` / `systemImage` / `tint` / `group` / `destination` はいずれも
/// `switch self` の網羅性チェックを受けるので、**足し忘れはコンパイルエラーになる**
/// (`default:` を書かないのはそのため。安易に `default:` を足さないこと)。
///
/// ■ rawValue は永続化に使っている
/// 前回開いていた画面を次回も開くため、`SettingsView` が `@SavedSettingBinding`(設定の窓口)で
/// `rawValue` を保存している。既存のcaseの綴りを変えると保存済みの選択が読めなくなり、
/// 「一般」に戻るだけ(実害はない)。ただし意味なく変えないこと。
enum SettingsPane: String, CaseIterable, Identifiable, Hashable {
    /// アプリ全体に関わる基本設定(表示言語・起動時の挙動・ウインドウ/タブ・履歴・サイドパネル)。
    case general
    /// アプリの見た目(ビューアの背景色・ページ一覧の見え方・すりガラスの面ごとの色と透明度)。
    ///
    /// 「一般」と並ぶ単独の項目として先頭グループに置いてある。どの本を開いていても、
    /// どの操作をしていても常に効く設定であり、「本」「操作」のどちらのグループにも
    /// 属さないため(ユーザー要望: アプリの外観に関するものはここに集約する)。
    case appearance
    /// ウェルカム画面のファイルブラウザ(改善要望7 段階3、2026-09-13)。起動時のフォルダ・並び。
    ///
    /// 先頭グループの3つ目。「一般」「外観」と同じく、本を開いていなくても効く設定なので、
    /// 「本」「操作」のどちらにも属さない。
    case fileBrowser
    /// ホームのスマートライブラリ(2026-09-23、利用者の要望。表紙の形・先頭の著者だけを使う)。
    ///
    /// 先頭グループの4つ目。ファイルブラウザと同じく、ホームの機能の設定なので「本」「操作」のどちらにも属さない。
    /// 機能そのものの ON/OFF は、ライブラリ・ファイルブラウザと並べて「一般」に置いたまま(3 つの組でホームの形が
    /// 決まるので、1 か所で見比べられるように)。
    case smartLibrary
    /// ホームのライブラリ(本棚。2026-09-27、利用者の指示)。「一般」の「ホーム」を大きな機能の ON/OFF だけにするため、そこに
    /// あった「クリック 1 回で開く」と「見つからなくなった本の削除を尋ねる」を移した。ファイルブラウザ・スマートライブラリがそれぞれ
    /// 画面を持っているのに揃えた(並びもホームの帯と同じ: ファイルブラウザ → スマートライブラリ → ライブラリ)。
    /// 機能そのものの ON/OFF は、ほかの 2 つと同じく「一般」に置いたまま。
    case library
    /// 本を開くときの挙動(初めて開く本の読み方向・見開き/単ページ・表示モード、再開時の開始ページ、Finder/履歴からの開き先)。
    /// 見開き表示でのブックマークの対象ページは「閲覧中の動作」へ移した(2026-09-27)。
    case opening
    /// 画像そのものの見え方(拡大率・補間品質・ルーペ)。見開き判定の閾値は「レイアウト」へ移した(2026-09-27)。
    case rendering
    /// 閲覧中の動作(ページ送り・見開き表示でのブックマーク・スクロール・ポインタの自動非表示・スライドショー)。
    case reading
    /// 見開きの組み方(単ページにする閾値)、本のレイアウトの自動計算と、本を1冊まるごと書き出すときの既定の振る舞い。
    ///
    /// 「本」グループの最後に置いてある。この2つが同じ画面に同居しているのは、
    /// **書き出しがレイアウトの行き先だから**(このアプリで付けた見開き・ページ順・除外を、
    /// 他のアプリでも読める形にして持ち出すのが書き出し)。ユーザーの想定している流れも
    /// 「新しい本を開く(自動でレイアウト)→ 書き出す → 次の本を開く」という一続きの作業で、
    /// その一続きの設定が1枚に収まっている。
    case layout
    /// 表示モードに依存しない、基本のキー割り当て。
    case keyboard
    /// 表示モードに依存しない、基本のマウス割り当て。
    case mouse
    /// 表示モードごとに上書きするキー/マウス割り当て。
    case modeInput
    /// アプリがディスクへ溜め込むキャッシュ(ページサムネイル)の扱い。
    ///
    /// 「詳細」グループに置いてある。普段は触らなくてよく、かつ触れば
    /// 保存済みのキャッシュがその場で消えるという点で、隣の2項目と性質が揃っているため。
    case cache
    /// サンドボックス下でのフォルダアクセス許可の管理。
    case access
    /// シークレットフォルダ(2026-10-03。その中の本は履歴・保存データ・メタデータを残さない。SecretFolderStore)。
    /// フォルダの一覧という形が「フォルダのアクセス権」と同じなので、その隣に置く(docs/plans/secret-folder-plan.md の決定 11)。
    case secretFolders
    /// 保存データとコレクション表紙の読み込み・書き出し。
    ///
    /// 元はファイルメニューにあったが、**どちらも実際の利用頻度がごく低い**という指摘を受けて
    /// ここへ集めた(2026-09-11。DataTransferSettingsViewの型コメント参照)。
    case dataTransfer
    /// 保存データ(ブックマーク・レイアウト・読書位置など)の全削除(取り消し不可)。
    case reset

    var id: Self { self }

    // MARK: - 表示

    /// サイドバーの行とウインドウタイトルに出す名前。
    ///
    /// `TabView` だった頃は「入力」「入力2」「アクセス権」のように **1語** に切り詰めてあった。
    /// これはmacOSのタブが内容幅で並ぶため、1つだけ長いラベルがあるとタブバーが不格好に
    /// なるという、レイアウト上の制約への対処だった(ユーザーからの指摘)。
    /// サイドバーは全行が同じ幅の縦並びなので、その制約はもう無い。
    /// 「入力2」のような、開いてみるまで中身が分からない番号付きの名前をやめ、
    /// **その画面に何があるかが名前だけで分かる長さ** に戻してある。
    ///
    /// `LocalizedStringKey` ではなく `String.LocalizationValue` で持ち、`title(language:)` で
    /// 表示言語の文字列にして使う。ウインドウのタイトルは `.navigationTitle(Text(key))` だと
    /// OS の言語で解決されてしまい、環境設定「表示言語」に従わなかった(ユーザー報告。
    /// `String(localized:language:)` のコメント参照)。サイドバーの行も同じ文字列を使う。
    var titleValue: String.LocalizationValue {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .fileBrowser: "File Browser"
        case .smartLibrary: "Smart Library"
        case .library: "Collections"
        case .opening: "Opening Books"
        case .rendering: "Image Display"
        case .reading: "While Reading"
        case .layout: "Layout"
        case .keyboard: "Keyboard"
        case .mouse: "Mouse"
        case .modeInput: "Per Display Mode"
        case .cache: "Cache"
        case .access: "Folder Access"
        case .secretFolders: "Secret Folders"
        case .dataTransfer: "Import & Export"
        case .reset: "Reset"
        }
    }

    /// 画面の名前を、環境設定「表示言語」(View の `@Environment(\.locale)`)で引いたもの。
    func title(language locale: Locale) -> String {
        String(localized: titleValue, language: locale)
    }

    /// アイコンタイルに描くSF Symbol。
    ///
    /// 塗りつぶし版(`.fill`)を選んでいるのは、色付きタイルの上に白抜きで載せるため
    /// (`SettingsPaneIcon` 参照)。線画のシンボルは11ptまで縮めると線が飛ぶ。
    /// `keyboard` だけは塗りつぶし版がキーの区切りまで潰れて読めなくなるので線画のまま。
    var systemImage: String {
        switch self {
        case .general: "gearshape.fill"
        // 「塗り分けられた面」= 色と質感の設定。paintpalette系より字面が小さく潰れにくい。
        case .appearance: "paintbrush.fill"
        case .fileBrowser: "folder.fill"
        // ホームの左ペインの最上部のスマートライブラリのボタンと同じ図形(HomeLeftPaneHeader)。
        case .smartLibrary: "sparkles.rectangle.stack.fill"
        // コレクション。ホームの左ペインの最上部のコレクションのボタンと同じ図形(HomeLeftPaneHeader)。
        case .library: "square.stack.3d.up.fill"
        // 「閉じた本を開く」=これから開く本の設定。ページ(=閲覧中)の `reading` と対にしてある。
        case .opening: "book.closed.fill"
        case .rendering: "photo.fill"
        case .reading: "book.pages.fill"
        // 書き出しウインドウの「レイアウトを持っている本」のインジケータと同じ図形にしてある
        // (アプリ全体で「レイアウト」を表す形を1つに保つ。ExportWindowContent参照)。
        case .layout: "square.stack.fill"
        case .keyboard: "keyboard"
        case .mouse: "computermouse.fill"
        case .modeInput: "rectangle.split.2x1.fill"
        // ディスクに溜まっていくもの、という一点だけを示す。写真/サムネイルを思わせる
        // シンボルにすると「ページ一覧の見た目の設定」と紛らわしくなる。
        case .cache: "internaldrive.fill"
        case .access: "lock.shield.fill"
        // シークレットウインドウ ―― 見たものを残さない ―― の目印。
        case .secretFolders: "eye.slash.fill"
        // 出し入れそのもの。上下の矢印なので、書き出し(上)と読み込み(下)の両方を1つで表せる。
        case .dataTransfer: "arrow.up.arrow.down.circle.fill"
        case .reset: "exclamationmark.triangle.fill"
        }
    }

    /// アイコンタイルの地の色。
    ///
    /// ■ 色はグループごとの系統で揃える
    /// 目的は装飾ではなく **走査の速さ**。ユーザーは名前を読む前に色で行を見分ける。
    /// 最初は8項目すべてに無関係な色を割り当てていたが、それだと色から分かるのは
    /// 「どの行か」だけで、**「どのグループの行か」が読み取れない**(ユーザーからの指摘)。
    /// グループごとに1系統を割り当て、系統内では明度・色相をずらして区別する形にした。
    /// これなら色を見た瞬間に、まずグループへ、次に項目へと絞り込める。
    ///
    ///   本   … ブルー系  (青 → シアン → インディゴ)
    ///   操作 … イエロー系(オレンジ → イエロー → ブラウン)
    ///   詳細 … レッド系  (くすんだ赤 → ピンク寄りの赤 → 赤)
    ///
    /// 「操作」が3項目になった(「キーとマウス」を「キーボード」と「マウス」に分けた)ため、
    /// 同系統の3段目としてブラウンを足してある。オレンジ・イエローと地続きの暖色で、
    /// レッド系(詳細)ともブルー系(本)とも取り違えにくい。
    ///
    /// 「詳細」も4項目になった(「読み込みと書き出し」を足した)ため、レッド系は4段になっている。
    ///
    /// 「一般」はどのグループにも属さない単独の項目なので、どの系統とも重ならない無彩色にする。
    ///
    /// ■ 「リセット」の赤について
    /// 以前は赤を「リセット」専用の警告色として使い、他のどの項目とも共有していなかった。
    /// 「詳細」グループをレッド系にしたことでその独占は崩れるが、
    /// **系統内でいちばん彩度の高い純粋な赤を「リセット」に残し**、「フォルダのアクセス権」は
    /// 一段落ち着いたピンク寄りの赤にしてある。同じ系統の中に置いても、
    /// 「リセットだけ明らかに強い」という関係は保たれる(ユーザーとの相談のうえで決定)。
    /// 4段目(読み込みと書き出し)を暗い臙脂にしてあるのも同じ理由 ―― 暗い色は警告に見えない。
    /// 警告としてはこれに加えて、赤の警告三角のシンボルが担う。
    var tint: Color {
        switch self {
        case .general: .gray
        // 「一般」と同じく、どのグループの系統とも重ならない無彩色にする
        // (先頭グループの2項目であることを、色の系統からも読み取れるように)。
        // 「一般」のグレーより一段明るくして、2つを取り違えないようにしてある。
        case .appearance: Color(white: 0.62)
        // 先頭グループの3つ目も無彩色。「一般」(.gray)より濃い灰にして、明るい「外観」・
        // 中間の「一般」と明度の段で見分けられるようにする。
        case .fileBrowser: Color(white: 0.36)
        // 先頭グループの4つ目も無彩色。いちばん暗い灰にして、「ファイルブラウザ」(0.36)の下に段を1つ足す。
        case .smartLibrary: Color(white: 0.2)
        // 先頭グループの5つ目も無彩色。いちばん暗い「スマートライブラリ」(0.2)と「ファイルブラウザ」(0.36)の間ではなく、
        // 「一般」(.gray)と「ファイルブラウザ」(0.36)の間に置いて、隣り合う「スマートライブラリ」との明度の差を大きく取る。
        case .library: Color(white: 0.46)
        case .opening: .blue
        case .rendering: .cyan
        case .reading: .indigo
        // 「本」ブルー系の4段目。3段目のインディゴから折り返して、いちばん濃く緑寄りの青にする。
        // 隣り合うシアン(画像の表示)とは明度がはっきり違うので、縦に並んでも取り違えない。
        case .layout: .teal
        case .keyboard: .orange
        case .mouse: .yellow
        case .modeInput: .brown
        // 「詳細」レッド系の3段目。既定色の.pink(アクセス権)・.red(リセット)のどちらとも
        // 取り違えないよう、彩度を落とした赤にしてある。4項目の中でいちばん穏やかな色が
        // いちばん穏やかな操作(キャッシュ)に当たる、という並びになる。
        case .cache: Color(red: 0.72, green: 0.42, blue: 0.45)
        case .access: .pink
        // 「詳細」レッド系の 5 段目。紫寄りの赤にして、ピンク(アクセス権)・臙脂(読み込みと書き出し)・赤(リセット)と見分ける。
        case .secretFolders: Color(red: 0.62, green: 0.26, blue: 0.48)
        // 「詳細」レッド系の4段目。いちばん暗い臙脂にしてあるので、くすんだ赤(キャッシュ)・
        // ピンク寄りの赤(アクセス権)・純粋な赤(リセット)のどれとも取り違えない。
        // 「いちばん強い赤はリセット」という関係も崩れない(暗い色は警告には見えない)。
        case .dataTransfer: Color(red: 0.50, green: 0.18, blue: 0.22)
        case .reset: .red
        }
    }

    /// この項目が属するサイドバーのグループ。
    var group: SettingsPaneGroup {
        switch self {
        case .general, .appearance, .fileBrowser, .smartLibrary, .library: .top
        case .opening, .rendering, .reading, .layout: .books
        case .keyboard, .mouse, .modeInput: .controls
        case .cache, .access, .secretFolders, .dataTransfer, .reset: .advanced
        }
    }

    // MARK: - 中身

    /// 右ペインに表示する画面。
    ///
    /// 各画面は `SettingsPaneContainer`(= `Form` + `.formStyle(.grouped)`)で包まれた
    /// 自己完結なViewなので、ここでは余白もスクロールも指定しない。
    /// 2ペイン化にあたって8画面のどれも中身を書き換えずに済んだのは、この分離のおかげ。
    @ViewBuilder
    var destination: some View {
        switch self {
        case .general: GeneralSettingsView()
        case .appearance: AppearanceSettingsView()
        case .fileBrowser: FileBrowserSettingsView()
        case .smartLibrary: SmartLibrarySettingsView()
        case .library: LibrarySettingsView()
        case .opening: OpeningSettingsView()
        case .rendering: RenderingSettingsView()
        case .reading: ReadingSettingsView()
        case .layout: LayoutSettingsView()
        case .keyboard: KeyBindingSettingsView()
        case .mouse: MouseBindingSettingsView()
        case .modeInput: ModeInputSettingsView()
        case .cache: CacheSettingsView()
        case .access: AccessPermissionsSettingsView()
        case .secretFolders: SecretFolderSettingsView()
        case .dataTransfer: DataTransferSettingsView()
        case .reset: ResetDataSettingsView()
        }
    }
}

// MARK: - グループ

/// サイドバーの区切り。macOSのシステム設定と同じく、性質の違う項目のあいだに
/// 見出し付きの区切りを入れて、8項目を一息に読ませないようにする。
///
/// 先頭の `.top` だけは見出しを持たない。「一般」「外観」というアプリ全体の設定に、
/// それをそのまま言い換えただけの見出しを立てても何も増えないため(ここは他の設定画面の
/// Sectionヘッダと同じ方針。`SettingsControls.swift` 参照)。
enum SettingsPaneGroup: Int, CaseIterable, Identifiable, Hashable {
    /// 見出しのない先頭のグループ。
    case top
    /// 本の見え方・開き方。
    case books
    /// キーとマウスの割り当て。
    case controls
    /// 普段は触らない、影響範囲の大きい設定。
    case advanced

    var id: Self { self }

    var titleKey: LocalizedStringKey? {
        switch self {
        case .top: nil
        case .books: "Books"
        case .controls: "Controls"
        case .advanced: "Advanced"
        }
    }

    /// このグループに属する項目を、`SettingsPane.allCases` の宣言順のまま返す。
    ///
    /// 並び順を別の配列で二重に持たないための実装。`SettingsPane` にcaseを足せば、
    /// その宣言位置がそのままサイドバーでの位置になる。
    var panes: [SettingsPane] {
        SettingsPane.allCases.filter { $0.group == self }
    }

    /// 実際に項目を持つグループだけを、宣言順に返す(サイドバーが空のSectionを描かないように)。
    static var populated: [SettingsPaneGroup] {
        allCases.filter { !$0.panes.isEmpty }
    }
}
