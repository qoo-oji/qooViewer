import Foundation

/// ファイルブラウザの状態(`FileBrowserState.requests`)から、一覧・ツリー・検索欄への頼み。
///
/// 相手は AppKit の一覧なので、状態から直に呼ばず、ここへ置いた値の変化を一覧が `update` で拾って動く。頼みはどれも**一意の印**(`token`)を
/// 持ち、同じ中身の 2 回目の頼みも別の値になる(頼む側は値を置くだけ)。
struct FileBrowserRequests {
    /// 一覧で、この項目を見せてほしい(上へ移動・戻る・reveal のあと)・この項目の名前の編集を始めてほしい。
    struct Scroll: Equatable {
        let id: String
        let token = UUID()
        /// 見せ方。ふつうは端まで最小限に動かす(`scrollRowToVisible`。矢印キー・type-select はこれ)。
        var placement: ScrollPlacement = .minimal
    }

    /// `Scroll` の見せ方。
    enum ScrollPlacement: Equatable {
        /// 見える所まで最小限に動かす(項目は一覧の端に来る)。
        case minimal
        /// すでに見えていれば動かさず、見えていなければ一覧の縦の中央へ(移動の後に元いたフォルダを見せる ―― 上へ・戻る・reveal)。
        /// 以前は `.minimal` だったので、下のほうのサブフォルダから戻ると、そのフォルダが一覧の一番下に来ていた(2026-11-29、利用者の要望)。
        case centeredIfHidden
    }

    struct ScrollRestore: Equatable {
        /// 位置を測った表示形式。違う表示形式の一覧はこの位置を使わない(行とセルでは同じ座標が別の所を指す)。
        let mode: FileBrowserViewMode
        let origin: CGPoint
        /// 位置を測ったときの一覧の幅。アイコン表示は幅で 1 行に並ぶ数が変わるので、違えば位置を使わない(リスト表示は見ない)。
        let width: CGFloat
        let token = UUID()
    }

    struct Focus: Equatable {
        let pane: FileBrowserState.FocusPane
        let token = UUID()
    }

    struct QuickLook: Equatable {
        /// 出ていれば閉じる(メニューバーの ⌘Y。右クリックは閉じずに出す)。
        let toggles: Bool
        let token = UUID()
    }

    struct TreeReload: Equatable {
        let token = UUID()
        /// 変わったフォルダの id(`FileBrowserState.id(for:)`)。
        let folderIDs: Set<String>
        /// どのフォルダが変わったか分からない(取り消し・やり直し)。ツリーは開いている行と三角を全部見直す。
        var isUnknownScope = false
    }

    /// 一覧に、この項目が見える位置までスクロールしてほしい(上へ移動・戻る・reveal のあと)。
    var scroll: Scroll?
    /// 戻る/進む(と、直前の場所への上へ)で着いた一覧を、その場所を離れたときのスクロール位置へ戻してほしい(2026-11-29、利用者の要望:
    /// 多数のサブフォルダのあるフォルダでスクロールしてサブフォルダへ入り、戻ると位置が失われていた)。位置は離れるときに一覧から
    /// 聞いて履歴に添える(`FileBrowserState.HistoryEntry`、`listScrollReporter`)。一覧を読み終えた時点で出し、同じ読み終わりで
    /// 元いたフォルダを見せる依頼(`.centeredIfHidden`)も出る ―― 一覧は位置を戻してから、その項目が見えていなければ中央へ寄せる。
    /// 一覧を作り直した直後は拾わない(着いた時点の一覧だけが使う。古い依頼が作り直した一覧を動かさないため)。
    var scrollRestore: ScrollRestore?
    /// 焦点を移してほしい(Tab / ⇧Tab。AppKit の一覧が `update` で変化を拾い、`makeFirstResponder` する)。
    var focus: Focus?
    /// クイックルックを出してほしい(右クリック・メニューバーの「クイックルック」。2026-10-01)。パネルの受け手は一覧(リスト・アイコン)の
    /// AppKit のビューなので、一覧が `update` で変化を拾って出す(FileBrowserQuickLook.show)。見せるのはいまの選択。
    var quickLook: QuickLook?
    /// 名前の編集を始めてほしい項目(新規フォルダの直後・右クリックの「名前を変更」)。
    /// 一覧はこの項目が見えるようになった時点で編集を始める。
    var rename: Scroll?
    /// 名前の編集を取りやめてほしい(読み取り専用モードを ON にした・ファイルブラウザ機能を OFF にした)。リストとアイコン表示が番号の
    /// 変化を拾って、編集中なら打った名前を捨てて終える(2026-09-23、利用者の決定。以前は編集の欄が残り、Return で確定すると入口が
    /// 黙って断って元の名前に戻った)。
    var nameEditingCancelSerial = 0
    /// 検索欄を広げて焦点を入れてほしい(メニューバーの「検索」⌘F。2026-09-15)。ペインが番号の変化を拾う。
    var searchFocusSerial = 0
    /// 自分の操作でファイルが変わったフォルダ(ツリーが開いている行を読み直す)。
    var treeReload: TreeReload?
}
