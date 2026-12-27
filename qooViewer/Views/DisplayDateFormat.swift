import Foundation

/// 画面に出す日時の書き方(2026-12-18。.claude/plans/duplicate-implementations-audit-2026-12-18.md の B31)。ファイルブラウザの
/// リスト・スマートライブラリのリスト・ホームのインスペクタがそれぞれ DateFormatter を組み立てていて、リスト同士で相対表記
/// (「今日」「昨日」)の有無が食い違っていたのを、ここ 1 か所にした。表示言語ごとに 1 つ作って使い回す。
@MainActor
enum DisplayDateFormat {
    enum Style {
        /// 一覧の列(Finder のリストと同じ:中くらいの日付+時刻、今日・昨日は相対表記)。
        case list
        /// 記録の列(`list` に秒まで)。
        case log
        /// インスペクタの欄(省かない長い日付+時刻)。
        case detail
    }

    private static var formatters: [String: DateFormatter] = [:]

    static func string(_ date: Date, locale: Locale, style: Style) -> String {
        formatter(locale: locale, style: style).string(from: date)
    }

    private static func formatter(locale: Locale, style: Style) -> DateFormatter {
        let key = "\(style)|\(locale.identifier)"
        if let cached = formatters[key] { return cached }
        let formatter = DateFormatter()
        formatter.locale = locale
        switch style {
        case .list, .log:
            formatter.dateStyle = .medium
            formatter.doesRelativeDateFormatting = true
        case .detail:
            formatter.dateStyle = .long
        }
        formatter.timeStyle = style == .log ? .medium : .short
        formatters[key] = formatter
        return formatter
    }
}
