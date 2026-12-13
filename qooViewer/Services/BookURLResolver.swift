import Foundation

/// bookID(ファイル/フォルダのパス)から、実際に開けるURLを解決する処理を、メインアクターの
/// 外でも実行できる形に切り出したもの。
///
/// EPUB出力・PDF出力ウインドウは、一覧を組み立てる時点で「登録済みの本のうち、元のファイルが
/// 今も存在するもの」だけに絞り込む。この判定はセキュリティスコープ付きブックマークの解決を
/// 伴い、対象が未接続の外付け/ネットワークボリュームを指していると1件あたり秒単位ブロックし
/// うる。登録済みの本の数だけ繰り返されるため、以前はウインドウを開くだけでメインスレッドが
/// その間ずっと止まっていた。
///
/// SwiftDataから各ストアのブックマークデータを集める部分だけを呼び出し側(メインアクター)が
/// 行い、ここへはSendableな値だけを渡す。
///
/// `nonisolated`: このプロジェクトの既定のアクター隔離はMainActorのため、明示しないと
/// メインアクター限定になってしまう(Services/ArchiveReading.swift冒頭のコメント参照)。
nonisolated enum BookURLResolver {
    /// 1冊分の解決材料。手がかりは項目ごとに 1 つの記録(窓口 C)のブックマーク。以前は 3 つのストアの行の写し
    /// (ブックマーク・レイアウト・メタデータ)を順に当たっていた ―― 同じ本の同じ手がかりなので、1 つで同じ答えになる。
    struct Candidates: Sendable {
        let bookID: String
        let bookmark: Data?
    }

    /// ブックマーク → 素のパスの順に、在る URL を返す。
    static func resolvedURL(_ candidates: Candidates) -> URL? {
        resolvedURL(fromBookmark: candidates.bookmark, bookID: candidates.bookID)
    }

    private static func resolvedExistingURL(fromBookmark data: Data) -> URL? {
        guard let url = BookmarkResolution.resolve(data), FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    private static func resolvedURL(fromBookmark data: Data?, bookID: String) -> URL? {
        if let data, let url = resolvedExistingURL(fromBookmark: data) { return url }
        let fallbackURL = URL(fileURLWithPath: bookID)
        guard FileManager.default.fileExists(atPath: fallbackURL.path) else { return nil }
        return fallbackURL
    }
}
