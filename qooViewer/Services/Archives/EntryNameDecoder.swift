import CoreFoundation
import Foundation

/// zip の更新日時(MS-DOS 形式)と ZIPFoundation の Date の橋渡し(2026-09-14、ファイルブラウザの展開の実機検証で発見)。
///
/// MS-DOS 形式の日時は**タイムゾーンを持たない現地時刻**で、Finder(ditto)も Info-ZIP も現地時刻で書く。ZIPFoundation
/// 0.9.20 は読むときも書くときも `gmtime` / `timegm` で**UTC として**扱う(Date+ZIP.swift)。そのまま使うと、日本では
/// 展開したファイルの更新日時が 9 時間未来になり、qooViewer が作った zip は他のツールで 9 時間前に見えた。
/// ここで「UTC として読まれた年月日時分秒」を現地時刻として組み直す(夏時間もその日の差で扱う)。
nonisolated enum ZipDOSTime {
    /// ZIPFoundation が返した日時を、書庫に書かれていた現地時刻の日時へ。
    static func localDate(fromZIPFoundation date: Date?) -> Date? {
        guard let date else { return nil }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        var components = utc.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        components.timeZone = .current
        return Calendar(identifier: .gregorian).date(from: components) ?? date
    }

    /// 書く日時を、ZIPFoundation が UTC として分解したときに現地時刻の年月日時分秒になる Date へ。
    static func zipFoundationDate(forLocal date: Date) -> Date {
        date.addingTimeInterval(TimeInterval(TimeZone.current.secondsFromGMT(for: date)))
    }
}

/// 文字化けしたzipエントリ名を、書庫単位で文字コード判定して補正する。
///
/// **判定は1エントリずつではなく、書庫全体でまとめて1回行う。** ファイル名は数バイト〜
/// 数十バイトしかなく、1件ずつ渡すと統計的な手がかりが足りずに外れる。実測では
/// 「口絵.jpg」「扉.jpg」のような短い名前がwindows-1254/1257等と誤判定され、日本語の
/// ファイル名60件のうち個別判定で正しく戻せたのは46件だった。同じ60件を連結して1回
/// 判定すれば、日本語(CP932 / EUC-JP)・韓国語(CP949)・中国語(GBK / Big5)いずれも全て
/// 正しく戻せる。
///
/// 判定にはFoundationの`NSString.stringEncoding(for:...)`を使う。以前はuchardetの
/// Swiftラッパー(UniversalCharsetDetection)に依存していたが、
/// - 上と同じ60件を当時の実装(1件ずつ判定)に通すと**正解は5件だけ**で、日本語書庫の
///   ファイル名のほとんどを化けたまま通していた(WINDOWS-1252等を返すため)
/// - 韓国語・中国語のファイル名は0件正解(`UHC`のようにIANA名として解決できない名前を
///   返すことがあり、その場合は補正自体が行われない)
/// - 本家パッケージがuchardetを`git://cgit.freedesktop.org/...`のサブモジュールとして
///   参照しており、このプロトコルは配信終了済みで誰も解決できない(そのためURLだけを
///   差し替えたフォークを使っていた)
/// という理由で、依存ごと削除してFoundationに置き換えた。
///
/// Foundationの判定はアルゴリズム非公開で、OSの更新で結果が変わりうる。そのため
/// 判定結果をそのまま信じず、必ず「そのエンコーディングで実際に読めるか」を検証し、
/// 読めなければ決め打ちの候補順・最後は補正なしへ落とす(下記)。
///
/// **既知の限界**: 1つの書庫の中でレガシーな文字コードが2種類以上混ざっている場合
/// (例: CP932のエントリとCP949のエントリが同居)は正しく直せない。書庫全体で1つの
/// 文字コードを選ぶ設計のうえ、この手の文字コードは互いのバイト列を「読めてしまう」ため、
/// どちらか一方に倒れる。UTF-8だけは例外で、バイト列として厳密に検証できるため
/// エントリ単位で先に拾う(下記のdecodedAsUTF8)。
nonisolated struct EntryNameDecoder {

    /// 書庫全体から決めた文字コード。決められなければnil(＝補正しない)。
    private let archiveEncoding: String.Encoding?

    /// 自動判定が何も返さなかったときに、決め打ちの順で試す候補。
    ///
    /// マルチバイトの文字コードは不正なバイト列をデコード時に弾いてくれる(＝検証として
    /// 働く)のに対し、windows-1252はほぼどんなバイト列でも通ってしまうため最後に置く。
    private static let fallbackCandidates: [String.Encoding] = [
        .shiftJIS, .japaneseEUC, .codepage949, .codepage936, .codepage950, .windowsCP1252,
    ]

    /// - Parameter mangledPaths: ZIPFoundationがcodepage437として読んだ状態のパス。
    init(mangledPaths: [String]) {
        // 判定材料は非ASCIIを含むものだけにする。ASCIIだけの名前はどの候補で読んでも
        // 同じ結果になり、判定を薄めるだけなので除く。
        // UTF-8として妥当なものも除く。UTF-8は他のレガシーな文字コードと違ってバイト列
        // だけで妥当性を判定できるので推定に頼る必要がなく、混ぜると「UTF-8のエントリと
        // CP932のエントリが同居する書庫」で両方に化ける文字コードが選ばれてしまう。
        let samples = mangledPaths.compactMap { Self.rawBytes(of: $0) }
            .filter { $0.contains { $0 >= 0x80 } && Self.decodedAsUTF8($0) == nil }
        // 標本すべてを読み切れる文字コードを1つ選ぶ。
        //
        // 自動判定の結果であっても、標本の中に1つでも読めないものがあれば採用しない。
        // 「その文字コードなら全エントリが破綻なく読める」という一致は、1件だけ読めた
        // ことよりはるかに強い根拠になる。
        if !samples.isEmpty {
            var joined = Data()
            for sample in samples {
                if !joined.isEmpty { joined.append(0x0A) }
                joined.append(sample)
            }
            func decodesAll(_ encoding: String.Encoding) -> Bool {
                samples.allSatisfy { Self.decode($0, as: encoding) != nil }
            }
            if let detected = Self.detect(joined), decodesAll(detected) {
                self.archiveEncoding = detected
            } else {
                self.archiveEncoding = Self.fallbackCandidates.first(where: decodesAll)
            }
        } else {
            self.archiveEncoding = nil
        }
    }

    /// 補正後のパスを返す。補正できない/する必要がないものは元のパスをそのまま返す。
    func correctedPath(for mangledPath: String) -> String {
        guard
            let raw = Self.rawBytes(of: mangledPath),
            raw.contains(where: { $0 >= 0x80 })
        else {
            // codepage437へ戻せない = 元からUTF-8等として正しく読めている。
            // ASCIIだけの名前も化けようがないため、どちらもそのまま。
            return mangledPath
        }
        // UTF-8として妥当なバイト列は、推定を挟まずUTF-8として読む(UTF-8フラグを
        // 立て忘れている書庫がこれに当たる)。レガシーな文字コードのファイル名が偶然
        // マルチバイトのUTF-8として妥当になることはまず無いため、取り違えは起きない。
        if let corrected = Self.decodedAsUTF8(raw) {
            return corrected
        }
        if let encoding = archiveEncoding, let corrected = Self.decode(raw, as: encoding) {
            return corrected
        }
        // 書庫全体の文字コードでは読めないエントリだけ、そのエントリ単体で判定し直す
        // (1つの書庫に複数の文字コードが混在する書庫への保険)。ここも読めなければ
        // 補正せずに元のパスを返す — 根拠のない当て推量で改名するより、文字化けした
        // ままの方が利用者から見て「化けている」と分かるぶん安全。
        if let encoding = Self.detect(raw), let corrected = Self.decode(raw, as: encoding) {
            return corrected
        }
        return mangledPath
    }

    /// codepage437として再エンコードできる = 実際のUTF-8(日本語などを含む)ではなく、
    /// 1バイトずつcodepage437として誤読された文字列である可能性が高い、という判定。
    /// (実在する日本語などの文字はcodepage437の文字集合に含まれないため、
    ///  正しくUTF-8デコードされたパスは基本的にこの変換に失敗する)
    private static func rawBytes(of mangledPath: String) -> Data? {
        mangledPath.data(using: .codepage437)
    }

    /// Foundationによる文字コードの自動判定。
    ///
    /// allowLossyKeyは省略時YES(＝読めない文字をU+FFFDに置き換えてでも結果を返す)なので、
    /// 明示的に禁止し、さらにusedLossyConversionも確認して欠落のある結果は捨てる。
    private static func detect(_ data: Data) -> String.Encoding? {
        var converted: NSString?
        var usedLossyConversion: ObjCBool = false
        let rawValue = NSString.stringEncoding(for: data,
                                               encodingOptions: [.allowLossyKey: false],
                                               convertedString: &converted,
                                               usedLossyConversion: &usedLossyConversion)
        guard rawValue != 0, !usedLossyConversion.boolValue else { return nil }
        return String.Encoding(rawValue: rawValue)
    }

    /// UTF-8として妥当で、かつ実際にマルチバイト文字を含むときだけ文字列を返す。
    /// (ASCIIだけの場合はここでは扱わない。呼び出し側で先に除いている)
    private static func decodedAsUTF8(_ raw: Data) -> String? {
        guard let decoded = String(data: raw, encoding: .utf8), decoded.contains(where: { !$0.isASCII }) else {
            return nil
        }
        return decoded
    }

    /// 指定の文字コードとして破綻なく読めたときだけ文字列を返す。
    /// 置換文字(U+FFFD)が混ざったものは「読めた」とみなさない。
    private static func decode(_ raw: Data, as encoding: String.Encoding) -> String? {
        guard
            let decoded = String(data: raw, encoding: encoding),
            !decoded.isEmpty,
            !decoded.unicodeScalars.contains("\u{FFFD}")
        else {
            return nil
        }
        return decoded
    }
}

/// ZIPFoundation内部にもcodepage437と同名の定義があるが、外部モジュールからは参照できない
/// (internal)ため、同じ仕組み(DOS Latin US)をこちらでも定義しておく。
/// nonisolated: EntryNameDecoder(nonisolated struct)から参照するため、こちらもXcode既定の
/// MainActor自動分離の対象外にしておく必要がある(付けないと「Main actor-isolated static
/// property 'codepage437' can not be referenced from a nonisolated context」というビルド
/// エラーになる)。
extension String.Encoding {
    nonisolated static let codepage437 = fromCFStringEncoding(CFStringEncoding(0x400))
    /// 韓国語Windows (Unified Hangul Code)
    nonisolated static let codepage949 = fromCFStringEncoding(CFStringEncoding(CFStringEncodings.dosKorean.rawValue))
    /// 簡体字中国語Windows (GBK)
    nonisolated static let codepage936 = fromCFStringEncoding(CFStringEncoding(CFStringEncodings.dosChineseSimplif.rawValue))
    /// 繁体字中国語Windows (Big5)
    nonisolated static let codepage950 = fromCFStringEncoding(CFStringEncoding(CFStringEncodings.dosChineseTrad.rawValue))

    nonisolated static func fromCFStringEncoding(_ encoding: CFStringEncoding) -> String.Encoding {
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding))
    }
}
