import AppKit

/// 本を開けなかった理由(2026-12-20。履歴・コレクション・スマートライブラリ・編集ウインドウが同じ 5 つで言う。以前は画面ごとに
/// 型と写し方が違い、外しているだけのボリュームの本を「見つかりません」と言う画面があった)。
///
/// 元になるのは開く前の確かめの答え(`StoredBookLocator.check`)。
nonisolated enum BookOpenFailure: Error, Equatable {
    /// その本があったボリュームが繋がっていない(外しているだけ。消えたと読ませない)。
    case volumeNotConnected
    /// ゴミ箱の中まで追った(`ItemStatus.isInTrash`。利用者にとって、ゴミ箱に入れた = 削除した ―― 要求 Q43)。
    case inTrash
    /// 無い。移動と削除は区別できないので、どちらとも言わない。
    case missing
    /// 場所を読めない・確定できない(アクセス権が外れた、ブックマークが使えず記録したパスにも無い)。実体はまだあるかもしれない。
    case unreadable
    /// 応答しない(期限までに確かめが返ってこなかったときも)。無いとは言い切れない。
    case timedOut

    /// 確かめの答えから。開けるなら nil。`status` が nil なのは期限切れ。
    init?(_ status: ItemStatus?) {
        guard let status else { self = .timedOut; return }
        guard status.usableURL == nil else { return nil }
        switch status {
        case .inTrash: self = .inTrash
        case .absent: self = .missing
        case .volumeNotConnected: self = .volumeNotConnected
        case .notResponding: self = .timedOut
        case .present, .noPermission, .undetermined: self = .unreadable
        }
    }

    /// 履歴から開けなかったとき、その行を取り除く理由か。応答しない・ボリュームが無いだけの本の行は残す(繋げばまた開ける ――
    /// 2026-10-06 の応答性の点検 R2-3: 以前は応答しない共有の本の行が「見つかりません」で消えた)。読めない本の行を残すと、消した本の行が
    /// いつまでも残る(許可の外の、消えた本も「読めない」になる)。
    var removesEntry: Bool {
        switch self {
        case .inTrash, .missing, .unreadable: true
        case .volumeNotConnected, .timedOut: false
        }
    }

    /// 知らせの文(トースト・アラートの本文)。名前は “…” で括る(トーストへは `show` が「」へ直す)。
    func message(name: String, locale: Locale) -> String {
        let format = switch self {
        case .volumeNotConnected: String(localized: "The volume for “%@” can’t be found.", language: locale)
        case .inTrash: String(localized: "“%@” can’t be opened because it’s in the Trash.", language: locale)
        case .missing: String(localized: "“%@” can’t be found.", language: locale)
        case .unreadable: String(localized: "“%@” can’t be opened because its location can’t be read.", language: locale)
        case .timedOut: String(localized: "The location of “%@” isn’t responding.", language: locale)
        }
        return String(format: format, name)
    }

    /// ホームの本(コレクション・スマートライブラリ)が開けないときのアラートの題(2026-10-24、Finder に揃えた)。Finder のエイリアスの元が
    /// 見つからないときと同じく、**題 1 文で本の名前と理由を言う**(本文は付けない ―― ダイアログの作法、docs/09)。元が無いときは Finder の
    /// 「“…”は、オリジナルの項目が見つからなかったため開けません。」をそのまま使う。
    func dialogTitle(name: String, locale: Locale) -> String {
        guard self == .missing else { return message(name: name, locale: locale) }
        return String(format: String(
            localized: "“%@” can’t be opened because the original item can’t be found.", language: locale), name)
    }

    /// 開けなかった・開くのを断った知らせ。文はダイアログの決まり(名前は “…”)で作って渡す。トーストへ出すときは「」の括りへ直す
    /// (docs/09「ダイアログとシートの作法」)。
    ///
    /// - Parameter toast: 知らせる窓のトースト(`AppState.postViewerNotice` など)。nil(知らせる窓が無い)ならアプリのアラートで出す。
    @MainActor
    static func show(_ message: String, locale: Locale, toast: ((String) -> Void)?) async {
        if let toast {
            toast(message.quotedForToast(locale: locale))
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "The book couldn’t be opened.", language: locale)
        alert.informativeText = message
        alert.addButton(withTitle: String(localized: "OK", language: locale))
        _ = await WindowSheet.run(alert)
    }
}
