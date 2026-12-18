# zip の書き込みを書庫の共通部品の 1 つの書き手へ

## 表 1 作業の要件

| 番号 | 要件 |
|---|---|
| 1 | アプリの zip の書き込み(ZIPFoundation の `Archive(…, accessMode: .create)` と `addEntry`)は書庫の共通部品 `Services/Archives/` の中だけ。機能(CBZ・EPUB・表紙の書き出し)は ZIPFoundation を import しない |
| 2 | 書き出し(CBZ・EPUB)と表紙の書き出しは同じ書き手 `ZipWriter` を使う。今の `ExportArchiveWriter` と `ShelfCoverArchive.writeArchive`・`ShelfCoverArchive.addEntry` の二重の書き方を無くす |
| 3 | 書き手の口は取っ手(`borrowing FileAccess`)を受け取る ―― `FileSystem` の上でしか呼べない形にする(今の `ExportArchiveWriter` は自分で `FileSystem.run` を呼んでいた) |
| 4 | 書く zip のバイト列(エントリ名・順・圧縮の有無・日時の現地時刻へのずらし)と、置き方(一時の項目へ書き、同じ `FileSystem.run` の中で閉じてから `FileItems.place`)は今と同じ。格納のエントリを渡す大きさは書き手の中で 1 MB に揃える(機能に選ばせない。バイト列は変わらない) |
| 5 | 使っていない `import ZIPFoundation`(`CbzExporter`・`EpubExporter`)を外す |

## 表 2 見える振る舞い・保存データの変化

| 番号 | main | 後 | 影響先(画面・ファイル・保存データ・作り直せるデータ) | 出る場所 | 仕様の行(docs・MANUAL) |
|---|---|---|---|---|---|
| 1 | コードの量(--count、HEAD 3c0ec799 から) | 行 +40 −63 = −23・型の宣言 ±0(`ExportArchiveWriter` → `ZipWriter`)・func +5 −6 = −1(表紙の `addEntry` が消えた) | 無し | 無し | 無し |
| 2 | zip を書く部品が `Services/ExportArchiveWriter.swift`(書き出し用)と `ShelfCoverArchive` の中(表紙用)の 2 つ。EPUB の格納のエントリは 16 KB ずつ、CBZ・表紙は 1 MB ずつ渡す | `Services/Archives/ZipWriter.swift` の 1 つ。格納はどれも 1 MB ずつ(書くバイト列は同じ) | ファイル(書き出した CBZ・EPUB・表紙の zip。バイト列は変わらない) | 無し | docs/08-export-and-import.md:61-64・docs/11-forked-dependencies.md:8 |

## 表 3 窓口の形

| 口 | シグネチャ |
|---|---|
| create | `static func create(at target: WriteTarget, access: borrowing FileAccess) throws -> ZipWriter` |
| addEntry | `func addEntry(path: String, data: Data, compressed: Bool, access: borrowing FileAccess) throws` |
| close | `func close(access: borrowing FileAccess)` |

## 表 4 統一の組

| 組 | 今の扱いの種類 | 候補(・区切り、2 つ以上) | 候補ごとの残る差の数(・区切り) | 選んだ形(残る差が最小) | 残る差(表 2 の番号) |
|---|---|---|---|---|---|
| zip を作って 1 エントリずつ書く | 口ごとに自分で `FileSystem.run` へ渡す async(`ExportArchiveWriter`。書き出しはページの取り出しで await を挟むので 1 エントリずつ)/ 呼ぶ側が借りた取っ手の上で同期に書く(`ShelfCoverArchive.writeArchive`。全部を 1 回の `FileSystem.run` の中で) | 取っ手を受け取る同期の口・自分で FileSystem.run へ渡す async の口 | 0・1 | 取っ手を受け取る同期の口 | 無し |
| 格納のエントリのチャンク | 1 MB(CBZ・表紙)/ ZIPFoundation の既定 16 KB(EPUB) | 全部 1 MB・呼ぶ側が渡す | 0・1 | 全部 1 MB | 無し |

## 表 5 一覧に無い触る所(新しいファイル・新しい関数・宣言の型だけが変わる所)

| 場所 | 関数 |
|---|---|
| qooViewer/Services/Archives/ZipWriter.swift | (ファイルの先頭) |
| qooViewer/Services/Archives/ZipWriter.swift | archive |
| qooViewer/Services/Archives/ZipWriter.swift | init |
| qooViewer/Services/Archives/ZipWriter.swift | ZipWriter.create(at:access:) |
| qooViewer/Services/Archives/ZipWriter.swift | ZipWriter.addEntry(path:data:compressed:access:) |
| qooViewer/Services/Archives/ZipWriter.swift | ZipWriter.close(access:) |
| qooViewer/Services/ExportArchiveWriter.swift | (ファイルの先頭) |
| qooViewer/Services/ExportArchiveWriter.swift | archive |
| qooViewer/Services/ExportArchiveWriter.swift | init |
| qooViewer/Services/ExportArchiveWriter.swift | create |
| qooViewer/Services/ExportArchiveWriter.swift | addEntry |
| qooViewer/Services/ExportArchiveWriter.swift | close |
| qooViewer/Services/ShelfCoverArchive.swift | ShelfCoverArchive.writeArchive(entries:at:access:) |
| qooViewer/Services/ShelfCoverArchive.swift | ShelfCoverArchive.addEntry(to:path:data:compressed:) |
| qooViewer/Services/ShelfCoverArchive.swift | (ファイルの先頭) |
| qooViewer/Services/CbzExporter.swift | (ファイルの先頭) |
| qooViewer/Services/EpubExporter.swift | (ファイルの先頭) |
| qooViewerTests/ZipWriterTests.swift | 書き手の口を直に確かめる(新) |
| scripts/ci/check-api-bans.py | 書庫のパッケージの import を Services/Archives/ の中に限る規則を足す |
| qooViewerTests/FileOperations/DisposableVolumeTrashTests.swift | 前のコミット 3c0ec799 で入った警告(閉包の中の main actor の関数)を直す(nonisolated の isUnder) |

## 表 6 確かめ

| 対象(表 2 の番号・表 3 の口・表 4 の組) | テスト | CI か実機(実機なら理由と声かけ) |
|---|---|---|
| 2 | entryDatesAreLocalExportTime(表紙の zip の日時。既存の ShelfCoverArchiveTests) | CI |
| 2 | mimetypeIsFirstAndStored(EPUB の mimetype が先頭で無圧縮。既存の EpubExportTests) | CI |
| 2 | entryDatesAreLocalExportTime(CBZ の zip の日時。既存の CbzExportTests) | CI |
| create | writesEntriesAsAsked(新しい ZipWriterTests。作った zip を読み戻すと、渡した順・名前・中身で入っている) | CI |
| addEntry | writesEntriesAsAsked(圧縮の指定どおり格納と deflate、日時は現地時刻へずらして入る) | CI |
| close | writesEntriesAsAsked(閉じた後に読み戻せる。閉じた後の addEntry は失敗する) | CI |
| zip を作って 1 エントリずつ書く | writesEntriesAsAsked(同期の口を FileSystem の上で呼ぶ) | CI |
| 格納のエントリのチャンク | storedEntriesMatchTheLibraryDefault(格納のエントリは、ZIPFoundation の既定の大きさで書いたものと同じバイト列。新しい ZipWriterTests) | CI |
| 1 | writesEntriesAsAsked(--count で数えた) | CI |
| 2 | `scripts/ci/check-api-bans.py` の新しい規則(`qooViewer/` のうち `Services/Archives/` の外の `import ZIPFoundation`・`import Unrar`・`import SevenZip` を断る。テストは対象外) | CI |

## 表 7 別の課題

| 種類(見送り・範囲外・先送り・台帳の漏れ・根拠を求められた判断) | 内容 | 根拠(事実) |
|---|---|---|
| 範囲外 | `ZipCompressor`(ファイルブラウザの「圧縮」)の書き込みは `ZipWriter` に寄せない | ディスクのファイルを読みながら流し込む provider・フォルダとシンボリックリンクのエントリ・元のファイルの日時を書く(`ZipCompressor.swift:236-268`)。`ZipWriter` は Data を 1 つずつ書く口だけで、同じ口にすると口か状態が増える。すでに `Services/Archives/` の中 |
| 根拠を求められた判断 | 表 4 の 1 つ目の残る差: async の口では表紙の書き込み(今は 1 回の run)が 1 エントリずつの run に分かれる。同期の口では書き出し(CBZ・EPUB)が 1 エントリずつ自分で `FileSystem.run` を呼ぶ(今の `ExportArchiveWriter` が中で呼んでいたのと同じ回数) | `ExportArchiveWriter.swift:22-50`・`ShelfCoverArchive.swift:70-82` |
| 台帳の漏れ | 新しい `Services/Archives/ZipWriter.swift` は台帳の表に無く(層の候補 ?)、消えた `ExportArchiveWriter` の行は「今は無い」に出る。`local.sh` は判定の要る差 0 で通った(表に無い項目は候補で台帳を作る ―― build-ledger.sh:6)。表そのものは段 1〜6 の移動(`ZipCompressor` など)と一緒に、台帳の表を作り直すときに直す | scripts/ledger/tables/files.tsv:392・424、check.log の files「表に無い 34 今は無い 25」 |
| 根拠を求められた判断 | 表 4 の 1 つ目で、表紙は 1 回の `FileSystem.run` の中で書き続ける(1 エントリずつ run を分けない) | 今の `ShelfCoverArchive.write` は一時の項目を作る・書く・失敗したら捨てるを 1 回の run の中で行う(`ShelfCoverArchive.swift:70-82`)。分けると失敗の後始末が run をまたぐ |
