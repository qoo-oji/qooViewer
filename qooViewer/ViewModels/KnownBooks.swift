import Foundation

/// 本の名前での照合(コレクション表紙を zip から読み込む画面 ―― ShelfCoverImportViewModel)。
///
/// 元は「このアプリが何らかの保存データを持っている本」を数え上げる役(`collect`・`collectWithoutFeatures`)も持っていたが、2026-12-08
/// (保存データの読み書きの共通化の段 4)に本ごとの保存データの窓口(`BookSavedData` の 3 つの集合)へ移し、ここにはストアに触らない
/// 名前の照合だけが残った。
@MainActor
enum KnownBooks {
    /// 照合用の鍵 → その名前を持つ本(複数ありうる)。
    ///
    /// 鍵は本の名前(フォルダはフォルダ名、ファイルは拡張子を落としたもの)を
    /// **NFCへ揃えて小文字に畳んだもの**。
    ///
    /// ■ 正規化を畳まないと日本語の本がほぼ全滅する
    /// APFSは書かれたバイト列をそのまま保つので、フォルダの本の名前はNFD(「は」+結合濁点)で
    /// 返ってくることがある。一方、手元で作ったzipのエントリ名はNFCになりがちで、素の`==`では
    /// 一致しない(zip書き出し側でNFCへ揃えているのも同じ理由。
    /// `nfcNormalizedForExport`のコメント参照)。
    ///
    /// 大文字小文字も畳む ―― macOSのファイルシステムは既定で区別しないので、`第1巻.jpg`と
    /// `第1巻.JPG`が別の本を指すことは実際には無い。
    static func matchKey(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.lowercased()
    }

    /// bookIDの集合から「名前 → 本」の索引を作る。
    static func index(of bookIDs: Set<String>) -> [String: [String]] {
        var result: [String: [String]] = [:]
        for bookID in bookIDs.sorted() {
            let key = matchKey(MetadataRulesStore.baseName(forBookID: bookID))
            result[key, default: []].append(bookID)
        }
        return result
    }
}
