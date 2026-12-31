---
name: platform-facts
description: SwiftUI・AppKit・ファイルシステム・ブックマーク・FSEvents・Finderタグ・書庫(zip/7z/rar)・PDF・EPUB・画像メモリ・描画・QuickLook の挙動で迷ったとき、実測や検索の前に見る。この開発で実測した事実の資料。
---

# 実測した事実

まず `docs/`、無ければ次の資料のうち関係するものだけを読む。版と日付の付いた記録なので、今の OS と違えば測り直す。

| 資料 | 中身 |
|---|---|
| [swiftui-appkit.md](references/swiftui-appkit.md) | 焦点、Lazy コンテナ、List、scrollTo、ドロップ、メニュー、シート、ウインドウ生成、終了、アクター、古い Swift |
| [files.md](references/files.md) | ブックマーク、`/private`、`st_dev`、copyfile、ゴミ箱、FSEvents、Finder タグ、サンドボックス、エイリアスのアイコン |
| [archives-export.md](references/archives-export.md) | 7z の辞書とソリッド、測り方、zip の名前と日時、XPath、EPUB の検証の道具(フォークは `docs/11`) |
| [media-performance.md](references/media-performance.md) | 画像メモリ、描画、計測 API、動画サムネイル、開く速さの測り方、ネットワークの模擬 |

新しく測った事実は、仕様に関わるなら `docs/`、それ以外はここの該当する資料に短く足す。古くなった行は消す。
