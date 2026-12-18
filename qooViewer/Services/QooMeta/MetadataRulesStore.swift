import Foundation
import Observation
import QooMetaKit
import QooMetaRules
import Synchronization

/// qooMeta の欄(`QooMetaKit.BookMetadata`)。qooViewer 自身の `BookMetadata`(SwiftData の行)と名前が重なるので、
/// qooMeta のほうはこの名前で呼ぶ(このモジュールの型が、取り込んだモジュールの同名の型より優先されるため)。
typealias QMBookMetadata = QooMetaKit.BookMetadata

/// ファイル名からメタデータを作る規則(qooMeta)の設定と、それを組み立てたもの。アプリに 1 つ(`AppStores`)。
///
/// 2026-09-21、ファイル名の解析を qooMeta へ置き換えたときに、`MetadataFormatStore`(3 種の正規表現の規則を
/// UserDefaults に持っていた)と入れ替えた(docs/plans/qoometa-smart-library-plan.md)。
///
/// 持つもの・保存の仕方は qooMeta のアプリの設定(`AppSettings`)をそのまま移した:
/// - 規則の差分(同梱の既定値に重ねる、rules-bundle の JSON)。**組み立てられなかった差分も文字のまま持ち続ける**
///   (捨てると次の保存で利用者の規則が黙って消える。qooMeta の 2026-09-21 の監査)。
/// - スタンプ(よく使う欄の値をまとめて押すもの)。
///
/// 保存先はサンドボックスのコンテナの Application Support/qooMeta/settings.json。**蔵書の名前が入りうる**
/// (スタンプの値・規則に足した語)ので、コンテナの外へは書かない。
///
/// qooMeta の画面(規則の 2 つの窓・メタデータの編集)を移植したものが `@Bindable` で読むので、
/// ほかのストア(ObservableObject)と違って `@Observable` にしてある。
@MainActor @Observable
final class MetadataRulesStore {
    /// 画面で変えた規則(同梱の既定値に重ねる差分)。空なら既定のまま。
    private(set) var rulesDiff: String = ""
    /// スタンプ(qooMeta のアプリの機能)。**画面からは外した**(利用者の指示 2026-09-21: 欄をまとめて変更で足りる)が、
    /// 保存してあるものは読み書きし続ける(また使うことになったときに消えていないように)。書くのは設定ファイルの読み込みだけ。
    private(set) var stamps: [MetadataStamp] = []
    /// 以前の「メタデータの登録の対象外のフォルダ」(2026-09-21〜2026-10-03)。**読むだけ**で、起動時に 1 度だけ
    /// シークレットフォルダへ移して空にする(`SecretFolderStore.migrateLegacyExcludedFolders`)。2026-10-03 に、履歴・保存データ・
    /// メタデータ全般を残さないシークレットフォルダとして作り直した(docs/plans/secret-folder-plan.md)。
    @ObservationIgnored private(set) var legacyExcludedFolders: [String] = []

    /// 規則の差分を組み立てた結果(誤りがあれば既定のまま使い、理由を持つ)。
    private(set) var rules: CompiledRules = .builtin
    private(set) var ruleIssues: [String] = []

    /// 設定ファイル(文書の窓口 `DocumentRef`。段 10)。
    let document: DocumentRef

    /// 規則が変わった知らせ(`BookTitleResolver` などの作り置きを捨てる合図)。
    static let rulesDidChange = Notification.Name("qooViewer.metadataRulesDidChange")

    /// - Parameters:
    ///   - document: 設定ファイル。テストは使い捨ての置き場を渡す(共有の状態に触らない)。
    ///   - legacyDefaults: 以前の規則(`MetadataFormatStore`)を読む UserDefaults。nil なら引き継ぎをしない。
    ///   - isAppWide: アプリに 1 つのもの(`AppStores`)。真なら、規則を `appWideRules` にも写す。
    ///
    /// 設定ファイルはメインの外で読み、読み終えたら効かせる(`isLoaded`。2026-12-17 まではここでメインで同期に読んでいた ――
    /// 計画 docs/plans/fs-commonization-plan-2026-12-17.md の表 2 の 6)。規則を変える画面は読み終えてから出し、起動の仕事で
    /// 規則を使うものは `waitUntilLoaded` を待つ。
    init(document: DocumentRef = .metadataRules, legacyDefaults: SavedSettings? = .app, isAppWide: Bool = false) {
        self.document = document
        self.isAppWide = isAppWide
        if isAppWide { Self.appWideRules.withLock { $0 = rules } }
        loading = Task { [weak self] in
            let read = await FileSystem.run { access in Self.readFile(document, access: access) }
            self?.applyLoaded(read, legacyDefaults: legacyDefaults)
        }
        if isAppWide { Self.appWideLoading = loading }
    }

    @ObservationIgnored private let isAppWide: Bool

    /// 設定ファイルを読み終えて効かせたか。規則を変える画面は、読み終えるまで中身を出さない。読み終える前の規則の変更は
    /// `setRulesDiff` が断り、保存は書かない(読む前の変更を読んだ中身で上書きしない・既定の中身でファイルを上書きしない ――
    /// 2026-12-18 のレビュー。以前は読み終えてから書く印を持ち、読む前の変更は Debug の assert だけが止めていた)。
    private(set) var isLoaded = false
    @ObservationIgnored private var loading: Task<Void, Never>?

    /// 設定ファイルを読み終えて効かせるまで待つ。
    func waitUntilLoaded() async {
        await loading?.value
    }

    /// アプリの規則の写し。ストアを受け取れない所(書き出しのウインドウの ViewModel が、題と著者の初期値をファイル名から
    /// 読むとき)が読む。テストの中で作ったストアは書かない(`isAppWide`)。
    nonisolated static let appWideRules = Mutex<CompiledRules>(.builtin)
    /// アプリの規則の写しの、いまの値。
    nonisolated static var currentAppWideRules: CompiledRules { appWideRules.withLock { $0 } }
    /// アプリの規則のストアの読み込み(`waitUntilAppWideRulesLoaded`)。
    private static var appWideLoading: Task<Void, Never>?

    /// アプリの規則のストアが設定ファイルを読み終えるまで待つ。ストアを受け取れず写し(`currentAppWideRules`)を読む所が、
    /// 起動の直後に読む前の同梱の規則で保存データを書かないように(ビューアの書誌情報の取り込み)。
    static func waitUntilAppWideRulesLoaded() async {
        await appWideLoading?.value
    }

    /// 以前の一覧を空にする(シークレットフォルダへ移し終えた後)。
    func clearLegacyExcludedFolders() {
        guard !legacyExcludedFolders.isEmpty else { return }
        legacyExcludedFolders = []
        save()
    }

    /// 辞書(英単語)。規則が名前で指す。初めて読むときに /usr/share/dict/words を読む(約 24 万語)ので、
    /// 起動の直後に画面の外で読ませておく(`warmUp`)。
    nonisolated static var dictionaries: [String: WordSet] { SystemDictionaries.all }

    /// 辞書を画面の外で読んでおく(メタデータの編集ウインドウを初めて開いたときに main で待たないため)。
    /// 読むのは FileSystem の上で(ファイルを読むので協調スレッドプールに載せない ―― CLAUDE.md の FileSystem の決まり。2026-10-11 の規約監査)。
    nonisolated static func warmUp() {
        Task { await FileSystem.run(urgency: .soon) { _ in _ = SystemDictionaries.all } }
    }

    // MARK: - 規則の差分

    /// 画面で変えた規則(差分を、操作しやすい形で)。
    var changes: RuleChanges {
        guard !rulesDiff.isEmpty else { return .none }
        // 規則の窓は、描くたびに何度もこれを読む。差分の文字が同じあいだは、JSON を読み直さない。
        if let parsed = parsedChanges, parsed.text == rulesDiff { return parsed.changes }
        let changes = (try? RuleChanges(data: Data(rulesDiff.utf8))) ?? .none
        parsedChanges = (rulesDiff, changes)
        return changes
    }

    @ObservationIgnored private var parsedChanges: (text: String, changes: RuleChanges)?

    /// 保存してある差分が、差分としても読めない(JSON が壊れている・`base`/`kind` が違う)ときの理由。読めれば nil。
    ///
    /// **このあいだは 1 か所ずつの変更を断る**(2026-09-22 の監査で指摘)。`changes` は読めない差分を「変更なし」として返すので、
    /// そのまま 1 か所変えると「変更なし + その 1 か所」で組み立てた差分が保存され、設定ファイルから文字のまま持ち続けていた
    /// 差分(型コメント)が写しも無く消えた。直すのは JSON の欄(差分を丸ごと書き直す)か、すべてを既定に戻すことだけにする。
    private var unparsableDiffIssue: String? {
        guard !rulesDiff.isEmpty else { return nil }
        do {
            _ = try RuleChanges(data: Data(rulesDiff.utf8))
            return nil
        } catch {
            return error.description
        }
    }

    /// 差分としても読めない保存済みの差分(文字のまま)。読めれば nil。JSON の欄はこれを丸ごと見せ、丸ごと書き直させる。
    var unreadableRulesDiff: String? { unparsableDiffIssue == nil ? nil : rulesDiff }

    /// 1 か所ずつの変更を断る理由(`unparsableDiffIssue`)。
    private var refusalForUnparsableDiff: [String]? {
        unparsableDiffIssue.map {
            ["The saved rules could not be read, so they cannot be changed one by one. Correct them in the JSON pane, or reset all the rules: %@".ui($0)]
        }
    }

    /// 規則の半分(ファイル名の解析 / シリーズと巻数)だけを、書いた JSON で差し替える。
    @discardableResult
    func setRulesDiff(_ text: String, for half: RuleChanges.Half) -> [String] {
        if let refusal = refusalForUnparsableDiff { return refusal }
        var next = changes
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            next.reset(half)
        } else {
            do { try next.replace(half, with: Data(trimmed.utf8)) } catch { return [error.description] }
        }
        return setRulesDiff(next.isEmpty ? "" : String(decoding: next.data(), as: UTF8.self))
    }

    /// その半分で、既定から変えている所の数(窓の下の帯に出す)。
    func changedCount(_ half: RuleChanges.Half) -> Int {
        // 変えた値の道筋は、シリーズの規則が段の名前で始まり、ファイル名の解析は presets / separators などで始まる。
        let fileNameRoots = ["presets", "separators", "defaultPreset", "defaults", "plain"]
        return rules.changedPaths.filter { path in
            let root = String(path.prefix { $0 != "." })
            return (half == .fileNames) == fileNameRoots.contains(root)
        }.count
    }

    /// 規則の半分だけを既定に戻す。
    @discardableResult
    func resetRules(_ half: RuleChanges.Half) -> [String] {
        // 読めない差分は半分だけ戻せない(どこが半分か分からない)ので、丸ごと既定に戻す。元の設定ファイルの写しは
        // 読んだときに残してある(readFile)。
        if unparsableDiffIssue != nil { return setRulesDiff("") }
        var next = changes
        next.reset(half)
        return setRulesDiff(next.isEmpty ? "" : String(decoding: next.data(), as: UTF8.self))
    }

    /// 規則を 1 か所変える。組み立ててみて誤りがあれば、変えずに理由を返す(画面がその場で示す)。
    @discardableResult
    func update(_ body: (inout RuleChanges) -> Void) -> [String] {
        if let refusal = refusalForUnparsableDiff { return refusal }
        var next = changes
        body(&next)
        return setRulesDiff(next.isEmpty ? "" : String(decoding: next.data(), as: UTF8.self))
    }

    /// 規則の差分を入れ替える。読めたら効かせ、誤りがあれば既定のままにして理由を返す。
    ///
    /// `keepingUnreadable` は、設定ファイルから読むときだけ真にする: 組み立てられなかった差分も**文字のまま持ち続ける**。
    @discardableResult
    func setRulesDiff(_ text: String, keepingUnreadable: Bool = false, saving: Bool = true) -> [String] {
        guard isLoaded else { return ["The metadata rules are still being read. Try again in a moment.".ui] }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let previousHash = rules.contentHash
        defer {
            if rules.contentHash != previousHash {
                if isAppWide { Self.appWideRules.withLock { [rules] in $0 = rules } }
                NotificationCenter.default.post(name: Self.rulesDidChange, object: self)
            }
        }
        guard !trimmed.isEmpty else {
            rulesDiff = ""
            rules = .builtin
            ruleIssues = []
            if saving { save() }
            return []
        }
        guard let builtIn = try? BuiltInRules.bundled() else {
            if keepingUnreadable { rulesDiff = trimmed }
            return ["The bundled rules could not be read".ui]
        }
        let compiled = CompiledRules.compile(RuleSources(builtIn: builtIn, userChanges: Data(trimmed.utf8)),
                                             dictionaries: Set(Self.dictionaryNames))
        guard let compiledRules = compiled.rules else {
            ruleIssues = compiled.errors.map(\.description)
            if keepingUnreadable { rulesDiff = trimmed }
            return ruleIssues
        }
        rulesDiff = trimmed
        rules = compiledRules
        ruleIssues = compiled.warnings.map(\.description)
        if saving { save() }
        return []
    }

    /// 規則が名前で指せる辞書(辞書そのものは読まない ―― 組み立ては名前だけで確かめる)。
    private nonisolated static let dictionaryNames = ["english"]

    // MARK: - 1 冊ぶんの読み取り(一覧を持たない所から)

    /// bookID(フルパス)から、解析に使う「拡張子を除いたファイル名」を求める。
    ///
    /// 単純に`deletingPathExtension()`を使うと、拡張子を持たないフォルダ名の一部が拡張子として
    /// 削られてしまう(例: 「作品名 vol.3」というフォルダが「作品名 vol」になり、巻数が
    /// 取れなくなる)。qooViewerが本として開けるファイル形式の拡張子である場合にだけ削ることで、
    /// フォルダ名を壊さないようにする。
    ///
    /// 元は `MetadataEditorViewModel.baseName(forBookID:)`(2026-09-21 に窓の作り直しでここへ移した)。表紙の名前の照合
    /// (`KnownBooks.matchKey` など)も使うので、**正規化はしない**(qooMeta へ渡す形は `parsingName`)。
    nonisolated static func baseName(forBookID bookID: String) -> String {
        // 向きを渡す(渡さないと、ディレクトリかを確かめにパスへ stat する ―― 名前を読むだけなのに、冊数ぶん・ネットワークの本なら
        // サーバーへの往復になる。2026-09-25 の監査)。名前の取り出しは向きに関わらず同じ。
        let url = URL(fileURLWithPath: bookID, isDirectory: false)
        let fileName = url.lastPathComponent
        guard isArchiveFile(fileName) || isPDFFile(fileName) || isEpubFile(fileName) else { return fileName }
        return url.deletingPathExtension().lastPathComponent
    }

    /// qooMeta へ渡す名前: `baseName` を合成済みの形へ揃えたもの(`BookName.normalized`。macOS はファイル名を分解形で
    /// 返すことがあり、そのままだと濁点を含む語が規則の語と当たらない)。
    nonisolated static func parsingName(forBookID bookID: String) -> String {
        BookName.normalized(baseName(forBookID: bookID))
    }

    /// 本ごとに自動で選ぶルールセット(qooMeta のアプリの段 2 の「自動」と同じ条件)。**決まらない本は nil**
    /// (既定のルールセットで読む)。qooMeta のアプリは全冊が決まるときだけ「自動」を選ばせるが、qooViewer には段 2 が
    /// 無いので、決まらない本は既定で読み、型に合わなかった本を絞り込んで直してもらう(利用者の指示 2026-09-21)。
    nonisolated static func autoPreset(forBookID bookID: String, name: String, rules: CompiledRules) -> String? {
        autoPreset(forBookID: bookID, name: name, autoRules: autoPresetRules(of: rules))
    }

    /// ルールセットの自動の選択の条件(`rules.presetCatalog.autoRules`)。**多くの本を続けて選ぶときは 1 度だけ作って渡す** ――
    /// `presetCatalog` は読むたびに全ルールセットを JSON から組み立て直すので、本ごとに読むと冊数ぶん組み立てていた
    /// (2026-09-22 の監査)。
    nonisolated static func autoPresetRules(of rules: CompiledRules) -> AutoPresetRules {
        rules.presetCatalog.autoRules
    }

    typealias AutoPresetRules = [(name: String, rule: PresetAutoRule)]

    nonisolated static func autoPreset(forBookID bookID: String, name: String, autoRules: AutoPresetRules) -> String? {
        guard autoRules.contains(where: { $0.rule.isActive }) else { return nil }
        if case .one(let preset) = PresetAutoChoice.decide(path: bookID, name: name, rules: autoRules) { return preset }
        return nil
    }

    /// 1 冊をファイル名だけで読む(型の並びだけ。シリーズと巻は `@series`・`@volume` で読めたときだけ入る)。
    /// 題の解決のように、1 冊ずつすぐに要る所で使う。
    nonisolated static func reading(forBookID bookID: String, rules: CompiledRules) -> FormatReading {
        let name = parsingName(forBookID: bookID)
        return parseName(name, rules: rules, preset: autoPreset(forBookID: bookID, name: name, rules: rules))
    }

    /// 1 冊を、決まったルールセットで読む(行で選んだルールセットを使う所。メタデータの編集ウインドウの「空の欄だけ埋める」)。
    nonisolated static func reading(forBookID bookID: String, rules: CompiledRules, preset: String) -> FormatReading {
        parseName(parsingName(forBookID: bookID), rules: rules, preset: preset)
    }

    /// 1 冊だけの提案(型で読んだ欄 + その 1 冊から導けるシリーズと巻)。1 冊ぶんのシートの初期値に使う。
    /// 同じ書き手のほかの本と見比べないので、番号の無いシリーズは見つからない(一覧のウインドウなら見つかる)。
    nonisolated static func singleProposal(forBookID bookID: String, rules: CompiledRules) -> QMBookMetadata {
        let name = parsingName(forBookID: bookID)
        let input = BookInput(id: bookID, name: name, preset: autoPreset(forBookID: bookID, name: name, rules: rules))
        let set = proposeSync([input], rules: rules, dictionaries: dictionaries)
        return set[bookID]?.metadata ?? parseName(name, rules: rules, preset: input.preset).metadata
    }

    // MARK: - 以前の規則の引き継ぎ

    private static let legacyFilenameFormatsKey = "qooViewer.metadata.filenameFormats"
    private static let legacyVolumeRulesKey = "qooViewer.metadata.volumeRules"
    private static let legacyExclusionRulesKey = "qooViewer.metadata.exclusionRules"
    private static let legacyMigratedKey = "qooViewer.metadata.migratedToQooMeta"
    /// 以前の規則から作るルールセットの名前。
    static let legacyPresetName = "qooviewer-legacy"

    /// 以前の既定のファイル名フォーマット(`MetadataFilenameFormat.defaults`、2026-09-21 に廃止)。
    /// 利用者がこれを変えていたときだけ引き継ぐ(変えていなければ qooMeta の同梱のルールセットのほうが細かい)。
    private static let legacyDefaultFormats = [
        "(@ignore) [@author (@ignore)] @title (@ignore) [@ignore]",
        "(@ignore) [@author (@ignore)] @title (@ignore)",
        "(@ignore) [@author (@ignore)] @title",
        "(@ignore) [@author] @title (@ignore) [@ignore]",
        "(@ignore) [@author] @title (@ignore)",
        "(@ignore) [@author] @title",
        "[@author (@ignore)] @title (@ignore) [@ignore]",
        "[@author (@ignore)] @title (@ignore)",
        "[@author (@ignore)] @title",
        "[@author] @title (@ignore) [@ignore]",
        "[@author] @title (@ignore)",
        "[@author] @title",
    ]

    /// 以前の JSON の形(`MetadataFilenameFormat`)。読むだけ。
    private struct LegacyFormat: Decodable { var pattern: String }

    /// 以前の「ファイル名フォーマット」を、利用者のルールセットとして 1 度だけ引き継ぐ。
    ///
    /// 巻数フォーマットと除外文字列の正規表現は引き継がない ―― qooMeta はシリーズと巻をタイトルから別の規則で
    /// 導くので、同じ意味の置き場が無い(抽出の設定の窓で、語の規則として足し直してもらう)。
    ///
    /// **引き継げたと確かめるまで以前の値を消さない**(2026-09-22 の監査で指摘)。以前は `defer` で必ず消していたので、
    /// 組み立てに失敗すると以前の規則が黙って全部失われた。qooMeta の型は以前の書式より厳しい(`@title` か `@series` が
    /// 要る・欄と欄のあいだに区切りの文字が要る)ので、以前は通った書式が 1 つ混じるだけでルールセットごと断られる。
    /// - qooMeta が読めない書式は外して、残りを引き継ぐ。外したものはルールセットの説明に書き残す(解析の設定の窓で見える)。
    /// - 以前の値を消すのは、全部を引き継げたときだけ。1 つでも外したら残す(引き継ぎ済みの旗は立てる ―― 同じ書式で
    ///   毎回やり直さない)。
    /// - 組み立てに失敗したら旗も立てない(次の起動でやり直す。qooMeta の版が上がれば通るかもしれない)。
    private func migrateLegacyFormatsIfNeeded(from defaults: SavedSettings) {
        guard !(defaults.value(forKey: Self.legacyMigratedKey) as Bool? ?? false) else { return }
        guard let formats = defaults.decoded([LegacyFormat].self, forKey: Self.legacyFilenameFormatsKey)?.map(\.pattern),
              !formats.isEmpty, formats != Self.legacyDefaultFormats,
              !rules.presetCatalog.names.contains(Self.legacyPresetName) else {
            finishLegacyMigration(in: defaults, removingLegacyValues: true)
            return
        }
        let (usable, unusable) = Self.partitionLegacyFormats(formats)
        guard !usable.isEmpty else {
            // 1 つも読めない: 引き継ぐ先が無い。以前の値は残す(手で書き直せるように)。
            NSLog("qooViewer: none of the %ld legacy file name formats can be read by qooMeta; they are kept", formats.count)
            finishLegacyMigration(in: defaults, removingLegacyValues: false)
            return
        }
        let builtInDefault = rules.presetCatalog.builtInDefaultPreset
        let errors = update { changes in
            changes.setPreset(Self.legacyPreset(formats: usable, unusable: unusable), original: nil)
            // 自動で決まらない本は、これまでの読み方で読む。
            changes.setDefaultPreset(Self.legacyPresetName, builtIn: builtInDefault)
        }
        guard errors.isEmpty else {
            NSLog("qooViewer: migrating the legacy file name formats failed: %@", errors.joined(separator: " / "))
            return
        }
        finishLegacyMigration(in: defaults, removingLegacyValues: unusable.isEmpty)
    }

    private func finishLegacyMigration(in defaults: SavedSettings, removingLegacyValues: Bool) {
        defaults.set(true, forKey: Self.legacyMigratedKey)
        guard removingLegacyValues else { return }
        defaults.remove(forKey: Self.legacyFilenameFormatsKey)
        defaults.remove(forKey: Self.legacyVolumeRulesKey)
        defaults.remove(forKey: Self.legacyExclusionRulesKey)
    }

    /// 以前の書式を、qooMeta が型として読めるもの・読めないものに分ける(順は保つ)。
    nonisolated static func partitionLegacyFormats(_ formats: [String]) -> (usable: [String], unusable: [String]) {
        var usable: [String] = [], unusable: [String] = []
        for format in formats {
            if (try? FilenameFormat(format)) != nil { usable.append(format) } else { unusable.append(format) }
        }
        return (usable, unusable)
    }

    /// 以前の書式から作るルールセット。読めなかった書式は説明に書き残す。
    ///
    /// **読めなかった書式を説明の先頭に置く**: 解析の設定の窓の説明欄は 3 行までしか見せないので、後ろに付けると
    /// 欄の中を送らないと見えなかった(2026-09-22 の実機検証)。由来の 1 行はルールセットの名前からも分かる。
    private static func legacyPreset(formats: [String], unusable: [String]) -> PresetCatalog.Preset {
        var note = "The file name formats you used before qooViewer switched to qooMeta".ui
        if !unusable.isEmpty {
            note = "These formats could not be carried over because qooMeta cannot read them: %@".ui(
                unusable.joined(separator: "  /  ")) + "\n" + note
        }
        return PresetCatalog.Preset(
            name: legacyPresetName, label: "qooViewer (previous settings)".ui, note: note,
            formats: formats.map { PresetCatalog.Format(text: $0) })
    }

    // MARK: - 保存

    nonisolated private struct Stored: Codable, Sendable {
        var rulesDiff: String = ""
        var stamps: [MetadataStamp] = []
        /// 以前の対象外のフォルダ(読むだけ。`legacyExcludedFolders`)。
        var excludedFolders: [String] = []

        init(rulesDiff: String, stamps: [MetadataStamp], excludedFolders: [String]) {
            self.rulesDiff = rulesDiff
            self.stamps = stamps
            self.excludedFolders = excludedFolders
        }

        /// **鍵が無くても、知らない値があっても、読める所だけを読む**(qooMeta の `AppSettings.Stored` と同じ)。
        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            var skipped = false
            func read<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
                guard c.contains(key) else { return fallback }
                if let value = try? c.decode(T.self, forKey: key) { return value }
                skipped = true
                return fallback
            }
            rulesDiff = read(.rulesDiff, "")
            let readStamps = read(.stamps, [Lossy<MetadataStamp>]())
            stamps = readStamps.compactMap(\.value)
            excludedFolders = read(.excludedFolders, [String]())
            skippedSomething = skipped || stamps.count != readStamps.count
        }

        var skippedSomething = false

        enum CodingKeys: String, CodingKey { case rulesDiff, stamps, excludedFolders }
    }

    nonisolated private struct Lossy<Value: Decodable>: Decodable {
        var value: Value?
        init(from decoder: any Decoder) throws { value = try? Value(from: decoder) }
    }

    /// 設定ファイルの読み書きで起きた問題。
    enum StorageIssue: Hashable {
        case unreadableKept(String)
        case partlyReadKept(String)
        case unreadableNotKept
        case notSaved(String)
    }

    private(set) var storageIssue: StorageIssue?

    var storageIssueText: String? {
        switch storageIssue {
        case nil: nil
        case .unreadableKept(let name):
            "The metadata rules file could not be read, so the default rules are used. The unreadable file was kept as “%@”.".ui(name)
        case .partlyReadKept(let name):
            "Part of the metadata rules file could not be read and was skipped. The file as it was is kept as “%@”.".ui(name)
        case .unreadableNotKept:
            "The metadata rules file could not be read, and no copy of it could be kept. Changes to the rules are not saved.".ui
        case .notSaved(let reason): "The metadata rules could not be saved: %@".ui(reason)
        }
    }

    /// 読めなかった設定ファイルを、まだ退避できていない。このあいだは上書きしない。
    private var holdsSaving = false

    func dismissStorageIssue() { storageIssue = nil }

    /// 設定ファイルを読んだ結果(メインの外で作る)。
    nonisolated private enum FileRead: Sendable {
        case missing
        /// 読めた。一部を読み落とした・差分としても読めない差分を持つなら、写しを残した名前(`copy`。残せなければ `.some(nil)`)。
        case read(Stored, copy: String??)
        /// 読めなかった。写しを残した名前(残せなければ nil)。
        case unreadable(keptAs: String?)
    }

    /// 設定ファイルを読み、読めなかった(または一部を読み落とした)なら写しを隣に残す(窓口の `keepAside`。同じ中身の写しがあれば
    /// 足さない)。ファイルに触るので実行の場の上で呼ぶ。
    nonisolated private static func readFile(_ document: DocumentRef, access: borrowing FileAccess) -> FileRead {
        guard document.folder.exists(document.name, using: access) else { return .missing }
        guard let data = document.read(using: access), let stored = try? JSONDecoder().decode(Stored.self, from: data) else {
            return .unreadable(keptAs: document.folder.keepAside(document.name, using: access))
        }
        // 差分としても読めない差分を持ち続けるなら、書き直される前に写しを残す(`unparsableDiffIssue`)。
        let diff = stored.rulesDiff.trimmingCharacters(in: .whitespacesAndNewlines)
        let unparsable = !diff.isEmpty && (try? RuleChanges(data: Data(diff.utf8))) == nil
        guard stored.skippedSomething || unparsable else { return .read(stored, copy: nil) }
        return .read(stored, copy: .some(document.folder.keepAside(document.name, using: access)))
    }

    /// 読んだ結果を効かせる(メイン)。読み込みを効かせる `setRulesDiff` が断らないよう、先に読み終えた印を立てる(同じメインの
    /// 周回の中なので、印が立ってから中身が揃うまでの間に画面は描かれない)。
    private func applyLoaded(_ read: FileRead, legacyDefaults: SavedSettings?) {
        isLoaded = true
        switch read {
        case .missing:
            break
        case .unreadable(let kept):
            recordCopy(kept, partly: false)
        case .read(let stored, let copy):
            if let copy { recordCopy(copy, partly: true) }
            stamps = stored.stamps
            legacyExcludedFolders = stored.excludedFolders
            setRulesDiff(stored.rulesDiff, keepingUnreadable: true, saving: false)
        }
        if let legacyDefaults { migrateLegacyFormatsIfNeeded(from: legacyDefaults) }
    }

    /// 読めなかった(または一部を読み落とした)設定ファイルの写しを残した結果を持つ。残せなければ、上書きを止める。
    private func recordCopy(_ kept: String?, partly: Bool) {
        guard let kept else {
            holdsSaving = true
            storageIssue = .unreadableNotKept
            return
        }
        let name = (kept as NSString).lastPathComponent
        storageIssue = partly ? .partlyReadKept(name) : .unreadableKept(name)
    }

    /// 書き込みは画面の外で、**1 つずつ**、書くのはそのときの最新の中身だけ(文書の窓口の `saveLatest`。段 8 ―― 以前はメインで
    /// 同期に書いていた。並べて走らせると古い中身が後から書き終えて残ることがあるので、走っている間の頼みは 1 回にまとめる)。
    /// 渡すのは中身の写しで、符号化も FileSystem の上で(段 10 ―― 以前はメインで符号化した)。書けなかった理由は `storageIssue` に残す。
    func save() {
        guard !holdsSaving, isLoaded else { return }
        let stored = Stored(rulesDiff: rulesDiff, stamps: stamps, excludedFolders: legacyExcludedFolders)
        document.folder.saveLatest(document.name, recording: .kept, make: { _ in  // 規則(本の痕跡ではない)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            return .write(try encoder.encode(stored))
        }, done: { [weak self] error in
            guard let error else { return }
            let reason = error.localizedDescription, owner = self
            Task { @MainActor in owner?.storageIssue = .notSaved(reason) }
        })
    }

    // MARK: - 保存データの JSON

    /// 保存データの JSON に入れる規則の差分(rules-bundle)。変えていなければ nil。
    var exportableRulesBundle: String? { rulesDiff.isEmpty ? nil : rulesDiff }

    /// 保存データの JSON から読んだ規則の差分で置き換える。誤りがあれば置き換えずに理由を返す。
    @discardableResult
    func replaceRules(withBundle text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return setRulesDiff("") }
        guard let builtIn = try? BuiltInRules.bundled() else { return ["The bundled rules could not be read".ui] }
        let compiled = CompiledRules.compile(RuleSources(builtIn: builtIn, userChanges: Data(trimmed.utf8)),
                                             dictionaries: Set(Self.dictionaryNames))
        guard compiled.rules != nil else { return compiled.errors.map(\.description) }
        return setRulesDiff(trimmed)
    }

    /// 以前の保存データ(formatVersion 3・4 の `metadataFormats`)のファイル名フォーマットを、
    /// 利用者のルールセット「qooViewer(以前の設定)」として取り込む(すでにあれば置き換える)。
    /// qooMeta が読めない書式は外し、説明に書き残す(`migrateLegacyFormatsIfNeeded` と同じ扱い)。
    @discardableResult
    func importLegacyFilenameFormats(_ formats: [String]) -> [String] {
        let cleaned = formats.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !cleaned.isEmpty else { return [] }
        let (usable, unusable) = Self.partitionLegacyFormats(cleaned)
        guard !usable.isEmpty else {
            return ["These formats could not be carried over because qooMeta cannot read them: %@".ui(
                unusable.joined(separator: "  /  "))]
        }
        let original = rules.presetCatalog.entries.first { $0.id == Self.legacyPresetName }?.original
        return update { $0.setPreset(Self.legacyPreset(formats: usable, unusable: unusable), original: original) }
    }
}

/// スタンプ: よく使う欄の値をまとめて、選んだ本へ一度に押すもの(qooMeta のアプリの `Stamp` を移した)。
/// 値の無い欄は触らない。
nonisolated struct MetadataStamp: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    /// 欄 → 値(並びの欄は値の並び)。
    var values: [QMBookMetadata.Field: [String]]

    init(id: UUID = UUID(), name: String, values: [QMBookMetadata.Field: [String]]) {
        self.id = id
        self.name = name
        self.values = values
    }

    /// 押したときに何が変わるかの短い説明。
    var summary: String {
        QMBookMetadata.Field.allCases.compactMap { field in
            guard let value = values[field], !value.isEmpty else { return nil }
            return "\(field.labelKey.ui): \(value.joined(separator: ", "))"
        }.joined(separator: " / ")
    }

    // 欄は文字列の鍵にする(Swift の既定の書き方だと鍵と値が交互に並ぶ配列になり、手で直せない)。
    enum CodingKeys: String, CodingKey { case id, name, values }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        let raw = try c.decodeIfPresent([String: [String]].self, forKey: .values) ?? [:]
        values = raw.reduce(into: [:]) { result, pair in
            guard let field = QMBookMetadata.Field(rawValue: pair.key) else { return }
            result[field] = pair.value
        }
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(Dictionary(uniqueKeysWithValues: values.map { ($0.key.rawValue, $0.value) }), forKey: .values)
    }
}

// MARK: - qooViewer の行 ↔ qooMeta の欄

nonisolated extension BookMetadataValues {
    /// qooMeta の欄から。
    init(_ metadata: QMBookMetadata) {
        self.init(title: metadata.title, authors: metadata.authors, genre: metadata.genre, event: metadata.event,
                  source: metadata.source, info: metadata.info, series: metadata.series, volume: metadata.volume,
                  volumeSort: metadata.volumeSort,
                  // qooViewer で値をいくつも持てる欄の分だけ(情報のほかの欄の 2 つ目と、足したシリーズは受け取らない)。
                  moreValues: Dictionary(uniqueKeysWithValues: metadata.moreValues
                      .filter { $0.key.holdsSeveralInQooViewer }.map { ($0.key.rawValue, $0.value) }))
    }

    /// 欄の値の並び(qooMeta の `BookMetadata.values(_:)` と同じ形。シリーズと巻数は主のシリーズの 1 つ)。
    func values(_ field: QMBookMetadata.Field) -> [String] {
        switch field {
        case .authors: authors
        case .series: series.isEmpty ? [] : [series]
        case .volume: volume.isEmpty ? [] : [volume]
        case .source, .info: allValues(field.rawValue)
        case .title: title.isEmpty ? [] : [title]
        case .genre: genre.isEmpty ? [] : [genre]
        case .event: event.isEmpty ? [] : [event]
        }
    }

    /// 登録済みの本を qooMeta へ渡すときの確定した内容。**登録済み = すべての欄が確定**
    /// (従来の約束「登録したメタデータは、規則を変えても変わらない」を保つ)。
    /// シリーズがあれば `.series`(巻が空なら「巻は無い」と確定)、無ければ「シリーズではない」。
    ///
    /// **シリーズの無い巻は、確定した欄の巻として渡す**(2026-09-22 の監査で指摘)。`.notInSeries` には巻の置き場が無く、
    /// 以前はここで巻を落としていた ―― 行の値は提案から作るので、以前の 4 つの欄のシートや ComicInfo/EPUB/PDF の取り込みで
    /// 登録した「シリーズ名は無いが巻はある」本(「上」「下」など)は、メタデータの編集ウインドウで巻が見えず、鍵を掛け直すと
    /// 巻の無い値で書き直された。qooMeta は確定した欄を名前の読みに重ね、シリーズに入らない本の巻はそのまま残す。
    var confirmation: Confirmation {
        // 巻数(並べ替え用)も確定する(ロックした本の数が、表記から読み直した数に変わらないように。2026-09-22)。
        // 2 つ目からの値も確定する(ロックした本の値が、鍵を掛けたときのまま残るように)。
        var fields = ConfirmedFields(volumeSort: volumeSort)
        for field in QMBookMetadata.Field.allCases where field.holdsSeveral { fields[field] = values(field) }
        guard !series.isEmpty else {
            fields[.volume] = volume.isEmpty ? [] : [volume]
            return .notInSeries(fields: fields)
        }
        return .series(name: series, volume: volume, fields: fields)
    }
}

nonisolated extension QooMetaKit.BookMetadata.Field {
    /// qooViewer で値をいくつも持てる欄(著者・原作・情報)。qooMeta 0.3.0 はシリーズと巻数のほか全部に許す(`holdsSeveral`)が、
    /// qooViewer ではタイトル・ジャンル・イベントを 1 つに固定する(利用者の判断 2026-10-01: 複数必要とする状況が思い浮かばない。
    /// 原作は「よろず」と書かれた本に複数の原作が混ざっていることがあるので複数)。
    var holdsSeveralInQooViewer: Bool { self == .authors || self == .source || self == .info }
}

nonisolated extension Confirmation {
    /// qooViewer の欄の形に揃えた直した欄: 1 つに固定した欄(タイトル・ジャンル・イベント)は先頭の値だけ、足したシリーズは持たない。
    /// 保存データの JSON や、以前の作業で DB に入った直した欄に、qooMeta の形のまま複数の値・足したシリーズがあっても、画面に出ない
    /// 値として qooMeta へ渡り続けないように(`BookMetadata.edits`・`MetadataEdits` が読むときに通す)。
    var restrictedToQooViewerFields: Confirmation {
        var fields = self.fields
        var changed = false
        for field in QooMetaKit.BookMetadata.Field.allCases where field.holdsSeveral && !field.holdsSeveralInQooViewer {
            if let values = fields[field], values.count > 1 {
                fields[field] = Array(values.prefix(1))
                changed = true
            }
        }
        if !fields.alternateSeries.isEmpty {
            fields.alternateSeries = []
            changed = true
        }
        return changed ? withFields(fields) : self
    }
}
