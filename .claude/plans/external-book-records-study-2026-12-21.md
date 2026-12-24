# ファイルでない本の記録 ―― 今の窓口と使う所の割り当て(2026-12-21)

- 目的: 要求 Q46(ファイルでない本も正規の窓口を拡張して同じ流れで扱う)・Q47(将来の開き直しは窓口の中を足すだけで済む)・P27(ソースと `__text` を増やさない)のために、計画(make-plan.py)の前に、今の関数ごとに「ファイルでない本で何をするか」を割り当てる。
- 対象: StackNest の本(同一性 `bookIdentity`・ページの名前・組を持つ。開き直しは無い)。
- 列「Q46」= 今(開き直し無し)に返すべきもの、「Q47」= 将来の開き直しが入ったときに変わる所。「確かめていない」は読んだだけで動かしていないもの。

## 表 A 同定の窓口の関数

| 関数(場所) | 今の操作 | なぜ(コメント) | Q46 | Q47 |
|---|---|---|---|---|
| `PlaceKey.init`・`spelling`(Services/Identity/PlaceKey.swift:28・96) | 鍵の綴りを揃える(末尾の `/`・`/private`・`.`・NFC) | 12 か所の正規化を 1 つにした | `/` を含まない鍵は相対パスの鍵として自分のまま。鍵の形しだいでそのまま通る(確かめていない) | 同じ |
| `ItemFacts.read`・`volumeUUID`・`realPath`(ItemFacts.swift:36・50・150) | ファイルに触れて同定の素材を読む | 素材を読む所を 1 つにした | 呼ばれてはいけない(ファイルが無い) | 同じ |
| `BookSourceFacts.probe`・`gather`(Services/BookSourceFacts.swift:36・48) | 開いたときに iノード・更新日時・大きさ・ブックマークを読む | 書き込みのたびにメインで stat しないため | 素材は manifest から(同一性・ページ数・ページの名前)。ファイルの値は無し | 同じ |
| `BookRowAnchors`(BookSourceFacts.swift:77) | 記録に入れる手がかり(識別子・ブックマーク・ボリューム) | ― | どれも持たない。`register` は `anchors: nil` を受けるので、手がかり無しの記録は今でも作れる | 開き直しに要る値(StackNest のどのライブラリか)を持つ場所が要る |
| `ItemRecords.register`・`backfill`(ItemRecords.swift:73・130) | 鍵の記録に手がかりと札を書く | 項目ごとに記録は 1 つ | 鍵だけ・札だけで足りる | 同じ |
| `ItemRecords.rekey`(ItemRecords.swift:147) | 移動・改名で鍵を付け替える | ― | 同一性が鍵なら改名で付け替えない(題名は鍵の外) | 同じ |
| `ItemRecords.keep`・`anchors`・`keys(sharing:)` | 札の掃除・手がかりを引く・iノードで引く | ― | そのまま(手がかりは空) | 同じ |
| `ItemStatus.Material`(ItemStatus.swift:56) | 記録したパス・ブックマーク・ボリューム | メインで値へ写して `FileSystem` へ渡す | **今のままだと鍵をパスとして stat し `.absent` になる**(掃除・一覧が「無い」と読む)。材料が「ファイルでない」と分かる必要がある | 開き直しに要る値を運ぶ |
| `ItemStatus.judge`(ItemStatus.swift:137) | ブックマーク → ボリューム → パスの順に判定 | 「無い」は OS が言ったときだけ | 既存の `.undetermined(somethingAtRecordedPath: nil)`(開けない・消さない)がそのまま当てはまる。新しい状態は要らない | 「頼めば開ける」を答える必要がある |
| `ItemStatus.usableURL`・`trackedURL`(ItemStatus.swift:38・48) | 利用者が使う場所/保存データのために追う場所 | ゴミ箱の中は使わない(Q43) | どちらも nil | **「開ける」と「中身を読める」が同じ URL で表されている**。開き直しの要求は開けても中身は読めないので、ここを分ける必要がある(下の表 B) |
| `StoredBookLocator.material(s)`・`check`(Services/StoredBookLocator.swift:25・31・57) | 記録から材料を作り、期限つきで判定 | 開く前の確かめは全部ここ(12-20) | 記録から「ファイルでない」材料を作る | 同じ口のまま開ける答えを返す |
| `StoredBookLocator.fileNodeIdentifier`(:41) | 今の識別子 | ― | nil | 同じ |
| `BookLocationResolver.location`(Services/BookLocationResolver.swift:71) | 答えをコレクションの扱いへ写す | 迷ったら消さない | `.undetermined` → `.unreachable`(淡色・消さない) | ― |
| `BookOpenFailure.init`(ViewModels/BookOpenFailure.swift:20) | 開けない理由 5 つ | 画面ごとの言い分けを 1 つにした | `.undetermined` → `.unreadable`(「読めない」)。言い方が合うかは要判断。**`removesEntry` が真なので、履歴の行を消す側に倒れる** | 理由を出さずに開く |
| `Recording.of`(Services/Persistence/Recording.swift:16) | 記録するか(Q38 の 1 か所) | ― | `MangaBook.leavesNoRecord` から StackNest の項を外すだけ。パスでない鍵はシークレットフォルダの下にならない | ― |
| `PageKeyRelocation` | 移動した本のページの鍵を付け替える | フォルダの本のページの鍵は絶対パス | ページの鍵は書庫の中の名前(パスでない)なので付け替えは起きない | ― |
| `BookExistenceProbe`(ViewModels/BookSavedDataEraser.swift:8・109) | 保存データの掃除・外部での移動の見回りが使う、**窓口 C と別の在るかの判定** | ― | `access.exists(URL(filePath: bookID))` で鍵をパスとして見るので「無い」→ 掃除の候補になる | ― |
| `BookFileName.displayName(forBookID:)`(Models/BookFileName.swift:25) | bookID の最後の成分を名前にする | ― | 鍵は名前ではない。**題名を置く場所が無い**(この関数を使う 13 ファイル+ `lastPathComponent` で直に取る 4 ファイル) | 同じ |

## 表 B 窓口の答えを URL で受け取る所(18 ファイル)

| 分類 | 所 | Q46 | Q47 |
|---|---|---|---|
| 開く | RecentFilesStore.swift:230、BookOpening.swift:1012・1304、BookmarkListView.swift:152、CollectionDetailView.swift:621、SmartLibraryPane.swift:1831、MetadataEditorView.swift:1054、LastActiveBookStore.swift:128 | 開けない理由を出す(今の流れのまま) | 窓口が「開ける」と答え、`BookOpenRequest` が受けられれば、各所は変わらない |
| 中身を読む | BookLayoutEditorViewModel.swift:263、BookExportViewModel.swift:691・797、ShelfCoverImportViewModel.swift:324、CollectionCoverExtractor.swift:564・620、HomeInspectorBookView.swift:360、MetadataEditorView.swift:154・161 | nil →「見つかりません」系(今の流れのまま)。ブックマークとレイアウトの編集はビューアの中だけになる | **開き直しの URL を渡してはいけない**。「中身を読める場所」の答えが別に要る |
| 在るかで振り分ける | BookExportViewModel.swift:523、RecentFilesStore.swift:573、BookLocationResolver.swift:72、BookOpenFailure.swift:22 | 一覧に出さない・消さない(`.undetermined` の扱い) | 書き出しの一覧は「中身を読める」で見る |
| 本でないもの | LayoutStore.swift:740(書き出し用カバーの画像)、LastUsedFolderMemory.swift:52(書き出しの保存先)、HomeInspectorTagsSection.swift:296(Finder タグ) | 関係しない | 関係しない |

## 表 C 今ある StackNest の例外(ファイル名での除外 10 か所)

| 所 | 守っているもの | 窓口を拡張した後 |
|---|---|---|
| ExternalMoveSweeper.swift:35 | 参照ファイルのパスの行のブックマークを毎回解く無駄 | 記録の鍵が参照ファイルでなくなれば要らない。ただし見回りは `BookExistenceProbe` を使うので、表 A のその行と一緒に直す |
| MetadataGenerator.swift:276 | 参照ファイルのパスが生成の母体に入る | 同上(鍵がパスでなくなる。母体に入れるかは別の判断) |
| BookExportViewModel.swift:486・537・997 | 参照ファイルの本の書き出し(鍵付きで全ページを取り直す) | 「中身を読める場所」が nil なら一覧に出ないので 3 か所とも要らない(確かめていない) |
| BookLocating.swift:126、LibraryImportExportService.swift:226 | 保存データの JSON に参照ファイルのパスの行 | 書き出し・取り込みで外部の本をどう扱うか次第(要判断) |
| CollectionStore.swift:927、HomeBookTransfer.swift:290、NonBookFolderSweeper.swift:69 | **ディスクの上の参照ファイル**をコレクションに入れる・コピーする・フォルダの本と見る | 記録ではなくファイルの種類の判定。「本として数えるもの」の決まり(`ShelfFolderResolver.isBookEntry` などファイルの種類の判定)へ寄せる候補 |

## 分かったこと

- Q46 だけなら、状態は今の `.undetermined`(開けない・消さない)で足りる。足すのは「材料がファイルでないことを知る」1 点と、題名の置き場所。
- 窓口の外に、在るかの判定がもう 1 つある(`BookExistenceProbe`)。外部の本が掃除で消える危険はここにある。Q45 の点でも窓口へ寄せる対象。
- 名前を bookID の最後の成分から作っている所が 17 ファイルある。鍵がパスでない本の題名をどこに置くかで、触る量が大きく変わる。
- Q47 の要は、`usableURL` 1 つが「開ける場所」と「中身を読める場所」の 2 つの意味を兼ねていること。ファイルの本では同じ値だが、開き直しの本では違う。今この 2 つを窓口の答えで分けておけば、開き直しは窓口の中を足すだけで済む。
