# 08. 書き出しと読み込み

## 本の書き出し(EPUB / PDF / CBZ)

### 共通の流れ(BookExportViewModel)

3形式は元々3つの独立したウインドウ+ViewModel のコピーでしたが、CBZ を足す時点で共通部分を
基底クラス `BookExportViewModel` へ集約し、各形式は `format` と `export(_:to:)` だけを持つ
サブクラス(`EpubExportViewModel` / `PDFExportViewModel` / `CbzExportViewModel`)になりました。
画面側も `ExportWindowContent` + `ExportWindowConfiguration` が共通で、形式が決めるのは
`BookExportFormat` の switch だけです(形式を増やすときに触るのは原則そのファイルだけ)。

1. **対象一覧**: レイアウト・ブックマーク・メタデータ(EPUB/CBZ はカバー上書きも)のどれかを持つ本。
   実在確認(同定の記録の使うときの判定 `FileRecordStore.judgeForUse`。2026-12-06 まで `BookURLResolver`)はメインアクターの外で行い、結果が返るまで直前の一覧を出したまま
   (以前はウインドウを開くだけで、未接続ボリュームの本の数だけ秒単位ブロックした)。
   `bookmarksDidChange` / `layoutDataDidChange` / `bookMetadataDidChange`
   で読み直す(ウインドウは単一インスタンスで ViewModel が使い回されるため)。
2. **絞り込み**(`BookExportRowFilter`): 保存データの3種は AND のチェックボックス、ファイル形式は
   単一選択。**絞り込みは見え方だけを変え、チェック(選択)には触れない**。「すべて選択」は
   表示中の行だけ。
3. **タイトル・著者**: メタデータ DB > qooMeta でファイル名から読んだ値(`MetadataRulesStore.reading`)、を初期値にして編集可
   (2026-09-21 に `TitleAuthorFilenameParser` を廃止)。DB に行があれば題が空でも行の値を使い、題はファイル名にする(棚のキャプション・
   ビューアの題 `BookTitleResolver` と同じ。2026-10-04 の監査 MD-15(a) ―― 以前は題が空の行をファイル名から読み直し、行の著者を見なかった)。初期値(種)は利用者の編集とは別に控え、**欄が種のままなら読み直しのたびに今の値へ
   入れ替える**(2026-10-04 の監査 TW-1。以前は最初の種が「編集済み」として凍り、インスペクタ・メタデータの編集ウインドウで直した題・著者が
   書き出しに届かなかった)。書き換えた欄は残す。本が付け替えられたら、チェック・題と著者の編集は新しい bookID へ移り、書き出しの最中でも
   今の bookID で引く(TW-5。1 冊ぶんの Task へ移る間に届いた知らせも当てる ―― 数え始めるのは Task を作る前、2026-10-05 の監査 A5-2。`BookRelocationNotice` → [06](06-persistence.md#移動リネームへの追従))。2 人目以降の著者とジャンルも書く(EPUB は `dc:creator` を並べ `dc:subject`、
   PDF は Author を「, 」でつなぎ Subject(XMP にも `dc:creator` の並びと `dc:subject`)、CBZ は Writer/Penciller を「, 」でつなぎ
   Genre、情報は Notes)。イベント・原作は書かない(合う欄が無い。CBZ の `Tags` は v2.1 草案で、v2.0 の XSD 検証を外すことに
   なるため見送り、2026-09-22)。
   **巻数の数の欄は並べ替え用の数から作る**(2026-09-22、`BookMetadata.exportableVolumeSort`)。EPUB の `group-position`・PDF の
   `series_index` は「シリーズの中の位置」なので、qooMeta の巻数(並べ替え用)と意味が同じ。並べ替え用が無い行は表示用を数に
   読んだもの。以前は表示用だけを数に読んでいたので、「上」「総集編2」のように表記が数に読めない本の巻が消えていた。
   書き出したファイルを本として初めて開いたときの取り込みでは、ファイルの巻数を表示用と並べ替え用の両方に入れる
   (`BookMetadataStore.upsert(…volumeSort:)`)。
4. **カバー**(EPUB/CBZ): 既定は実質的な先頭ページ(構造キャッシュがあれば読み込みなしで解決)。
   本の中のページか、本に含まれない外部ファイルを指定できる(外部ファイルは本の一部として
   扱わず、ビューアには現れない)。カバー列の名前の控えは `.layoutDataDidChange` で捨てて求め直す(2026-10-04 の監査 TW-2。
   以前はもう 1 つの書き出しウインドウ・1 冊書き出しシートでのカバー変更、ビューアでの並べ替え・先頭ページの除外が、開いたままの列に
   届かなかった ―― 書き出しは DB を読むので最新で、画面だけが古かった)。
5. **空き容量**: `volumeAvailableCapacityKey` を優先(`ForImportantUsage` は Finder の表示より
   ずっと小さい値を返して誤警告した)。元のサイズ×1.2 未満なら警告。確かめている間(メインの外、最長 30 秒)は行のチェックも淡色で、
   **その間にウインドウが閉じられたら(開き直されても)書き出さない**(`exportAfterCheckingDiskSpace`、2026-10-04 のレビュー R8a-2 ――
   以前は閉じた窓の裏で書き出しが始まり、チェックを変えると書き出す本が押したときと変わった)。
6. **実行**(`runExport`): 進捗・キャンセル・同名ファイルの確認(残りにも適用)・失敗の集約。
   **「キャンセル」はいま書いている本にも届く**(2026-10-04 の監査 TW-4): 1 冊ぶんを取り消せる Task(`currentBookTask`)で書き、
   `cancel()` がそれを取り消す。3 つの Exporter はページのループの頭で `Task.checkCancellation()`、`write` は本を読み終えた直後と
   置き換えの直前でも見るので、書きかけは一時ファイルごと捨てられ、出力先には何も置かれない。取り消した本は成功にも失敗にも数えず、
   進捗シートは「中止しています…」(ボタンは淡色)、結果シートの見出しは「書き出しを中止しました」(`wasCancelled`)。以前はループの頭で
   しか見ず、いま書いている本は最後まで書かれ、1 冊書き出しでは取り消したのに保存データの後片付けと「書き出したあとの動作」まで走っていた。
   **必ず一時ファイルへ書いてから置き換える** ―― 出力先に元の本と同じ場所を選ぶ(cbz を cbz として
   書き出す)と、Exporter が最初に既存ファイルを消すため元の本が読めなくなり、元も出力も失われた。
   一時ファイルは出力先と同じフォルダ(置き換えがリネームで済み、失敗しても中途半端なファイルが
   残らない)。途中でアプリが落ちて残った一時ファイル(`.qooViewer-export-<UUID>.<形式>`)は、**次にそのフォルダへ書き出すとき**に
   片付ける(`sweepStaleTemporaryFiles`。名前の形が合い 24 時間より古いものだけ ―― 起動時にはそのフォルダへの許可が無い。2026-10-05 の
   監査の範囲外の指摘)。出力先への問い合わせと置き換え、書き出す本の場所の解決(`resolveSourceURL` → `StoredBookLocator`)は `FileIO` の上で
   (同 ―― 以前はメインで、応答しない共有ではその間アプリごと止まった)。カバー列の本の場所(`CoverOverrideController.resolveURL` は
   async)と外部カバー画像の読み込みも `resolveSourceURL` / `FileIO` の上(2026-10-11 の規約監査。以前は見えている行ごとにメインで解いた)。
   **置くのは `FileOperationService.placeExportedFile`**(2026-10-11): `FileSystemChange(created:)` を出すので、開いているファイルブラウザ・
   サイドパネルが新しいファイルを出す(FSEvents の届かないネットワークボリュームでは唯一の知らせ)。`replaced` にはしない ―― 同じ本を
   その場で作り直す書き出しで保存データを消さないため(以前も消していなかった)。
   **zip(EPUB / CBZ)の作成・書き込み・閉じるのも `FileIO` の上**(`ExportArchiveWriter`。1 エントリずつ。2026-10-11 ―― 書き出しは
   `@concurrent` で協調スレッドプールに載っていた)。PDF はページを描く CGContext がその場で書くので、ページの描画と一緒にプールの上に
   残っている(既存ファイルの確かめ・削除と、書き終えた後の Catalog の追記 ―― `PDFCatalogAugmenter` ―― は `FileIO` の上。描く経路を FileIO へ
   移すには、全体をメモリに描いてから書く形への作り直しが要る)。
7. **材料**(`PreparedBook`): 生の `MangaBook`、`pageOrderOverride`、ページ単位の状態、
   見開き強制、**常に確定した読み方向**(上書きが無ければ環境設定の既定。Apple Books は
   `page-progression-direction` が無いと LTR として開く)、鍵で解決したブックマーク、カバー、
   タイトル・著者、メタデータ。
8. 出力する言語タグは表示言語から(`exportLanguageCode`。EPUB の `und` を Kindle Previewer が
   弾いたため)。
9. **zip の日時は現地時刻で書く**(EPUB / CBZ、コレクション表紙の zip も。2026-09-14): ZIPFoundation 0.9.20 は MS-DOS 形式の日時を
   UTC として書くので、書き出す時刻を `ZipDOSTime.zipFoundationDate(forLocal:)` でずらして渡す(→ [15](15-file-browser.md)「圧縮・展開」)。
   以前は既定の「いま」が UTC のまま入り、日本では展開したファイルが 9 時間前の日時になっていた。

### いま開いている本を書き出す(右クリック)

`BookExportViewModel(loadsEligibleRows: false)` で一覧を通らず、**保存データの有無に関わらず**
書き出します。URL はユーザーが実際に開いたもの(`directSourceURLs`)、読み方向と見開きは
画面の表示状態(`OpenBookDisplayState`。DB > 画面 > 既定)で補います。

3 つの書き出しウインドウ(画面の状態が無い)では、読み方向と見開きを **本ごとの上書き > まだ取り込んでいないファイル自身の
指定(`sourceLayoutHint`、`didImportSourceLayout` が立っていないときだけ) > 最後にビューアで表示していた状態
(`LayoutStore.lastShownDisplaySettings` = `BookReadingState`) > 環境設定の既定** の順で決めます(ビューアで開いたときと同じ順)。
2026-09-26 までは上書きが無ければすぐ既定で、r キーで左開きに直して読んでいた本(上書きは作られない)が既定の右開きで、
一度も開いていない EPUB/PDF もファイルの向きではなく既定で書き出されていました。見開きは、どれも無ければ指定を書きません。

- 環境設定「レイアウト」の形式ごとの「保存先」が「保存先を設定」なら、**何も尋ねずに**その
  フォルダへ書き出す(要望の中心: 新しい本を開く → 書き出す → 次の本、を操作なしで繰り返す)。
  「毎回確認」ならメニューを選んだその場でフォルダ選択パネル → `OpenBookExportSheet`。
- 書き出しオプション(連番リネーム・除外ページを含める・CBZ の Volume)の**開いた直後の値**も
  環境設定の形式ごとの既定値から(画面のトグルは1回限りの上書き)。
- 終わったら `BookExportCompletionBehavior`(何もしない/次の本の最初のページ/次の本/ホームへ戻る/
  タブを閉じる/ウインドウを閉じる/毎回確認)。選択肢と文言は「最後のページで」と意図的に同じ。「タブを閉じる」の
  保存値は、「本を閉じる」と呼んでいた頃の `"closeBook"` のまま(2026-09-26 の改名。docs/14「ホームへ戻る」)。
- 後始末: 形式ごとの「保存データ: 削除」「履歴: 削除」。読書位置は `ViewerViewModel.discardReadingState()`
  (行を握っているため。以後書かない)、残りはストア経由、履歴は `RecentFilesStore.remove`。
- シートが出ている最中にウインドウを閉じられると、同名確認の `continuation` が永久に待つため
  `cancel()` で `.skip` として再開する(書いている本も止まる)。ビューア(`ViewerView.cancelOpenBookExportIfNeeded`)・
  ファイルブラウザ(`FileBrowserState.releaseResources`)に加え、**ホーム(コレクション・スマートライブラリ)から出したシートも**
  (2026-10-04 の監査 TW-6): シートが畳まれたとき(`homeBookExportSheet` の `onDisappear`)と、ウインドウの `willClose`
  (作った側が `AppState.trackHomeBookExport` で控え、ContentView が `cancelHomeBookExports()` を呼ぶ ―― ウインドウごと閉じたときは
  `onDisappear` が来ないことがある)。以前は誰も取り消さず、同名確認の最中に閉じると `RunningWorkRegistry` に残って以後の終了のたびに
  「作業の途中」と尋ねられた。ファイルブラウザのシートも畳まれたら止め、シートの印(`FileBrowserState.bookSheet`)も下ろす(2026-10-05 の
  監査 A5-1。印は窓ごとの状態でホームが外れても残るので、戻ったときにシートが出直し、何も尋ねない設定では同じ ViewModel で 2 本目が走った)。
  `runExport` 自身も、同じ ViewModel で書き出しが走っている間は始めない(鳴らして false。2 本目は状態を初めに戻し、continuation を上書きした)。
- **「キャンセル」を押したら「書き出したあとの動作」と保存データの後片付けへ進まない**(`onFinish(successCount > 0 && !wasCancelled)`。TW-4)。
- 「書き出す」はボタンの動作の中で同期に始めた印(`didStart`)を立て、以後は淡色(TW-15。Task の中で立てていたので、2 回の
  クリックが続けて処理されると 2 本走りえた)。

### PDF のページの向き(EPUB・CBZ・画像・PDF の書き出しに共通)

元が PDF のページを書き出すときは、**読む側のアプリに頼らず、PDF で見たとおりの向きになるようにする**(2026-11-23、ユーザー判断
「描画ソフトに依存しないように」。表示側の決まりは [04](04-book-loading.md)「PDF と EPUB」)。

- EPUB・CBZ・1 ページの画像の書き出し(`PageLoader.exportableImage` → `PDFImageExtractor.extractImageData`): 埋め込み画像を
  そのまま渡すのは、`/Rotate` が無く、JPEG なら EXIF の向きも無い(または 1)ときだけ。それ以外は画素を PDF の見え方に揃えて、
  **向きの指定を付けずに**出し直す。
  - `/Rotate` のあるページ: 画像を時計回りに回す。JPEG は品質 0.95 で圧縮し直す(ユーザー判断: EXIF の向きだけ書き換える案は、
    従わないリーダー ―― Android の CBZ リーダーの多く、Kindle・Kobo は未確認 ―― で逆さまのままになるので採らない)。可逆形式は PNG のまま無劣化。
  - EXIF の向きを持つ JPEG: PDF の描画はその向きを無視する(実測)ので、そのまま渡すと EXIF に従うリーダーで PDF と違う向きになる。
    画素のまま読み(`CGImageSourceCreateImageAtIndex` は向きを反映しない)、指定なしで出し直す。
  - 拡張子は変わらない(JPEG は .jpg、可逆は .png のまま。`exportableImageFileExtension` は従来どおり)。
- PDF の書き出し: 元のページを写すとき、回転と CropBox を中身へ焼き込み、ページの箱を見たときの寸法にする(CGPDFContext は
  `/Rotate` を書けない)。開き直すと `/Rotate` 無しで同じ向き・範囲(`PDFPageOrientationTests`)。

### 画像の向きの指定(CBZ・EPUB・PDF の書き出し)

画像ファイル(フォルダ・書庫の本のページ、選んだカバー画像)の EXIF/TIFF の向きの指定も、**読むアプリが従わなくても**見たとおりの
向きになるようにする(2026-11-23、ユーザー判断。`OrientationBaking`、`ImageOrientationExportTests`)。表示は以前から指定に従っている。

- CBZ・EPUB: 指定(1 以外)のある画像は、指定どおりに回した画素で**同じ形式に**書き直し、指定は付けない(JPEG は品質 0.95。
  ファイル名・拡張子・manifest は変わらない)。指定の無い画像は今までどおり元のバイト列。EPUB で PNG へ変換する形式(WebP・HEIC など)は
  変換が以前から向きを反映している。ImageIO が書けない形式(WebP)の CBZ は元のまま(指定付きの WebP は実際にはまず無い)。
  ComicInfo の `ImageWidth/Height` と EPUB の viewport は書き直した画像から取るので、回した後の寸法になる。
- PDF: 画像を貼るときの座標変換で向きを付け、ページの寸法も回した後にする。埋め込む JPEG は**圧縮し直さず**、指定だけを 1 へ
  書き換える(`CGImageDestinationCopyImageSource` + `kCGImageDestinationOrientation`。圧縮データ・画素とも元と同一、座標変換を
  掛けてもパススルーは保たれる ―― どちらも実測)。2026-11-23 までは向きを捨てていて、ビューアで正しいページが PDF では回る前の向きだった。
- 1 ページの画像の書き出しは、画像の本では元のファイルのまま(指定も残る。元のファイルそのものを取り出す機能なので)。
- **ビューアで回して記録した向き(`PageRotationOverride`)があるページは、ファイルの指定よりその向きが勝つ**(2026-11-23、ユーザー要望。
  docs/07「PageRotationOverride」)。CBZ・EPUB・1 ページの書き出しはその向きの画素で同じ形式に書き直し(0° の記録で JPEG なら指定を
  外すだけ)、PDF は座標変換でその向きに貼る。材料は `BookExportViewModel.prepare` が保存データから入力の `pageRotations` へ詰める。

### EPUB(EpubExporter)

- 固定レイアウト(`rendition:layout` = pre-paginated)。ページごとに画像を包む XHTML。
- spine の `itemref` に `page-spread-left/right` / `rendition:page-spread-center` を、
  `PageLayoutState.asEpubEquivalentSpreadPosition` で書く。`page-progression-direction` は常に出す。
- Kindle 向けの meta(`fixed-layout` / `original-resolution` / `primary-writing-mode` など)と
  `cover` の guide。
- シリーズは calibre(`calibre:series` / `calibre:series_index`)と EPUB3(`belongs-to-collection`
  / `group-position`)の両方。`group-position` は数値必須なので `exportableVolumeSort`
  (並べ替え用の数、無ければ表示用を数に読めたときだけ。整数なら整数表記)。
- ファイル名は NFC 正規化(`BookExportShared.nfcNormalizedForExport`)。フォルダの本の NFD 名が
  そのまま zip に入ると読めないリーダーがあるため。
- JPEG/PNG/GIF 以外(WebP など)は PNG へ変換する(EPUB のコア画像形式に合わせる)。
- `dc:language` は表示言語のコード。
- 検証は epubcheck と Kindle Previewer 3 の CLI(→ [12](12-verification-and-debugging.md))。

### PDF(PDFExporter)

- `CGPDFContext` で作る。JPEG は再圧縮せず `passthrough` で埋め込む。
- CoreGraphics には `/ViewerPreferences`(読み方向)・`/PageLayout`(見開き)・XMP を書く API が
  無いため、**書き終えたあとに `PDFCatalogAugmenter` が増分更新で Catalog へ書き加える**。
  XMP には dc:title/creator(著者の全員)/subject(ジャンル)と calibre の `series` / `series_index`(`PDFXMPMetadata`)。
  XMP は Info 辞書より優先されるので、Info 辞書と同じ値を書く(2026-09-22 までは先頭の著者だけで、XMP を読む Calibre では
  2 人目以降が消えていた)。シリーズ名が無ければ XMP 自体を書かない(`PDFXMPMetadata.packet`)。
- ページ単位のレイアウト(このページだけ単独/左右)は PDF に対応する概念が無く、失われる
  (以前の「見開き情報は失われる」バナーは、本全体の読み方向と見開き強制が入るようになった時点で外した)。
- カバーの概念が無いのでカバー列は出さない。

### CBZ(CbzExporter)

- 画像は無圧縮(stored)で zip へ。連番リネームは**既定 ON**(CBZ には読み順のメタデータが無く、
  リーダーはファイル名の並びだけでページ順を決めるため)。
- `ComicInfo.xml` は **v2.0 の XSD の要素順**で書く(v2.1 は草案で XSD が無い)。空の要素は出さない
  (Komga は空文字を「値がある」と解釈する)。中身が1つも無ければ同梱しない。
- `Manga` = `YesAndRightToLeft` で右開き(Komga が右開き表示に切り替える唯一の項目)。
  読むときは `Yes` を左開きと解釈しない(方向未指定の意味)。
- `Number` は**並べ替え用の数があればそれ**(2026-09-22、利用者の判断)。無ければ表示用の巻数を文字列のまま
  (「上」「下」もそのまま)。v2.0 には表示用と並べ替え用を分ける要素が無く、Komga は `Number` を数に読んで並び順を作る
  (`numberSort = number.toFloatOrNull()`)ので、並び順のほうを取った。表記はタイトルに残る。
  `Volume` は**巻数ではない**(Komga はシリーズ名へ連結、Kavita は巻として扱う)ので、オプション「Volume にも書き出す」
  (既定 OFF)。書くのは `Number` が整数のときだけ(xs:int。並べ替え用の 4.5 は書かない)。
- `<Pages>`: `Type="FrontCover"`(カバー)、`Bookmark`(ブックマーク名をそのまま往復)、
  `DoublePage`(「1枚に見開き2ページ分」の意味なので、qooViewer の `single` から変換)。
  ページ番号は **0 始まりで正準順**。
- 元の本(cbz/cbr/cb7・フォルダ)に `ComicInfo.xml` があれば、qooViewer が生成しない項目
  (出版社・あらすじなど)を引き継ぐ(`ComicInfoResolver`)。読み込み側の初回取り込みも同じ型。

## 画像の書き出し(ImageExporter)

- 「このページ/左のページ/右のページ」: 元のバイト列をそのまま(`PageLoader.exportableImage`)。
  **PDF のページは中の画像が JPEG なら .jpg、可逆なら .png**(以前は `rawImageData` が PDF で
  常に nil になり「画像を読み込めませんでした」になっていた)。拡張子は保存パネルを出す前に
  `exportableImageFileExtension` で決める。
- 「見開きを結合して書き出す」: フル解像度の2枚を画面の左右の順で1枚に(`combinedCGImage`。
  拡大鏡の結合画像と同じ関数)。
- メニューバー経由は `ImageExportKind`(クリック位置が無いので単ページ/左/右/結合の項目を
  並べる)、右クリックはクリック位置から対象を決める。
- ページ一覧・サイドパネルからの「画像を書き出す」は `PageContextMenuItems` で、書庫や PDF の
  中のページ(Finder で実物を示せないもの)にだけ出す。

## 保存データの JSON 書き出し・読み込み

`LibraryImportExportService` と `LibraryJSONSchema`(`formatVersion` 7)。qooViewer 専用の
1ファイルで、コレクション(コレクショングループ → コレクション → 本。JSON のキーは `libraries` のまま ―― 2026-12-05 の改名は UI の文言だけ)・ブックマーク・レイアウト・メタデータ・
メタデータの推測ルール・**読書位置・スマートライブラリ・ファイルブラウザ・環境設定**を
選んで出し入れします。3 で書き出したファイルは `libraries == nil`(= コレクションを含まない)として
今までどおり読めます。以前のファイルにあるお気に入り(`favorites`。2026-10-24 に機能ごと削除)は、
知らないキーとして読み飛ばします(書く形は増えていないので `formatVersion` は 7 のまま)。

**この JSON は「バックアップ」として使われる**(利用者の運用 2026-09-23)。コレクション表紙の zip
(下記)と組で取っておけば、**フォルダのアクセス権を除いて、読み込むだけで環境が戻る**のが目標です。
2026-09-23 の棚卸しで、読書位置・スマートライブラリ・よく使う項目・自動リネーム・環境設定の 5 つが
どのカテゴリにも入っていないことが分かり(読書位置が抜けていると、取り込んだ先ではすべての本が
1 ページ目からになり、スマートライブラリの「読んだ割合」「最後に読んだ日」も空になる)、
`formatVersion` 6 で足しました。

**意図して入れないもの**:

- フォルダのアクセス権(`FolderAccessStore`)・同定の記録のブックマーク(`FileRecord`。書き出すのは inode + ボリューム UUID だけ ―― 下の「識別子」)と、最近開いた本の履歴
  (`RecentFilesStore`)、最後に開いていた本 ―― どれもセキュリティスコープ付きブックマークで、
  **書き出した端末でしか意味を持たない**(コレクションの本でブックマークを書き出して
  いないのと同じ理由)。履歴は上限 30 件で使えば自然に埋まり直す
- 自動で作り直せるもの ―― コレクション表紙(取り込んだ先で抽出し直す)・サムネイルのキャッシュ・
  スマートライブラリのカタログ・`MetadataCorpusStore`
- そのときの状態 ―― ウインドウの位置、最後に開いていた環境設定の画面、スキーマの世代

- 本の照合は **bookID(パス)と inode + ボリューム UUID の両方**(2026-12-06、同定の共通化の段 8)。JSON の番号で同定の記録を引き、
  引ければその記録のパスで、引けなければ JSON のパスで、共通の判定(`StoredBookLocator.locateNow`。手がかりは記録のブックマーク)が場所を
  決める。パスが変わっていても同じ Mac の同じファイルなら今の場所へ付く。見つけた本で記録の無いものは登録する(`FileRegistration`)。
  リンク・エイリアスそのもの・ゴミ箱の中の本の保存データは読み込まない。
- **識別子**: 書き出す inode・ボリューム UUID は同定の記録の番号(`LibraryImportExportService.exportIdentifier`。デバイス番号の欄は形のために
  0 を書く。記録の無い本は書かない)。書き出しは本を探さず、記録も行も書き換えない。
- 読み込みの方針はカテゴリごとに「上書き(置き換え)/マージ/無視」。推測ルールだけは
  「置き換え/無視」(マージという選択肢が無い。取り込むと自分の設定を丸ごと置き換える)。
- 書き込みは一括(`forceAddFavorites`、`BookmarkStore.addBookmarks`、`upsertAll`、
  `setPageLayoutStates`)。1件ずつだと SQLite への書き込みが行数ぶん走って非常に遅かった。
- 書き出し時にファイルが見つからなかった本は、カテゴリをまたいで重複なく1つのリストで見せる。
- メタデータの行は**欄の版(`fieldsVersion`)も書く**(2026-09-22。Optional なので formatVersion は据え置き)。書かないと
  取り込み側は「qooMeta の欄が 1 つでもあるか」で推すしかなく、空の欄は書かないので、題と著者 1 人だけの今の版の行が往復で
  以前の版に落ち、メタデータの編集ウインドウが尋ね直した(「ロックを外して解析し直す」を選ぶと登録値が捨てられる)。
  書いていない以前のファイルだけ推す(`ExportedBookMetadataEntry.importedFieldsVersion`)。
- メタデータの行は、ロック(`locked`)・直した欄(`edits`)・ルールセット(`ruleSet`)と、**ファイルの書誌を取り込み済みの印
  (`importedSourceMetadata`。済みのときだけ true)**も書く(2026-09-22。どれも Optional で formatVersion は据え置き)。印を書かないと、
  読み込んだあと、ロックしていない本は次に開いたときにファイルの書誌をもう一度重ね、「メタデータを再生成」でファイル名の読みに戻した
  欄が戻された。印は行の値とは別に、`upsertAll` の後で立てる(`BookMetadataStore.markSourceMetadataImported`)。
- メタデータの行は、原作・情報の 2 つ目からの値(`moreValues`。鍵は qooMeta の欄の名前)を、あるときだけ書く(2026-10-01、qooMeta 0.3.0。
  Optional で formatVersion は据え置き。前の版はこれを読まずに先頭の値だけを入れる)。直した欄(`edits`)は qooMeta の `Confirmation` の
  JSON のまま入るが、読むときに qooViewer の欄の形に揃える(1 つに固定した欄は先頭だけ、足したシリーズは捨てる ―― docs/07)。
- 読み込み画面は、ファイルを選ぶ前後で部品を増減させない(選んだ瞬間にレイアウトが跳ねるため。
  無効化だけで対応)。
- コレクション(`ExportedLibrary` / `ExportedCollection` / `ExportedCollectionBook`)は**表紙の画像を
  含めない**(取り込んだ先で `CollectionCoverExtractor` が抽出し直す。読み込みウインドウが完了時に
  `refill()` を呼ぶ)。コレクショングループの縦横比・残す位置は Optional(無ければ既定)。**常に先頭/末尾に
  表示するコレクション**(`pinnedFirstCollection` / `pinnedLastCollection`)は**名前**で書き出す
  ―― 取り込み側では id を作り直すため。取り込みはそのグループのコレクションを作り終えてから
  名前で引き直し、JSON にあるときだけ設定する(書かれていなければ手元の指定はそのまま)。
  自動登録フォルダは
  **パスだけ**を書き、取り込み側は実在するフォルダで、かつまだ設定されていないときだけ入れる。
  **フォルダと同期するか**(`ExportedCollection.autoFolderSyncs`。2026-12-05、`BookCollection.autoFolderSyncs`)は、同期している
  ときだけ true を書く(足すだけ ―― 既定 ―― なら書かない。Optional なので `formatVersion` は 7 のまま、足す前に書き出した JSON は
  足すだけとして入る)。**読み込みの規則**: (1) 同期の印が入るのは、**新しく作られたコレクション**にフォルダを入れたときだけ
  (`applyAutoFolder(allowsSync: true)`)。(2) 同じ名前の**既存のコレクションへ混ぜるとき**はフォルダだけ入り、足すだけのまま
  (手元で集めた本が、読み込んだだけで外れるのを防ぐ)。(3) **同期している既存のコレクションへは、読み込みでも本を足さない**
  (ほかの入口と同じ。足しても、フォルダに無い本は同期がすぐ外す。読み込んだ件数にも入れない ―― 「N 冊読み込みました」と
  食い違わないように)。(4) 同期の印が入る**新しい**コレクションには、見つかった本をそのまま入れる(フォルダの外の本は、同期が実体の
  確認の後に外す。読み込みで絞ると、リンク越しに指定したフォルダ・読み込まれなかったフォルダで本が落ちる)。読み込んだ件数には、フォルダの
  直下の本だけを数える。読み込んだフォルダが実は無かった場合も、一覧を読めるまではコレクションを削除しない。同期を始めてから
  `LibraryImportTests` が
  (1)(2) を見る。
  既定のコレクショングループは表示名で書き(2026-12-05 から「コレクショングループ」/「Collection Group」。それまでは「ライブラリ」/
  「Library」)、合流は、JSON に「既定のグループか」(`ExportedLibrary.usesDefaultName`。2026-12-05 から書く)があればそれで決め(既定なら手元の既定のグループへ、そうでなければ名前そのもののグループにだけ)、無い古い JSON は `importMergeNames` で判定する。以前の名前で書かれた既定のグループの扱いは
  [14](14-library-collections.md#環境設定json削除)。
- **上書きは「JSON が表しているもの」だけを置き換える**(監査で指摘 2026-09-13)。レイアウトの上書きは
  以前 `discardLayoutData` で `BookLayoutSettings` の行を丸ごと消していたが、同じ行に JSON へ書き出さない
  列 ―― コレクション表紙・切り出し位置・書き出し用のカバー画像・コントラスト補正 ―― が同居している。
  消すと戻らず、コレクション表紙の元画像は参照を失って隔離の後に消えていた。いまは
  `discardPageLayout`(2026-10-04 に `discardImportableLayoutData` から改名)が読み方向・見開き・ページ順とページ単位の設定だけを消す
  (書き出さない列を1つも使っていない行は従来どおり行ごと消す。判定は `BookLayoutSettings.holdsNonExportedData`
  ―― **列を足したら、JSON に書くかどうかと一緒にここを見直す**)。利用者が「レイアウト」を消すほかの操作(編集ウインドウの
  「レイアウトをすべて削除」、差し替え検知の「設定を破棄」、本の書き出し後の「保存データ」の削除)も同じ関数を通る
  (2026-10-04 の監査 BE-2。行ごと消す `deleteLayoutRow` は「その本の保存データをすべて消す」`BookSavedDataEraser` だけ)。
- **本の場所は、どのカテゴリでもまとめてメインの外で解決する**(コレクションは 2026-09-13、ほかのカテゴリは 2026-10-11 の規約監査。
  以前は書き出し・取り込みの全カテゴリで、1 冊ごとにメインでブックマークを解いて存在と識別子を確かめていた)。メインでは記録の値だけを
  写し(`locatorMaterial`。1 冊あたり辞書の引き 2 回)、判定・登録の確かめは `FileIO` の上でまとめて(`locateAll`。コレクションは
  `makePendingItems`)、行を作るのはメインへ戻ってから(2026-12-06 の段 8 まで、メインで各ストアの行のブックマークを集めていた ――
  `bookLocatorHints` / `gatherHints`)。行の値は待つ前に写し取る
  (待っている間にほかの窓が行を消しうる)。ブックマーク・レイアウトの段で本を読み込む `loadBook` は、読み込んだ本の手がかりも
  `FileIO` の上で求めて `sourceFacts` に入れる(06「行に添える手がかりはメインの外で」)。保存データの JSON の読み込みも `FileIO` の上
  (`read(from:)` は async。復号はメイン)。
  手がかりは**上書きで消す前に**集める(以前は消してから探していたので、コレクション自身の登録からは
  見つけ直せなかった)。`libraries` が空の JSON は上書きでも何も消さない(アプリ自身は空を書き出さない)。
- **メタデータ・読書位置の段は、件数ぶんのループでメインを止めない**(2026-10-06 の応答性の点検 R4-2)。以前は 1 件ごとの場所の照合と、行ごとの
  ブックマークの作成・識別子の stat(`upsertAll` の `sourceURL`)を await 無しでメインで回し、メタデータ生成が作った行(ブックマークを
  持たない)の分も作るので、同じ Mac への復元でも実在する本 5000 件で 8.6 秒止まった(読み込み中の回転表示も止まる)。いまは 200 件ごとに
  メインを譲り(`yieldPeriodically`。**譲った後は行の控え・識別子の索引を取り直す** ―― 譲っている間にビューアが読書位置の行を消し直す
  ことがある)、書き込みは区切って(`upsertAllInBatches`。取り込み済みの印も区切りごとに立てる)、手がかりは FileIO の上でまとめて作って
  から `fillLocators` で入れる(メインの最長の止まりは実測 0.13〜0.44 秒。全体の時間は手がかりを作るぶん延びる)。「足す」の判定は書く
  直前に確かめ直す(照合の間に利用者が直した行を変えない)。手がかりだけを補った行は `metadataImportedBooks` に数えない(以前は数えた)。
- **書き出し・読み込みの最中は止められない**(2026-10-04 の監査 TW-12)。読み込みを途中で切ると保存データが半分だけ書き換わるので、
  取り消しの口は作らず、実行中は「キャンセル」を淡色にして「ウインドウを閉じても続きます」と出す(閉じた後の結果は次に開いたときに
  捨てる ―― 段 1 の TW-8)。以前は実行中も「キャンセル」が押せて、窓を閉じるだけで処理は最後まで続いていた。

### 2026-09-23 に足した 4 カテゴリ

- **読書位置**(`ExportedBookReadingState`): 最後のページ・ページの鍵・表示モード・読み方向・
  拡大縮小モード・最後に読んだ日時・中身が変わっていないかの目印・最終ページ到達。
  `BookReadingState` はファイルノード識別子を持たないので、書き出しでは**同じ本のレイアウト設定が
  覚えている識別子**を使い、無ければその場で実ファイルから取る(`exportLayouts` と同じ手順)。
  取り込みはメタデータと同じで**本を読み直さない**(ページ番号も鍵もそのまま写すだけ)ので、
  実ファイルが今そこに無い本の読書位置も入る。merge は読書位置をまだ持っていない本にだけ入れる。
  `BookReadingState` はストアを持たず共有の `ModelContext` から直に読み書きするので、書き出し・読み込みのウインドウの
  シーンには `.modelContext(QooViewerApp.modelContainer.mainContext)` が要る。**足した日には付いておらず**、
  `@Environment(\.modelContext)` が SwiftUI の既定(実体の無いメモリ内のコンテキスト。取得は黙って 0 件、保存は成功)に
  なっていたので、書き出しは常に空、読み込みは「取り込みました」と出して何も残さなかった(2026-09-23 の 3 回目の監査の高 2)。
  ウインドウは取り違えを `assert` で止める(テストはストアを直に渡すので、この取り違えは捕まえられない)。
- **スマートライブラリ**(`ExportedSmartLibrary`): スマートコレクション(`SmartShelf` をそのまま。
  id も条件の一部として意味を持つので作り直さない)・対象フォルダの**パスだけ**・ピン留めした値。
  対象フォルダは、**繋がっているローカルのボリュームでフォルダが無いものだけ落とす**(権限は別途「アクセスを許可」)。
  繋がっていないボリューム・ネットワークのボリュームの上のものは確かめずに登録する(`BackupFolderPaths`。よく使う項目・自動リネームの
  対象も同じ)。2026-09-23 の 3 回目の監査(中 5)までは「実在するときだけ」で、外付けを繋がずに戻すとそこの設定が落ち、overwrite では
  手元の分も先に消えていた。overwrite は手元のスマートコレクション・対象フォルダ・ピン留めを捨ててから入れる。
- **ファイルブラウザ**(`ExportedFileBrowser`): よく使う項目のパスと、自動リネームの規則。
  環境設定「起動時のフォルダ: よく使う項目」で選んでいる項目は、id ではなく**パス**でも書く(`startupFavoritePath`。省略できる欄。
  2026-10-04 の監査 ST-12)。設定が持つのは項目の id で、項目は取り込むたびに id を振っていたので、別の Mac へ・上書きで取り込むと選んだ項目が
  外れた。取り込みは、上書きでも手元にあった同じパスの項目の id を使い続け、最後に設定の id がどの項目でもなければこのパスの項目の id を
  入れ直す(`FavoriteLocationStore.reconcileStartupFavorite`。これより前の JSON では何もしない)。
  規則の対象フォルダからは **`bookmark`・`volumeUUID`・`confirmedSignature` を落として書く**
  (`ExportedAutoRenameRule`)。**確認の印を別の端末から持ち込んではいけない** ―― 持ち込むと、
  取り込んだ直後から中身を見ずに名前を変え始めることになる(→ [15](15-file-browser.md#自動リネーム2026-09-15ユーザー要望) の §8 の 2)。
  印が無ければ、利用者が確認し直すまで自動リネームは何もしない。取り込みウインドウはそのことを文章で出す。
  **今は変えるものが無い対象も確認を待つ**(`AutoRenameTarget.awaitsReviewAfterImport`。確認で外れる)。自分で足した対象は、変える
  ものが無ければ黙って確認済みにする(`refreshConfirmations`)が、取り込んだ規則にそれを当てると、利用者が一度も見ていない規則が
  以後届いたファイルの名前を変え始めた(2026-09-23 の 3 回目の監査の中 6)。
- **環境設定**(`ExportedSettings` / `SettingsBackup`): `AppPreferences`・`AppearanceSettings`
  (ノーマルとシークレット)・`KeyBindingStore` の `UserDefaults` を**「キー → 値」のまま**持つ。
  - 項目ごとに JSON の欄を作らない ―― 設定は 200 近くあって増え続けるので、足すたびに書き出し・
    取り込みの両方へ足すことになり、足し忘れが「その設定だけ戻らない」という静かな形で現れる。
  - 対象は**接頭辞で決める**(`qooViewer.pref.` + キー割り当ての 6 キー)。設定を足しても自動で入る。
    接頭辞に合っても設定ではないもの(言語の上書き済みの印・廃止したキー)だけを `excludedKeys` で外す。前回のフォルダ・
    固定の保存先(`LastUsedFolderMemory`。キーに `FolderBookmark` を含む)もブックマークなので外す(2026-09-23 の 3 回目の監査の低。
    それまでは入っていて、別の Mac では解決できないブックマークとパスが環境設定に出た)。
  - 値の型は名前を鍵にした入れ物(`ExportedDefaultsValue`)で保つ ―― JSON の数値では `Bool` と
    `Int` と `Double` が区別できない。**`Bool` を先に見る**こと(`UserDefaults` の `Bool` は
    `NSNumber` で返るので、`as? Int` が先にあると `true` が `1` になって戻る)。
  - 取り込みは**書いてあるキーだけ上書き**(利用者の指示)。無いキーは手元の値のまま ―― 新しい設定が
    増えたあとに古いバックアップを読んだだけでその設定が消えることにならない。方針は規則と同じく
    「置き換え / 無視」の 2 択で、既定は**無視**。
  - 保存先を書き替えただけでは画面が握っている値は変わらないので、`AppPreferences.reloadFromDefaults()`・
    `AppearanceSettings.copyValues(from:)`(両方の揃い)・`KeyBindingStore.reloadFromDefaults()` を呼ぶ。
    `reloadFromDefaults` は画面ごとの `apply(_:for:)` を全画面ぶん回したうえで、**どの画面にも並んで
    いない設定**(保管件数の 2 つ・「表示」メニューやパネル自身が変える値)を足している ――
    `keys(for:)` はそれらを意図的に外しているが、バックアップから戻すときは全部戻すのが正しい。
    ただし**保管件数の 2 つは下げない**(今より大きいときだけ取り込む。2026-09-23 の 3 回目の監査の中 4): 下げると最近開いた本の
    履歴がその場で切り詰められ(履歴はバックアップに入らない)、読書位置も次に本を開いたときに間引かれる。
  - **値の形と範囲**(同じ監査の中 3): 取り込みは数でない数と、手元の値と種類の違う値(真偽値の設定へ文字列など)を書かない。
    範囲は**読む側が収める** ―― `AppPreferences` / `AppearanceSettings` の数値は、保存先から読むときに設定画面の範囲へ収める
    (`AppPreferences.storedDouble`)。以前は `1e30` を持ったバックアップ一つで `UInt64(遅延 × 1e9)`・`Int(先読みの枚数)` が
    トラップし、値が残るので起動のたびに落ちた。保管件数の 2 つは事情が違う(2026-10-04 の監査 ST-13): 履歴の件数は
    スライダーと同じ 10〜200 に収める(`RecentFilesStore` はもともと 200 で切っていたので、収めても消える履歴は増えず、画面と効く値が
    揃う)。データを残す冊数は下げると読書位置が間引かれるので上を広く取ったまま、スライダーの側を保存値まで広げる
    (`AppPreferences.maxTrackedBooksCountSliderRange`。以前はつまみが 2000 の端に貼り付き、触っただけで下がった)。広げた範囲は
    画面に出ている間は縮めず(出し直したときに保存値で決め直す)、ドラッグの途中は保存値を書かない(`commitsOnRelease`。同日の
    レビュー R8b-1 ―― 範囲を毎回の保存値から作っていたので、下げて値が書かれるたびに上が縮み、同じマウスの位置でさらに下がって
    2000 まで落ちた)。
    スマートライブラリの「形の合わせ方」も読むとき・取り込んだ後に今の形で選べる値へ直す(正方形 + 向きで切り替える → 切る。
    `AppPreferences.availableSmartLibraryCoverFit`、監査 ST-14)。
  - メニューバーと表示言語は起動し直すまで切り替わらない(`AppLanguage`)。取り込みウインドウが書く。

### シークレットフォルダ(formatVersion 7)

2026-10-03 に足した `QooLibraryExportFile.secretFolders`(パスの配列。`SecretFolderStore`)。設定は環境設定の画面にあるので、
新しいカテゴリを作らず**「環境設定」のカテゴリと一緒に**書き出し・取り込む(`ExportSelection.includeSettings` / `ImportPolicies.settings`)。
`qooViewer.pref.*` に置かない(「初期設定に戻す」で消えないように)ので、`SettingsBackup` の接頭辞では拾えず、別の欄にしてある。

- **取り込みは足すだけ**: 「置き換え」でも手元のシークレットフォルダを外さない(外すと、そのフォルダの本の記録が黙って始まる。
  保管件数を下げない取り込みと同じ考え方)。無いフォルダも落とさない(繋がっていないボリュームの上かもしれず、残しても記録が減るだけ)。
- 以前の除外フォルダ(`MetadataRulesStore` の settings.json)は、書き出しに入っていなかった(規則の差分 `metadataRules` だけ)。

網羅はテスト(`LibraryBackupTests`)。「動かした設定のキーが 1 つ残らず書き出され、取り込むと保存先の
値が 1 つ残らず一致する」を、`AppPreferencesProbe` の下ごしらえ(設定を足したら足す約束になっている)
の上で確かめている。

## 掃除のウインドウ

- 「保存データの削除」(`LibraryCleanupWindow`): 本1冊単位。実在判定は3値+「確認中」で
  非同期(`FileIO` の上。新しい判定を始めた・閉じたら前の判定を取り消す ―― 2026-10-05 の監査 A4-F2、以前は `Task.detached` で開き直すたびに
  全件の判定を足し、応答しない共有では開き直すたびに協調スレッドを 1 本ずつ塞いだ)。チェックは絞り込みをまたいで積み上がる。
- 「履歴の削除」(`HistoryCleanupWindow`): 対になる画面で、形を揃えてある。ブックマークは解決しない。
