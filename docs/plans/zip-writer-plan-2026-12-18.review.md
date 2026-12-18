# 照合役の指摘の振り分け(zip-writer-plan-2026-12-18)

| 指摘 | 振り分け | 理由・直し |
|---|---|---|
| 1-1 `storedChunkSize` を機能に選ばせ、所ごとの違いを残している(要求 Q42) | 採る | 口から外し、書き手の中で格納は 1 MB に揃えた(表 1 の 4・表 3・表 4 の 2 つ目)。バイト列が変わらないことは新しいテスト storedEntriesMatchTheLibraryDefault で確かめる |
| 1-2 表 4 の 2 つ目の「全部 1 MB」の差 1 に根拠が無い | 採る | 1-1 と一緒に直した。残る差は「呼ぶ側が渡す」の方を 1(所ごとの違いが残る)と数える |
| 1-3 表 3 の口が取っ手のメソッドではない(要求 Q41) | 採らない | 取っ手を引数で受け取る形は同じ計画の系統で認めた形(fs-commonization-plan-2026-12-17.requirements.md:180 の F19)で、`DocumentRef.read(mapped:using:)` と同じ。取っ手が無ければ呼べない |
| 2 表紙の zip を同じ run の中で閉じてから置く順が書かれていない | 採る | 表 1 の 4 に書いた |
| 3 Cbz・Epub は ZIPFoundation の記号を直に使っていない | 確かめのみ | 表 1 の 5 のとおり |
| 4 コメントの `ExportArchiveWriter`(Cbz・Epub・ShelfCover) | 採る | 実装で直す(どれも表 5 か touch.tsv の関数の中) |
| 4 docs/11-forked-dependencies.md:8 | 採る | 表 2 の 2 の仕様の行に足した |
| 4 台帳の ExportArchiveWriter の行と新しいファイルの層 | 採る | 表 7 に台帳の漏れとして書いた |
| 5 `mimetypeComesFirstAndStored` の名前違い | 採る | `mimetypeIsFirstAndStored` に直した |
| 5 表 2 の 2 に CBZ のテストが無い | 採る | `CbzExportTests.entryDatesAreLocalExportTime` を足した |
| 5 表 6 の対象「1」が表 1 の 1 を指していた | 採る | 規則の行は表 2 の 2 へ。表 2 の 1 には --count の行を足した |

## 実装の照合(2 回目)

| 指摘 | 振り分け | 理由・直し |
|---|---|---|
| 1〜3 バイト列・順・run の境界・閉じてから置く順・表 1・表 6・古い記述に不一致なし | 確かめのみ | 台帳の古い行は表 7 の台帳の漏れのとおり |
| 4 規則 Q42 がアクセス修飾子付き・`@_implementationOnly`・種類を指定した import を拾わない | 採る | 正規表現を広げた(属性の並び・アクセス修飾子・`import struct …` の形)。7 つの書き方で当たり外れを確かめた |
