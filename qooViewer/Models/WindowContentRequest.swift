import Foundation

/// 本を表示するウインドウ("book"/"private"/"normal"の`WindowGroup`)へ、開いた瞬間に何を
/// 見せるかを渡す値(改善要望7 段階3、2026-09-13)。
///
/// 以前はこの提示値が`BookOpenRequest`(本)だけで、**フォルダを新しいタブ/ウインドウの
/// ファイルブラウザで開く**ことが原理的にできなかった(`WindowGroup(for:)`は1つの型しか取れない)。
///
/// ■ 頼むたびに別の値になる(`id`)
/// `openWindow(id:value:)`は「同じ id + 等値の value のウインドウが既にあれば、それを前面に出す」。
/// 頼みごとに`id`を振って、**1 回の頼みで必ず 1 枚のウインドウができる**ようにしてある。できたウインドウは
/// この`id`で名乗り、頼んだ側はそれを合図に続きをする(`BookWindowOpener.windowIsReady`)。同じ本を二重に
/// 開かないのは`BookWindowOpener.open`の仕事。状態復元は4つの WindowGroup とも無効なので、値が
/// 積み上がって残ることは無い。
///
/// nonisolated: `WindowGroup(for:)`の要求(Sendableな値型)を満たすため
/// (BookOpenRequestと同じ事情)。
nonisolated struct WindowContentRequest: Codable, Hashable, Sendable {
    private enum Content: Codable, Hashable {
        case home
        case book(BookOpenRequest)
        case browse(folder: URL, selecting: URL?)
    }

    let id: UUID
    private let content: Content

    private init(_ content: Content) {
        id = UUID()
        self.content = content
    }

    /// 本を持たない(ホームから始まる)。
    static func home() -> WindowContentRequest { .init(.home) }

    /// この本を開く。
    static func book(_ request: BookOpenRequest) -> WindowContentRequest { .init(.book(request)) }

    /// ウェルカム画面をファイルブラウザにして、このフォルダを表示する。`selecting`があれば、その項目を選んで
    /// 見える位置へスクロールする(「ファイルブラウザで開く」でファイルを示すとき。段階 8)。
    static func browse(_ folder: URL, selecting item: URL? = nil) -> WindowContentRequest {
        .init(.browse(folder: folder, selecting: item))
    }

    /// 本の要求なら、その中身。
    var bookRequest: BookOpenRequest? {
        guard case .book(let request) = content else { return nil }
        return request
    }

    /// フォルダを表示する要求なら、そのフォルダ。
    var browsedFolder: URL? {
        guard case .browse(let folder, _) = content else { return nil }
        return folder
    }

    /// フォルダを表示する要求で選ぶ項目。
    var browsedSelection: URL? {
        guard case .browse(_, let item) = content else { return nil }
        return item
    }
}
