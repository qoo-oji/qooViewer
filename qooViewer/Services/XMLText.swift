import Foundation

nonisolated extension String {
    /// XMLのテキスト・属性値としての最小限のエスケープに加えて、XML 1.0が文書内に持てない制御文字を取り除く。
    /// ComicInfo.xml・EPUB(OPF・nav.xhtml)・PDF の XMP の書き出しが共通で使う(2026-12-18 に 3 つの写しをここへまとめた。
    /// XMP の写しだけ制御文字を落としておらず、題に制御文字があると XMP が XML として壊れた)。
    ///
    /// 取り除きが必要なのは、ここへ来る文字列にユーザーが自由入力したブックマーク名・タイトル・著者名・シリーズ名が含まれるため。
    /// 制御文字が1文字混ざっただけでXMLとして不正になり、読み手によってはファイル全体を開けなくなる
    /// (EPUB書き出しで、ファイル名の"&"をエスケープせずに書いてOPFが壊れたのと同じ種類の問題)。
    func escapedForXML() -> String {
        var result = ""
        result.reserveCapacity(count)
        for scalar in unicodeScalars {
            switch scalar {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            case "'": result += "&apos;"
            default:
                // XML 1.0のChar生成規則で許される文字かどうか。
                let isAllowedInXML: Bool
                switch scalar.value {
                case 0x9, 0xA, 0xD:
                    isAllowedInXML = true
                case 0x20...0xD7FF:
                    isAllowedInXML = true
                case 0xE000...0xFFFD:
                    isAllowedInXML = true
                case 0x10000...0x10FFFF:
                    isAllowedInXML = true
                default:
                    isAllowedInXML = false
                }
                guard isAllowedInXML else { continue }
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }
}
