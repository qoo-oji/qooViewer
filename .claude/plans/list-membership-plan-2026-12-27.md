# 本やフォルダの一覧に足す・消す・付け替える・戻すの共通部品化

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| R1 | フォルダが動いたときに付け替える相手の並びを、アプリの中の移動と外で見つけた移動で 1 本にする(監査 9) |
| R2 | 本の保存データを消す口は 1 つで、開いている本は消さず、残したことを言う(監査 21) |
| R3 | スマートライブラリの対象に足す 4 つの入口(ファイルブラウザ・サイドパネル・ドロップ・「フォルダを追加…」)を 1 つの手順に通し、足さなかった理由を言う(監査 23・34) |
| R4 | コレクションに足す手順(同期の断り・消えたコレクション・表紙の依頼・結果の文)を 1 つにする(監査 32 の周り。32 自体は PR #22 で直っている) |
| R5 | フォルダの一覧を持つ店は、同じ場所かを `PlaceKey` だけで決める。よく使う項目・スマートライブラリ・シークレットフォルダは、足す・調べる・読み込む・付け替えるを同じ手順で行う(監査 39) |
| R6 | 取り消しを待つ間に動いた本は、どの削除でも新しい場所へ戻す(監査 40) |
| R7 | 閉じた補助ウインドウは、確認の相手・選択・前回の結果を持ち越さない(監査 20・44) |
| R8 | 書き出しで求めた本の識別子は、どの種類でも記録へ戻す(監査 46) |
| R9 | コードを増やさない(P27)。機能と速さを落とさない(Q51)。保存データの形式を変えない。段は 1 つ(量の見込み: 表 5 のアプリの関数 81 個。同じ中身を持つ関数をまとめるので、行は減る見込み) |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| B1 | よく使う項目のフォルダを Finder で移す・名前を変えると、行は古い場所のまま残り、押すと上のフォルダが開く | 同じボリュームの中なら、シークレットフォルダなどと同じく、qooViewer に戻ったときに新しい場所へ変わる。移った先がもう登録済みなら 1 行にまとまる(アプリの中で移したときと同じ) | 画面・保存データ(よく使う項目のパス、追うためのブックマーク) | ファイルブラウザの左ペイン | docs/06-persistence.md:359-366。docs/15-file-browser.md:2184。MANUAL.md:1120 |
| B2 | フォルダが Finder で動いたと分かっても、自動リネームの「元の名前に戻した項目」とフォルダのアクセス権の一覧は古い場所のまま。戻した項目はまた名前を変えられうる。アクセス権は、起動かボリュームの着脱まで「許可なし」と答える | どちらもその場で付いていく。自動リネームの対象フォルダは今のまま(移動の提案で尋ねる) | 保存データ(除外の一覧)・画面 | 自動リネーム、環境設定「フォルダのアクセス権」 | docs/06-persistence.md:323-326。docs/15-file-browser.md:1672 |
| B3 | 「保存データの削除」は、ビューアで開いている本の保存データも消す。その本は、閉じるまで読書位置を保存できない | 開いている本は残し、確認の文に「1 冊はビューアで開いているため、保存データを残します。…」を添える(シークレットフォルダの設定と同じ文)。選んだ本がすべて開いているときは、その文だけを出して消さない。消す口の中で残すので、自動の片付け(本ではないフォルダの掃除・置き換えられた本)でも、開いている本は残る | 画面・保存データ | 環境設定「リセット」の「保存データの削除」、自動の片付け | docs/08-export-and-import.md:429。MANUAL.md:2754 の節 |
| B4 | 「履歴の削除」のウインドウを閉じて開き直すと、前の選択・検索・削除の確認が残る | 残らない(「保存データの削除」と同じ) | 画面 | 環境設定「リセット」の「履歴の削除」 | docs/03-architecture.md:198-201。docs/08-export-and-import.md:432 |
| B5 | 「保存データの書き出し」のウインドウを開き直すと、前回の「書き出しました」やエラーが残る | 残らない(読み込みのウインドウと同じ)。チェックした種類は今のまま残る | 画面 | 保存データの書き出し | docs/03-architecture.md:198-201 |
| B6 | スマートライブラリの対象に本のフォルダを足そうとしたとき: 「フォルダを追加…」は何でも足す(直下が画像だけのフォルダでは何も並ばない)。ドロップは音だけ。サイドパネルは下に短く言う。ファイルブラウザは、全部が本ならダイアログ、ほかに足せたものがあれば何も言わない | どの入口も足さず、画面の下に「「〈名前〉」は本なので、対象フォルダにできません。」と出す。「フォルダを追加…」だけは、足せば本が 1 冊でも並ぶフォルダ(画像フォルダの本の本棚など)は今のとおり足す(2026-12-27 のレビューで改めた)。ファイルブラウザのダイアログは無くなる。「フォルダを追加…」で選んだ応答しない場所のフォルダも、足さずに言う。すでに対象のフォルダだけを選んだ・落としたときは「すでに対象フォルダです」と言う(今はパネルが無言、ドロップが音だけ)。パネルで選び直すと読む許可が付くのは今のまま。ファイルだけを落としたときの音も今のまま | 画面・保存データ(対象フォルダ) | スマートライブラリ、ファイルブラウザ、サイドパネル | docs/14-library-collections.md:1612-1618。docs/15-file-browser.md:1015-1019。MANUAL.md:1145・1342 |
| B7 | 保存データの読み込みで、スマートライブラリの対象は、同じ場所でも書き方が違うと(`/private/var/…` と `/var/…` など)別のフォルダとして 2 行になる。よく使う項目と自動リネームの対象は、以前の書き方の行が手元に残っているときだけ同じことが起きる | 1 行のまま。ふつうのフォルダでは今と変わらない | 保存データ | 保存データの読み込み、自動リネームの設定 | docs/08-export-and-import.md:355-366 |
| B8 | 履歴・コレクション・グループの削除を取り消すまでの間に、その本や自動登録フォルダを移す・名前を変えると、古い場所で戻る | 新しい場所で戻る(ブックマークの取り消しと同じ)。コレクションの本の題も、ファイル名のままのものは新しい名前になる | 保存データ | 編集メニューの「取り消す」 | docs/09-ui-and-windows.md:969-976。MANUAL.md:989 の節 |
| B9 | 保存データの書き出しで調べた本の識別子を、読書位置だけは記録に残さず、書き出すたびに調べ直す | 記録のある本は残す(レイアウト・ブックマークと同じ) | 保存データ(記録の識別子) | 保存データの書き出し(画面は変わらない) | docs/08-export-and-import.md:286・346-347 |
| B10 | 「本を追加」パネルは、入っていた本の数を「1 冊はすでにコレクションに入っていました。」のように自前の文で言う。右クリックの「コレクションに登録」は、待つ間にコレクションが消えると何も言わない | パネルも、入らなかった本があるときは、ほかの入口と同じ文(「3 冊のうち 2 冊を…に登録しました(残りは…)」)で言う。全部入ったときは今までどおり何も出ない。消えたコレクションは、どの入口も「コレクションがもう無い」と言う | 画面 | 「本を追加」パネル、右クリックの「コレクションに登録」 | docs/14-library-collections.md:983-984。MANUAL.md:917 |

## 表 3 窓口の形

| 口 | シグネチャ | 既存の同じ働き(移す元の関数と行。無ければ「無し」と調べた共通部品の場所) |
|---|---|---|
| relocateSettings | `AppStores.relocateSettings(using: FileSystemChange)` private | `AppStores.receiveFoundMoves`(625-631 行)と `handleFileSystemChange`(738-748 行)の並び 2 本 |
| SavedFolder | `struct SavedFolder: Codable, Identifiable { id, path, url }` と `[SavedFolder]` の `folder(at:)`・`add(_:)`・`importBackup(paths:replacing:importable:)`・`relocated(using:)` | `FavoriteLocationStore.Item`・`SmartLibraryStore.Folder` と、両店の `add`・`addFolder`・`contains`・`containsFolder`・`importBackup`・`relocate` の中身。`SecretFolderStore` の `isListed`・`add(paths:)`・`remove`・`importBackup`・`relocate`(保存の形 `[String]` は変えず、`SavedFolder` の並びにして同じ手順を通し、パスだけを保存する) |
| target | `AutoRenameRule.target(at path: String) -> AutoRenameTarget?` | `AutoRenameStore` の `add`・`removeTarget(path:)`・`ruleContains`・`relocateTargets`・`relocate` と `AutoRenameService.addTarget` の `$0.path == path` 6 か所 |
| deleteAllData | `BookSavedDataEraser.deleteAllData(forBookIDs:)`(開いている本を除く)と `BookSavedDataEraser.openBooksNote(count:)` | `SecretFolderSettingsView` の `openSavedBookCount`・`deleteData` の絞り込みと、確認の文 2 つ |
| message | `SmartLibraryTargetAdding.Result.message(locale:)`(足したもの + 足さなかった理由)。`refusal(locale:)` は本だったもの・すでに対象のものも言う | `FileBrowserActions.addToSmartLibrary`・`bookFolderCannotBeSmartTarget`、`SidePanelView.addToSmartLibrary` の場合分け |
| place | `CollectionBookAdding.place(_ pending: CollectionStore.PendingItems, in: UUID, …) -> Result` | `CollectionBookAdding.add`(295-312 行)・`AddBooksPanel.addBooks`・`WelcomeDropHandling.addKnownBooks` の後半 |
| follow | `DataUndoStep.follow(_ notice: BookRelocationNotice)`。知らせは `DataUndoStack` が 1 回受けて、積んだものへ配る | `BookmarkDeletionUndo.followRelocation` と購読 |
| following | `BookRelocationNotice.following(_ rows: [Row], in: ItemRecords) -> [Row]`(行を移った先の行にし、残っている手がかりの記録も移す) | `BookmarkDeletionUndo.followRelocation` の中身、`RecordRow.relocated(to:)`、`ItemRecords.rekey` |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| 動いたフォルダの付け替え先 | 2(アプリの中・外) | 並びを 1 本にして両方が呼ぶ・外の側に足りないものを書き足す | 2・3 | 並びを 1 本にして両方が呼ぶ | B2(自動リネームの対象は尋ねる設計なので、アプリの中だけ。最後に開いた本は本の記録なので並びに入れず、外では今のまま、開いている本を除いた組だけに当てる) |
| 保存データの削除と開いている本 | 2(除く・除かない) | 消す口の中で除く・呼ぶ画面ごとに除く | 0・4 | 消す口の中で除く | 無し(B3 で揃う) |
| スマートライブラリの対象に足す | 4 | 手順と文を 1 つにする・足す手順だけ 1 つにする | 1・3 | 手順と文を 1 つにする | B6(対象フォルダの欄では、足せたものが目の前に並ぶので「追加しました」は出さない) |
| コレクションに足す | 3(右クリックとドロップ・パネル・ホームの中のドラッグ) | 入れる段から後を 1 つにする・文だけ 1 つにする | 1・3 | 入れる段から後を 1 つにする | B10(まだ行の無いコレクションは、パネルが作る) |
| フォルダの一覧 | 4(よく使う項目・スマートライブラリ・シークレットフォルダ・自動リネーム) | 3 店を同じ手順にし、自動リネームは比べ方を 1 つの関数にする・比べ方だけ揃える | 1・3 | 3 店を同じ手順にし、自動リネームは比べ方を 1 つの関数にする | B7(自動リネームの対象は、確認の印とボリュームを持つ) |
| 取り消しの控え | 3(ブックマーク・履歴・コレクション) | 積み場所が知らせを受けて配る・控えごとに受ける | 0・3 | 積み場所が知らせを受けて配る | 無し(B8 で揃う) |
| 閉じたときに捨てる | 2(捨てる・捨てない) | `auxiliaryWindowPresence` で捨てる・開くたびに中身を作り直す | 0・2 | `auxiliaryWindowPresence` で捨てる | 無し(B4・B5 で揃う) |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 | 共通部品との重なり(移す元・使う共通部品。無ければ「無し」と調べた場所。テストは「テスト」) |
|---|---|---|
| qooViewer/App/AppStores.swift | relocateSettings | 表 3 |
| qooViewer/App/AppStores.swift | followFolderSettingsMovedOutsideTheApp | テストから呼べるように見せる |
| qooViewer/Models/SavedFolder.swift | (ファイルの先頭) | 表 3(新しいファイル。比べ方は `PlaceKey`、付け替えは `relocated(using:)`) |
| qooViewer/Models/SavedFolder.swift | url | `FavoriteLocationStore.Item.url` を移す |
| qooViewer/Models/SavedFolder.swift | folder | 両店の `contains`・`containsFolder` から移す |
| qooViewer/Models/SavedFolder.swift | add | 両店の `add`・`addFolder` から移す |
| qooViewer/Models/SavedFolder.swift | importBackup | 両店の `importBackup` から移す |
| qooViewer/Models/SavedFolder.swift | relocated | 両店の `relocate` と `FileSystemChange.relocating` から移す |
| qooViewer/Models/SavedFolder.swift | id | 両店の型の欄 |
| qooViewer/Models/SavedFolder.swift | path | 両店の型の欄 |
| qooViewer/ViewModels/FavoriteLocationStore.swift | (ファイルの先頭) | `Item` を `SavedFolder` にする |
| qooViewer/ViewModels/FavoriteLocationStore.swift | items | 型だけ |
| qooViewer/ViewModels/FavoriteLocationStore.swift | url | 消す(`SavedFolder` へ) |
| qooViewer/ViewModels/FavoriteLocationStore.swift | init | 型だけ |
| qooViewer/ViewModels/FavoriteLocationStore.swift | add | 表 3 |
| qooViewer/ViewModels/FavoriteLocationStore.swift | importBackup | 表 3 |
| qooViewer/ViewModels/FavoriteLocationStore.swift | item | 型だけ |
| qooViewer/ViewModels/FavoriteLocationStore.swift | reconcileStartupFavorite | 消す(呼び出し元の `LibraryImportExportService.apply` へ戻す) |
| qooViewer/ViewModels/FavoriteLocationStore.swift | contains | 消す(呼び出し元の `canAddToFavoriteLocations` へ戻す。テスト用は `FavoriteLocationStoreForTesting.swift`) |
| qooViewer/ViewModels/FavoriteLocationStore.swift | path | 消す(`PlaceKey.spelling`) |
| qooViewer/ViewModels/FavoriteLocationStore.swift | importPath | 消す(`PlaceKey.spelling`) |
| qooViewer/ViewModels/FavoriteLocationStore.swift | relocate | 表 3 |
| qooViewer/ViewModels/SmartLibraryStore.swift | (ファイルの先頭) | `Folder` を `SavedFolder` にする |
| qooViewer/ViewModels/SmartLibraryStore.swift | url | 消す(`SavedFolder` へ) |
| qooViewer/ViewModels/SmartLibraryStore.swift | folders | 型だけ |
| qooViewer/ViewModels/SmartLibraryStore.swift | init | 型だけ |
| qooViewer/ViewModels/SmartLibraryStore.swift | importBackup | 表 3 |
| qooViewer/ViewModels/SmartLibraryStore.swift | containsFolder | 表 3 |
| qooViewer/ViewModels/SmartLibraryStore.swift | addFolder | 表 3 |
| qooViewer/ViewModels/SmartLibraryStore.swift | relocate | 表 3 |
| qooViewer/ViewModels/SecretFolderStore.swift | saved | `folders` を `SavedFolder` の並びにする(新しい、1 行) |
| qooViewer/ViewModels/SecretFolderStore.swift | isListed | `folder(at:)` を使う |
| qooViewer/ViewModels/SecretFolderStore.swift | add | `SavedFolder` の `add` を使う |
| qooViewer/ViewModels/SecretFolderStore.swift | remove | `folder(at:)` を使う |
| qooViewer/ViewModels/SecretFolderStore.swift | importBackup | `SavedFolder` の `importBackup` を使う |
| qooViewer/ViewModels/SecretFolderStore.swift | relocate | `SavedFolder` の `relocated` を使う |
| qooViewer/Services/FileOperations/FileSystemChange.swift | relocating | 消す(呼び出し元の `[SavedFolder].relocated` へ戻す) |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | appliedFavorites | 型だけ |
| qooViewer/Views/FileBrowser/FileBrowserTreeView.swift | init | 型だけ |
| qooViewer/Models/AutoRename.swift | target | 表 3 |
| qooViewer/ViewModels/AutoRenameStore.swift | relocateTargets | 比べ方を `PlaceKey` へ |
| qooViewer/ViewModels/AutoRenameStore.swift | add | `target(at:)` を使う |
| qooViewer/ViewModels/AutoRenameStore.swift | removeTarget | `target(at:)` を使う |
| qooViewer/ViewModels/AutoRenameStore.swift | relocate | 比べ方を `PlaceKey` へ |
| qooViewer/ViewModels/AutoRenameStore.swift | ruleContains | `target(at:)` を使う |
| qooViewer/ViewModels/BookSavedDataEraser.swift | openBookIDs | `ViewerViewModel.openBookIDs`(`pageListCache` と同じく既定の値。テストだけが別の値を渡す) |
| qooViewer/ViewModels/BookSavedDataEraser.swift | deleteAllData | 表 3 |
| qooViewer/ViewModels/BookSavedDataEraser.swift | openBooksNote | `SecretFolderSettingsView.deletionMessage` から移す |
| qooViewer/Views/SecretFolderSettingsView.swift | deletionMessage | 文を共通の口へ |
| qooViewer/Views/SecretFolderSettingsView.swift | openSavedBookCount | 消す |
| qooViewer/Views/SecretFolderSettingsView.swift | deleteData | 消す(呼び出し元の `body` へ戻す) |
| qooViewer/Views/LibraryCleanupWindow.swift | body | 確認の文(B3) |
| qooViewer/Views/HistoryCleanupWindow.swift | body | `auxiliaryWindowPresence` を付ける |
| qooViewer/Views/LibraryExportWindow.swift | body | `auxiliaryWindowPresence` を付ける |
| qooViewer/Views/Welcome/CrossFeatureActions.swift | refusal | 本だったものも言う |
| qooViewer/Views/Welcome/CrossFeatureActions.swift | message | 表 3 |
| qooViewer/Views/Welcome/CrossFeatureActions.swift | add | すでに対象のものにも読む許可を付ける(`FolderAccessStore.add`。パネルの今の働き)。消えたコレクションも `report` へ渡る(B10) |
| qooViewer/Views/Welcome/CrossFeatureActions.swift | secretRefusedMessage | 消す(呼ぶ所が 1 つになったので `refusal` へ) |
| qooViewer/Views/Welcome/CrossFeatureActions.swift | addedMessage | 消す(同じく `message` へ) |
| qooViewer/Views/Welcome/CrossFeatureActions.swift | body | 欄の宣言だけ(次の型の欄) |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | addDroppedFolders | 消す(ドロップとパネルが同じ関数を呼ぶ) |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | addFolder | 消す(呼び出し元のボタンへ戻す) |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | addFolders | `addDroppedFolders` の中身。`SmartLibraryTargetAdding.add` を使う |
| qooViewer/Views/Welcome/SmartLibrary/SmartLibraryPane.swift | body | 呼ぶ名前だけ |
| qooViewer/Views/SidePanelView.swift | addToSmartLibrary | 消す(呼び出し元の `linkedFeatureItems` へ戻す) |
| qooViewer/Views/FileBrowser/FileBrowserLibraryActions.swift | addToSmartLibrary | `Result.message` を使う |
| qooViewer/Views/FileBrowser/FileBrowserLibraryActions.swift | bookFolderCannotBeSmartTarget | 消す |
| qooViewer/Views/Welcome/HomeBookTransfer.swift | (ファイルの先頭) | `Result` の欄 |
| qooViewer/Views/Welcome/HomeBookTransfer.swift | message | 消えたコレクションの文を足す |
| qooViewer/Views/Welcome/HomeBookTransfer.swift | add | 後半を `place` へ |
| qooViewer/Views/Welcome/HomeBookTransfer.swift | place | 表 3 |
| qooViewer/Views/Welcome/HomeBookTransfer.swift | cache | 欄の宣言だけ(次の型の欄) |
| qooViewer/Views/Welcome/AddBooksPanel.swift | addBooks | 消す(呼び出し元の `add` へ戻す) |
| qooViewer/Views/Welcome/WelcomeView.swift | addDropped | 消えたコレクションの確かめと文の継ぎ足しを消す |
| qooViewer/Views/Welcome/WelcomeView.swift | addKnownBooks | `CollectionBookAdding.place` を使う |
| qooViewer/ViewModels/DataUndo/DataUndoStack.swift | relocationSubscription | `BookmarkDeletionUndo` から移す |
| qooViewer/ViewModels/DataUndo/DataUndoStack.swift | follow | `DataUndoStep` の口の宣言 |
| qooViewer/ViewModels/DataUndo/DataUndoStack.swift | push | 最初に積んだときに購読を始め、積んだものへ配る |
| qooViewer/ViewModels/DataUndo/DataUndoStack.swift | (ファイルの先頭) | import と `DataUndoStep` の口 |
| qooViewer/ViewModels/DataUndo/DataUndoSteps.swift | (ファイルの先頭) | 控えを持ち替えられる形にする |
| qooViewer/ViewModels/DataUndo/DataUndoSteps.swift | relocationSubscription | 消す |
| qooViewer/ViewModels/DataUndo/DataUndoSteps.swift | init | 閉包に控えを捕まえさせず、値を持つ |
| qooViewer/ViewModels/DataUndo/DataUndoSteps.swift | followRelocation | 消す |
| qooViewer/ViewModels/DataUndo/DataUndoSteps.swift | follow | 表 3 |
| qooViewer/ViewModels/DataUndo/DataUndoSteps.swift | following | 表 3 |
| qooViewer/ViewModels/DataUndo/DataUndoSteps.swift | undo | 控えの持ち方 |
| qooViewer/ViewModels/DataUndo/DataUndoSteps.swift | redo | 控えの持ち方 |
| qooViewer/ViewModels/DataUndo/DataUndoSteps.swift | discard | 控えの持ち方 |
| qooViewer/ViewModels/DataUndo/DataUndoSteps.swift | record | 控えを書き換えられるようにする |
| qooViewer/ViewModels/DataUndo/DataUndoSteps.swift | relocate | 控えを新しい場所へ書き換える閉包(ほかの 3 つと同じ控えを握る) |
| qooViewer/ViewModels/CollectionDeletionRecords.swift | (ファイルの先頭) | 控えの行を書き換えられるようにする |
| qooViewer/ViewModels/CollectionDeletionRecords.swift | follow | `BookRelocationNotice.following` を使う |
| qooViewer/ViewModels/CollectionDeletionRecords.swift | init | 欄の宣言だけ |
| qooViewer/ViewModels/CollectionDeletionRecords.swift | shortfall | 欄の宣言だけ(次の型の欄) |
| qooViewer/ViewModels/RecentFilesStore.swift | (ファイルの先頭) | `RemovalRecord` の行を書き換えられるようにする |
| qooViewer/ViewModels/RecentFilesStore.swift | records | 取り消しの控えが手がかりの記録へ届くように見せる |
| qooViewer/ViewModels/RecentFilesStore.swift | remove | 欄の宣言だけ(次の型の欄) |
| qooViewer/Services/Persistence/RecordRow.swift | relocated | 返す型を行の型そのものにする(ブックマークだけが持っていた同じ関数を消せる) |
| qooViewer/Services/Persistence/BookmarkRow.swift | relocated | 消す |
| qooViewer/Services/LibraryImportExport/ReadingStatesBackup.swift | exportReadingStates | 消す(呼び出し元の `buildExportFile` へ戻す。`ItemRecords.backfill` はそのまま使う) |
| qooViewer/Services/LibraryImportExport/LibraryImportExportService.swift | policy | 有無を確かめる綴りを `PlaceKey.spelling` へ(2 か所) |
| qooViewer/ViewModels/AppPreferences.swift | (ファイルの先頭) | コメントの型の名前だけ |
| qooViewer/ViewModels/FolderSettingBookmarks.swift | (ファイルの先頭) | コメントの列挙だけ |
| qooViewer/Services/Identity/ItemRecords.swift | Owner | コメントの列挙だけ |
| qooViewer/Localizable.xcstrings | (ファイルの先頭) | 使わなくなった文を消す |
| qooViewerTests/AppStoresWiringTests.swift | 外の移動の試験に、よく使う項目・除外を足す | テスト |
| qooViewerTests/LibraryCleanupTests.swift | 開いている本を残す試験を足す | テスト |
| qooViewerTests/LibraryBackupTests.swift | 書き方の違う同じ場所の試験を足す | テスト |
| qooViewerTests/DataUndoTests.swift | 履歴・コレクションの付け替えの試験を足す。`NoOpStep` に `follow` | テスト |
| qooViewerTests/MenuBarStateTests.swift | `MenuBarTestStep` に `follow` | テスト |
| qooViewerTests/SheetAndFeedbackPortTests.swift | `FailingStep` に `follow` | テスト |
| qooViewerTests/FileBrowser/FileBrowserIntegrationTests.swift | 本のフォルダの断りを知らせで確かめる | テスト |
| qooViewerTests/FileBrowser/AutoRenameServiceTests.swift | 書き方の違う同じ対象の試験を足す | テスト |
| qooViewerTests/StalledPlacesTests.swift | 断りの文 | テスト |
| qooViewerTests/WelcomeDropHandlingTests.swift | 消えたコレクションの試験を右クリックの入口にも足す | テスト |
| qooViewer/Services/LibraryJSONSchema.swift | (ファイルの先頭) | 無し(コメントの、消した関数の名前だけ) |
| qooViewer/ViewModels/FolderSettingBookmarks.swift | sync | 無し(札の付いた記録だけを控えとみなし、付け替えたパスは作り直す) |
| qooViewer/ViewModels/FolderSettingBookmarks.swift | relocated | 無し(作り直すパス。値 1 つ) |
| qooViewer/ViewModels/FolderSettingBookmarks.swift | relocate | 無し(付け替えたパスを控える) |
| qooViewer/Services/Identity/ItemRecords.swift | anchorsNow | 無し(札で絞る引数を足す) |
| qooViewer/ViewModels/AutoRenameStore.swift | relocateExcludedPaths | `FileSystemChange.relocator()`(組が多いとき) |
| qooViewer/ViewModels/FolderSettingBookmarks.swift | movedFolders | `ItemFacts.resolvingLinks`(記号リンクを通るだけの場所を「動いた」にしない) |
| qooViewer/ViewModels/FolderAccessStore.swift | (ファイルの先頭) | 無し(コメントの、消した関数の名前だけ) |
| qooViewer/ViewModels/MetadataCorpusStore.swift | (ファイルの先頭) | 無し(コメントの、消した関数の名前だけ) |
| qooViewer/Views/SecretFolderSettingsView.swift | body | `deleteData` を呼び出し元へ戻す |
| qooViewer/Views/Welcome/AddBooksPanel.swift | add | `addBooks`・`finishAdding` を呼び出し元へ戻す |
| qooViewer/Views/Welcome/AddBooksPanel.swift | finishAdding | 消す(`add` へ戻す) |
| qooViewerTests/Support/AppStoresHarness.swift | コメントの、消した関数の名前だけ | テスト |
| qooViewerTests/Support/FavoriteLocationStoreForTesting.swift | `contains` を `FavoriteLocationStore` から移す | テスト |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| B1・B2・relocateSettings・動いたフォルダの付け替え先 | foundMovesReachSettingsAndBooks(よく使う項目・除外した項目・フォルダのアクセス権の一覧も新しい場所。自動リネームの対象は古いまま。よく使う項目だけを動かしたときも控えから見つかる。移った先が別の書き方で登録済みなら 1 行) | CI |
| B3・deleteAllData・保存データの削除と開いている本 | deletingKeepsBooksOpenInAViewer(2 冊のうち開いている 1 冊のデータだけが残る。確認の文に冊数が入る) | CI |
| B4・B5・閉じたときに捨てる | (自動のテストは無い。理由は表 7) | 実機。ウインドウを閉じて開き直した見た目は、動かさないと確かめられない。始める前に声をかける |
| B6・message・スマートライブラリの対象に足す | addToSmartLibraryAddsOnlyNonBookFolders(本のフォルダだけ・混ぜたとき・シークレットフォルダと混ぜたとき。どれも知らせに理由が出て、ダイアログは出ない) | CI |
| B6・スマートライブラリの対象に足す | smartTargetRefusalSeparatesBooksFromSecretFolders(本とシークレットフォルダの理由が 1 行ずつ) | CI |
| B1 | aFavoriteFollowsAnOutsideRename(よく使う項目だけに登録したフォルダ)、aFavoriteThroughALinkStaysUntilItMoves(記号リンクを通る場所は、動くまで書き換えない)、aFavoriteFollowsACaseOnlyRename(大文字小文字だけの変更) | CI |
| B2 | outsideMovesKeepTheRuleTargetsBookmark(対象は元のパスのまま「見つからない」になり、移った先を追う手がかりが残る)、aNewFolderAtTheOldPlaceIsNotMistakenForTheMovedOne(元の場所に作り直したフォルダを登録しても、前の移動先へ付け替えない) | CI |
| B6 | addingSmartFoldersSaysWhyEachWasRefused(本・応答しない・消えた・すでに対象の理由が並ぶ。すでに対象のフォルダを選び直すと、読む許可が付く) | CI |
| B7・SavedFolder・フォルダの一覧 | importingTheSameFolderInAnotherSpellingAddsNothing(手元が `/var/…`、読み込む側が `/private/var/…`。スマートライブラリは main で 2 行になる。よく使う項目は id も残る。シークレットフォルダの今ある試験も通る) | CI |
| B7・target | aTargetInAnotherSpellingIsTheSameTarget(手元に以前の書き方の行がある規則で、足せない・外せる・チェックが付く) | CI |
| B8・follow・following・取り消しの控え | undoingFollowsARelocationForEveryKind(履歴は undoingAHistoryRemovalFollowsARelocation。コレクション・グループ・コレクションから外した本を、待つ間に動かして戻す: 新しいパス・新しい題・自動登録フォルダも新しいパス。戻した本のブックマークの記録が引ける) | CI |
| B8 | undoingABookmarkDeletionFollowsARelocation(今ある試験が通る) | CI |
| B9 | exportedReadingStatesFillInTheIdentifier(識別子の無い記録を持つ本を書き出すと、記録に識別子が入る) | CI |
| B10・place・コレクションに足す | droppingIntoAVanishedCollectionCreatesNothing(右クリックの入口も「もう無い」と言う)。syncedCollectionsRefuseManualAdds(今ある試験) | CI |
| R9 | 台帳と `--count`、`__text`。書き出し・フォルダの追従・まとめて消す(1 万冊)を main と交互に測る | 手元(画面は使わない) |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 範囲外 | 監査 32(「本を追加」パネルでシークレットフォルダの本の知らせが消える)は、直すものが無い | 2026-12-27 の `91403e73`(PR #22)で、知らせを理由ごとに集めて最後に出す形になっている |
| 範囲外 | 監査 9 の「母体の記録の片付け」は、外の移動には足さない | `AppStores.removeDisplacedBooksFromCorpus` が外すのは、移った先の無い本だけ。外で見つけた移動は、どれも移った先を持つので、呼んでも何も外れない |
| 根拠を求められた判断 | 自動リネームの対象フォルダは、外の移動に自動では付いていかせない | docs/15-file-browser.md:1643。名前を自動で書き換える機能なので、見つからない対象は OFF にして移動先を提案し、利用者が「更新」してから動く設計。アプリの中で利用者自身が移したときだけ付いていく |
| 根拠を求められた判断 | B4・B5 に自動のテストを足さない | 状態は View の `@State` にあり、テストの窓では閉じる・開き直すを起こせない。`auxiliaryWindowPresence` 自体は 8 つの窓が使っている |
| 先送り | 一覧の窓の共通の形、フォルダの許可を求める・選ぶ・覚える、取り消しの山 3 つ、店ごとの行の付け替え 4 × 3 手順 | 監査の「1 つにするもの」。食い違い(監査の番号)が付いておらず、依頼者の順の最後「残りの部品と画面」に入る |
| 先送り | 別のボリュームへ移したよく使う項目は、外の移動では追えない | ブックマークは同じボリュームの中だけを追う(docs/13-history-and-known-limitations.md:182 と同じ制限) |
