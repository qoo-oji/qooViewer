import Foundation

nonisolated extension Int64 {
    /// バイト数の表示(「2.5 MB」)。**表示言語**(`preferences.effectiveLocale` / `@Environment(\.locale)` / `AppLanguage.currentLocale`)の
    /// 書き方で出す(2026-12-18 にまとめた。それまでページ情報・インスペクタ・ファイルブラウザ・操作と展開のエラー文は `ByteCountFormatter` で
    /// OS の言語の書き方、キャッシュの設定・リソースモニタは表示言語の書き方だった)。
    /// - Parameter style: ファイルの大きさは `.file`(1000 刻み。Finder と同じ)、メモリは `.memory`(1024 刻み)。
    func byteCountText(locale: Locale, style: ByteCountFormatStyle.Style = .file) -> String {
        formatted(.byteCount(style: style).locale(locale))
    }
}
