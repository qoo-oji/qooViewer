import SwiftUI

/// アプリの表示言語。「システムに従う」を選ぶと、macOS本体の言語設定に従う(既定)。
/// それ以外を選ぶと、macOS本体の言語設定にかかわらず常にその言語で表示する。
enum AppLanguage: String, CaseIterable, Identifiable, Codable, Hashable {
    case system
    case japanese
    case english

    var titleKey: LocalizedStringKey {
        switch self {
        case .system: return "Follow System"
        case .japanese: return "Japanese"
        case .english: return "English"
        }
    }

    /// この設定が実際に対応する Locale。「システムに従う」の場合は nil を返す
    /// (呼び出し側は nil のとき `systemLocale` を使う。`locale` がその合成)。
    nonisolated var localeOverride: Locale? {
        switch self {
        case .system: return nil
        case .japanese: return Locale(identifier: "ja")
        case .english: return Locale(identifier: "en")
        }
    }

    /// この設定で実際に使う Locale。`text(_:)` を呼ぶか `.environment(\.locale, ...)` に渡す。
    nonisolated var locale: Locale { localeOverride ?? Self.systemLocale }

    /// 「システムに従う」で使う Locale。
    ///
    /// 通常は `Locale.autoupdatingCurrent`(地域・暦・数値の書式などユーザーの設定をそのまま保つ)。
    /// ただし、起動中に別の言語から「システムに従う」へ戻した直後は、`Locale.current` /
    /// `autoupdatingCurrent` が起動時に `AppleLanguages` で決まった言語をまだ指したままになる
    /// (プロセス内では更新されない。実測)。そのため、いまの言語リストの先頭
    /// (`UserDefaults` はアプリ自身の上書きが消えていれば OS のリストを返す)と言語が食い違う
    /// ときだけ、そちらから作った Locale を返す。以前はこの場合、ウインドウの中身が再起動まで
    /// 直前の言語のまま残っていた(applyAppleLanguagesOverride 参照)。
    nonisolated static var systemLocale: Locale {
        let launchLanguage = Locale.current.language.languageCode?.identifier
        if let preferred = (SavedSettings.app.value(forKey: "AppleLanguages") as [String]?)?.first,
           Locale(identifier: preferred).language.languageCode?.identifier != launchLanguage {
            return Locale(identifier: preferred)
        }
        return .autoupdatingCurrent
    }

    /// 環境設定に保存するときの UserDefaults のキー(AppPreferences.Keys.displayLanguage はこれを参照)。
    nonisolated static let defaultsKey = "qooViewer.pref.displayLanguage"

    /// いま環境設定に保存されている表示言語。
    ///
    /// AppPreferences も View 階層も持たない場所 ―― nonisolated なサービス層のエラー文
    /// (BookLoaderError・各 Exporter)、環境設定を作る前に出す起動時のアラート、当時のお気に入りの
    /// NSMenu ―― から、表示言語で文字列を組み立てるために使う。それらが以前は OS の言語で
    /// 表示されていた(監査で指摘)。AppPreferences か `@Environment(\.locale)` が手元にある場所では
    /// そちらを使うこと(値は同じだが、あちらは設定の変更に追従して再描画される)。
    nonisolated static var current: AppLanguage {
        AppLanguage(rawValue: (SavedSettings.app.value(forKey: defaultsKey) as String?) ?? "") ?? .system
    }

    /// `current.locale` の略記。
    nonisolated static var currentLocale: Locale { current.locale }

    /// **メニューバーの文言を組み立てる言語** ―― 起動時に決まったアプリの言語(`Bundle.main` が選んだローカライズ)。
    ///
    /// メニューバーの項目名は実行中に表示言語を替えても変わらない(下の `applyAppleLanguagesOverride`。`LocalizedStringKey` と
    /// `Locale.text` を通さない `String(localized:)` は起動時の言語で引かれる)。以前は一部の項目だけ `Locale.text(_:)` に
    /// 表示言語を渡していたので、切り替えた直後のファイルメニューで「Rename」「Add to Collection」だけが英語になり、ほかは日本語の
    /// まま混ざった(2026-10-04 の監査 M-7、実測)。メニューバーの文言を自分で組み立てるときは、表示言語ではなくこれを渡して起動時の言語に
    /// 揃える(ライブラリの既定の名前・「N 項目の名前を変更…」・取り消しの題など)。ウインドウの中の文言は今までどおり表示言語で引く。
    ///
    /// 起動して最初に読まれた時点の値で固定する(`QooViewerApp.init` が読む)。`Bundle.main.preferredLocalizations` は起動時の
    /// `AppleLanguages` から決まり、実行中に変わらない。
    nonisolated static let menuBarLocale: Locale = {
        Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
    }()

    /// 選んだ表示言語を、**次回の起動から**アプリ全体(メニューバー・AppKitが出すダイアログや
    /// ボタン・`String(localized:)`のすべて)にも効かせる。
    ///
    /// 起動中に切り替わるのは、SwiftUIの`.environment(\.locale, ...)`に従うウインドウの中身と、
    /// `Locale.text(_:)`で組み立てている文字列だけ。メニューバー(`.commands`)の
    /// 項目名は、Sceneに`.environment(\.locale, ...)`を付けてもOSの言語のまま変わらない
    /// (SwiftUIに切り替える手段が無い)。そこで、macOSの「システム設定 › 一般 › 言語と地域 ›
    /// アプリケーション」がアプリごとの言語を指定するのと同じ仕組み ―― アプリ自身の
    /// UserDefaultsの`AppleLanguages` ―― に選んだ言語を書いておく。Foundationは起動時に
    /// これを読んでアプリの言語を決めるので、次の起動からは何もしなくても全体が揃う。
    ///
    /// 「システムに従う」へ戻したときは、**自分が書いたときだけ**消す(`overrideMarkerKey`)。
    /// ユーザーが上記のシステム設定でこのアプリの言語を指定していると同じキーに値が入っている
    /// ので、それを勝手に消してしまわないため。
    static func applyAppleLanguagesOverride(for language: AppLanguage, defaults: SavedSettings = .app) {
        let appleLanguagesKey = "AppleLanguages"
        if let code = language.localeOverride?.language.languageCode?.identifier {
            defaults.set([code], forKey: appleLanguagesKey)
            defaults.set(true, forKey: overrideMarkerKey)
        } else if (defaults.value(forKey: overrideMarkerKey) as Bool? ?? false) {
            defaults.remove(forKey: appleLanguagesKey)
            defaults.remove(forKey: overrideMarkerKey)
        }
    }

    /// `AppleLanguages`を書いたのがこのアプリ自身であることの印(applyAppleLanguagesOverride参照)。
    private static let overrideMarkerKey = "qooViewer.pref.appleLanguagesOverrideApplied"
}

// MARK: - 表示言語で翻訳を引く

extension Locale {
    /// このロケールの言語の翻訳が入った `.lproj` バンドル。
    ///
    /// 翻訳を持たない言語のときは `Bundle.main` を返し、Foundation の通常の言語選択(OS の
    /// 言語リストから、このアプリが持つ言語のうち最も優先されるもの)に任せる。「システムに従う」の
    /// `Locale.autoupdatingCurrent` は、OS の第1言語がこのアプリの対応言語ならその `.lproj`、
    /// 対応外(例: フランス語)なら `Bundle.main` となり、どちらも OS の言語設定と同じ結果になる。
    nonisolated var displayLanguageBundle: Bundle {
        guard let code = language.languageCode?.identifier,
              let bundle = Self.displayLanguageBundles[code] else { return .main }
        return bundle
    }

    /// 言語コード → その言語の `.lproj` バンドル。アプリが持つローカライズ(String Catalog から
    /// ビルド時に `en.lproj`/`ja.lproj` へ書き出される)を起動後に1回だけ列挙して作る。
    private nonisolated static let displayLanguageBundles: [String: Bundle] = {
        var bundles: [String: Bundle] = [:]
        for localization in Bundle.main.localizations {
            guard let path = Bundle.main.path(forResource: localization, ofType: "lproj"),
                  let bundle = Bundle(path: path) else { continue }
            bundles[localization] = bundle
            // "ja-JP" のように地域付きのロケールからも引けるよう、言語コードだけでも登録する
            // (同じ言語コードの lproj が複数あるときは最初のものを採る)。
            if let code = Locale(identifier: localization).language.languageCode?.identifier,
               bundles[code] == nil {
                bundles[code] = bundle
            }
        }
        return bundles
    }()
}

extension Locale {
    /// 環境設定「表示言語」の言語で翻訳を引く。`arguments` を渡すと、訳した文の `%@` `%lld` に入れる。
    ///
    /// **Foundation の `String(localized:locale:)` の `locale:` は翻訳の選択には関わらない。**
    /// あれは埋め込む数値などの書式にだけ効き、翻訳そのものは常に `Bundle.main`、つまり OS の
    /// 言語設定で選ばれる。このアプリの表示言語は OS とは独立に選べる(AppLanguage)ため、
    /// 言語に対応する `.lproj` のバンドルを明示して引く必要がある。
    ///
    /// 以前はアプリ内の全箇所が `String(localized:locale:)` で書かれていて、環境設定で言語を
    /// 切り替えても、View の `Text`(こちらは `.environment(\.locale, ...)` に従う)以外 ――
    /// ウインドウのタイトル、NSAlert/NSOpenPanel の文言、ViewModel が組み立てる文字列 ――
    /// は OS の言語のまま残っていた(監査で発覚。数値の書式だけが切り替わることで判明)。
    /// 表示言語で引く文字列は必ずこちらを使うこと。
    ///
    /// 呼ぶのは `preferences.effectiveLocale` または View の `@Environment(\.locale)`。
    nonisolated func text(_ key: String.LocalizationValue) -> String {
        String(localized: key, bundle: displayLanguageBundle, locale: self)  // qoo-allow: COD-297 翻訳は bundle で選ぶ
    }

    nonisolated func text(_ key: String.LocalizationValue, _ arguments: any CVarArg...) -> String {
        String(format: text(key), arguments: arguments)
    }

    /// 1 件ならその名前で(`one` の %@)、複数なら件数で(`many` の %lld)言う文。
    nonisolated func text(_ items: [URL], one: String.LocalizationValue, many: String.LocalizationValue) -> String {
        text(count: items.count, name: items[0].lastPathComponent, one: one, many: many)
    }

    /// 名前や件数の入らない文でもよい(渡した値を使わないだけ)。
    nonisolated func text(
        count: Int, name: @autoclosure () -> String = "", one: String.LocalizationValue, many: String.LocalizationValue
    ) -> String {
        count == 1 ? text(one, name()) : text(many, count)
    }
}

extension String {
    /// ダイアログ用の “…” で名前を括った文を、トースト・メニューの括り(日本語では「…」)にする(docs/09「ダイアログとシートの作法」:
    /// 名前はダイアログでは “…”、メニュー・トースト・画面の中の文では「」)。同じ文をアラートとトーストの両方に使う所
    /// (履歴の本が開けない知らせ ―― `BookOpenFailure.message`)が、トーストへ渡すときに通す。英語は “…” のまま。
    ///
    /// 換えるのは**最初の開き括弧と最後の閉じ括弧だけ**(文の型の括り)。間に入る名前そのものに括弧があっても(「“作品”第1巻」)
    /// 名前は変えない(2026-10-24 のレビュー)。そのため**名前を 1 つだけ括る文**にだけ使う(名前が 2 つある文では括りが食い違う)。
    nonisolated func quotedForToast(locale: Locale) -> String {
        guard locale.language.languageCode?.identifier == "ja" else { return self }
        return replacingOuterQuotes(open: "“", close: "”", with: "「", "」")
    }

    /// 逆向き: メニュー用の「…」で括った名前(取り消しの操作名「a.zip」の移動 など)を、ダイアログ・操作ウインドウの行の題に
    /// 入れるときの “…” にする。換えるのは同じく外側の 1 組だけ。
    nonisolated func quotedForDialog(locale: Locale) -> String {
        guard locale.language.languageCode?.identifier == "ja" else { return self }
        return replacingOuterQuotes(open: "「", close: "」", with: "“", "”")
    }

    private nonisolated func replacingOuterQuotes(open: Character, close: Character, with newOpen: Character, _ newClose: Character) -> String {
        guard let first = firstIndex(of: open), let last = lastIndex(of: close), first < last else { return self }
        return String(self[..<first]) + String(newOpen) + String(self[index(after: first)..<last]) + String(newClose)
            + String(self[index(after: last)...])
    }
}
