# PR #5: 10 回目のレビューより後の差分の点検表(2026-12-07)

拾い読みのレビューを「最後に 1 回」で打ち切る代わりに、**差分で変えた単位 × CLAUDE.md の決まり**の表を埋めて終える(利用者:「最後に一回の根拠は?
それで収束するの?」。メモリ `review-loop-root-causes`)。対象は `b1e4378f..bc020a9f` のアプリのコード(9 ファイル)とテスト。

## 次元の点検

- **目的**: 10 回目より後の差分が、CLAUDE.md の決まりを破っていないか・私の直しが別の所を崩していないかを、漏れなく確かめる。
- **行(変えた単位)**: `git diff --stat b1e4378f..HEAD -- qooViewer` の 9 ファイルを、変えた関数・型ごとに分けた(U1〜U10)。テストは U11 にまとめる
  (CI でだけ落ちる型の検査を見るため)。
- **列(決まり)**: コードの変更に当てはまる CLAUDE.md の決まりを固定で並べた(C1〜C10)。表示の決まり(淡色の外枠・選択の強調)は、この差分に
  画面の部品の見た目の変更が無いので外した(該当しない、と表で書くより列から外すほうが表が読める)。
- **既存の基準との突き合わせ**: 列の言葉は CLAUDE.md のまま。振り分けはメモリ `review-findings-triage-gate` の基準(仕様に反する・現実でユーザー
  データに触れる・CLAUDE.md に反する)。

| 列 | 決まり |
|---|---|
| C1 | メインで重い処理・同期のファイル I/O をしない(1 万件での回数) |
| C2 | ブロックするファイル I/O は `FileIO`(`Task.detached` を使わない) |
| C3 | await の後で、機能の旗・対象の存在を確かめ直してから書く |
| C4 | 断った・失敗した入口は知らせる |
| C5 | 淡色の条件と、断る条件が同じ |
| C6 | シークレットウインドウ・シークレットフォルダの本で記録しない |
| C7 | bookID・パスを持つ窓・控えは `BookRelocationNotice` で付いていく |
| C8 | 閉じた窓・状態を掴み続けない(弱い参照) |
| C9 | CI の Xcode 26.6 で通る(Sendable・メインアクターの参照) |
| C10 | 網羅表のマス・仕様と合う |

## 表

「―」= 該当しない。根拠はファイルと場所。

| 行 | C1 | C2 | C3 | C4 | C5 | C6 | C7 | C8 | C9 | C10 |
|---|---|---|---|---|---|---|---|---|---|---|
| U1 `CollectionStore.AutoFolder.prepared`・`recorded` | 問題なし: 確かめは `prepareFolderSettings` の中で FileIO、`recorded` はファイルに触らない | 問題なし(同) | ― | ― (結果を返すだけ。知らせるのは呼び出し側) | ― | 問題なし: 登録の確かめは共通の手順(シークレットの照合は呼び出し側の既存の決まり) | ― | ― | 問題なし(nonisolated の値型、CI の `e5b9fd07` 以降でビルド済み) | 問題なし: R6(登録は共通の確かめ) |
| U2 `CollectionSettingsPopover.commitDraft` の断る道・`reportRefusal` | 問題なし(確かめは U1 で FileIO) | 問題なし | 問題なし: 待った後に `store.collection(withID:)` を確かめ直す(既存の行)。機能の旗は以前の待ち(`canonical`)と同じ扱いで、この差分で増えた待ちではない | 問題なし: 断った理由を警告で出す | ― | ― (設定の欄はシークレットウインドウで淡色 ―― 既存) | ― | 問題なし: 閉包はストアと値だけを持つ(ビューを捕まえない ―― `Self.reportRefusal` は static) | 問題なし | 問題なし: R6・仕様 §8 |
| U3 `WelcomeView` のドロップでの作成 | 問題なし | 問題なし | 問題なし: 断られたら自動登録フォルダ無しで続け、後段の `if let autoFolder, let canonicalFolder` が許可の追加・設定を飛ばす | 問題なし: `postViewerNotice` で理由を出す | ― | ― | ― | 問題なし(appState は弱く持つ既存の閉包) | 問題なし | 問題なし |
| U4 `LibraryImportExportService` の自動登録フォルダ | 問題なし: FileIO の待ちを無くした(ファイルに触らない) | ― | ― | ― | ― | ― | ― | ― | 問題なし | 問題なし(まれ ―― 2026-12-06 より前の版の、リンクの綴りの自動登録フォルダを同期つきで持つ控え。読み込んだ直後の判定が綴りを直すまで、同期の確認に余分な行が出うるが、尋ねる形で消さない。R0) |
| U5 `CollectionStore` の控えの型(`ItemSnapshot`・`CollectionSnapshot`・2 つの記録)の付け替え | 問題なし: 知らせ 1 回で控えの件数ぶんの前方一致(SwiftData の属性は読まない。値型)。移った本だけ `items(forBookID:)`(引き出しの写しを引くだけ) | ― | ― | ― | ― | ― | 問題なし(これがその直し) | ― | 問題なし | 問題なし: R1(移った先に行があれば書き換えない ―― `isOccupied`) |
| U6 `DataUndoSteps` の 3 つの取り消し | 問題なし(U5 と同じ) | ― | ― | ― | ― | ― | 問題なし | 問題なし: 購読は `[weak self]`、ストアは weak(既存のブックマークの控えと同じ形) | 問題なし: 知らせはメインで出る(`BookRelocationNotice.post`)ので `MainActor.assumeIsolated`(ブックマークの控えと同じ) | 問題なし |
| U7 `RecentFilesStore.RemovalRecord.followRelocation`・`StoredEntry.path` を var に | 問題なし | ― | ― | ― | ― | ― | 問題なし | ― | 問題なし | 問題なし: 戻すときは既にあるパスを飛ばす(既存 ―― 移った先に行があれば上の行が残る) |
| U8 `CoverOverrideController` のコメント | ― | ― | ― | ― | ― | ― | ― | ― | ― | ― |
| U9 `BookmarkListView` の制御口の口(Debug だけ) | ― | ― | ― | ― | ― | ― | ― | **問題あり → 直した**: 読む口を `DebugScrollProbes.register` に直に渡しており、閉包が一覧の選択の `Binding` を持ち続けた(閉じた窓の状態を Debug 版で掴む)。`registerReader` を足し、一覧の `debugActions` に置いて弱く参照する形にした | 問題なし | ― |
| U10 `DebugControlPort` の命令・メニューの読み取り(Debug だけ) | 問題なし: どれも利用者の操作 1 回ぶん。`accessGrants` は `under` の下だけ・`historyHas` は真偽だけを返す(利用者の情報を返さない) | 問題なし: 名前の変更・移動は `FileOperationService`(FileIO の上) | ― | 問題なし: 失敗は制御口の失敗として返す | ― | ― | ― | 問題なし | 問題なし(CI の `c6569e20` で確かめる) | ― |
| U11 テスト(`CoverageMatrixTests` ほか) | ― | ― | ― | ― | ― | ― | ― | 問題なし: 付け替えの仕事を待ってから畳む(`deliver`)。待たずに畳むとテストホストが落ちた件は直した | **CI で確かめる**: `fb8b8e1f` で `MangaBook.sourceURL` を閉包で読んで落ちた件は直した(`e5b9fd07`)。以降の追加は CI の結果で確かめる | 問題なし(網羅表 5.2) |

## 直したもの

| 指摘 | 影響範囲 | 判定 |
|---|---|---|
| U9: Debug の制御口の読む口が、閉じた一覧の選択を持ち続ける | `DebugScrollProbes.registerReader`(新設)・`DebugActionHolder.readers`・`BookmarkListView` の Debug の口。決まり: 弱い参照(C8) | (c) CLAUDE.md の決まり(閉じた窓を掴まない)。Debug だけだが直した |

## 終わりの条件

全マスが埋まり、問題ありは U9 の 1 件で直した。残るのは U10・U11 の C9(CI の Xcode 26.6 の結果)だけ。CI が通れば、この差分の点検は終わり。
U9 の直しは 3 行で、同じ列(C8)で確かめ済み。
