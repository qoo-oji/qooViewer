import Foundation

/// ファイルブラウザが表示している場所(2026-09-28)。
///
/// 実フォルダか、「コンピュータ」(ボリュームの一覧)。`FileBrowserState.currentFolder` はコンピュータのとき nil ―― 「実フォルダが
/// 無い」ことに頼る判断(書き込めない・新規フォルダを作れない・ドロップを断る・FSEvents を張らない・上へ行けない)がある。
///
/// ■ 「最近の項目」は無くした(2026-12-05、利用者の判断)
/// 2026-09-28 から 2026-12-05 まで、3 つ目の場所として Finder の「最近の項目」にあたる `recents`(このアプリで最近開いた本の一覧。
/// 環境設定で ON にするとツリーの先頭に出た)があった。入れた当時、ファイルブラウザだけのホームには履歴のボタンの置き場が無く、
/// その代わりを兼ねていた。左ペインの最上部のボタン列(`HomeLeftPaneHeader`)がどの組み合わせでも「履歴から開く」を出すように
/// なったので、同じ用途の入口(履歴のボタン・ファイルメニューの「最近使った項目を開く」・サイドパネルの「履歴」モード)に任せて
/// 無くした。実フォルダでない場所のための分岐(並べ替えない・履歴から外す・起動時の場所の読み替え)も一緒に消えた。
nonisolated enum FileBrowserLocation: Equatable, Sendable {
    /// ボリュームの一覧。
    case computer
    case folder(URL)

    /// 実フォルダ(コンピュータは nil)。
    var folder: URL? {
        if case .folder(let url) = self { return url }
        return nil
    }

    /// 場所を見分ける鍵。フォルダはパス(`FileBrowserState.id(for:)`)、コンピュータは nil。
    /// ツリーの行の選択と、読み込みの重なりの判定に使う。
    var selectionKey: String? {
        switch self {
        case .computer: nil
        case .folder(let url): url.path
        }
    }
}
