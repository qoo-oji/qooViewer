import AppKit

/// 本を開けなかった理由(2026-12-20。履歴・コレクション・スマートライブラリ・編集ウインドウが同じ理由で言う。2026-12-21 に「渡したアプリから開く」を足して 6 つ。以前は画面ごとに
/// 型と写し方が違い、外しているだけのボリュームの本を「見つかりません」と言う画面があった)。
///
/// 元になるのは開く前の確かめの答え(`StoredBookLocator.check`)。画面が受け取るのは `BookOpening.locate` の `notify` から。
nonisolated enum BookOpenFailure: Error, Equatable {
    /// その本があったボリュームが繋がっていない(外しているだけ。消えたと読ませない)。
    case volumeNotConnected
    /// ゴミ箱の中まで追った(`ItemStatus.isInTrash`。利用者にとって、ゴミ箱に入れた = 削除した ―― 要求 Q43)。
    case inTrash
    /// 無い。移動と削除は区別できないので、どちらとも言わない。
    case missing
    /// 場所を読めない・確定できない(アクセス権が外れた、ブックマークが使えず記録したパスにも無い)。実体はまだあるかもしれない。
    case unreadable
    /// 応答しない。無いとは言い切れない。
    case timedOut
    /// ファイルでない本(StackNest から渡された本)で、渡したアプリから開いてもらう(`ItemStatus.opensFromItsApp`)。`reason` は、渡し直しを
    /// 頼んで開けなかった理由の文(頼んでいなければ nil)。
    case opensFromItsApp(reason: String?)

    /// 確かめの答えから。開けるなら nil。
    init?(_ status: ItemStatus) {
        guard status.usableURL == nil else { return nil }
        switch status {
        case .inTrash: self = .inTrash
        case .absent: self = .missing
        case .volumeNotConnected: self = .volumeNotConnected
        case .notResponding: self = .timedOut
        case .present, .noPermission, .undetermined: self = .unreadable
        case .opensFromItsApp(let reason): self = .opensFromItsApp(reason: reason)
        }
    }

    /// 履歴から開けなかったとき、その行を取り除く理由か。応答しない・ボリュームが無いだけの本の行は残す(繋げばまた開ける ――
    /// 2026-10-06 の応答性の点検 R2-3: 以前は応答しない共有の本の行が「見つかりません」で消えた)。場所を読めない本の行も残す(在るかもしれない。
    /// 2026-12-27、依頼者の合意)―― 引き換えに、ブックマークが使えない本を許可の外で消すと行が残る(「履歴から削除」で消せる)。
    var removesEntry: Bool {
        switch self {
        case .inTrash, .missing: true
        case .volumeNotConnected, .unreadable, .timedOut, .opensFromItsApp: false
        }
    }

    /// 知らせの文(トースト・アラートの本文)。名前は “…” で括る(トーストへは `show` が「」へ直す)。
    func message(name: String, locale: Locale) -> String {
        let format = switch self {
        case .volumeNotConnected: locale.text("The volume for “%@” can’t be found.")
        case .inTrash: locale.text("“%@” can’t be opened because it’s in the Trash.")
        case .missing: locale.text("“%@” can’t be found.")
        case .unreadable: locale.text("“%@” can’t be opened because its location can’t be read.")
        case .timedOut: locale.text("The location of “%@” isn’t responding.")
        case .opensFromItsApp(let reason?): reason
        case .opensFromItsApp(nil): locale.text("Open “%@” from the app that handed it over.")
        }
        return String(format: format, name)
    }

    /// `message` をトーストの括りで。
    func toast(name: String, locale: Locale) -> String { message(name: name, locale: locale).quotedForToast(locale: locale) }

    /// 本のウインドウの知らせ方(`BookOpening.locate` の `notify`): 最初の 1 冊の理由を窓の下に短く。1 冊も無く `missing` があれば、応答しない
    /// ときのほかはその本の番号と理由をそちらへ渡す(ダイアログ)。
    @MainActor
    static func notice(
        in appState: AppState?, missing: ((Int, BookOpenFailure) -> Void)? = nil
    ) -> (_ index: Int, _ name: String, _ failure: BookOpenFailure, _ noneFound: Bool) -> Void {
        { [weak appState] index, name, failure, noneFound in
            if noneFound, failure != .timedOut, let missing { return missing(index, failure) }
            appState?.postViewerNotice(failure.toast(name: name, locale: appState?.preferences?.effectiveLocale ?? AppLanguage.currentLocale))
        }
    }

    /// 場所が応答しなかったもの(いくつかをまとめて足す・開くときの知らせ)。無ければ nil。出し先はトーストと画面の中の文なので、括りは「」。
    static func notRespondingMessage(_ urls: [URL], locale: Locale) -> String? {
        guard let first = urls.first else { return nil }
        return urls.count == 1
            ? timedOut.toast(name: first.lastPathComponent, locale: locale)
            : locale.text("The locations of %lld items aren’t responding.", urls.count)
    }

    /// 上の知らせを、トーストを出す窓が無い所(自動登録フォルダの欄・Finder で表示)からアラートで出す。
    @MainActor
    static func alertNotResponding(_ urls: [URL]) {
        let locale = AppLanguage.currentLocale
        guard let message = notRespondingMessage(urls, locale: locale) else { return }
        WindowSheet.begin(NSAlert(message.quotedForDialog(locale: locale), "", .plain(locale.text("OK")))) { _ in }
    }

    /// ホームの本(コレクション・スマートライブラリ)が開けないときのアラートの題(2026-10-24、Finder に揃えた)。Finder のエイリアスの元が
    /// 見つからないときと同じく、**題 1 文で本の名前と理由を言う**(本文は付けない ―― ダイアログの作法、docs/09)。元が無いときは Finder の
    /// 「“…”は、オリジナルの項目が見つからなかったため開けません。」をそのまま使う。
    func dialogTitle(name: String, locale: Locale) -> String {
        guard self == .missing else { return message(name: name, locale: locale) }
        return locale.text("“%@” can’t be opened because the original item can’t be found.", name)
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
        _ = await WindowSheet.run(NSAlert(locale.text("The book couldn’t be opened."), message, .plain(locale.text("OK"))))
    }
}
