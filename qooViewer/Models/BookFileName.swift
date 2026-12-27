import Foundation

/// 本の bookID(パス)から、表示名と形式の拡張子を取り出す。
///
/// **拡張子として扱うのは書庫・PDF・EPUB の拡張子だけ**(2026-09-22 の監査)。フォルダの本の名前にはふつうに「.」が入る
/// (「作品名 vol.3」)ので、`pathExtension` / `deletingPathExtension` で決めると、名前が「作品名 vol」に切れ、形式のバッジに「3」と
/// 出て、書き出しの「フォルダ」の絞り込みから落ちた。メタデータの読み(`MetadataRulesStore.baseName`)と同じ決まり。
nonisolated enum BookFileName {
    /// 名前(拡張子つき)。文字列だけで取り、ファイルには触れない。
    static func fileName(forBookID bookID: String) -> String { (bookID as NSString).lastPathComponent }

    /// 書庫・PDF・EPUB の本なら、その拡張子(小文字)。フォルダの本など、それ以外は空文字列。
    static func bookExtension(forBookID bookID: String) -> String {
        let fileName = Self.fileName(forBookID: bookID)
        guard isBookFileName(fileName) else { return "" }
        return (fileName as NSString).pathExtension.lowercased()
    }

    /// 表示名(書庫・PDF・EPUB・画像の拡張子だけを外したもの)。本の名前をパスから作るのはこれだけ(2026-12-18 に 3 通りの作り方を
    /// まとめた: ビューアの題・コレクションの本の題・移動への追従・メタデータの読み・書き出し)。それまで「フォルダはそのまま・ファイルは
    /// 拡張子を外す」「いつも外す」の写しもあり、開いている本の書き出しのシートは「作品名 vol.3」を「作品名 vol」と出した。
    ///
    /// 画像の拡張子も外すのは、画像 1 枚・画像を選んで開いた本の題(BookLoader)が拡張子を外していたため。フォルダかどうかは見ない
    /// (問い合わせればパスへ stat する ―― 名前を読むだけなのに、冊数ぶん・ネットワークの本ならサーバーへの往復になる。2026-09-25 の
    /// 監査)。名前が本・画像の拡張子で終わるフォルダ(「x.cbz」という名前のフォルダ)だけは拡張子が外れる。
    ///
    /// 表紙の名前の照合(`KnownBooks.matchKey` など)も使うので、**正規化はしない**(qooMeta へ渡す形は `MetadataRulesStore.parsingName`)。
    static func displayName(forBookID bookID: String) -> String {
        let fileName = Self.fileName(forBookID: bookID)
        guard isBookFileName(fileName) || isImageFile(fileName) else { return fileName }
        return (fileName as NSString).deletingPathExtension
    }

    /// 名前から見てフォルダの本か(本・画像の拡張子で終わらない)。ファイルへ触れずに種別を決めるとき(メタデータの編集の「Finder で表示」 ――
    /// 持っている URL はスコープが無く、確かめられない)。画像 1 枚の本はファイル。
    static func looksLikeFolderBook(_ bookID: String) -> Bool {
        displayName(forBookID: bookID) == fileName(forBookID: bookID)
    }
}
