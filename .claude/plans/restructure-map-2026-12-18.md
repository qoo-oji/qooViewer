# 全体の組み直しの構成図(2026-12-18、案)

- 依頼: 共通部品の呼び出しの調査と、型・責務の分け方の調査(`refactoring-survey-2026-12-18.md`)を合わせて、全体をきれいに組み直す。
- 決まり: .claude/requirements.md の Q02・Q07・Q09・Q39・Q42、今回足した Q43(ゴミ箱 = 削除)と Q44(呼び出し元が 1 つになった共通部品は機能へ戻す)。
- 見え方: 変わってよいと依頼者が言ったのは、ゴミ箱の扱いの統一で変わる所だけ(5 節)。ほかは変えない。
- この文書は形の合意のためのもの。段ごとの計画は合意の後で `scripts/dev/make-plan.py` で作る。

## 1. 目標の形(領域ごと)

| 領域 | 今 | 後 | 持ち主(後) | 調査の番号 |
|---|---|---|---|---|
| 本の今の場所(窓口 C) | `ItemStatus.judge` の答えを 15 か所がそれぞれ URL へ読み替える。ゴミ箱・判定できないときの扱いがばらばら。割り出してスコープの中で読む手順も各所が書く | 窓口 C が用途の答えを 2 つだけ返す: ① 使える場所(ゴミ箱の中は無い)、② 保存データを残す・追うための場所(ゴミ箱の中も追う)。「割り出してスコープの中で読む」入口を足す。`BookURLResolver`・`LayoutStore.resolvedURL`・`CollectionStore.existingURL`・`StoredBookLocator.resolveNow`・`LibraryImportExportService.locate` などの包みを消す | `Services/Identity/`(窓口 C) | R6 |
| 本を開く | `AppState`(およそ 1,500 行)・`QooViewerApp`・`AppDelegate`・`BookWindowOpener` に分かれ、窓を作る経路が 2 本。開く前の確かめ(待ち札・期限・待った後の確かめ・結果の振り分け)がコレクション・スマートライブラリ・履歴・編集ウインドウ・サイドパネルで 5 通り、答えの型が 4 つ | 「本を開く」を 1 つの型にする(どの窓で・窓を作るか・待つ・後の依頼が勝つ・シークレットへ回す・開く前の確かめ)。窓を作る経路は 1 本。確かめの材料(ブックマークかパスか)と無いときの文言だけを呼ぶ側が渡す。`AppState` は窓の状態だけ | 新しい型 1 つ(`App/` か `ViewModels/`) | R2・R9 |
| 保存データの書き手 | ブックマークの行をストアの外(`ViewerViewModel`)が書き、知らせも自分で出す(知らせ忘れの不具合 2 回)。読書位置はストアが無く 3 か所が直接書く。知らせの中身は文字列の鍵 | 表ごとに書く口を 1 つ(ストア)にし、知らせはその口だけが出す。読書位置のストアを作る。知らせの中身は型にする | 各ストア(+ 読書位置のストア) | R10 |
| ファイル操作 | 取り消しの「作ったそのものか確かめ、違えば理由」が 5 回(毎回 `FileSystem.run` 2 回)。コピーの取り消しは `trashCreated` の写し。ロックされた項目の確認が 4 回 | 確かめは 1 つの関数・`FileSystem.run` 1 回。コピーの取り消しは `trashCreated` を呼んでから元を戻す。ロックの確認は選び方を引数に取る 1 つの関数 | `ViewModels/FileCommands/`・`FileBrowserOperations`(機能の中) | R7・R8 |
| ファイルの窓の使い方 | `FileSystem.run { _ in }` が 27 か所(窓を通さずに読む・ファイルに触らない計算) | 読むものは窓に入口を足して通す。計算だけのものは 1 件ずつ確かめて、`FileSystem` の枠から出すか決める | `Services/FileSystem/` | R11 |
| ウインドウの端の自動表示 | `ViewerView` に 2 つ、`ContentView` に 1 つ。`AppState` の値と閉包で譲り合う | ウインドウごとに 1 つの型。3 つの部品はそこへ登録し、譲り合いはその中で決める | 新しい型 1 つ(呼び出し元 2: `ViewerView`・`ContentView`) | R1 |
| ビューア | `ViewerView` 4,450 行・`ViewerViewModel` 4,248 行 | `ViewerView` から書き出しの流れ・拡大とスクロールの計算を出す。`ViewerViewModel` から本の中の書誌・目次の取り込み、スライドショー、見開きの組み立てを出す | ビューアの機能の中の型 | 2 節 |
| アプリの外枠 | `QooViewerApp.body` にメニューバーの全部(およそ 1,280 行)。`AppState` にメニューへの橋渡しの値 | メニューごとに `Commands` の型。橋渡しの値は 1 つの型 | `App/` | 2 節・R4 |
| コレクション | `CollectionStore` 2,534 行(行の窓のほかに同期・実在の確かめ・掃除・取り消し) | 同期と実在の確かめと掃除を 1 つの型、取り消しの控えと復元を 1 つの型 | コレクションの機能の中 | 2 節 |
| ページの読み込み | `PageLoader` 2,341 行(寸法の下調べと保存・PDF の文書の控えを含む) | 寸法の下調べと保存、PDF の文書の控えを外へ(アクタの境界は保つ) | 読み込みの機能の中 | 2 節 |
| ファイルブラウザのツリー | `Coordinator` 1,476 行(表示の代理がツリーの中身・サーバーの発見まで持つ) | ツリーの中身(行の木・読み込み・見張り)を 1 つの型、サーバーの発見と接続を 1 つの型。代理は表示だけ | ファイルブラウザの機能の中 | 2 節 |
| ファイルブラウザの状態 | `FileBrowserState` 1,697 行(一覧の状態と「表示への依頼」が同居) | 表示への依頼(スクロール・焦点・クイックルック・名前の変更)を 1 つの型 | ファイルブラウザの機能の中 | 2 節 |
| サムネイル | 控えの手順が 3 回 | 控えの手順を 1 つの関数、作り方だけを渡す | `FileBrowserThumbnailProvider` の中 | R12 |
| 設定 | `AppPreferences` がキャッシュへ設定を当てる処理まで持つ | 当てる処理をキャッシュの側(または `AppStores`)へ | 各キャッシュ | 2 節 |
| 保存データの書き出し・読み込み | 1 つの表の書き出しと読み込みが離れている。4 関数が同じストアの組を引数で受ける | 表ごとに並べる。ストアの組を 1 つの値に | `LibraryImportExportService` | 2 節 |
| 意味の無い分割 | キーとマウスの対の関数、`AppState` の 3 つの設定関数、テストの比べ相手だけの並べ方、`ImageExporter` の同じ 2 関数、書き出しの依頼の型 2 つ、`LayoutStore` の列だけ違う 4 関数 | 1 つにする | それぞれの型の中 | R4 |
| 置き場所 | ストアが `ViewModels/` にある | 動かすかは依頼者が決める(優先度は低い) | ― | R5 |

## 2. 共通部品の棚卸し(Q44: 組み直しの後に呼び出し元が 1 つになるものは機能へ戻す)

この枝で作った共通部品と、組み直しで呼び出し元が変わる既存の部品。呼び出し元は型を使うファイルの数(定義のファイルを除く。2026-12-18 に数えた)。

| 部品 | 今の呼び出し元 | 組み直しの後 | 判断 |
|---|---|---|---|
| `BookOpenPanel` | 2(`AppState`・`QooViewerApp`) | 1(「本を開く」の型) | 機能へ戻す |
| `OpenFailureNotice` | 3(`RecentFilesStore`・`QooViewerApp`・`FileBrowserActions`) | 「本を開く」の型の確かめの結果の文言になる | 機能へ戻す(「本を開く」の型の中へ) |
| `BookWindowOpener` | 17 | 17 のまま(呼び先が「本を開く」の型になる) | 「本を開く」の型に統合する(この型を土台にするか、新しい型へ移すかは段 2 の計画で決める) |
| `EditorBookOpening`・`StoredBookLocator` | 1(`BookmarkListView`)・編集ウインドウ | 「本を開く」の型の確かめに吸収 | 消す |
| `CollectionItemOpenProbe`・`CollectionItemOpenTracker`・`SmartBookOpenProbe` | コレクション・スマートライブラリ | 同上 | 消す(材料を渡す形だけ残す) |
| `BookURLResolver`・`LayoutStore.resolvedURL`・`CollectionStore.existingURL`・`BookLocationResolver` | 書き出し・編集ウインドウ・コレクション | 窓口 C の 2 つの答えに吸収 | 消す(`BookLocation` はコレクションの表示の型として残すか、窓口 C の答えと 1 つにするかは段の計画で決める) |
| `ConcurrencySlots` | 2(`CollectionTileImageStore`・`PageLoader`) | 2 | 残す |
| `PageRotationMenuItems` | 2(メニューバー・右クリック) | 2(メニューバーは `Commands` の型へ移るだけ) | 残す |
| `FileBrowserPaneRequests`・`FileBrowserPaneKeys`・`FileBrowserPaneDisplay` | 2(アイコン表示・リスト表示) | 2 | 残す |
| `NavigationHistory` | 2(サイドパネル・ファイルブラウザ) | 2 | 残す |
| `HistoryEntryLabel`・`HistoryEntryMenuItems` | 2(サイドパネル・履歴の吹き出し) | 2 | 残す |
| `PageAspectSampler` | 2 | 2 | 残す |
| `ImageFileFormat` | 2 | 2 | 残す |
| `CollectionMoveMenu`・`CollectionRenameSheet` | 2・2 | 2 | 残す |
| `BookExportSource`・`ExportText`・`BookExportInput`・`BookExportError` | 3〜6 | 同じ | 残す |
| `ContextMenuTargets`・`TypeSelect`・`DisplayDateFormat`・`FileURLTransfer`・`PageHoverPreview` の 3 型・`DiskCacheFolder`・`DiskCacheBudget`・`SavedSettingBinding`・`PageFileName`・`ToastState`・`EventMonitor`・`ChoosingPanel` | 3〜20 | 同じ | 残す |
| 既存の関数に足したもの(`ImageDecoder.encodedData`・`BookLoader.book(at:)`・`PageOrder.canonicallySorted`・`FileSystemChange.relocating` ほか) | 未集計 | ― | 段の計画を作るときに台帳から数える |

## 3. 段の順(依存の向き)

| 順 | 段 | 先に要るもの | 見え方の変化 |
|---|---|---|---|
| 1 | 窓口 C の 2 つの答えと「スコープの中で読む」入口。15 か所の読み替えを置き換える | ― | 5 節の 5 か所 |
| 2 | 「本を開く」の型(開く前の確かめ 5 通り・窓を作る経路 2 本・`AppState` の開く処理をまとめる)。`BookOpenPanel`・`OpenFailureNotice`・`BookWindowOpener` を中へ戻す | 1 | 無い |
| 3 | 保存データの書き手(ブックマーク・読書位置のストア、型付きの知らせ) | ― | 無い |
| 4 | ファイル操作(R7・R8)、サムネイル(R12)、ファイルの窓の使い方(R11) | ― | 無い |
| 5 | 端の自動表示(R1)、アプリの外枠(メニューの `Commands`・橋渡しの値・R4 の `AppState` の分) | 2 | 4 か所(`app-shell-plan-2026-12-20.md` の表 2、V1〜V4) |
| 6 | 大きい型の切り分け(ビューア・コレクション・ページの読み込み・ツリー・ファイルブラウザの状態・設定・書き出しと読み込み)と残りの R4 | 1〜5 | 無い |

- 段ごとに: 見える振る舞いは 5 節のほか変えない、1 段に 1 つの領域、前後のコードの量を数える(`make-plan.py --count`)、全体のテスト・`check-all.sh`・台帳。
- 4 と 3 は 1・2 と独立していて、どの順でもよい。

## 4. 変えないもの(調査で理由を確かめた)

- サイドパネルのフォルダ一覧と `FileBrowserState` を 1 つにしない(読み直しの契機が意図して違う)。
- 本の中身の一覧の戻る/進むを `NavigationHistory` にしない(戻る先がルートからの道筋を兼ねる)。
- 編集ウインドウ左右の、共有部品を呼ぶ数行の関数。

## 5. 見え方が変わる所(Q43、依頼者が了承)

| 所 | 今 | 後 |
|---|---|---|
| 書き出しの一覧 | ゴミ箱の本も出る | 出ない |
| 保存データの読み込み | ゴミ箱の中の場所へ結び付ける | 結び付けない(元の場所のまま。戻せばつながる) |
| ホームのインスペクタ | ゴミ箱かを見ずに、記録した場所の情報を出す | ゴミ箱の本は出さない |
| 書き出しのカバーに選んだ画像ファイル | ゴミ箱の中の画像も使う | 使わない |
| 同期しているコレクションのゴミ箱の本・フォルダ | 淡色で残し、「確認…」の一覧に出さない | 削除と同じく「確認…」の一覧に「見つかりません」として出す(docs/14 の表 1157・1172・1205・1209 を直す) |
