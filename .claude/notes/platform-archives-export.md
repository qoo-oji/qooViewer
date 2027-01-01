# 書庫・書き出しの実測と検証の道具

`.claude/skills/platform-facts/references/archives-export.md` にあった記録の全文(2027-01-01 に移した)。守る手順は `.claude/skills/`、アプリの仕様は `docs/` が正。

## 目次
- sevenzip-lzma2-dictionary-reset-points
- sevenzip-fork-audit-harness
- kaitokit-archive-library-evaluation
- zip-filename-unicode-normalization
- zipfoundation-dos-time-utc
- foundation-xmldocument-xpath-namespace-uri-broken
- epub-export-validation-tooling
- swiftpm-binary-artifact-keychain-prompt

## sevenzip-lzma2-dictionary-reset-points

KaitoKit がやっている「LZMA2 の辞書リセット点から後方シークを再開する」最適化を、うちのフォーク へ入れるか検討し、**見送った**(2026-09-10)。

## 実測
- **実測**(7zz 26.02、240MiB=80ファイル×3MiB のソリッド書庫、`-mhc=off` で作って圧縮ストリームを
  offset 32 からチャンクヘッダ走査): `-mx=5`(既定相当) → 内部のリセット点は**1個・128MiB 刻み**。
  `-mx=9`(辞書64MB) → **0個**。`-mmt=1` → **0個**。非圧縮素材(JPEG相当)でも同じく128MiB刻み。
  つまり 7-Zip は**マルチスレッド圧縮のブロック境界でしか辞書をリセットしない**。
- 効くのは「128MiB超のソリッド7zで辞書の外へ戻る」ときの最悪値だけ。目標が最初のリセット点より
  手前なら改善ゼロ。フィルタ付き・LZMA1・PPMd は対象外(既存の後方シークと同じ制約)。
- 実装自体は素直: `Lzma2Dec_Init()` 直後は control≥0xE0 のチャンクで始まる入力を期待する状態なので、
  リセット点から給餌するのは SDK の想定内。入力の再配置は `packPos`+`FillInput`(Copy の SeekBack と同じ)。
  常駐メモリは増えない(点1つ16バイト)。**CRC はうちが有利** ―― エントリ単位で Swift 側が計算して
  いるので途中再開しても検証が落ちない(KaitoKit はフォルダ単位なので途中再開した回は検証を諦めている)。
## テスト用 fixture は小さく作れる
- **テスト用 fixture は小さく作れる**: `-m0=LZMA2:d1m:c4m` でブロック長を強制でき、16MiB の書庫に
  リセット点を4個作れる(既定の128MiB刻みでは fixture が重すぎて詰む)。

## sevenzip-fork-audit-harness

SevenZip.swiftフォーク(streaming-extract)の挙動は、アプリを動かさなくてもSwiftPM単体で実測できる(2026-09-04の監査で確立)。

- 書庫は `/opt/homebrew/bin/7zz` で作る(`-mf=ARM64`/`-mf=BCJ` でフィルタ、`-ms=on` でソリッド、`-mhc=off` でヘッダ平文→propsをhex編集可)。
- パッケージは `~/Library/Developer/Xcode/DerivedData/qooViewer-*/SourcePackages/checkouts/SevenZip.swift` を `rsync` でscratchpadへ複製し **`chmod -R u+w`**(checkoutは読み取り専用)。テストを足して `swift test`、時間・footprintは `Package.swift` に executableTarget を足して `swift build -c release` で測る(debugビルドのC側は-O0で桁違いに遅い)。
- LZMAの復号速度を再現するデータは **偏らせた乱数**(`bytes.translate`で値を24種へ潰す)。純粋な乱数やノイズJPEGはLZMA2が無圧縮チャンクとして格納するので memcpy 速度になり、実態(約38MB/s)と合わない。

## How to apply
**How to apply:** 7z(ソリッド)に関わるアクセス順序を変えるときは、必ずこのハーネスで「ブロック先頭からのやり直し回数」を数えてから決める。

## kaitokit-archive-library-evaluation

https://github.com/shunnag/KaitoKit ―― zip/7z/RAR4,5/LHA/tar/ISO ほかを1つの `ArchiveReader` で読む
純Swift・MIT・依存なしのフレームワーク。qooViewer の3つの Reader を置き換える候補として評価した(2026-09-10)。

- 素性: 2026-09-05作成、v0.4.0、star 0、実質1人+AI。Sources 38k行 / Tests 32k行、CI と検証ログあり。**読み取り専用**
  (書き出しの ZIPFoundation は残る)。
- `Package.swift` は `platforms: [.macOS("26.0")]` だが **`@available` はソース中に1つも無く、
  `.macOS("15.0")` に書き換えて警告ゼロでビルドが通る**(実測)。要件は名目。ただし依存させるにはフォークが要る。
- 惹かれる点: フォーク2本(SevenZip.swift / Unrar.swift)を捨てられる、`ArchiveReader.open(data:)` が標準
  (Unrarフォークの存在理由が消える)、書庫全体のファイル名エンコーディング判定が内蔵、C/C++が消える、
  unrar ライセンスの制約から解放、rar でも先頭だけ読める。
- 見送りの理由: 生後5日で利用実績ゼロ、3形式のリスクが1点に集中、公開ベンチで XADMaster に負ける項目がある
  (7z 513ms vs 402ms)、そして**エントリ名の解決規則が変わると `PageRef.sortKey` がずれて保存データが迷子になる**。
- 7z ソリッドの後方読みだけは向こうが進んでいる → 「sevenzip-lzma2-dictionary-reset-points」(こちらも見送り)。

## How to apply
**How to apply:** 再評価するなら `ArchiveReading` の4本目の実装として足し、`qooViewerTests` のゴールデン
(sortKey列)を両実装で通してから比べる。判断材料は ①macOS要件を上流が下げるか ②実機の速度 ③sortKey一致。

## zip-filename-unicode-normalization

2026-09-03、EPUB/CBZ書き出し(連番リネームOFF)のファイル名についてCLI に取り込んだ実物の Exporterで実測した結果。

- qooViewerのコードには正規化が**1箇所も無い**(`precomposedStringWithCanonicalMapping`等をgrepしても0件)。
  元の名前がNFDならzipのエントリ名もOPFのhrefもNFDのまま出る。
- ZIPFoundationは`addEntry`で**常に**汎用フラグbit11(UTF-8)を立て`Data(path.utf8)`で書く。
  → Windowsでの**CP932誤読(いわゆる文字化け)は起きない**。NFDは「は+結合濁点」として表示・
  ソート・検索が崩れるだけ。
- NFDが入ってくる経路は**フォルダの本だけ**。APFSは正規化保存なので、NFD名で作られたファイルは
  readdirでNFDのまま返る。一方:
  - `ditto -c -k`(Finderの「圧縮」相当)はエントリ名を**NFCへ正規化**して書く(UTF-8フラグは立てない)。
  - Info-ZIPの`zip`も**NFCへ正規化**する(同じくフラグ無し)。
  → Macで作られたzip/cbzは実測ではNFC。ZipArchiveReaderのEntryNameDecoderはこれをUTF-8として
    正しく復元する(正規化はしない)。
- `.DS_Store`は書き出しに入らない(画像拡張子でないため)。一方**書庫内の`__MACOSX/._*.jpg`は
  `isImageFile`を通ってページになっていた** —— ビューアにも壊れたページとして並び、書き出しにも
  `._001_….jpg`として出た。フォルダ走査は`.skipsHiddenFiles`で守られていたが、書庫のエントリ側に
  除外が無かった。

## どちらも同日に修正済み
**どちらも同日に修正済み**: `nfcNormalizedForExport`(BookExportShared.swift)を
EPUB/CBZ/PDF/画像の各Exporterの出力ファイル名と書誌メタデータへ通し、`isAppleDoubleEntry`
(ArchiveReading.swift)をBookLoader.collectPagesとBookInternalBrowsingで弾くようにした。
BookPageListCacheのschemaVersionは2→3(版2のJSONには除外前のページが残っているため)。
検証は6種のフィクスチャ(NFDフォルダ/ditto zip/zip CLI/UTF-8 zip/__MACOSX入りzip/NFC・NFD混在zip)
×CBZ・EPUBで、出力zipのセントラルディレクトリのバイト列とOPFのhrefまで突き合わせた。

既知の残り(修正していない): 1つの書庫にNFCとNFDで**同名**のエントリが両方あると、
ZipArchiveReaderの`entryByCorrectedPath`(Swift Stringのキー=正規化同値で等しい)が
後者で上書きし、1ページとして扱われる。異常な書庫なので実害無しと判断した。

## zipfoundation-dos-time-utc

ZIPFoundation の Date+ZIP.swift は `gmtime`/`timegm` を使い、MS-DOS 形式の日時(タイムゾーン無しの現地時刻。Finder/Info-ZIP も現地時刻で書く)を UTC として扱う。
2026-09-14、ファイルブラウザの展開の実機検証で、展開したファイルが 9 時間未来・作った zip が `unzip -l` で 9 時間前に見えて発見。
qooViewer 側の `ZipDOSTime`(ZipArchiveReader.swift)で読み書きともずらすようにした。

## foundation-xmldocument-xpath-namespace-uri-broken

macOSのFoundation `XMLDocument.nodes(forXPath:)` は **XPathの `namespace-uri()` 関数が動かない**
(2026-08-21、PDFのXMP解析で実測)。`//*[namespace-uri()='…']` はもちろん
`//*[namespace-uri()='']` すら常に0件を返す ＝ 関数自体が失敗している。エラーも投げない。

- `local-name()` は正常に動く。
- 名前空間の解決自体は正しく行われており、`XMLElement.uri` / `.localName` には正しい値が入る。

したがって名前空間を区別した検索は、XPathではなく `uri`/`localName` でのツリー走査で書く。
接頭辞(`calibre:` など)での比較は当てにならない — 同じ名前空間に別の接頭辞を割り当てて
書き出すツールが実在する(CalibreのmergeXMPも接頭辞を付け替える)。

XMLDocumentへ信用できない入力を渡すときは `.nodeLoadExternalEntitiesNever` が必須
(理由はComicInfoXML.parseのコメントに詳しい)。

## epub-export-validation-tooling

qooViewerのEPUB書き出しを検証する手段が、このMacに揃っている(2026-08-20時点で実行を確認)。

- Kindle Previewer 3 CLI: `"/Applications/Kindle Previewer 3.app/Contents/MacOS/Kindle Previewer 3" <入力.epub|フォルダ> -log -output <出力先> -locale en`
  → `Summary_Log.csv`(エラー件数)と `Logs/<名前>_log.csv`(E/W番号付きの本文)が出る。フォルダを渡すと複数冊を一括検証できる。
- EPUBCheck: 単体のjava環境は無いが、Kindle Previewer同梱のJREで動く。
  `"/Applications/Kindle Previewer 3.app/Contents/lib/fc/jre/bin/java" -jar epubcheck-5.2.1/epubcheck.jar <入力.epub>`
- Kindle Publishing Guidelines本文は `https://kindlegen.s3.amazonaws.com/AmazonKindlePublishingGuidelines.pdf`。
  pdftotextもPyMuPDFも無いので、PDFKitを使う数行のSwiftスクリプトでテキスト化するのが早い。

アプリはGUIなので書き出し自体はCLIから起動できない。EpubExporterが出す雛形を写した
スクリプトでEPUBを組み立てて検証する形が実用的だった(ログで測るときと同じ、
推測でなく実測に寄せる方針)。

## swiftpm-binary-artifact-keychain-prompt

SwiftPM の binaryTarget(Sparkle の zip)を**新しく取るとき**、xcodebuild が host `github.com` の資格情報をキーチェーンで探し、Homebrew の
`git-credential-osxkeychain` が作った項目に当たって SecurityAgent の許可ダイアログを出す(2026-11-01 実測。項目の更新日は変わっておらず、
git push は無関係)。`-skipPackageUpdates` では防げない。見張りのフックが止めると解決は途中で終わり、checkout は新しい版なのに
`workspace-state.json` の artifacts だけ古い版のまま残る。

## How to apply
**How to apply:** Sparkle を上げるときは `xcodebuild -resolvePackageDependencies -packageAuthorizationProvider netrc`(公開ファイルなので認証不要)。
取得した後の build / test ではキーチェーンを読まない。手順は docs/11「Sparkle」。
