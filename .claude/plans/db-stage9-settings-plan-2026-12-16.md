# DB 段 9: 設定の窓口

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| 1 | 設定(UserDefaults)の窓口 `SavedSettings` を Services/Persistence/ に置く。機能は鍵の文字列と値の型だけを使い、`UserDefaults` の型・`.standard`・`object(forKey:)` などを持たない。窓口の外に残すのは表 7 の例外だけ |
| 2 | 窓口の口は操作ごとに 1 つ: 読む `value(forKey:)`(型は値から決まる。Bool・Int・Double・String・Data・[String]・[Data]・[String: Data])・書く `set(_:forKey:)`・消す `remove(forKey:)`・JSON で読む `decoded(_:forKey:)`・JSON で書く `encode(_:forKey:)`・全部消す `removeAll(keeping:)`・アプリの保存先か `isApp`。アプリの保存先は `SavedSettings.app`、テストの使い捨ては `SavedSettings(suiteName:)` |
| 3 | 鍵の文字列・保存する値の種類・読み書きの回数とスレッド(呼んだスレッドでそのまま)は変えない。窓口は写しを持たない |
| 4 | 環境設定の書き出し・取り込み(`SettingsBackup`。接頭辞 `qooViewer.pref.` とキー割り当ての 6 キーで拾う決まり)は窓口のフォルダへ移し、口は `SavedSettings` を受け取る |
| 5 | I13(主計画「## 見える振る舞い」、2026-12-14 に依頼者が「よい」): スマートライブラリ・よく使う項目・自動リネームの規則の JSON が読めなかったとき、窓口が元の値の写しを残す。窓口へ移した後の別のコミットにする(主計画の「移す前の今のコードの上に」から順を変える ―― 表 7) |
| 6 | 見える振る舞い・保存データは変えない。変わる所は表 2 だけ |
| 7 | 窓口の外に残すのは NSTableView の列の保存(主計画で受け入れ済み)と、表 7 の見送りの 5 つ(`@AppStorage` の 2 つと同じ鍵へ書く SettingsNavigator・Sparkle の口・`CFPreferencesCopyValue`・`register(defaults:)`・テストが保存先そのものを見る所)。CI の台帳の材料で、PREF の層の参照が窓口のフォルダの外にこれらだけであることを確かめる |
| 8 | 提案 §6.5 の形(型付きの鍵 `SettingKey<Value>` に既定値・範囲の丸め・変化の知らせを持たせる)は採らない。鍵は文字列のまま、既定値と丸めは読む所(AppPreferences の init など)に残し、変化の知らせの口は作らない(表 7) |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| 1 | スマートライブラリ(`qooViewer.smartLibrary.store`)・よく使う項目(`qooViewer.fileBrowser.favoriteLocations`)・自動リネームの規則(`qooViewer.fileBrowser.autoRename.rules`)の JSON が読めないと、黙って空で始め、次の保存で元の値を上書きする | 読めなかった元の値を、同じ鍵の名前に `.unreadable-<日時>` を付けた鍵へ写してから空で始める(同じ中身の写しが既にあれば足さない)。知らせは足さない。写しは全削除で消え、書き出しには入らない(接頭辞の外) | 保存データ(UserDefaults の鍵が 1 つ増える) | 無し(保存データだけ) | docs/06-persistence.md:19・20・30 |
| 2 | (主計画の見える振る舞いに無い新しい差。合意を受けたら主計画へ I18 として足す)環境設定のうち `bool(forKey:)` で読む 6 つ(`privateAppearanceInitialized`・`launchInPrivateMode`・`secretFolder.opensInPrivateWindow`・`hideToolbar`・`hideProgressBar`・`hideSidePanel`)は、真偽値でない値(文字列 "YES"・"1"、数 2)を真と読む。同じ `hideToolbar` などを AppPreferences の init は真偽値だけ読む(読む所で答えが割れる) | どの読みも真偽値だけを読み、ほかの種類は値が無いのと同じ(既定値)。真偽値で保存した値の答えは変わらない | 画面: 手で書き換えた保存データの JSON から、手元に値の無い鍵へ別の種類の値を取り込んだときだけ | 環境設定の 6 項目(シークレットの外観・起動の形・ツールバー・プログレスバー・サイドパネルの隠し) | docs/08-export-and-import.md:336-347 |
| 3 | コードの量(99d72f99 から --count で数える) | 行 +47(+441 −394)・型 +2(`SavedSettings`・`SettingValue`)・func +12(+31 −19)。見込み(行 +90 前後・func +8 前後)より行は少なく func は多い ―― JSON の読み書きを窓口へ寄せて各ストアの行が減り、窓口の `==`・`hash`・`read` が足された | 無し | 無し | 無し |

## 表 3 窓口の形

| 口 | シグネチャ |
|---|---|
| SavedSettings | `nonisolated struct SavedSettings: Hashable, @unchecked Sendable`(`static let app: SavedSettings`。`init(suiteName: String)` はテストの使い捨ての領域。同じ保存先なら等しい ―― LastActiveBookStore が保存先ごとの表の鍵にする。`let store: UserDefaults` は窓口の中の SettingsBackup と、テストが保存の生の姿を確かめる所(表 7 の例外)だけが読む) |
| SettingValue | `nonisolated protocol SettingValue: Sendable`(Bool・Int・Double・String・Data・[String]・[Data]・[String: Data] が準拠。String だけは数を文字にして読む ―― 今の `string(forKey:)` と同じ) |
| value | `func value<V: SettingValue>(forKey key: String) -> V?` |
| set | `func set<V: SettingValue>(_ value: V, forKey key: String)` |
| remove | `func remove(forKey key: String)` |
| decoded | `func decoded<T: Decodable>(_ type: T.Type, forKey key: String, keepsUnreadable: Bool = false) -> T?`(`keepsUnreadable` は表 2 の 1 の 3 つだけが true) |
| encode | `func encode<T: Encodable>(_ value: T, forKey key: String)` |
| removeAll | `func removeAll(keeping keys: [String])`(保存先の領域を丸ごと消し、`keys` の値だけ書き戻す。全削除とテストの領域の後始末) |
| SettingsBackup | `enum SettingsBackup`(窓口のフォルダへ移す。`static func export(from defaults: SavedSettings) -> ExportedSettings` と `static func apply(_ settings: ExportedSettings, to defaults: SavedSettings) -> Int`。全部の鍵を読む `dictionaryRepresentation()` は窓口の中だけで使う) |
| isApp | `var isApp: Bool { get }`(アプリの保存先なら true。テストの領域で外へ出る副作用を止める所が読む) |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| 真偽値の読み | `object(forKey:) as? Bool ?? 既定`(環境設定の鍵で約 43)・`bool(forKey:)`(22。うち環境設定の鍵 6) | 真偽値だけを読む・`bool(forKey:)` の読み方(数と文字列も真偽に直す)に揃える | 6・43 | 真偽値だけを読む | 2 |
| 整数の読み | `object(forKey:) as? Int`(2。うち環境設定の鍵 1 ―― AppearanceSettings.swift:719)・`integer(forKey:)`(1。環境設定の外の鍵 ―― CollectionCoverExtractor.swift:988) | 整数だけを読む・`integer(forKey:)` の読み方(小数を切り捨てる)に揃える | 0・1 | 整数だけを読む | 無し |
| JSON の読み書き | 機能ごとに `data(forKey:)` + `JSONDecoder().decode`(11)と `JSONEncoder().encode` + `set`(10)。どれも既定の符号化 | 窓口の `decoded` と `encode`・機能ごとのまま | 0・0 | 窓口の `decoded` と `encode` | 無し |
| 保存先が実物か | `defaults === UserDefaults.standard`(4: AppearanceSettings.swift:738・CollectionCoverExtractor.swift:349・853・LibraryImportExportService.swift:814)・AppPreferences の `sharesGlobalState`(:1364) | 窓口の `isApp`・呼ぶ側が印を受け取る | 0・0 | 窓口の `isApp` | 無し |
| 全部消す | 全削除が `removePersistentDomain(forName: domainName ?? bundle id)` の後にアクセス権を書き戻す(QooViewerApp.swift:575-581)・テストの領域を `removePersistentDomain(forName:)` で消す(TestDefaultsPool) | 窓口の `removeAll(keeping:)`・領域の名前を呼ぶ側が渡すまま | 0・0 | 窓口の `removeAll(keeping:)` | 無し |
| SwiftUI の画面の状態の束縛 | `@AppStorage`(SettingsView.swift:37・ResourceMonitorView.swift:71)と、同じ鍵へ書いて切り替える SettingsNavigator.swift:97・105 | 今のまま(表 7 の例外)・窓口に変化の知らせを足して束縛を作る・ビューの `@State` と窓口の読み書き | 0・0・1 | 今のまま(表 7 の例外) | 無し |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 |
|---|---|
| qooViewer/Services/Persistence/SavedSettings.swift | (ファイルの先頭) |
| qooViewer/Services/Persistence/SavedSettings.swift | app |
| qooViewer/Services/Persistence/SavedSettings.swift | store |
| qooViewer/Services/Persistence/SavedSettings.swift | domainName |
| qooViewer/Services/Persistence/SavedSettings.swift | init |
| qooViewer/Services/Persistence/SavedSettings.swift | isApp |
| qooViewer/Services/Persistence/SavedSettings.swift | value |
| qooViewer/Services/Persistence/SavedSettings.swift | set |
| qooViewer/Services/Persistence/SavedSettings.swift | remove |
| qooViewer/Services/Persistence/SavedSettings.swift | decoded |
| qooViewer/Services/Persistence/SavedSettings.swift | encode |
| qooViewer/Services/Persistence/SavedSettings.swift | removeAll |
| qooViewer/Services/Persistence/SavedSettings.swift | keepUnreadable |
| qooViewer/Services/Persistence/SettingsBackup.swift | (ファイルの先頭) |
| qooViewer/Services/Persistence/SettingsBackup.swift | isBackupKey |
| qooViewer/Services/Persistence/SettingsBackup.swift | export |
| qooViewer/Services/Persistence/SettingsBackup.swift | apply |
| qooViewer/Services/Persistence/SettingsBackup.swift | shouldImport |
| qooViewer/ViewModels/AppPreferences.swift | storedDouble |
| qooViewer/ViewModels/AppPreferences.swift | storedMegabytes |
| qooViewer/ViewModels/AppPreferences.swift | isPrivateModeDefault |
| qooViewer/ViewModels/AppPreferences.swift | opensSecretFolderBooksPrivately |
| qooViewer/ViewModels/AppPreferences.swift | hiddenChromeDefaults |
| qooViewer/ViewModels/AppPreferences.swift | currentSecretFolderPrivatePlacement |
| qooViewer/Services/Persistence/SavedSettings.swift | == |
| qooViewer/Services/Persistence/SavedSettings.swift | hash |
| qooViewer/Services/Persistence/SavedSettings.swift | read |
| qooViewer/Services/Persistence/SettingsBackup.swift | excludedKeyMarker |
| qooViewer/Services/Persistence/SettingsBackup.swift | excludedKeys |
| qooViewer/Services/Persistence/SettingsBackup.swift | keyBindingKeys |
| qooViewer/Services/Persistence/SettingsBackup.swift | preferencePrefix |
| qooViewer/App/AppStoresDependencies.swift | (ファイルの先頭) |
| qooViewer/Services/LibraryImportExportService.swift | (ファイルの先頭) |
| qooViewer/ViewModels/LastActiveBookStore.swift | lastRecorded |
| qooViewer/ViewModels/LastActiveBookStore.swift | recordGenerations |
| qooViewerTests/SavedSettingsTests.swift | 窓口のテストを足す(新) |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| SettingsBackup | settingsRoundTrip(既存、LibraryBackupTests。環境設定の書き出しと取り込みが往復する) | CI |
| SavedSettings | appAndSuiteAreSeparate(`app` の `isApp` は true、`init(suiteName:)` は false で、書いた値が互いに見えない) | CI |
| SettingValue | eachKindRoundTrips(8 つの種類を書いて同じ値で読める。String は数を文字にして読む) | CI |
| value | eachKindRoundTrips(値の無い鍵は nil) | CI |
| set | eachKindRoundTrips(書いた値を別の `SavedSettings(suiteName:)` から読める) | CI |
| remove | eachKindRoundTrips(消した鍵は nil) | CI |
| decoded | jsonRoundTripsAndKeepsUnreadable(符号化した値が戻る。読めない値は `keepsUnreadable` のときだけ写しが残り、同じ中身は 1 つ) | CI |
| encode | jsonRoundTripsAndKeepsUnreadable(符号化した値が戻る) | CI |
| removeAll | removeAllKeepsNamedKeys(指定した鍵だけ残り、ほかは消える)と既存の aFullResetKeepsOnlyTheGrantedFolders(StoreRecoveryTests。全削除でアクセス権が残る) | CI |
| isApp | appAndSuiteAreSeparate(`isApp` の答え) | CI |
| 真偽値の読み | boolReadsOnlyBools(文字列 "YES"・数 2 は nil、真偽値は同じ値) | CI |
| 整数の読み | eachKindRoundTrips(整数は同じ値、小数 2.5 は Int として nil) | CI |
| JSON の読み書き | jsonRoundTripsAndKeepsUnreadable(窓口の往復)と既存のストアのテスト(SmartLibraryTests・RecentFilesAndAccessTests・KeyBindingStoreTests・FileBrowser/AutoRenameServiceTests が保存して開き直す) | CI |
| 保存先が実物か | appAndSuiteAreSeparate(`isApp`)と既存の AppPreferencesTests(テストの領域では外への副作用が走らない) | CI |
| 全部消す | removeAllKeepsNamedKeys(窓口)と既存の aFullResetKeepsOnlyTheGrantedFolders(StoreRecoveryTests。全削除の予約の後に環境設定が消え、アクセス権が残る) | CI |
| SwiftUI の画面の状態の束縛 | appStorageKeysStayAsTheyWere(`SettingsNavigator.selectedPaneDefaultsKey` と `ResourceMonitorFolding.defaultsKey` の鍵の名前が main と同じ ―― 変えない所の確かめ) | CI |
| 1 | unreadableUserDataIsKept(3 つのストアに読めない JSON を置いて作ると、写しの鍵に元の値が残り、ストアは空で始まる。2 回作っても写しは 1 つ) | CI |
| 2 | boolReadsOnlyBools(テストの領域に文字列 "YES"・数 2・真偽値を置くと、窓口の読みと AppPreferences の init の読みが同じ答え ―― 前の 2 つは既定値、真偽値はその値。static の読みは同じ `value(forKey:) as Bool?` を通るので別に確かめない) | CI |
| 3 | eachKindRoundTrips(数は --count。振る舞いはテストで確かめない) | CI |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 見送り | `NSTableView` の列の保存(`autosaveName`・`autosaveTableColumns`)は窓口の外に残す | フレームワークが自分で UserDefaults に書く画面の状態で、窓口を通す口が無い(FileBrowserListView.swift:85-86・MetadataBookTable.swift:223・SmartLibraryListView.swift:117-118)。主計画の段の一覧の 9 で受け入れた例外 |
| 見送り | `@AppStorage` の 2 つと、同じ鍵へ書いて画面を切り替える SettingsNavigator の 2 か所は窓口の外に残す | SwiftUI の束縛が UserDefaults を直に見て、ほかから書かれた値も拾う(SettingsNavigator.swift:30-34)。折り畳み(ResourceMonitorView.swift:71)はサイドパネル・インスペクタの複数の窓で同時に出て、束縛で揃う。窓口へ移すと変化の知らせという新しい口が要る(表 4)。どちらも画面の状態で保存データの書き出しに入らない(ResourceMonitorView.swift:211-213) |
| 見送り | Sparkle の `clearFeedURLFromUserDefaults()`(AppUpdater.swift:89)は窓口の外 | Sparkle が自分の鍵を消す口で、アプリは鍵も値も持たない |
| 見送り | `CFPreferencesCopyValue` で全アプリ共通の `AppleLanguages` を読む所(FinderAliasName.swift:46-47)は窓口の外 | 読むのは OS の共通の領域(`kCFPreferencesAnyApplication`)で、このアプリの保存データではない |
| 見送り | `register(defaults:)` の `NSInitialToolTipDelay`(QooViewerApp.swift:2750-2752)は窓口の外 | 登録の領域はプロセスの間だけで、保存されない。AppKit が読む鍵 |
| 根拠を求められた判断 | OS が読む鍵(アプリの領域に書く `AppleLanguages`、読むだけの `AppleInterfaceStyle`)は窓口を通す | 今の保存先(UserDefaults.standard)と同じなので答えは変わらない(AppLanguage.swift:44・96-104、WindowChrome.swift:90)。保存先を UserDefaults の外へ載せ替える予定は無い(主計画「### 3. DB の構成」の表: 設定は UserDefaults のまま) |
| 根拠を求められた判断 | 窓口は呼んだスレッドで UserDefaults を読み書きする(メインの外へ移さない)。前後の計測もしない | 試作の実測で読みは 1 万回 4.1 ms、書きは 1 万回 641 ms(1 回 約 64 µs)(提案 §6.6 の表)。いちばん多く書く取り込み(`SettingsBackup.apply`、環境設定の鍵 200 余り)でも約 16 ms。窓口は今の読み書きをそのまま呼ぶので、回数もスレッドも変わらない(表 1 の 3) |
| 見送り | テストが保存先そのものを確かめる所(`PreferencesSuite.storedDomain` の `persistentDomain(forName:)`、AppLanguageTests の `AppleLanguages`)は UserDefaults のまま。保存の生の値・全部の鍵を見る所(LibraryBackupTests の `dictionaryRepresentation` と `object(forKey:)` の往復、ExternalMoveTests の移し終えた鍵が無いこと、AppPreferencesTests の実物の保存先が変わらないこと)は `SavedSettings.store` を直に読む | 「この領域に書かれたか」は保存先の形そのものを見る確かめで、`object(forKey:)` は共通の領域へ抜ける(PreferencesSuite.swift:37-42)。保存先を替えるときは窓口のテストと一緒に変わる |
| 範囲外 | JSON に持つパスの付け替え(SmartLibraryStore.relocate :198・FavoriteLocationStore.relocate :136・AutoRenameStore :126・:151) | パスの扱いの共通化(同定・追従の作業)と段 11 の範囲。この段は保存の口だけを替え、中身の値は変えない(db-instructions-audit-2026-12-15.md の X8) |
| 根拠を求められた判断 | I13 を段 10 から段 9 へ移す | 主計画は I13 を段 10(文書の窓口)に置いたが、対象の 3 つは UserDefaults の JSON で(docs/06-persistence.md:19・20・30)、読む口はこの段の `decoded` になる。段を足さず、この段の中の別のコミットにする |
| 根拠を求められた判断 | 提案 §6.5 の型付きの鍵(既定値・丸め・変化の知らせを持つ)を採らない | 既定値の正典は AppPreferences の init の `?? 既定値` だけと決めてある(docs/06-persistence.md:412-415)。丸めは読む所で行う決まり(.claude/rules/persistence-and-saved-data.md)。UserDefaults の変化を見ている所は今のコードに無い(`didChangeNotification`・KVO の参照 0)ので、知らせの口は新しい振る舞いになる(CLAUDE.md「add no behaviour, states」)。型付きの鍵にすると鍵 218(台帳 pref.tsv)の宣言と既定値をすべて書き直すことになり、窓口の役目(保存先を隠す)に要らない |
| 根拠を求められた判断 | I13 を窓口へ移した後のコミットにする(主計画の「移す前に」と逆) | 移す前に入れると、写しを残す処理を 3 つのストアにそれぞれ書き、次のコミットで窓口の `decoded` へまとめ直すことになる。順は主計画でも実装の都合で自分で決めたもの(主計画:1936)。見える変化を共通化のコミットと混ぜない(SPC-25)ことは別のコミットで守る |
| 根拠を求められた判断 | `SettingsBackup.apply` を束ねず、測り直さない | 提案 §6.5 の「数千件」は誤りで、取り込みで書くのは環境設定の鍵とキー割り当ての 6 つだけ(このアプリの鍵は全部で 218 ―― 台帳 pref.tsv)。1 回の書き込みの値は試作で測った(1 万回 641 ms)。窓口は同じ `set` を同じ回数呼ぶ(表 1 の 3) |
| 根拠を求められた判断 | 表 2 の 3(コードの量)に専用のテストを置かない | 数は make-plan.py --count が出す。テストで確かめる振る舞いが無い |
