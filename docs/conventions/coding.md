# コーディング規約(COD)

この規約は、アプリ・テスト・スクリプト・CI の設定・リポジトリの文書(docs/・CHANGELOG.md)への変更の中身に掛かる。
関門は 3 つ。コードの書き換えそのものは「編集」(`~/.claude/hooks/qoo_flow.py pre` が、合意の記録と範囲を毎回確かめる)、機械で決められるものは
「検査」(`scripts/ci/check-all.sh` から呼ばれる各スクリプト。コミットの関門が check-all.sh とそれぞれのスクリプトを走らせる)、それ以外は「コミット」
(差分と規約の原文を読んだ別のエージェントが、番号ごとに「守れている」と根拠 file:line、または「該当しない」と理由を点検結果に書く。違反があればコミットできない)。
`対象:` の付いた規則は、差分にその形のファイルがあるときだけ点検する(付いていない規則は、どこにでも当たるので毎回点検する)。
「新しい」と書いた規則は、その差分で足す・書き換えるコードに掛かる(既存のコードの直しを求めない)。言葉と出典の記号は調査規約と同じ。

## 書き換えの範囲

| 番号 | 規則 | 関門 | 確かめ方 | 対象・行為 | 理由・出典 |
|---|---|---|---|---|---|
| COD-1 | コードは、このセッションで合意を記録した段の計画に沿ってだけ書き換え、合意の記録が無ければ書き換えない。 | 編集 | 機械:edit.agreement |  | 依頼者が仕様の話をしている最中に実装へ進んだ。R319、M/verify-existing-spec-before-implementing:20,26、docs/development-flow.md §2(段階 5) |
| COD-2 | コードの書き換えは、合意した段の範囲(パスの型)の中だけにする。 | 編集 | 機械:edit.scope |  | 範囲の外の変更が混ざるとレビューが収束しない。docs/development-flow.md §2(段階 5)、C:823-827 |
| COD-3 | Bash でコードを書き換えるのは、合意で Bash を許した段(`agree --allow-bash`)だけにし、ほかはコードを Edit/Write で書き換える。 | 編集 | 機械:edit.bash-writes |  | Bash の python・sed でのコード編集はほかの関門を素通りした(M/review-findings-triage-gate:20-21) |
| COD-4 | 合意の前のコードは `.claude/worktrees/` の試作の作業ツリーにだけ書く(そこはコミットしない)。 | 編集 | 機械:edit.worktree-only-spike |  | 試作は捨てる前提。docs/development-flow.md §2(段階 2) |
| COD-5 | 差分の各変更は要件の行のどれかを満たすのに要るものだけにし、要件に要らない一般化・抽象・設定・分岐を足さない(要件に対して最小の実装)。 | コミット | 表 |  | 「要件に対してミニマルな実装であること」(会話 2026-12-08T15:22)、「そのためのミニマルな変更であること」(会話 2026-12-08T12:18) |
| COD-6 | 同じ種類の場面を扱うコードは、場面ごとの専用の分岐・型を足さず、1 つの汎用の仕組みで扱う。 | コミット | 表 |  | 「シークレットフォルダ専用の仕組みではなく、汎用なしくみとして設計してほしい」(会話 2026-12-08T13:47) |

## 機械の検査

| 番号 | 規則 | 関門 | 確かめ方 | 対象・行為 | 理由・出典 |
|---|---|---|---|---|---|
| COD-7 | Apple Developer の Team ID をリポジトリに書かず、gitignore 済みの `Configurations/Local.xcconfig` にだけ置く。 | 検査 | 機械:scripts/ci/check-team-id.sh |  | R311、C:785-787 |
| COD-8 | 蔵書のフォルダ名・ファイル名(ボリューム名を除く)と個人の絶対パスを、コード・コメント・docs・テスト・フィクスチャに書かない(一般的な語でも)。 | 検査 | 機械:scripts/ci/check-private-terms.sh |  | 改善要望 7。実在する名前は語の意味に関わらず流出になる。R303、C:796-798、M/private-terms-leak-defense:11-13 |
| COD-9 | 禁止語の一覧(`private-terms.txt`)はリポジトリの外に置き、追跡させない。 | 検査 | 機械:scripts/ci/check-private-terms.sh |  | R305、C:799-801、M/private-terms-leak-defense:20-22 |
| COD-10 | Info.plist の書類の型と、ArchiveReading.swift の `imageExtensions`・`archiveExtensions`(+ pdf・epub)を一致させる。 | 検査 | 機械:scripts/ci/check-extensions.sh |  | 片方だけ増やすと「読めるのに開けない」になる。C:103 |
| COD-11 | テストのフィクスチャは台帳 `manifest.json` と 1 対 1 にし、sha256・大きさの上限・作り方と目的・期待する結果を揃え、作り直しは `scripts/fixtures/build-fixtures.sh` で行う。 | 検査 | 機械:scripts/ci/check-fixtures.sh |  | 由来の分からないバイナリを増やさない。C:16-17,38-40 |
| COD-12 | `Localizable.xcstrings` を JSON として壊さない。 | 検査 | 機械:scripts/ci/check-xcstrings.sh |  | 壊れると全文言が英語に戻るだけでビルドは通る。R295、M/xcstrings-build-diffs:22-31 |
| COD-13 | フォーク 2 本(SevenZip.swift・Unrar.swift)は、`Package.resolved` で所定の branch と完全な revision の両方で固定する(進めるときはフォークを push し、revision を手で書き換え、`xcodebuild -resolvePackageDependencies` を走らせる)。 | 検査 | 機械:scripts/ci/check-package-pins.sh |  | R368、C:108-112 |
| COD-14 | 依存を足す・版を動かしたら、`qooViewer/Resources/Credits.rtf` を `scripts/dev/build-credits.py` で作り直す。 | 検査 | 機械:scripts/ci/check-credits.sh |  | ライセンスの表記を配布物に持たせる。R369・R314、C:119-122 |
| COD-15 | 改行コードを `.gitattributes` の約束どおり(リポジトリ内は LF、Xcode が書き戻すファイルは -text)にする。 | 検査 | 機械:scripts/ci/check-eol.sh |  | 混在すると次の書き戻しで全行差分になる。C:104 |
| COD-16 | docs/ の Markdown の相対リンクの先を実在させる。 | 検査 | 機械:scripts/ci/check-docs-links.sh |  | R297、C:104 |
| COD-17 | テストの `Task.sleep` / `Task.yield` には、その行か直前の行に `// 待ち: …` の理由を書く。 | 検査 | 機械:scripts/ci/check-test-waits.sh |  | 起きたことを時間で待つテストが CI で落ちた。R274、C:32 |
| COD-18 | テストの待ちに `TestPatience.condition` より短い締め切りを書かない。 | 検査 | 機械:scripts/ci/check-test-waits.sh |  | 3 vCPU で 8 本並ぶ CI で正しいテストが落ちた。R273、C:30-31 |
| COD-19 | テストのウインドウ・シート・アラートは `TestWindows` で見えない形で作り、ほかで `NSWindow(`・`NSPanel(`・`NSAlert(`・`orderFront` を使わない。 | 検査 | 機械:scripts/ci/check-test-windows.sh |  | 依頼者の画面に出て、見張りが本物のダイアログと取り違えた。R275、C:32-36 |
| COD-20 | ワークフロー(`.github/workflows/*.yml`)は actionlint を通す形にする。 | 検査 | 機械:scripts/ci/check-workflows.sh |  | scripts/ci/check-workflows.sh の冒頭 |
| COD-21 | `MARKETING_VERSION` を Debug と Release で同じ値にし、CHANGELOG.md に `## [Unreleased]` を保つ。 | 検査 | 機械:scripts/ci/check-version.sh |  | C:104,951-954 |

## IO とスレッド

| 番号 | 規則 | 関門 | 確かめ方 | 対象・行為 | 理由・出典 |
|---|---|---|---|---|---|
| COD-22 | ブロックするファイル I/O(読み書き・列挙・stat)は `FileIO` を通し、`Task.detached` で行わない。 | コミット | 表 |  | 固まった共有が協調スレッドを塞ぎ、アプリ中の async が止まる。R001、C:235,384 |
| COD-23 | ブロックするファイル I/O をメインアクターで同期に走らせない(既存のコードがメインでしていることを根拠にしない)。 | コミット | 表 |  | 2026-12-09 にライブラリのストアをメインで読み書きした。R002・R316、C:240-241、M/main-thread-cost-check-per-function:16-17、M/commonization-rules:76,83 |
| COD-24 | `FileIO` の中の取り消しの確かめは `Task.isCancelled` ではなく `Cancellation.isRequestedInCurrentScope` / `BookLoader.checkLoadCancellation()` で行う。 | コミット | 表 |  | FileIO の中では Task.isCancelled が常に false。R003、C:239-240 |
| COD-25 | actor の外で走らせる意図の `nonisolated async` 関数には `@concurrent` を付ける(中で Task.detached するものを除く)。 | コミット | 表 |  | nonisolated async は呼び出し側のアクタで走る。R004、M/nonisolated-async-runs-on-caller-actor:20-22 |
| COD-26 | main 以外から使う型と自由関数(PageLoader・BookLoader の経路)には `nonisolated` を明示する。 | コミット | 表 |  | 既定のアクター分離が MainActor。R005、C:231-235 |
| COD-27 | `PageLoader` を編集するときは、書庫/PDF のハンドルを actor の中に閉じ込め、復号で actor を塞がない。 | コミット | 表 | 対象:qooViewer/Services/PageLoader* | R006、C:210-211 |
| COD-28 | 本の行に添える識別子・指紋・ブックマークは `MangaBook.sourceFacts` から取り、`MangaBook` を作り直すコードは `sourceFacts` を引き継ぐ。 | コミット | 表 | 対象:qooViewer/* | 引き継がずに書き込みのたびにメインでファイルを問い合わせた。R007、C:242-245 |
| COD-29 | 本を持たない書き込み(表紙・メタデータ)は `FileIO` の上で作った `BookRowAnchors` を受け取り、メインで stat する URL を渡さない。 | コミット | 表 | 対象:qooViewer/* | R008、C:245-247 |
| COD-30 | コレクションの本を開くときのブックマークの解決はメインの外(`CollectionItemOpenProbe` / `CollectionItemOpenTracker`)で行い、本を開く新しい入口も同じにする。 | コミット | 表 | 対象:qooViewer/App/*,qooViewer/Views/*,qooViewer/ViewModels/AppState*,qooViewer/ViewModels/LaunchCoordinator*,qooViewer/ViewModels/RecentFilesStore*,qooViewer/Services/BookWindowOpener*,qooViewer/Services/BookOpenRequest*,qooViewer/Services/StoredBookLocator* | R009、C:707 |
| COD-31 | ネットワークボリュームのフォルダの許可は起動時に裏で解決し、解決するまでは「許可なし」として扱う。 | コミット | 表 | 対象:qooViewer/ViewModels/FolderAccessStore* | R010、C:707 |
| COD-32 | StackNest のページはキットの async API と `StackNestRequestGate` で待ち、`FileIO` のスレッドを塞いで待たない。 | コミット | 表 | 対象:qooViewer/*StackNest*,qooViewer/Services/PageLoader* | R011、C:138-139 |
| COD-33 | リモートのページを待つものは、表示も含めてすべて `PageLoader.awaitRemote` を通す。 | コミット | 表 | 対象:qooViewer/*StackNest*,qooViewer/Services/PageLoader* | 誰も待たなくなった取得を取り消すため。R012、C:139-140 |
| COD-34 | インジケータを出すまでの遅延は `DispatchQueue.main.asyncAfter` で作り、`Task.sleep` を使わない。 | コミット | 表 | 対象:qooViewer/* | 協調プールが飽和すると Task.sleep が起きない。R013、C:876-877 |
| COD-35 | メインアクターで本の URL を作るときは `URL(filePath:)` を使い、`isDirectory:` の無い `URL(fileURLWithPath:)` を使わない。 | 検査 | 機械:scripts/ci/check-api-bans.py | 対象:qooViewer/* | lstat() が走る。R014、C:880-881 |
| COD-36 | ファイルブラウザ・インスペクタがアプリの利用者の入っていないフォルダを読む処理は、TCC で守られた場所をパス文字列だけ(`DirectoryProbe.protectedPrefixes` / `isOffLimitsUnentered`)で、ネットワークボリュームを `MountTable` で避け、触って確かめない。 | コミット | 表 | 対象:qooViewer/*FileBrowser*,qooViewer/Views/Welcome/* | 触ること自体が TCC のダイアログか 30 秒の停止を起こす。R015、C:475-478,636 |
| COD-37 | 終了前の仕事はメインを使わない Task で行い、メインはセマフォで上限付きに待って `.terminateNow` を返す(`.terminateLater` の返事をメインキューの仕事の中で待たない)。 | コミット | 表 | 対象:qooViewer/App/* | R016、M/terminate-later-hangs-in-main-queue-job:13-14 |
| COD-38 | 起動時の終了の再依頼(「すべてのデータを削除」の後など)は、走っている作業が終わるのを待ち、少なくとも 10 秒空けて頼み直す。 | コミット | 表 | 対象:qooViewer/App/*,qooViewer/Views/*Reset* | R017、D09:941-943 |
| COD-39 | 新しく書いた関数ごとに、メインで全件をなめるか・`@Model` の属性を 1 件あたり何回読むか(値の写しで持つ)・保存が件数ぶん走らないか(まとめて 1 回)を点検結果に書く。 | コミット | 表 |  | メインで全件を回す関数を 3 回書いた。R315、M/main-thread-cost-check-per-function:16-17、M/commonization-rules:83 |
| COD-40 | rar の本全体の走査は、ルートの rar を書庫順に 1 回だけ読み、エントリごとに取り出さない。 | コミット | 表 | 対象:qooViewer/Services/PageLoader*,qooViewer/Services/Rar* | ソリッドの rar ではエントリごとの取り出しが二乗になる。R317、C:305-306 |

## 永続化と保存データ

| 番号 | 規則 | 関門 | 確かめ方 | 対象・行為 | 理由・出典 |
|---|---|---|---|---|---|
| COD-41 | 保存の各ストアは `QooViewerApp.modelContainer.mainContext` の 1 つの `ModelContext` を共有し、別の `ModelContext` を作らない。 | 検査 | 機械:scripts/ci/check-api-bans.py | 対象:qooViewer/Models/*,qooViewer/ViewModels/*,qooViewer/App/*,qooViewer/Services/Library*,qooViewer/Services/SettingsBackup*,qooViewer/Services/BookRelocation* | 分けた文脈で更新が黙って失われた。R018、C:249-254 |
| COD-42 | `@Model` に `@Attribute(.unique)` を付けない。 | 検査 | 機械:scripts/ci/check-api-bans.py | 対象:qooViewer/Models/*,qooViewer/ViewModels/*,qooViewer/App/*,qooViewer/Services/Library*,qooViewer/Services/SettingsBackup*,qooViewer/Services/BookRelocation* | 挿入と保存を続けたときにデータが消えた。R019、C:254-257 |
| COD-43 | 新しいモデル型は、追加的で軽量マイグレーションできる形にする。 | コミット | 表 | 対象:qooViewer/Models/*,qooViewer/ViewModels/*,qooViewer/App/*,qooViewer/Services/Library*,qooViewer/Services/SettingsBackup*,qooViewer/Services/BookRelocation* | R020、C:259 |
| COD-44 | `@Model` か `QooViewerApp.modelTypes` を変えたら、`StoreSchemaGuard.generations` に行を足す。 | コミット | 表 | 対象:qooViewer/Models/*,qooViewer/ViewModels/*,qooViewer/App/*,qooViewer/Services/Library*,qooViewer/Services/SettingsBackup*,qooViewer/Services/BookRelocation* | 古いアプリで開くと SwiftData が列を消す。R021、C:260-261、M/swiftdata-downgrade-drops-columns:20 |
| COD-45 | モデルを削除したら、その entity 名を `StoreSchemaGuard.retiredEntityNames` に載せる。 | コミット | 表 | 対象:qooViewer/Models/*,qooViewer/ViewModels/*,qooViewer/App/*,qooViewer/Services/Library*,qooViewer/Services/SettingsBackup*,qooViewer/Services/BookRelocation* | 載せないと起動のたびに「新しい版で書かれた」と警告する。R022、C:261-263 |
| COD-46 | 新しく保存する属性には、使い捨ての on-disk ストア(`DisposableStore` / `StorePersistenceTests`)で保存 → 閉じる → 開き直すテストを付ける。 | コミット | 表 | 対象:qooViewer/Models/*,qooViewer/ViewModels/*,qooViewer/App/*,qooViewer/Services/Library*,qooViewer/Services/SettingsBackup*,qooViewer/Services/BookRelocation* | メモリ上のストアは開き直しと移行を通らない。R023、C:263-265、M/swiftdata-downgrade-drops-columns:21 |
| COD-47 | `BookLayoutSettings` に足した列を保存データの JSON に書き出さないなら、`BookLayoutSettings.holdsNonExportedData` に載せる。 | コミット | 表 | 対象:qooViewer/Models/*,qooViewer/ViewModels/*,qooViewer/App/*,qooViewer/Services/Library*,qooViewer/Services/SettingsBackup*,qooViewer/Services/BookRelocation* | 上書きの読み込みでコレクションの表紙が消えた。R025、C:265-268 |
| COD-48 | 前の版のストアが要るテストは、テストの中のスキーマの写し(`SchemaSnapshot_1_54` の形)を使う。 | コミット | 表 | 対象:qooViewerTests/* | R027、M/swiftdata-downgrade-drops-columns:22-23 |
| COD-49 | アプリの利用者が作って保存される新しいもの(モデル・UserDefaults・設定ファイル)は、保存データの書き出し(`QooLibraryExportFile`)に入れるかを決めて点検結果に書き、通常は入れる。 | コミット | 表 | 対象:qooViewer/Models/*,qooViewer/ViewModels/*,qooViewer/App/*,qooViewer/Services/Library*,qooViewer/Services/SettingsBackup*,qooViewer/Services/BookRelocation* | 保存データの JSON はバックアップ。R028、C:309-311 |
| COD-50 | `qooViewer.pref.*` 以外の接頭辞の新しい設定のキーは `SettingsBackup` に足す。 | コミット | 表 | 対象:qooViewer/Models/*,qooViewer/ViewModels/*,qooViewer/App/*,qooViewer/Services/Library*,qooViewer/Services/SettingsBackup*,qooViewer/Services/BookRelocation* | R029、C:311-313 |
| COD-51 | セキュリティスコープ付きブックマーク(フォルダの許可・履歴・`*FolderBookmark*` のキー)と、アプリが作り直せるもの(表紙・サムネイル・スマートライブラリのカタログ)を保存データの書き出しに入れない。 | コミット | 表 | 対象:qooViewer/Models/*,qooViewer/ViewModels/*,qooViewer/App/*,qooViewer/Services/Library*,qooViewer/Services/SettingsBackup*,qooViewer/Services/BookRelocation* | R030、C:313-315 |
| COD-52 | 数値の設定は読むところで丸める(`AppPreferences.storedDouble`)。 | コミット | 表 | 対象:qooViewer/Models/*,qooViewer/ViewModels/*,qooViewer/App/*,qooViewer/Services/Library*,qooViewer/Services/SettingsBackup*,qooViewer/Services/BookRelocation* | バックアップの 1e30 が起動のたびに落ちた。R031、C:315-316 |
| COD-53 | 保存データの読み込みで、2 つの保持の上限を下げない。 | コミット | 表 | 対象:qooViewer/Models/*,qooViewer/ViewModels/*,qooViewer/App/*,qooViewer/Services/Library*,qooViewer/Services/SettingsBackup*,qooViewer/Services/BookRelocation* | R032、C:316-317 |
| COD-54 | シークレットフォルダの一覧は `qooViewer.pref.*` の外(`qooViewer.secretFolders`)に置く。 | コミット | 表 | 対象:qooViewer/*SecretFolder* | 設定のリセットで記録が黙って再開しないように。R033、C:906-907 |
| COD-55 | SwiftData の対多の関係は一括で付け外しし(`append(contentsOf:)` / `removeAll(where:)` をしてから削除)、1 件ずつ代入・削除しない。 | コミット | 表 | 対象:qooViewer/Models/*,qooViewer/ViewModels/*,qooViewer/App/*,qooViewer/Services/Library*,qooViewer/Services/SettingsBackup*,qooViewer/Services/BookRelocation* | 1 万件で 7.9 秒対 0.8 秒。R034、C:877-880 |
| COD-56 | ページは鍵(`PageRef.sortKey` と `Bookmark.pageKey`)で照合し、添字で照合しない。 | コミット | 表 | 対象:qooViewer/Models/*,qooViewer/ViewModels/*,qooViewer/App/*,qooViewer/Services/Library*,qooViewer/Services/SettingsBackup*,qooViewer/Services/BookRelocation*,qooViewer/Services/Page* | R035、C:723 |
| COD-57 | ページを並べ替え・除外した後は `BookmarkStore.resolveKeys(persists: true)`(ビューアが無ければ `renumberBookmarks`)で番号を振り直す。 | コミット | 表 | 対象:qooViewer/Models/*,qooViewer/ViewModels/*,qooViewer/App/*,qooViewer/Services/Library*,qooViewer/Services/SettingsBackup*,qooViewer/Services/BookRelocation*,qooViewer/Services/Page* | R036、C:724-725 |
| COD-58 | パネルや確認の後は、ページの添字を鍵から解き直す。 | コミット | 表 | 対象:qooViewer/Models/*,qooViewer/ViewModels/*,qooViewer/App/*,qooViewer/Services/Library*,qooViewer/Services/SettingsBackup*,qooViewer/Services/BookRelocation*,qooViewer/Services/Page* | R037、C:725 |
| COD-59 | ページ画像のキャッシュは「ページ id + 補正」を鍵にする。 | コミット | 表 | 対象:qooViewer/Models/*,qooViewer/ViewModels/*,qooViewer/App/*,qooViewer/Services/Library*,qooViewer/Services/SettingsBackup*,qooViewer/Services/BookRelocation*,qooViewer/Services/Page* | R038、C:725-726 |
| COD-60 | 移動した本の鍵を付け替える処理は、保存されたページの鍵(`PageLayoutOverride.pageKey`・`coverPageKey` / `shelfCoverPageKey`・`Bookmark.pageKey`・`BookReadingState.lastPageKey`)も `PageKeyRelocation` で書き換え、ページの鍵を持つ新しい永続データをその一覧に加える。 | コミット | 表 | 対象:qooViewer/Models/*,qooViewer/ViewModels/*,qooViewer/App/*,qooViewer/Services/Library*,qooViewer/Services/SettingsBackup*,qooViewer/Services/BookRelocation* | bookID だけが動き、ページごとの設定が黙って外れた。R039、C:480-484 |
| COD-61 | アプリの外で見つけた移動は `FileSystemChange.foundOutsideTheApp` で同時に適用し(連鎖させない)、アプリの中の変更は連鎖のままにする。 | コミット | 表 | 対象:qooViewer/Models/*,qooViewer/ViewModels/*,qooViewer/App/*,qooViewer/Services/Library*,qooViewer/Services/SettingsBackup*,qooViewer/Services/BookRelocation* | 連鎖させてボリューム 1 のデータがボリューム 3 へ渡った。R040、C:488-490 |
| COD-62 | 「記録したパスに在るか」は `BookExistenceProbe.locateAtRecordedPath` で判定し、ブックマークを辿る `evaluate()` で判定しない。 | コミット | 表 | 対象:qooViewer/* | evaluate() は古いパスに「在る」と答える。R041、C:492-493 |
| COD-63 | 本でないフォルダの保存データは、子をすべて読めて本でないと確かめたものだけ消し、「読めなかった」を「本でない」としない。 | コミット | 表 | 対象:qooViewer/Models/*,qooViewer/ViewModels/*,qooViewer/App/*,qooViewer/Services/Library*,qooViewer/Services/SettingsBackup*,qooViewer/Services/BookRelocation* | R042、C:494-496 |
| COD-64 | 「ファイルに無かった」という事実は `BookPageListCache.Entry.sourceProbe` に覚え、`didImportSourceMetadata` を立てて代用しない。 | コミット | 表 | 対象:qooViewer/Services/BookPageListCache*,qooViewer/Services/BookLoader*,qooViewer/ViewModels/* | 代用すると isParsedOnly が変わる。R043、C:298-299 |
| COD-65 | 行ごとに直すメモ(`advanceRevision(changing:)`)には、書き込みが触れたすべての ID(付け替え前の古い ID を含む)を渡す。 | コミット | 表 | 対象:qooViewer/Models/*,qooViewer/ViewModels/*,qooViewer/App/*,qooViewer/Services/Library*,qooViewer/Services/SettingsBackup*,qooViewer/Services/BookRelocation* | R044、C:304-305 |
| COD-66 | bookID を持つ書き込み先は `BookRelocationNotice` が来てから移し、`FileSystemChangeCenter` の知らせで移さない。 | コミット | 表 | 対象:qooViewer/Models/*,qooViewer/ViewModels/*,qooViewer/App/*,qooViewer/Services/Library*,qooViewer/Services/SettingsBackup*,qooViewer/Services/BookRelocation* | 知らせはストアの書き換えより先に届く。R045、C:296-297 |
| COD-67 | 特定の本についてのストアの知らせには、その本の ID を添える。 | コミット | 表 | 対象:qooViewer/Models/*,qooViewer/ViewModels/*,qooViewer/App/*,qooViewer/Services/Library*,qooViewer/Services/SettingsBackup*,qooViewer/Services/BookRelocation* | R046、C:291-293 |
| COD-68 | ファイル名から値を導いてメタデータに書くのは `MetadataGenerator` だけにし、ほかの経路は行の状態(`BookMetadataRowState`)だけを書く。 | コミット | 表 | 対象:qooViewer/*Metadata*,qooViewer/Services/QooMeta/*,qooViewer/Views/MetadataEditor/*,qooViewer/Views/MetadataRules/* | 5 つの書き手が食い違って編集を戻した。R047、C:556-563 |
| COD-69 | 解析だけの行を刈る(`pruneParsedOnlyRows`)ときの `KnownBooks` は、メタデータの行を含めずに集める。 | コミット | 表 | 対象:qooViewer/*Metadata*,qooViewer/Services/QooMeta/*,qooViewer/Views/MetadataEditor/*,qooViewer/Views/MetadataRules/* | 含めると行が自分を生かし続ける。R048、C:566-567 |
| COD-70 | EPUB/PDF の向き・見開きの指定は、初めて開いたときに一度だけ DB へ取り込み(`LayoutStore.importSourceLayoutIfNeeded`)、以後は DB に従う。 | コミット | 表 | 対象:qooViewer/Models/*,qooViewer/ViewModels/*,qooViewer/App/*,qooViewer/Services/Library*,qooViewer/Services/SettingsBackup*,qooViewer/Services/BookRelocation*,qooViewer/Views/Export/*,qooViewer/Views/*Export* | ファイルの指定は種で、権威ではない。R049、C:740-746 |
| COD-71 | ビューア無しで向き・見開きを決める所(書き出し・ブックマークとレイアウトの編集)は、ビューアと同じ順(上書き > 未取り込みのファイルの指定 > 最後の表示状態 > 新しい本の既定)を使う。 | コミット | 表 | 対象:qooViewer/Models/*,qooViewer/ViewModels/*,qooViewer/App/*,qooViewer/Services/Library*,qooViewer/Services/SettingsBackup*,qooViewer/Services/BookRelocation*,qooViewer/Views/Export/*,qooViewer/Views/*Export* | R050、C:747-750 |
| COD-72 | `BookLayoutSettings.hasEpubLayoutLock` を読まず、書かない。 | 検査 | 機械:scripts/ci/check-api-bans.py | 対象:qooViewer/* | 移行を避けるために残した属性。R051、C:756-757 |
| COD-73 | スマートライブラリの復元は `restoreEpoch` と今の対象フォルダで確かめ、再構築の `generation` を使わない。 | コミット | 表 | 対象:qooViewer/*SmartLibrary*,qooViewer/Views/Welcome/* | generation で確かめて復元が黙って全部落ちた。R052、C:580-582 |
| COD-74 | 機能を OFF にする処理でデータを消さない。 | コミット | 表 | 対象:qooViewer/* | R053、C:521 |
| COD-75 | Replace は、退避の前に `ReplaceBackupJournal` へ記録する順を保つ。 | コミット | 表 | 対象:qooViewer/*FileBrowser*,qooViewer/*FileOperation*,qooViewer/*FileCommands*,qooViewer/*AutoRename*,qooViewer/*BulkRename*,qooViewer/*FinderAlias*,qooViewer/*FileDrop* | 起動時の復旧が記録から戻す。R054、C:398-400 |
| COD-76 | コレクショングループを既定とみなすのは `usesDefaultName` の印だけにし、名前で既定に採らない。 | コミット | 表 | 対象:qooViewer/*Collection*,qooViewer/*Library*,qooViewer/Views/Welcome/*,qooViewer/*ShelfCover* | アプリの利用者が同じ名前を付けたグループが既定にされた。R055、C:328-330 |
| COD-77 | 共有のストアを足すときは `QooViewerApp` に `@StateObject` を足さず `AppStores` に足し、`allObjectWillChangePublishers` に並べる(`CollectionStore` は意図して外す)。 | コミット | 表 | 対象:qooViewer/App/* | App 直下の @StateObject の publish はメニューを全部作り直す。R056、C:500-501、M/menu-rebuild-probe-technique:23 |
| COD-78 | 共通部品(窓口)を作るときは、保存の仕組み(SwiftData・GRDB・JSON・UserDefaults・ファイル・内部のキャッシュ)を窓口の中に閉じ、機能には値の型・関数・ID だけを見せる。 | コミット | 表 |  | 依頼者 2026-12-08。R099・R057、C:816-819、M/commonization-rules:38、M/db-abstraction-scope-all-persistence:11,19 |
| COD-79 | 共通部品の外の機能のコードは、DB アクセスの共通化をやり直すまで今のストア(`BookmarkStore`・`LayoutStore` などの窓口)の形に従い、保存先(`@Model`・`ModelContext`・`UserDefaults`・コンテナのファイル)を機能に直に見せる形を新しく増やさない。 | コミット | 表 | 対象:qooViewer/* | 決定の記録 §5 の 2 を記録の側で閉じた(依頼者 2026-12-08 の窓口の決定と、今のストアの形をつなぐ)。C:249-254,816-819、M/db-abstraction-scope-all-persistence:11 |

## 設計と API の形

| 番号 | 規則 | 関門 | 確かめ方 | 対象・行為 | 理由・出典 |
|---|---|---|---|---|---|
| COD-80 | 新しい読み込みのコードはディスクキャッシュを `BookDiskCaches` で受け取り、`BookPageListCache.shared` / `ThumbnailDiskCache.shared` を直に読まない。 | 検査 | 機械:scripts/ci/check-api-bans.py | 対象:qooViewer/Services/*,qooViewer/ViewModels/* | テストの口から届く形にする。R059、C:42-44 |
| COD-81 | `cachesPageList` / `usesThumbnailDiskCache` の旗は、ページ一覧・サムネイルを記録しないというプライバシーの意味でだけ使う。 | コミット | 表 | 対象:qooViewer/Services/*,qooViewer/ViewModels/* | R060、C:42-43 |
| COD-82 | 新しい配線は `Dependencies`(`AppStores(dependencies:)`)か注入の引数を通し、`isRunningTests` で分けない(起動時の処理の guard は下の別の規則)。 | コミット | 表 | 対象:qooViewer/* | R061、C:44-45,49 |
| COD-83 | ウインドウが共有する 1 プロセス 1 つの表(`StackNestSessions`・`NetworkVolumeReading`)を static にするなら、テストは自分の一時フォルダだけを登録して隔離し、オブジェクトごと差し替えない。 | コミット | 表 |  | R062、C:45-48 |
| COD-84 | プロセス全体の登録簿が `forCurrentProcess`(テストでは nil)を出してよいのは、テストが加わってはならないものだけにし、それ以外は `Dependencies` か注入で渡す。 | コミット | 表 |  | R063、C:48-49 |
| COD-85 | ビューアの入力の判断は `ViewerInputRouter` / `ViewerWheelInput` / `ViewerScrollPlanner` に置き、ビューは実行するだけにする。 | コミット | 表 | 対象:qooViewer/*Viewer* | R064、C:51-52 |
| COD-86 | `MainActor.assumeIsolated` から Sendable でない SwiftUI の型(`WindowPlacement` など)を返さない。 | コミット | 表 |  | 手元の Xcode 27 は通り、CI の Xcode 26.6 で落ちた。R065、C:83-84 |
| COD-87 | CI の Xcode 26.6 に無い API は `#if compiler(>=6.4)` で包む。 | コミット | 表 |  | R066、C:82-83 |
| COD-88 | `#ImplicitStrongCapture` の警告は、外側の閉包の捕捉を明示の `[weak x]` にして消し、内側の `weak` を外さず、外側に強い `[x]` を書かない。 | コミット | 表 |  | 強い捕捉が閉じたウインドウの AppState を残した。R067、C:85-89 |
| COD-89 | 書庫・PDF を開く新しいコードは `makeArchiveReader(kind:url:stagesWholeFile:)` と `openPDFDocument(at:)` を通し、`ZipArchiveReader(url:)` / `CGPDFDocument(url)` を直に使わない。 | 検査 | 機械:scripts/ci/check-api-bans.py | 対象:qooViewer/Services/*,Packages/* | ネットワークボリュームの切り替えが 1 か所にある。R068、C:190-192 |
| COD-90 | 表紙・サムネイル・書き出しの `PageLoader` に `stagesWholeFile: true` を渡さない(ページをめくる画面だけが渡す)。 | コミット | 表 | 対象:qooViewer/Services/*,Packages/* | 表紙の取り出しのたびに本を丸ごと取りに行った。R069、C:186-187 |
| COD-91 | 書庫から読んだ値は信用せず、`a + b` や `Int64(x)` をあふれの確かめなしに使わない。 | コミット | 表 | 対象:qooViewer/Services/*,Packages/* | 細工した ZIP64 の値で落ちた。R070、C:198 |
| COD-92 | PDF のページは `PDFPageGeometry` だけで描き・測る。 | コミット | 表 | 対象:qooViewer/Services/*,Packages/* | /Rotate を無視して逆さに出た。R071、C:212-214 |
| COD-93 | 書き出すページ画像に向きのタグを残さず、画素を回して焼く(`OrientationBaking`)。 | コミット | 表 | 対象:qooViewer/Services/*,Packages/* | 読み手が EXIF を守ることに頼らない(依頼者の決定)。R072、C:214-218 |
| COD-94 | ページを表示・計測・書き出す新しいコードは `PageLoader` を通すか、`pageRotations` を渡す。 | コミット | 表 | 対象:qooViewer/* | 回転の上書きは PageLoader の中でだけ効く。R073、C:220-223 |
| COD-95 | キャッシュ・バッファを型のプロパティとして持つ新しい型は `MemoryUsageRegistry` に登録する(`PageLoader` は `memoryUsageRole`、Lazy の一覧は `LazyCellImageBudget.ViewState` に渡す)。 | コミット | 表 | 対象:qooViewer/* | 登録しないと「内訳なし」に入る。「意図して持つ」を確かめられる形にした。R074、C:226-228 |
| COD-96 | ディスクの大きさは割り当てバイト(`DiskFootprint`)で数える。 | コミット | 表 | 対象:qooViewer/* | ネットワークボリュームの写しは疎。R075、C:228-229 |
| COD-97 | 何かを写すウインドウごとの仕事(サイドパネルのフォルダの一覧・本の中身・書き出しのウインドウの VM など)は、画面に出ている間だけ走らせ(`setVisible` / `setPresented` の口)、隠れている間は古い印だけ付ける。 | コミット | 表 | 対象:qooViewer/Views/*,qooViewer/ViewModels/* | R076、C:277-281 |
| COD-98 | セルはサムネイルの `sourceKey` が変わったときだけ取り直し、提供側全体の `revision` だけで取り直さない。 | コミット | 表 | 対象:qooViewer/*FileBrowser*,qooViewer/*Thumbnail* | R077、C:281-282 |
| COD-99 | 2 つの読みのどちらが新しいかは読み始めの順(`takeReadTicket`)で決め、終わった順で決めない。 | コミット | 表 | 対象:qooViewer/*FileBrowser* | ツリーと一覧の並びがずれた。R078、C:287-288 |
| COD-100 | bookID を持つ UI(新しいウインドウ・シート・取り消しの控え)は `BookRelocationNotice`(`.booksDidRelocate`)を購読し、`newBookID(for:)` で ID を書き換える。 | コミット | 表 | 対象:qooViewer/* | R079、C:293-296 |
| COD-101 | 大きなビューが配る・操作の中で使うだけのストアは `\.unobservedStores` から取り、body・その計算・メモの鍵が値を読むストアは購読のままにする。 | コミット | 表 | 対象:qooViewer/Views/* | 外しすぎてメニューの淡色が退行した。R080、C:301-303、D09:872-878 |
| COD-102 | 画像を持つ Lazy の一覧は `LazyCellImageBudget.ViewState` を持ち(`@State` は epoch だけ)、セルの onDisappear の後始末に頼らない。 | コミット | 表 | 対象:qooViewer/Views/* | Lazy のコンテナは画面外のセルを解放しない。R081、C:303-304、M/swiftui-lazy-container-retention:19 |
| COD-103 | 拡大・原寸の画像は素の ImageIO の `CGImage` のままにし、`PagePixelBuffer` を通さない。 | コミット | 表 | 対象:qooViewer/Views/*,qooViewer/Services/PagePixel* | 測って差が無く戻した。R082、C:306-307 |
| COD-104 | 7z ではデコーダの位置を後ろへ戻さない(本全体の下調べは専用の reader で書庫順、先読みは進行方向だけ、ヘッダーの情報は表示のバイト列から)。 | コミット | 表 | 対象:qooViewer/Services/*SevenZip*,qooViewer/Services/PageLoader* | 後方読みはブロック先頭からのやり直しになる。R083、M/sevenzip-access-pattern-rules:11-21 |
| COD-105 | SevenZip.swift のフォークのヘッダ(`include/sevenzip.h`)に関数本体を書くときは `static inline` にする。 | コミット | 表 | 対象:qooViewer/Services/*SevenZip*,qooViewer/Services/PageLoader* | R085、M/sevenzip-swift-fork-streaming:38-39 |
| COD-106 | zip の日時を扱う新しい経路は `ZipDOSTime` を通す。 | コミット | 表 | 対象:qooViewer/Services/*,Packages/* | MS-DOS の日時は現地時刻。R086、M/zipfoundation-dos-time-utc:13 |
| COD-107 | 書き出しの出力ファイル名と書誌は `nfcNormalizedForExport` を通し、書庫の AppleDouble(`__MACOSX/`・`._*`)は `isAppleDoubleEntry` で除く。 | コミット | 表 | 対象:qooViewer/Services/*,Packages/* | R087、M/zip-filename-unicode-normalization:26-28 |
| COD-108 | パスの前後関係を比べるときは、両側の先頭の `/private` を同じ 1 つの関数で揃える。 | コミット | 表 |  | standardizedFileURL の /private は実在に依存する。R088、M/foundation-standardizedfileurl-private-prefix:25-31 |
| COD-109 | ボリュームの同定は `volumeUUIDString` で行い、`st_dev`・`volumeIdentifier` を恒久の識別に使わず、inode は volumeUUID と組で持つ。 | コミット | 表 |  | st_dev はマウントの順で変わる。R089、M/st-dev-changes-with-mount-order:22-24 |
| COD-110 | 「同定できない」から「移動・削除された」と推論せず、見つからない行は淡色で残し、削除はアプリの利用者に選ばせる。 | コミット | 表 |  | R090、M/qooviewer-file-identity-scheme:27-30 |
| COD-111 | ブックマークの解決は `BookmarkResolution` だけを通し、`.userOpen` は明示の開く操作だけが渡す。 | 検査 | 機械:scripts/ci/check-api-bans.py |  | 素の解決は電源の切れた NAS に繋ぎに行きダイアログを出す。R091、C:763-766 |
| COD-112 | 解決の失敗だけから「見つからない」と読まず、`MountTable` でボリュームが繋がっているかを確かめる。 | コミット | 表 |  | 外したボリュームも同じエラーを返す。R092、C:766-768、M/bookmark-resolution-error-codes:27-29 |
| COD-113 | アプリの利用者が選んでいないファイルを読む新しい入口は、`FolderAccessStore` の許可の判定を通す。 | コミット | 表 |  | サンドボックスでは選んだファイルにしか触れない。R093、C:759-763 |
| COD-114 | 新しいコードは、ファイル・フォルダのパス・リンク解決後のパス・ブックマーク・inode・デバイス番号・ボリューム UUID の記録、在るか/どうなったかの判定、移動・名前変更・削除・ゴミ箱への追従、パスの正規化と比較を機能の中に新しく書かず、共通の部品ができるまでは既存の部品だけを使い、機能ごと・行ごとの同定の写しを足さない。 | コミット | 表 |  | 共通の手順は main にまだ無い(2026-12-08 に作り直し)。依頼者 2026-12-06・「各機能が個別にパスを管理しない、という要件は引き継いでほしい」(会話 2026-12-08T12:52)。R094・R095、C:808-815、M/no-per-feature-path-management:11-15,19 |
| COD-115 | 共通部品は、操作ごとに入口を 1 本にし、機能ごとの別の口を足さない(足したくなったら窓口の形を見直す)。 | コミット | 表 |  | PR #5 は登録の入口が 6 本あり、作者自身が 9 回迂回した。R098、C:816-819、M/commonization-rules:36-41,61 |
| COD-116 | 共通部品の結果を表す言葉(型)を 1 つにし、使う側で自分の言葉へ写さない。 | コミット | 表 |  | R100、M/commonization-rules:62 |
| COD-117 | 共通部品の依存は必ず渡し(optional・後から差す形にしない)、何もしない仮の口を作らない。 | コミット | 表 | 対象:Packages/* | 自分で書いたこの決まりをその日に破った。R101、M/commonization-rules:63,79 |
| COD-118 | パスを持つ側は 1 つの約束で登録させ、手で保つ一覧を作らない。 | コミット | 表 | 対象:Packages/* | R102、M/commonization-rules:64 |
| COD-119 | 共通部品は、使い忘れたらコンパイルが通らないかテストが落ちる形にし、どちらで止まるかを点検結果に書く。 | コミット | 表 | 対象:Packages/* | R103、M/commonization-rules:65 |
| COD-120 | 共通部品は単純な 1 本の手順にし、場面ごとの特例を足さない。 | コミット | 表 | 対象:Packages/* | R105、M/design-for-realistic-use-not-rare-cases:18 |
| COD-121 | コレクションの同期は自動では足すだけにし、外すものはすべて確認の一覧(`MissingBooksCleanupSheet`)を通す。 | コミット | 表 | 対象:qooViewer/*Collection*,qooViewer/*Library*,qooViewer/Views/Welcome/*,qooViewer/*ShelfCover* | 合意した仕様(docs/14「同期」)。R108、C:337-338 |
| COD-122 | コレクションへ足す・外す新しい入口(保存データの読み込みを含む)は、同期中かを `CollectionStore.syncedAddRefusal` / `syncedRemoveRefusal` で確かめる。 | コミット | 表 | 対象:qooViewer/*Collection*,qooViewer/*Library*,qooViewer/Views/Welcome/*,qooViewer/*ShelfCover* | R109、C:334-337 |
| COD-123 | 何を本とみなすかは `ShelfFolderResolver.isBookEntry` 1 つで決める。 | コミット | 表 | 対象:qooViewer/* | R110、C:493-495 |
| COD-124 | 画像フォルダとして開く判定は規則 1(`directlyContainsImageFile`)だけを使い、`isSingleBookFolder` を使わない。 | コミット | 表 | 対象:qooViewer/*FileBrowser*,qooViewer/*FileOperation*,qooViewer/*FileCommands*,qooViewer/*AutoRename*,qooViewer/*BulkRename*,qooViewer/*FinderAlias*,qooViewer/*FileDrop*,qooViewer/Views/Welcome/* | 画像のサブフォルダを 1 つ持つ棚が本として開いた。R111、C:424-427 |
| COD-125 | ボリュームとマウントポイントを本として開かない(`FileBrowserActions.isVolumeOrMountPoint`)。 | コミット | 表 | 対象:qooViewer/*FileBrowser*,qooViewer/*FileOperation*,qooViewer/*FileCommands*,qooViewer/*AutoRename*,qooViewer/*BulkRename*,qooViewer/*FinderAlias*,qooViewer/*FileDrop*,qooViewer/Views/Welcome/* | ボリュームが 1 冊の本として開いた。R112、C:426-427 |
| COD-126 | ユーザーのファイルを移動・改名・削除する新しいコードは `FileOperationService` を通す。 | 検査 | 機械:scripts/ci/check-api-bans.py | 対象:qooViewer/* | 変更の知らせが 1 か所から出る。R113、C:413-414 |
| COD-127 | ファイルシステムを写す新しい UI は `FileSystemChangeCenter` の知らせを購読する。 | コミット | 表 | 対象:qooViewer/* | アプリが前面のまま自分でファイルを変える。R114、C:414 |
| COD-128 | ファイルブラウザの書き込み操作はすべて `FileBrowserOperations` を通し、読み取り専用かを入口・順番が来たとき・確認の前後で確かめる。 | コミット | 表 | 対象:qooViewer/*FileBrowser*,qooViewer/*FileOperation*,qooViewer/*FileCommands*,qooViewer/*AutoRename*,qooViewer/*BulkRename*,qooViewer/*FinderAlias*,qooViewer/*FileDrop* | R115、C:385-390 |
| COD-129 | 新しい転送の経路は `FileOperationOptions.protectedFromReplacing` を渡し、ビューアで開いている本への操作を断る。 | コミット | 表 | 対象:qooViewer/*FileBrowser*,qooViewer/*FileOperation*,qooViewer/*FileCommands*,qooViewer/*AutoRename*,qooViewer/*BulkRename*,qooViewer/*FinderAlias*,qooViewer/*FileDrop* | R116、C:415-417 |
| COD-130 | ファイル操作の照合は `FileOperationService.comparisonKey` で大小文字を畳み、エンジンは `FileIdentity` で確かめ、生のパス文字列で確かめない。 | コミット | 表 | 対象:qooViewer/*FileBrowser*,qooViewer/*FileOperation*,qooViewer/*FileCommands*,qooViewer/*AutoRename*,qooViewer/*BulkRename*,qooViewer/*FinderAlias*,qooViewer/*FileDrop* | R117、C:418-419 |
| COD-131 | 保存データから本を開く入口は `outsideTrash` で絞り、`AppState.open` はゴミ箱の中のパスへ保存データを付け替えない。 | コミット | 表 | 対象:qooViewer/App/*,qooViewer/Views/*,qooViewer/ViewModels/AppState*,qooViewer/ViewModels/LaunchCoordinator*,qooViewer/ViewModels/RecentFilesStore*,qooViewer/Services/BookWindowOpener*,qooViewer/Services/BookOpenRequest*,qooViewer/Services/StoredBookLocator* | R118、C:419-421 |
| COD-132 | 木を 1 件ずつ消す処理は名前を `readdir`(`FileOperationService.directoryEntryNames`)で列挙し、`contentsOfDirectory` を使わない。 | コミット | 表 | 対象:qooViewer/*FileBrowser*,qooViewer/*FileOperation*,qooViewer/*FileCommands*,qooViewer/*AutoRename*,qooViewer/*BulkRename*,qooViewer/*FinderAlias*,qooViewer/*FileDrop* | `._*` が黙って省かれ、exFAT で rmdir がカーネルを止めた。R119、C:400-401 |
| COD-133 | 再帰的な削除は、終えられない所があれば何も消す前に断る(`removalRefusal` / `firstUnremovableFolder`)。 | コミット | 表 | 対象:qooViewer/*FileBrowser*,qooViewer/*FileOperation*,qooViewer/*FileCommands*,qooViewer/*AutoRename*,qooViewer/*BulkRename*,qooViewer/*FinderAlias*,qooViewer/*FileDrop* | removeItem は途中まで消してから失敗する。R120、C:403-405 |
| COD-134 | ホームフォルダと標準のフォルダはパスで断る(`isProtectedLocation`)。 | コミット | 表 | 対象:qooViewer/*FileBrowser*,qooViewer/*FileOperation*,qooViewer/*FileCommands*,qooViewer/*AutoRename*,qooViewer/*BulkRename*,qooViewer/*FinderAlias*,qooViewer/*FileDrop* | R121、C:405 |
| COD-135 | 「すぐに削除」はマウントポイントとそれを含むフォルダを断り、確認のたびに開いている本を確かめ直す。 | コミット | 表 | 対象:qooViewer/*FileBrowser*,qooViewer/*FileOperation*,qooViewer/*FileCommands*,qooViewer/*AutoRename*,qooViewer/*BulkRename*,qooViewer/*FinderAlias*,qooViewer/*FileDrop* | removeItem はマウントの中へ降りてボリュームを空にする。R122、C:396 |
| COD-136 | FAT/exFAT で「元が変わったか」を見るときは大きさと mtime を写しと比べ、ctime を時計と比べない(`SourceChangeCheck`)。 | コミット | 表 | 対象:qooViewer/*FileBrowser*,qooViewer/*FileOperation*,qooViewer/*FileCommands*,qooViewer/*AutoRename*,qooViewer/*BulkRename*,qooViewer/*FinderAlias*,qooViewer/*FileDrop* | FAT/exFAT の st_ctime は変更日時そのもの。R123、C:405-407 |
| COD-137 | 一括リネームとエイリアスの名前の規則は、実物の Finder で測った結果に照らしてだけ変え、その記録を点検結果に書く。 | コミット | 表 | 対象:qooViewer/*FileBrowser*,qooViewer/*FileOperation*,qooViewer/*FileCommands*,qooViewer/*AutoRename*,qooViewer/*BulkRename*,qooViewer/*FinderAlias*,qooViewer/*FileDrop* | R124、C:435-438 |
| COD-138 | エイリアスの文言は OS の言語(グローバルの `AppleLanguages`)で決め、アプリの表示言語を使わない。 | コミット | 表 | 対象:qooViewer/*FileBrowser*,qooViewer/*FileOperation*,qooViewer/*FileCommands*,qooViewer/*AutoRename*,qooViewer/*BulkRename*,qooViewer/*FinderAlias*,qooViewer/*FileDrop* | 表示言語の設定がアプリの AppleLanguages を書き換える。R125、C:437-438 |
| COD-139 | 自動リネームは対象の今の中身を確かめるまで触らない。 | コミット | 表 | 対象:qooViewer/*FileBrowser*,qooViewer/*FileOperation*,qooViewer/*FileCommands*,qooViewer/*AutoRename*,qooViewer/*BulkRename*,qooViewer/*FinderAlias*,qooViewer/*FileDrop* | 書き込みの途中のフォルダを変えると Finder のコピーが壊れる。R126、C:451-454 |
| COD-140 | `OpenWindowAction` は呼ぶたびに渡し、`AppState` に保存しない。 | コミット | 表 | 対象:qooViewer/*FileBrowser*,qooViewer/*FileOperation*,qooViewer/*FileCommands*,qooViewer/*AutoRename*,qooViewer/*BulkRename*,qooViewer/*FinderAlias*,qooViewer/*FileDrop* | R127、C:458-459 |
| COD-141 | AppKit のメニュー項目の閉包の箱のアクションを `perform(_:)` と名付けない。 | 検査 | 機械:scripts/ci/check-api-bans.py | 対象:qooViewer/*FileBrowser*,qooViewer/*FileOperation*,qooViewer/*FileCommands*,qooViewer/*AutoRename*,qooViewer/*BulkRename*,qooViewer/*FinderAlias*,qooViewer/*FileDrop* | NSObject の performSelector: に黙って解決された。R128、C:459-460 |
| COD-142 | ドラッグ&ドロップの移動/複写の判定は `FileDropPlan` + `FileBrowserDropDecision` の 1 か所で行う。 | コミット | 表 | 対象:qooViewer/*FileBrowser*,qooViewer/*FileOperation*,qooViewer/*FileCommands*,qooViewer/*AutoRename*,qooViewer/*BulkRename*,qooViewer/*FinderAlias*,qooViewer/*FileDrop* | R129、C:463-464 |
| COD-143 | `BookThumbnailer` は最初の画像だけを読み、`BookLoader.load` を呼ばない。 | コミット | 表 | 対象:qooViewer/*FileBrowser*,qooViewer/*Thumbnail* | R130、C:469-470 |
| COD-144 | 動画の絵の作り方を変えたら `VideoThumbnailer.cacheVariant` を上げ、`FileBrowserThumbnailKey.generation` を上げない。 | コミット | 表 | 対象:qooViewer/*FileBrowser*,qooViewer/*Thumbnail* | R131、C:474-475 |

## 機能の ON/OFF

| 番号 | 規則 | 関門 | 確かめ方 | 対象・行為 | 理由・出典 |
|---|---|---|---|---|---|
| COD-145 | コレクションだけの新しい仕事は `AppStores.applyLibraryFeature` で旗を確かめ、OFF の間は `CollectionItem` を取得しない。 | コミット | 表 | 対象:qooViewer/*Collection*,qooViewer/*Library*,qooViewer/Views/Welcome/*,qooViewer/*ShelfCover* | R132、C:513-515 |
| COD-146 | 機能の OFF の間も動き続けるものには、機能固有でない共通の手順である理由をコメントか点検結果に書く。 | コミット | 表 | 対象:qooViewer/* | 機能の OFF は固有の処理を全部止める。R133、M/feature-off-stops-feature-specific-work:11-19 |
| COD-147 | 旗が切られうる仕事は、await の後ごとに旗を確かめ直してから書く・尋ねる。 | コミット | 表 | 対象:qooViewer/* | R134、C:515-516,670-671 |
| COD-148 | 機能が OFF になったら、その機能のウインドウごとの写しを手放す。 | コミット | 表 | 対象:qooViewer/* | R135、C:516-517 |
| COD-149 | 実行中に止められるものは再開できる形にする(await の後に取り消しと世代を確かめる、`stop` で Task の変数を nil にする、外からの入口で止まっているかを確かめる)。 | コミット | 表 | 対象:qooViewer/* | R136、C:518-521 |
| COD-150 | ファイルブラウザの新しい入口は機能の旗を確かめ、`Window` シーンには `.commandsRemoved()` を付けて入口の側を旗で塞ぐ。 | コミット | 表 | 対象:qooViewer/App/*,qooViewer/*FileBrowser*,qooViewer/*AutoRename* | Window シーンは自分でウインドウメニューに載る。R137、C:537-539、M/swiftui-scenebuilder-no-conditionals:19-20 |
| COD-151 | 機能の旗でウインドウを消したいときは Scene の宣言を条件で外さずに残し、修飾子を足す Scene は `private func xxxScene` へ切り出す。 | コミット | 表 | 対象:qooViewer/App/*,qooViewer/*FileBrowser*,qooViewer/*AutoRename* | SceneBuilder は条件分岐できない。R263、M/swiftui-scenebuilder-no-conditionals:19-22 |
| COD-152 | 別の機能を操作する項目は、相手の機能が OFF なら消し、await の後ごとに旗を確かめ直す。 | コミット | 表 | 対象:qooViewer/* | R138、C:668-671 |
| COD-153 | ビューアとサイドパネルから `CollectionStore` を購読しない(名前は `HomeMenuDirectoryStore`、追加は `\.collectionAdding`)。 | コミット | 表 | 対象:qooViewer/Views/*,qooViewer/ViewModels/ViewerViewModel*,qooViewer/ViewModels/SidePanel* | R139、C:672-674 |
| COD-154 | 機能が OFF の間は、その機能の細かい設定を淡色にせず出さない。 | コミット | 表 | 対象:qooViewer/Views/Settings/*,qooViewer/Views/*Settings*,qooViewer/ViewModels/AppPreferences*,qooViewer/ViewModels/AppearanceSettings* | R255、M/settings-order-by-fundamentality:19 |

## 本を開く・ウインドウ

| 番号 | 規則 | 関門 | 確かめ方 | 対象・行為 | 理由・出典 |
|---|---|---|---|---|---|
| COD-155 | 未フォーカスのメニューと道具のウインドウからの「開く」は `frontmostContentAppStateForUnfocusedOpen()` に送り、`frontmostContentAppState()` を使わない。 | コミット | 表 | 対象:qooViewer/App/*,qooViewer/Views/*,qooViewer/ViewModels/AppState*,qooViewer/ViewModels/LaunchCoordinator*,qooViewer/ViewModels/RecentFilesStore*,qooViewer/Services/BookWindowOpener*,qooViewer/Services/BookOpenRequest*,qooViewer/Services/StoredBookLocator* | 後者はプライバシーを見ない。R140、C:660-662 |
| COD-156 | 道具のウインドウが保存データだけで知っている本は `StoredBookLocator` で解く。 | コミット | 表 | 対象:qooViewer/App/*,qooViewer/Views/*,qooViewer/ViewModels/AppState*,qooViewer/ViewModels/LaunchCoordinator*,qooViewer/ViewModels/RecentFilesStore*,qooViewer/Services/BookWindowOpener*,qooViewer/Services/BookOpenRequest*,qooViewer/Services/StoredBookLocator* | R141、C:662 |
| COD-157 | 本は `AppState.currentBook` を通してだけ見せ、`ViewerView` をほかで作らない。 | コミット | 表 | 対象:qooViewer/App/*,qooViewer/Views/*,qooViewer/ViewModels/AppState*,qooViewer/ViewModels/LaunchCoordinator*,qooViewer/ViewModels/RecentFilesStore*,qooViewer/Services/BookWindowOpener*,qooViewer/Services/BookOpenRequest*,qooViewer/Services/StoredBookLocator* | R142、C:707 |
| COD-158 | 本のウインドウを開く新しいコードは `openWindow` の直前に `BookWindowOpener.expectNewWindow` を呼ぶ。 | コミット | 表 | 対象:qooViewer/App/*,qooViewer/Views/*,qooViewer/ViewModels/AppState*,qooViewer/ViewModels/LaunchCoordinator*,qooViewer/ViewModels/RecentFilesStore*,qooViewer/Services/BookWindowOpener*,qooViewer/Services/BookOpenRequest*,qooViewer/Services/StoredBookLocator* | 呼ばないと 900×640 で一瞬出る。R143、C:704-707 |
| COD-159 | ウインドウを作る 2 か所は `openWindow` の直前に `AppState.noteWindowCreatingRequest` を呼ぶ。 | コミット | 表 | 対象:qooViewer/App/*,qooViewer/Views/*,qooViewer/ViewModels/AppState*,qooViewer/ViewModels/LaunchCoordinator*,qooViewer/ViewModels/RecentFilesStore*,qooViewer/Services/BookWindowOpener*,qooViewer/Services/BookOpenRequest*,qooViewer/Services/StoredBookLocator* | R147、C:862-864 |
| COD-160 | 本のウインドウのクリックで動く新しいローカルモニタは、`WindowActivationClickFilter.shared.isActivationClick(event)` のクリックを飛ばす。 | コミット | 表 | 対象:qooViewer/* | 前に出すクリックは前に出すだけ。R144、C:701-702 |
| COD-161 | 補助の `Window` シーンは、出たときに一覧とキャッシュを読み直し、閉じたときに一時の状態を捨てる(`.auxiliaryWindowPresence` → `setPresented(_:)`)。 | コミット | 表 | 対象:qooViewer/Views/*,qooViewer/App/* | 古い「見つからない」の判定でデータを消せた。R145、C:713-716 |
| COD-162 | 本を開く前に待つものは、待ち始めに `AppState.OpenIntent` を取り、待った後に `isStillWanted(_:)` で確かめ、`open(…intent:)` に渡す。 | コミット | 表 | 対象:qooViewer/App/*,qooViewer/Views/*,qooViewer/ViewModels/AppState*,qooViewer/ViewModels/LaunchCoordinator*,qooViewer/ViewModels/RecentFilesStore*,qooViewer/Services/BookWindowOpener*,qooViewer/Services/BookOpenRequest*,qooViewer/Services/StoredBookLocator* | 後の頼みが勝つ。R146、C:858-862 |
| COD-163 | アプリの利用者が始めて終わりを待つ長い作業は、`RunningWorkRegistry` の `begin()` / `end(_:)` で数える。 | コミット | 表 | 対象:qooViewer/* | 終了で途中で切れる作業を確かめる。R148、C:838-841、D09:883-884 |
| COD-164 | シークレットウインドウでの書き込みは `skipsPersistence` で守り、新しい永続化の経路を `AppState.isPrivateWindow` の一覧とその守りに加える。 | コミット | 表 | 対象:qooViewer/* | シークレットウインドウは何も記録しない。R149、C:891-897 |
| COD-165 | どのウインドウにも属さない窓は「読んでいる本」を `activeRecordableBookAppState` から取り、`activeBookAppState` を使わない。 | コミット | 表 | 対象:qooViewer/* | R150、C:894-896 |
| COD-166 | シークレットウインドウの代わりに本を読むもの(書き出し・表紙の列)は `cachesPageList: false` を渡す。 | コミット | 表 | 対象:qooViewer/* | R151、C:896-897 |
| COD-167 | 本を開かずに本のパスや中身を書く経路は、`SecretFolderStore.isSecretAppWide` で場所を判定する。 | コミット | 表 | 対象:qooViewer/* | R152、C:901-904 |
| COD-168 | 多くの本を続けて確かめるコードは、`SecretFolderStore.Matcher` を 1 つ作って使い回す。 | コミット | 表 | 対象:qooViewer/* | 呼ぶたびの照合で 5 万冊 × 5 フォルダに 0.4 秒かかった。R153、C:904-906 |
| COD-169 | 本を開く新しい入口は、ウインドウを作る前に `BookWindowOpener.openSecretBookPrivatelyIfNeeded` を通すか、`AppState.privateRedirect` を投げる。 | コミット | 表 | 対象:qooViewer/* | R154、C:908-911 |
| COD-170 | シークレットフォルダの本をメタデータに登録しない。 | コミット | 表 | 対象:qooViewer/*Metadata*,qooViewer/Services/QooMeta/*,qooViewer/Views/MetadataEditor/*,qooViewer/Views/MetadataRules/* | R155、C:568-569 |
| COD-171 | フォルダを前提にする新しい UI は `MangaBook.hasBrowsableLocation` を確かめる。 | コミット | 表 | 対象:qooViewer/* | StackNest の本はフォルダを持たない。R156、C:148-150 |

## 外観・言語・ネットワーク・外部の部品

| 番号 | 規則 | 関門 | 確かめ方 | 対象・行為 | 理由・出典 |
|---|---|---|---|---|---|
| COD-172 | 外観の設定は `AppearanceSettings` に置き(`allKeys` と `copyValues` に足す)、`AppPreferences` に置かない。 | コミット | 表 | 対象:qooViewer/Views/Settings/*,qooViewer/Views/*Settings*,qooViewer/ViewModels/AppPreferences*,qooViewer/ViewModels/AppearanceSettings* | R157、C:729-736 |
| COD-173 | `preferences` を注入する新しいシーンは `preferences.appearance` も注入する。 | コミット | 表 | 対象:qooViewer/App/* | 環境オブジェクトが無いと落ちる。R158、C:733-734 |
| COD-174 | ウインドウごとのライト/ダークとタイトルバーの色は SwiftUI(`.preferredColorScheme` / `.toolbarBackgroundVisibility`)で掛け、AppKit から `NSWindow.appearance` / `titlebarAppearsTransparent` を入れない。 | コミット | 表 | 対象:qooViewer/Views/*,qooViewer/App/* | SwiftUI が次の更新で書き戻す。R159、C:736-738 |
| COD-175 | 外観の値で淡色を決める環境設定の画面は、効く揃い(ノーマルとシークレット)を両方見る。 | コミット | 表 | 対象:qooViewer/Views/Settings/*,qooViewer/Views/*Settings*,qooViewer/ViewModels/AppPreferences*,qooViewer/ViewModels/AppearanceSettings* | R160、D09:1025-1028 |
| COD-176 | 表示言語の `.environment(\.locale, …)` は各ウインドウの中身のビューに掛け、シーンに掛けない。 | コミット | 表 | 対象:qooViewer/Views/*,qooViewer/App/* | シーンに掛けても中身へ届かない。R161、C:771-773 |
| COD-177 | アプリ本体にネットワークの entitlement を持たせず、通信は XPC サービスに置く。 | コミット | 表 | 対象:qooViewer/*StackNest*,StackNestConnector/*,NetworkVolumeConnector/*,qooViewer/Services/NetworkVolume*,qooViewer/Info.plist,Configurations/* | R162、C:128-129,135-138,173 |
| COD-178 | StackNest への要求は、両側とも `StackNestConnectorPolicy` の決まった形だけを受け付ける。 | コミット | 表 | 対象:qooViewer/*StackNest*,StackNestConnector/*,NetworkVolumeConnector/*,qooViewer/Services/NetworkVolume*,qooViewer/Info.plist,Configurations/* | R163、C:137-138 |
| COD-179 | StackNest のページの要求に `?maxw=` を付けない。 | 検査 | 機械:scripts/ci/check-api-bans.py | 対象:qooViewer/*StackNest*,StackNestConnector/*,NetworkVolumeConnector/*,qooViewer/Services/NetworkVolume*,qooViewer/Info.plist,Configurations/* | 既定の幅以外は毎回遠くの書庫へ行く。R164、C:141-143 |
| COD-180 | `NetworkVolumeConnector.xpc` の Info.plist の `JoinExistingSession` を保つ。 | コミット | 表 | 対象:qooViewer/*StackNest*,StackNestConnector/*,NetworkVolumeConnector/*,qooViewer/Services/NetworkVolume*,qooViewer/Info.plist,Configurations/* | 外すとキーチェーンのパスワードを毎回聞かれる。R165、C:174-175 |
| COD-181 | Sparkle の設定(Info.plist・`UpdaterConfigurationTests`・`scripts/release/check-release-app.sh`)は緩めず、3 つを揃えて変える。 | コミット | 表 | 対象:qooViewer/Info.plist,qooViewer/Services/AppUpdater*,qooViewerTests/*Updater*,scripts/release/*,Configurations/* | 安全は Ed25519 の鍵 1 つにかかっている。R166、C:124-128 |
| COD-182 | Sparkle の秘密鍵をリポジトリに入れない。 | コミット | 表 | 対象:qooViewer/Info.plist,qooViewer/Services/AppUpdater*,qooViewerTests/*Updater*,scripts/release/*,Configurations/* | R312、C:131 |
| COD-183 | qooMeta の `BookMetadata` は `typealias QMBookMetadata = QooMetaKit.BookMetadata` で参照し、アプリの `BookMetadata` と衝突させない。 | コミット | 表 | 対象:qooViewer/*Metadata*,qooViewer/Services/QooMeta/*,qooViewer/Views/MetadataEditor/*,qooViewer/Views/MetadataRules/* | R167、C:117-118 |
| COD-184 | qooMeta の本体と同梱の preset はそのまま使い、qooViewer はアプリの利用者の差分(`MetadataRulesStore`)だけを持つ。 | コミット | 表 | 対象:qooViewer/*Metadata*,qooViewer/Services/QooMeta/*,qooViewer/Views/MetadataEditor/*,qooViewer/Views/MetadataRules/* | qooMeta の版をそのまま取り込めるように。R168、C:116-117 |
| COD-185 | StackNestViewerKit の版は、新しい版のソースを読んだ記録を点検結果に付けてからだけ動かす。 | コミット | 表 | 対象:qooViewer.xcodeproj/*,Packages/* | アプリの中で走る一人作者の部品。R313、C:134-135 |
| COD-186 | 依存を足すときは、その中に同梱の第三者のコードが無いかを確かめた結果を点検結果に書いてから、`build-credits.py` の `PACKAGES` に足す。 | コミット | 表 | 対象:qooViewer.xcodeproj/*,Packages/* | R314、C:119-122 |
| COD-187 | 既知のビルド警告(StackNestViewerKit が StackNestViewerKitCore への依存を欠く)は直そうとせず、キットの product をテストターゲットに足さない。 | コミット | 表 | 対象:qooViewer.xcodeproj/*,Packages/* | 足すとキットが 2 つ入りテストが型の不一致で落ちる(依頼者の決定)。R371、C:91-94 |
| COD-188 | 信用できない XML は `.nodeLoadExternalEntitiesNever` で読み、名前空間は XPath の `namespace-uri()` ではなく `uri` / `localName` で判定する。 | コミット | 表 | 対象:qooViewer/Services/*,Packages/* | Foundation の namespace-uri() は壊れている。R169、M/foundation-xmldocument-xpath-namespace-uri-broken:18,22 |
| COD-189 | zip から表紙を読み込むときは、エントリ名をディスクへ流さず、展開前に大きさ・件数・圧縮比を見て、ImageIO で実際に復号でき形式・寸法・フレーム数・終端が申告と合うものだけを採り、リンク・暗号化・`__MACOSX/`・`._*` を捨て、メモリの上で展開する。 | コミット | 表 | 対象:qooViewer/*Collection*,qooViewer/*Library*,qooViewer/Views/Welcome/*,qooViewer/*ShelfCover*,qooViewer/Services/*Cover* | 細工した zip・画像への対策。R170、M/zip-cover-import-security:16-41 |
| COD-190 | コレクションの表紙はアプリの中で完結させ(ブックマークの参照へ戻さない)、書き出しのカバー画像はブックマークの参照のままにする。 | コミット | 表 | 対象:qooViewer/*Collection*,qooViewer/*Library*,qooViewer/Views/Welcome/*,qooViewer/*ShelfCover*,qooViewer/Services/*Cover* | R171、M/qooviewer-cover-vs-shelf-cover:20-21 |
| COD-191 | ストアか UserDefaults を書き換える新しい起動時の処理(移行・写し・掃除)の最初に `guard !(RuntimeEnvironment.isRunningTests && defaults === UserDefaults.standard)` を置く。 | コミット | 表 | 対象:qooViewer/App/*,qooViewer/ViewModels/*,qooViewer/Services/* | テストホストが Debug の保存データを書き換えた(2 回)。R172、M/launch-work-runs-in-test-host:16,22、C:24-26 |
| COD-192 | `NotificationCenter.default` の放送を購読するストアは、コンテナを解放する前にメインで購読を外す口(`releaseResources()`)を持つ。 | コミット | 表 | 対象:qooViewer/ViewModels/* | テスト用のストアが放送で目を覚ます。R173、M/test-stores-wake-on-broadcast-notifications:17-19 |
| COD-193 | 解放したオブジェクトに後から届く契機(FSEvents・走査の結果)は `didRelease` で捨てる。 | コミット | 表 | 対象:qooViewer/* | R174、M/swift-testing-gotchas:24-26 |

## UI・ダイアログ・メニュー

| 番号 | 規則 | 関門 | 確かめ方 | 対象・行為 | 理由・出典 |
|---|---|---|---|---|---|
| COD-194 | ビープは `UserFeedback.beep()` だけを通す。 | 検査 | 機械:scripts/ci/check-api-bans.py | 対象:qooViewer/* | テストが数えられる。R175、C:49-50 |
| COD-195 | シート・パネルは `WindowSheet` を通し、選んだ URL は `beginChoosing` / `chooseURLs` から読み、`panel.url(s)` を読まない。 | 検査 | 機械:scripts/ci/check-api-bans.py | 対象:qooViewer/* | テストが答えられる。R176、C:50-51 |
| COD-196 | ウインドウに属する保存/開くパネルと確認のアラートは、`WindowSheet` でそのウインドウのシートにする。 | コミット | 表 | 対象:qooViewer/* | R177、C:854-855、D09:901-910 |
| COD-197 | `runModal()` は、アプリ全体の問い合わせ(起動時の保存データの警告・終了の確認・置き換えの復旧・新規ウインドウで開く…)以外で直に呼ばない。 | 検査 | 機械:scripts/ci/check-api-bans.py | 対象:qooViewer/* | R178、C:856-857、D09:911-912 |
| COD-198 | 自前で組んだシートのウインドウに `beginSheet` を直に呼ばず、`WindowSheet.run(sheetWindow:for:)` を通す。 | 検査 | 機械:scripts/ci/check-api-bans.py | 対象:qooViewer/* | 一括リネームのシートが操作の列を止めた。R179、C:857-858、D09:924-929 |
| COD-199 | シートの後に続く処理は、その間に変わりうるもの(機能の ON/OFF・読み取り専用・開いている本)を確かめ直す。 | コミット | 表 | 対象:qooViewer/* | シートの間もほかのウインドウは動く。R180、C:864、D09:930-933 |
| COD-200 | ファイルブラウザの操作の問い合わせと結果は Finder の形の操作ウインドウ(`FileOperationPromptCenter`)の行にし、NSAlert のシートは始める前の断りと「すぐに削除」だけにする。 | コミット | 表 | 対象:qooViewer/*FileBrowser*,qooViewer/*FileOperation*,qooViewer/*FileCommands*,qooViewer/*AutoRename*,qooViewer/*BulkRename*,qooViewer/*FinderAlias*,qooViewer/*FileDrop* | 依頼者の決定「Finder に合わせる」(2026-10-24)。R181、C:843-847、D09:798-800 |
| COD-201 | Finder にも同じ働きがあるダイアログは `WindowSheet.runAsFinderDialog`(`.critical`)で出す。 | コミット | 表 | 対象:qooViewer/Views/*,qooViewer/App/* | R182、C:851-853、D09:801-806 |
| COD-202 | ダイアログの題は 1 文(疑問か事実)にし、汎用の「エラー」にせず、相手の名前を “…” で括って名指しする。 | コミット | 表 | 対象:qooViewer/Resources/*,qooViewer/Views/*,qooViewer/App/* | 依頼者の決定(2026-10-24)。R183、C:848-849、D09:821,824 |
| COD-203 | ダイアログの説明は、結果が予想と違うとき(本のファイルは削除されない・取り消せない、など)だけの 1 文にし、新しく書く・書き換える説明に、取り消せること・設定の場所・仕組みを書かない。 | コミット | 表 | 対象:qooViewer/Resources/*,qooViewer/Views/*,qooViewer/App/* | 依頼者の決定(2026-10-24)が 2026-09-27 の文言より新しい(決定の記録)。R184、C:849-850、D09:822-823 |
| COD-204 | Finder と同じ働きのダイアログは Finder の文をそのまま使う。 | コミット | 表 | 対象:qooViewer/Resources/*,qooViewer/Views/*,qooViewer/App/* | R185、C:849-850、D09:830-832 |
| COD-205 | 確認のダイアログは左に「キャンセル」(Esc)、右に進める答えを置く。 | コミット | 表 | 対象:qooViewer/Resources/*,qooViewer/Views/*,qooViewer/App/* | R186、C:850、D09:814-815 |
| COD-206 | 取り消せない・消す答えは赤くし、どのダイアログでも取り返しのつかない選択肢を既定のボタンにしない。 | コミット | 表 | 対象:qooViewer/Resources/*,qooViewer/Views/*,qooViewer/App/* | Finder の「すぐに削除」と同じ。R187・R188、C:841,850、D09:814-815,934 |
| COD-207 | `role: .cancel` のボタンの無い SwiftUI の `.alert` では、何も失わない側のボタンに `role: .cancel` を付ける。 | コミット | 表 | 対象:qooViewer/Resources/*,qooViewer/Views/*,qooViewer/App/* | 付けないと何もしない「キャンセル」が自動で足される。R189、C:841-842、D09:935-937 |
| COD-208 | 「OK」だけの知らせには、表示言語の「OK」ボタンを明示して足す。 | コミット | 表 | 対象:qooViewer/Resources/*,qooViewer/Views/*,qooViewer/App/* | 足さないと OS の言語の OK が付く。R190、C:850、D09:816 |
| COD-209 | 選択肢が 4 つ以上なら `ChoiceListSheet` を使い、`.confirmationDialog` を使わない。 | コミット | 表 | 対象:qooViewer/Resources/*,qooViewer/Views/*,qooViewer/App/* | .confirmationDialog は 4 つ目のボタンを落とす。R191、C:851、D09:808-809,1004 |
| COD-210 | 選択肢のシートは最後を「キャンセル」/「何もしない」(Esc)にし、既定のボタンを作らない。 | コミット | 表 | 対象:qooViewer/Resources/*,qooViewer/Views/*,qooViewer/App/* | R192、D09:817 |
| COD-211 | 名前を入れる画面は名前の欄 1 つのシート(または欄付きのアラート)にし、確定のボタンを「名前を変更」/「作成」にする。 | コミット | 表 | 対象:qooViewer/Resources/*,qooViewer/Views/*,qooViewer/App/* | R193、D09:807 |
| COD-212 | パネルは 1 文の案内と動詞のボタンにする。 | コミット | 表 | 対象:qooViewer/Resources/*,qooViewer/Views/*,qooViewer/App/* | R194、D09:810 |
| COD-213 | 名前はダイアログでは “…” で、メニュー・トースト・画面の文では「」で括り、両方に出す文は `quotedForToast` / `quotedForDialog` を通す。 | コミット | 表 | 対象:qooViewer/Resources/*,qooViewer/Views/*,qooViewer/App/* | R195、C:849、D09:824-827 |
| COD-214 | 件数は「%lld項目」と詰め、数は桁区切り(`formatted(.number.locale(locale))`)で出す。 | コミット | 表 | 対象:qooViewer/Resources/*,qooViewer/Views/*,qooViewer/App/* | R196、D09:824,827 |
| COD-215 | ダイアログの文言を足す・変えるときは、実際のアラートの幅で組み、途中の行が短く切れて右に大きな空白が残らないことを確かめた記録を点検結果に書く。 | コミット | 表 | 対象:qooViewer/Resources/*,qooViewer/Views/*,qooViewer/App/* | 日本語は文字ごとに折り返す。「実際の幅で確かめる」を確かめられる形にした。R197、D09:828-829 |
| COD-216 | トーストの表示時間は `ToastDuration.duration(for:)` で決め、10 秒を超える文は短くする。 | コミット | 表 | 対象:qooViewer/Resources/*,qooViewer/Views/*,qooViewer/App/* | R198、D09:852-855 |
| COD-217 | 断る・失敗する入口は、少なくともビープ、通常はトーストか理由付きのアラートで知らせ、黙って戻らない。 | コミット | 表 | 対象:qooViewer/* | R199、C:882-884 |
| COD-218 | 項目は、操作が断るのと同じ判定の関数で淡色にし(メニュー・キー・入口が同じ関数を呼ぶ)、押せる見た目で黙って何もしない項目を作らない。 | コミット | 表 | 対象:qooViewer/* | R200、C:392-395,882-884、D09:675-678 |
| COD-219 | 古い有効表示のまま押されたら、入口と同じ判定で確かめ直して鳴らす。 | コミット | 表 | 対象:qooViewer/* | R201、C:690-691、D09:688 |
| COD-220 | 履歴の項目は `RecentFilesStore.resolveForOpening` だけで開く。 | コミット | 表 | 対象:qooViewer/App/*,qooViewer/Views/*,qooViewer/ViewModels/AppState*,qooViewer/ViewModels/LaunchCoordinator*,qooViewer/ViewModels/RecentFilesStore*,qooViewer/Services/BookWindowOpener*,qooViewer/Services/BookOpenRequest*,qooViewer/Services/StoredBookLocator* | 開けない理由をどの入口でも同じに言う。R202、C:884-885 |
| COD-221 | アプリの利用者が作った保存データの削除は `DataUndoStack` を通し、⌘Z で戻せるようにする。 | コミット | 表 | 対象:qooViewer/* | R203、C:886-889、D09:949-950 |
| COD-222 | 作り直せないファイル(コレクションの表紙)は、削除の段が取り消しの積み場所から落ちたときに消す。 | コミット | 表 | 対象:qooViewer/* | R204、C:889-890、D09:980-981 |
| COD-223 | 取り消しで戻せなかったものは、理由と一緒にシートの一覧(`DataUndoShortfallSheet`)で出す。 | コミット | 表 | 対象:qooViewer/* | R205、C:888-889、D09:971-977 |
| COD-224 | シークレットウインドウの書き込みの項目は淡色にし、消さない(消すのは使う機能が OFF のときだけ)。 | コミット | 表 | 対象:qooViewer/* | 依頼者の決定(2026-09-23)。R206、C:891-892,635-636 |
| COD-225 | 待ちを伴う入口は待ちを見せる: 本を開く前に await する入口は `AppState.beginOpenWait` / `endOpenWait` で `BookLoadingOverlay` を出し、道具のウインドウは `PendingBookOpens` と `.pendingBookOpenIndicator`、読み込む一覧は `DelayedProgressIndicator` を使う。 | コミット | 表 | 対象:qooViewer/App/*,qooViewer/Views/*,qooViewer/ViewModels/AppState*,qooViewer/ViewModels/LaunchCoordinator*,qooViewer/ViewModels/RecentFilesStore*,qooViewer/Services/BookWindowOpener*,qooViewer/Services/BookOpenRequest*,qooViewer/Services/StoredBookLocator* | 「アプリの利用者が感じる待ち」を入口の一覧で確かめられる形にした。R207、C:869-876 |
| COD-226 | 読み込みに失敗しても画面の本を閉じず、理由をトーストで出す。 | コミット | 表 | 対象:qooViewer/App/*,qooViewer/Views/*,qooViewer/ViewModels/AppState*,qooViewer/ViewModels/LaunchCoordinator*,qooViewer/ViewModels/RecentFilesStore*,qooViewer/Services/BookWindowOpener*,qooViewer/Services/BookOpenRequest*,qooViewer/Services/StoredBookLocator* | R208、C:659-660 |
| COD-227 | ビューアのツールバーのボタン・右クリックの項目・Toggle の binding・確認ダイアログの閉包は `ViewerActionRelay` を通し、`ViewerView` を直に捕まえない。 | コミット | 表 | 対象:qooViewer/Views/* | 閉じるたびに約 118 MB 残った。R209、C:692-694、M/book-window-close-leak:17 |
| COD-228 | `NSViewRepresentable` の閉包は `dismantleNSView` で空にし、`NSTrackingArea(owner: self)` も同じく外す。 | コミット | 表 | 対象:qooViewer/Views/* | R210、C:696-697 |
| COD-229 | メニューの補助ビューは、ウインドウごとのオブジェクト(`AppState`・`FileBrowserState`)を `weak var` で持って `[weak …]` で捕まえ、強い `let`・`if let` のローカル・`[x]` の捕捉を使わない。 | コミット | 表 | 対象:qooViewer/App/*,qooViewer/Views/*,qooViewer/ViewModels/AppState*,qooViewer/Services/MenuBar* | 閉じたウインドウの AppState が残った。R211、C:678-681 |
| COD-230 | メニューの淡色・チェックは値型の写し(`MenuCheckmarkState`)に `Equatable` な値として入れ、`ViewerViewModel` の参照から読まない。 | コミット | 表 | 対象:qooViewer/App/*,qooViewer/Views/*,qooViewer/ViewModels/AppState*,qooViewer/Services/MenuBar* | FocusedValue の変化の検出は値型が要る。R212、C:684-688、D09:665 |
| COD-231 | 参照から読む一覧をメニューに出すときは、変わった印(revision)を写しとサブメニューの `.id` に入れる。 | コミット | 表 | 対象:qooViewer/App/*,qooViewer/Views/*,qooViewer/ViewModels/AppState*,qooViewer/Services/MenuBar* | 入れないとメニューが作り直されない。R213、C:687-688、D09:665-670 |
| COD-232 | 写し・メモの鍵には、判定の式が読む入力をすべて入れる。 | コミット | 表 | 対象:qooViewer/App/*,qooViewer/Views/*,qooViewer/ViewModels/AppState*,qooViewer/Services/MenuBar* | R214、C:688、D09:671-674 |
| COD-233 | 本についてのメニューの値と押したときの分岐は、ビューアに出ている本(`AppState.menuShownBook`)の同じ写しから決め、`currentBook` を使わない。 | コミット | 表 | 対象:qooViewer/App/*,qooViewer/Views/*,qooViewer/ViewModels/AppState*,qooViewer/Services/MenuBar* | R215、C:688-689、D09:679-684 |
| COD-234 | 淡色のサブメニューは、メニューバーでは `MenuBarSubmenu`、`.contextMenu` では押せない `Button` で描き、`Menu` に `.disabled` を付けない。 | コミット | 表 | 対象:qooViewer/App/*,qooViewer/Views/*,qooViewer/ViewModels/AppState*,qooViewer/Services/MenuBar* | .contextMenu の中の Menu には .disabled が効かない。R216、C:465-466,689-690、D09:685-687、M/swiftui-contextmenu-menu-disabled:13 |
| COD-235 | `Menu` の `label:` には `Text` を 1 つだけ入れる。 | コミット | 表 | 対象:qooViewer/Views/*,qooViewer/App/* | 古い SDK の経路が最初の Text を題として取り出す。R217、C:77-81 |
| COD-236 | 本を開いていないウインドウ・タブの題は、見せているもの(フォルダ・コレクション)にする(`WindowTitle`)。 | コミット | 表 | 対象:qooViewer/Views/*,qooViewer/Models/*Window* | R218、C:460-461 |
| COD-237 | ファイルブラウザ・ホームの右クリックとファイルメニューは、Finder 由来の項目を先に、アプリ固有の項目を末尾のグループに置き、1 つのグループに混ぜない。 | コミット | 表 | 対象:qooViewer/*FileBrowser*,qooViewer/*FileOperation*,qooViewer/*FileCommands*,qooViewer/*AutoRename*,qooViewer/*BulkRename*,qooViewer/*FinderAlias*,qooViewer/*FileDrop*,qooViewer/Views/Welcome/* | 依頼者の決定(2026-10-01)。R219、C:441-444 |
| COD-238 | ツリーの行には、右の一覧のそのフォルダと同じメニュー(`groups(for: .tree) == groups(for: .folder)`)を出す。 | コミット | 表 | 対象:qooViewer/*FileBrowser*,qooViewer/*FileOperation*,qooViewer/*FileCommands*,qooViewer/*AutoRename*,qooViewer/*BulkRename*,qooViewer/*FinderAlias*,qooViewer/*FileDrop*,qooViewer/Views/Welcome/* | 依頼者の決定(2026-10-04)。R220、C:445-448 |
| COD-239 | Option で入れ替わる項目は AppKit の代替項目として主の項目の直後に作り、`groups(for:)` に載せない。 | コミット | 表 | 対象:qooViewer/*FileBrowser*,qooViewer/*FileOperation*,qooViewer/*FileCommands*,qooViewer/*AutoRename*,qooViewer/*BulkRename*,qooViewer/*FinderAlias*,qooViewer/*FileDrop*,qooViewer/Views/Welcome/* | R221、C:396-398 |
| COD-240 | 「すぐに削除」は常に確認する。 | コミット | 表 | 対象:qooViewer/*FileBrowser*,qooViewer/*FileOperation*,qooViewer/*FileCommands*,qooViewer/*AutoRename*,qooViewer/*BulkRename*,qooViewer/*FinderAlias*,qooViewer/*FileDrop*,qooViewer/Views/Welcome/* | R222、C:396 |
| COD-241 | 「常にこのアプリケーションで開く」は、読み取り専用のときは断る。 | コミット | 表 | 対象:qooViewer/*FileBrowser*,qooViewer/*FileOperation*,qooViewer/*FileCommands*,qooViewer/*AutoRename*,qooViewer/*BulkRename*,qooViewer/*FinderAlias*,qooViewer/*FileDrop*,qooViewer/Views/Welcome/* | ファイルごとの xattr を書く。R223、C:398 |
| COD-242 | インラインの名前の編集はアプリだけが始め(AppKit に始めさせない)、始めるたびに `FileBrowserNameEditing.canBegin` を通す。 | コミット | 表 | 対象:qooViewer/*FileBrowser*,qooViewer/*FileOperation*,qooViewer/*FileCommands*,qooViewer/*AutoRename*,qooViewer/*BulkRename*,qooViewer/*FinderAlias*,qooViewer/*FileDrop*,qooViewer/Views/Welcome/* | 移動した直後のファイルの編集が始まった。R224、C:431-434 |
| COD-243 | ホームのすべてのグリッドで、クリック・選択・キーを同じにする(`GridSelection`・`HomeGridInteraction`)。 | コミット | 表 | 対象:qooViewer/Views/Welcome/*,qooViewer/*FileBrowser*,qooViewer/*SmartLibrary*,qooViewer/ViewModels/WelcomeLibraryState* | R225、C:353-357 |
| COD-244 | ホームに編集モードやそれに類するモードを戻さず、ドロップの意味は落とした場所で決める。 | コミット | 表 | 対象:qooViewer/Views/Welcome/*,qooViewer/*FileBrowser*,qooViewer/*SmartLibrary*,qooViewer/ViewModels/WelcomeLibraryState* | 依頼者の決定(2026-12-05)。R226、C:357-364 |
| COD-245 | ホームの 3 つの画面の操作の列は同じ順(大きさ・表示・並び・画面固有のボタン・インスペクタ)にし、検索欄を中央に置く。 | コミット | 表 | 対象:qooViewer/Views/Welcome/*,qooViewer/*FileBrowser*,qooViewer/*SmartLibrary*,qooViewer/ViewModels/WelcomeLibraryState* | R227、C:369-371 |
| COD-246 | ファイルブラウザに、フォルダでない場所(`FileBrowserLocation`)を、合意した計画なしに足さない。 | コミット | 表 | 対象:qooViewer/Views/Welcome/*,qooViewer/*FileBrowser*,qooViewer/*SmartLibrary*,qooViewer/ViewModels/WelcomeLibraryState* | 「最近の項目」の場所を足して外した。「見合う重み」を確かめられる形にした。R228、C:382-383 |
| COD-247 | ホームから出る本のドラッグは複写だけを許す。 | コミット | 表 | 対象:qooViewer/Views/Welcome/*,qooViewer/*FileBrowser*,qooViewer/*SmartLibrary*,qooViewer/ViewModels/WelcomeLibraryState* | 同じボリュームの Finder へ落として棚の本が動かないように。R229、C:663-665 |
| COD-248 | ホームを離れると失われる状態(スクロール位置を含む)はウインドウごとの状態に置き、SwiftUI の一覧は復元が始まる前に保存しない。 | コミット | 表 | 対象:qooViewer/Views/Welcome/*,qooViewer/*FileBrowser*,qooViewer/*SmartLibrary*,qooViewer/ViewModels/WelcomeLibraryState* | 本を開くとホームは作り直される。R230、C:609-612,628-629 |
| COD-249 | 新しい移動の入口は、場所だけでなく `currentHistoryEntry()` を履歴に積む。 | コミット | 表 | 対象:qooViewer/Views/Welcome/*,qooViewer/*FileBrowser*,qooViewer/*SmartLibrary*,qooViewer/ViewModels/WelcomeLibraryState* | R231、C:617 |
| COD-250 | 移動での見せ直し(上へ・戻る・表示)は `ScrollPlacement.centeredIfHidden` を使い、端に寄せない。 | コミット | 表 | 対象:qooViewer/Views/Welcome/*,qooViewer/*FileBrowser*,qooViewer/*SmartLibrary*,qooViewer/ViewModels/WelcomeLibraryState* | R232、C:616 |
| COD-251 | 一覧・グリッドが出たとき・中身が替わったとき・印の付いた項目へ飛んだときは、その項目が全部見えていなければ中央に出し、読み手に付いていく一覧はページ送りのたびに中央を保つ(一覧の中のクリック直後・中身だけの変化・アプリの利用者のスクロールの後は例外)。 | コミット | 表 | 対象:qooViewer/Views/*,qooViewer/ViewModels/* | R233、C:620-628 |
| COD-252 | 選択は、表示中の id の並びが変わるたびに刈り込む(`GridSelection.prune(to:)`)。 | コミット | 表 | 対象:qooViewer/Views/*,qooViewer/ViewModels/* | R234、C:717-720 |
| COD-253 | 削除・移動・メニュー・インスペクタの相手は「表示中 ∩ 選択」で作り、確認の後に取り直す。 | コミット | 表 | 対象:qooViewer/Views/*,qooViewer/ViewModels/* | 見えていないコレクションを消した。R235、C:720-721 |
| COD-254 | シートは相手が解ける間だけ出し、消えた相手の代わりに出したものは状態へ書き戻す。 | コミット | 表 | 対象:qooViewer/Views/*,qooViewer/ViewModels/* | R236、C:721-722 |
| COD-255 | スマートライブラリのグリッドのセルは同じ高さにし、題は常に 2 行分を取る。 | コミット | 表 | 対象:qooViewer/*SmartLibrary*,qooViewer/Views/Welcome/* | 選択の見せ直しが実測の高さで行を計算する。R237、C:605-606 |
| COD-256 | 省略されうる名前は、指したときに全文を出す(SwiftUI は `.help`、AppKit の一覧は `allowsExpansionToolTips = true`)。 | コミット | 表 | 対象:qooViewer/Views/*,qooViewer/App/* | R238、C:914-917、D09:857-867 |
| COD-257 | すりガラスの面(`PanelSurface`)に置く UI を足す・変えるときは、同じ変更で文字の輪郭の扱いを決めて入れ、面の上の素の文字・アイコンには `.panelOutlinedContent()` を付ける。 | コミット | 表 | 対象:qooViewer/Views/* | アプリの利用者が面を文字と同じ色で塗れる。R239・R240、C:918-923 |
| COD-258 | 不透明な背景を持つ部品と画像には輪郭を付けず、背景が本当に不透明か(薄い地ではないか)を先に確かめる。 | コミット | 表 | 対象:qooViewer/Views/* | 薄い地の書式バッジが中身ごと消えた。R241、C:924-928 |
| COD-259 | 薄い地だけで文字の無い領域には `.panelOutlinedFrame(in:)` を付ける。 | コミット | 表 | 対象:qooViewer/Views/* | R242、C:929-932 |
| COD-260 | 輪郭が滲むネイティブの部品には `.panelControlWell()` を使う。 | コミット | 表 | 対象:qooViewer/Views/* | R243、C:933 |
| COD-261 | 面の色と同じになると状態が失われるアクセント色の部品には `.panelOutlinedAccent(in:)` を付ける。 | コミット | 表 | 対象:qooViewer/Views/* | R244、C:934-935 |
| COD-262 | 選択・現在の項目の強調色は `SelectionEmphasis` から取り、`Color.accentColor` を直に使わない(ドロップ先・状態色はアクセントのまま)。 | 検査 | 機械:scripts/ci/check-api-bans.py | 対象:qooViewer/Views/* | R246、C:936-938 |
| COD-263 | ホームの新しい操作の列・左ペインには `.dimsInInactiveWindow()` を付け、表紙・題・一覧の行・パスバーには付けない。 | コミット | 表 | 対象:qooViewer/Views/Welcome/*,qooViewer/*FileBrowser*,qooViewer/*SmartLibrary*,qooViewer/ViewModels/WelcomeLibraryState* | Finder と同じ分け方(依頼者の決定 2026-09-30)。R247、C:939-943 |
| COD-264 | 補助ウインドウを足すときは、`QooViewerApp.body` の宣言の位置で「ウインドウ」メニューの機能のまとまりを保つ。 | コミット | 表 | 対象:qooViewer/App/* | R248、D09:888-892 |
| COD-265 | カーソルの push/pop は `hoverCursor(_:)` で対にする。 | 検査 | 機械:scripts/ci/check-api-bans.py | 対象:qooViewer/Views/* | R249、D09:994 |
| COD-266 | `Image` に渡す `CGImage` を body のたびに作り直さない(切り出しは控えて同じオブジェクトを返す)。 | コミット | 表 | 対象:qooViewer/Views/* | R250、D09:995-1001 |
| COD-267 | ホームメニューにはショートカットを付けず、ファイル操作はファイルメニューに置く。 | コミット | 表 | 対象:qooViewer/App/* | R251、M/home-menu-plan-decisions:13-16,21 |
| COD-268 | 新しい一覧ウインドウは、共通の形の 10 項目(NavigationStack・ツールバーのクローム・`.unified`・`hardTopScrollEdgeEffect`・下部中央の `ListWindowStatusBar`・閉じるボタン無し・列の幅の変更・列幅の実測・最小 900×480・`@Environment(\.locale)` での実測)をすべて備える。 | コミット | 表 | 対象:qooViewer/Views/* | R252、M/list-window-shared-shape:17-34 |
| COD-269 | 一組として並ぶボタン(キャンセル/実行など)は、共通の幅の部品で同じ幅に揃える。 | コミット | 表 | 対象:qooViewer/Views/* | 繰り返し指摘された。R253、M/paired-buttons-same-size:11,15、M/list-window-shared-shape:36 |
| COD-270 | 環境設定に項目を足す・並べ替えるときは、ほかの設定の前提になるものを先にし、同程度なら触る頻度の高い順に置き、その前提の関係を点検結果に書く。 | コミット | 表 | 対象:qooViewer/Views/Settings/*,qooViewer/Views/*Settings*,qooViewer/ViewModels/AppPreferences*,qooViewer/ViewModels/AppearanceSettings* | 言語を末尾に置いて「最悪」と言われた。「根本度」を確かめられる形にした。R254、M/settings-order-by-fundamentality:13,17-18 |
| COD-271 | 足したばかりの TextField への焦点は次の周回(`DispatchQueue.main.async`)で入れ、その間に欄が消えていないか確かめる。 | コミット | 表 | 対象:qooViewer/Views/* | @FocusState は同じ更新で現れた欄に効かない。R256、M/swiftui-focusstate-new-field-next-pass:9-10 |
| COD-272 | `onGeometryChange` で測った枠は `@State` に控え、`onAppear` で登録するときにも渡す。 | コミット | 表 | 対象:qooViewer/Views/* | onGeometryChange は onAppear より先に来る。R257、C:653-654、M/swiftui-ongeometrychange-before-onappear:10 |
| COD-273 | `performDrop` の後に届く `dropUpdated` は、次の `dropEntered` まで無視する。 | コミット | 表 | 対象:qooViewer/Views/* | 強調が点いたままになった。R258、C:654-655、M/swiftui-ongeometrychange-before-onappear:12 |
| COD-274 | ホームの入れ子の SwiftUI のドロップ先が効かないときは、外側に受け口を 1 つ置いて位置で振り分ける。 | コミット | 表 | 対象:qooViewer/Views/* | ScrollView の中の .onDrop はウインドウ全体の受け口に負ける。R259、C:650-653、M/swiftui-ondrop-inside-inspector-scrollview:20-21 |
| COD-275 | 現在位置を追う Lazy の一覧は `proxy.scrollTo(anchor:)` に頼らず、実測して `ScrollPosition.scrollTo(y:)` で渡し、実測値は `@State` ではなく参照型の箱に控える。 | コミット | 表 | 対象:qooViewer/Views/* | anchor は LazyVStack で壊れる。R260、M/swiftui-scrollto-anchor-lazyvstack:27-31 |
| COD-276 | macOS の SwiftUI の `List` の行は、結果を行自身の `@State` に入れ、読み込みを `Task { … }.value` で包む。 | コミット | 表 | 対象:qooViewer/Views/* | @Binding 経由の更新が行に届かなかった。R261、M/swiftui-macos-list-row-update-pitfalls:16 |
| COD-277 | NSCollectionView の当たり判定はセルのビューの `hitTest` で調整し、独自のレイアウトでは矢印キーを `keyDown` で自分で動かし、名前は描くのも測るのも同じ NSString の描画にする。 | コミット | 表 | 対象:qooViewer/Views/* | R262、M/nscollectionview-hittest-layout-pitfalls:13-23 |
| COD-278 | Finder タグは `getxattr` で読み、`URL.tagNames` を信用しない。 | 検査 | 機械:scripts/ci/check-api-bans.py | 対象:qooViewer/*FinderTag*,qooViewer/Views/Welcome/*,qooViewer/*SmartLibrary* | 許可の外で tagNames は誤りなく nil を返す。R264、C:630-632 |
| COD-279 | タグを全部消すときは `NSURL` の `[]` を使い、`removexattr` も空の配列だけの書き込みも使わず、書いた後に読み返す。 | 検査 | 機械:scripts/ci/check-api-bans.py | 対象:qooViewer/*FinderTag*,qooViewer/Views/Welcome/*,qooViewer/*SmartLibrary* | NAS は removexattr に成功を返して残した。R265、C:633-635 |
| COD-280 | ネットワークボリュームのタグは見るだけにし、その判定はリンクを一段ずつ辿ってから行う。 | コミット | 表 | 対象:qooViewer/*FinderTag*,qooViewer/Views/Welcome/*,qooViewer/*SmartLibrary* | 依頼者の決定。R266、C:635 |
| COD-281 | タグの名前は Finder の言語(`FinderTagColor.names`)で書く。 | コミット | 表 | 対象:qooViewer/*FinderTag*,qooViewer/Views/Welcome/*,qooViewer/*SmartLibrary* | R267、C:636-637 |
| COD-282 | NetAuthAgent が出す認証・マウント失敗の知らせに、2 つ目のアラートを足さない。 | コミット | 表 | 対象:qooViewer/*StackNest*,StackNestConnector/*,NetworkVolumeConnector/*,qooViewer/Services/NetworkVolume*,qooViewer/Info.plist,Configurations/* | R268、C:176-177 |

## テスト

| 番号 | 規則 | 関門 | 確かめ方 | 対象・行為 | 理由・出典 |
|---|---|---|---|---|---|
| COD-283 | テストは共有の状態に触れない(本は `FixtureBook.load`(`cachesPageList: false`)、ストアは `InMemoryLibrary` のコンテナで作り、`UserDefaults.standard`・`*.shared` のキャッシュ・`QooViewerApp.modelContainer.mainContext` を使わない)。 | 検査 | 機械:scripts/ci/check-api-bans.py | 対象:qooViewerTests/* | テストは本物のアプリの中で走る。R269、C:27-29、M/test-pattern-set-plan:35-37 |
| COD-284 | テストは本物のゴミ箱に触れず、`FileOperationEnvironment.pseudoTrash` を使う。 | コミット | 表 | 対象:qooViewerTests/* | R270、C:23-24 |
| COD-285 | 使い捨てボリュームが無いとき、テストを飛ばさずに失敗させる。 | コミット | 表 | 対象:qooViewerTests/* | R271、C:22-23、M/sandboxed-test-host-cannot-run-hdiutil:18 |
| COD-286 | テストは時間ではなく条件を待ち(`eventually` / `eventuallyHere` / `OneShotSignal.wait`)、合図は処理そのものから出す。 | コミット | 表 | 対象:qooViewerTests/* | R272、C:29-31、M/test-pattern-set-plan:62-64、M/swift-testing-gotchas:41 |
| COD-287 | `#expect(` の中で関数の呼び出しを複数行に折らず、値を `let` に受けてから渡す。 | コミット | 表 | 対象:qooViewerTests/* | CI の警告がエラーになる。R276、M/swift-testing-gotchas:13-15 |
| COD-288 | `#require` を入れ子にせず、その結果を Optional の入れ物へ直に代入しない(`let` に受ける)。 | コミット | 表 | 対象:qooViewerTests/* | R277、M/swift-testing-gotchas:16-20 |
| COD-289 | Sendable な閉包が捕まえたローカル変数を後から書き換えず、差し替える値は小さなクラスの箱に入れる。 | コミット | 表 | 対象:qooViewerTests/* | CI だけで落ちた。R278、M/swift-testing-gotchas:28-33 |
| COD-290 | 新しい suite を足したら、docs/02 のテストの表と件数を更新する。 | コミット | 表 | 対象:qooViewerTests/* | R279、M/swift-testing-gotchas:42 |
| COD-291 | テスト用のライブラリは `defer { library.close() }` で閉じる。 | コミット | 表 | 対象:qooViewerTests/* | close で購読を外す。deinit では間に合わない。R280、M/test-stores-wake-on-broadcast-notifications:19 |
| COD-292 | テストの生成物を CI へ渡すのは Swift Testing の添付(`Attachment.record`)だけにし、検品の側は素材が 0 件なら失敗させる。 | コミット | 表 | 対象:qooViewerTests/* | 環境変数は 3 通りとも通らず、手元だけ静かに失敗した。R281、M/test-artifacts-via-attachments:8-11,20-21 |
| COD-293 | テストから外部コマンド・ディスクイメージを扱うなら、スキームの前後の処理(`scripts/test/test-volumes.sh`)へ出す。 | コミット | 表 | 対象:qooViewerTests/* | サンドボックスのテストホストは hdiutil を起動できない。R282、C:20-23、M/sandboxed-test-host-cannot-run-hdiutil:22-23 |
| COD-294 | パスを比べるテストは、実在しないパスでも確かめる。 | コミット | 表 | 対象:qooViewerTests/* | R283、M/foundation-standardizedfileurl-private-prefix:27-28 |
| COD-295 | 全件を扱う経路を書いたら、数千件の場合の単体テストを付ける。 | コミット | 表 | 対象:qooViewerTests/* | R284、M/main-thread-cost-check-per-function:18 |
| COD-296 | golden のファイル名は文字体系をまたいで並べない(頭に ASCII を付ける)。 | コミット | 表 | 対象:qooViewerTests/* | R285、M/test-pattern-set-plan:76-77 |

## 文言と多言語

| 番号 | 規則 | 関門 | 確かめ方 | 対象・行為 | 理由・出典 |
|---|---|---|---|---|---|
| COD-297 | コードで組む文字列は `String(localized:language:)` に `effectiveLocale` / `@Environment(\.locale)` / `AppLanguage.currentLocale` を渡して作り、翻訳に Foundation の `String(localized:locale:)` を使わない。 | 検査 | 機械:scripts/ci/check-api-bans.py | 対象:qooViewer/* | 後者は常に OS の言語の訳を選ぶ。R287、C:773-777 |
| COD-298 | メニューバーの文言をコードで組むときは `AppLanguage.menuBarLocale`(起動時の言語)を使う。 | コミット | 表 | 対象:qooViewer/App/*,qooViewer/*Menu* | 実行中の切り替えで言語が混ざった。R288、C:777-778、D09:689 |
| COD-299 | ウインドウの題は表示言語で組んだ String で渡し、`Text(key)` / `Window("key", id:)` で渡さない。 | 検査 | 機械:scripts/ci/check-api-bans.py | 対象:qooViewer/Views/*,qooViewer/App/* | R289、C:778 |
| COD-300 | UI の名前を変えても、コードの名前・設定のキー・保存データの JSON のキーは変えない。 | コミット | 表 | 対象:qooViewer/Resources/* | コレクションへの改称(依頼者の決定 2026-12-05)。R290、C:323-326 |
| COD-301 | UI の文言は用語表の語(本・履歴・読書位置・保存データ・削除・書き出し・読み込み・保存先・冊・ホーム・ホームフォルダ・コレクション・コレクショングループ・自動登録フォルダ)を使い、同義語(エクスポート・インポート・消去・最近開いたファイルなど)を増やさない。 | 検査 | 機械:scripts/ci/check-api-bans.py | 対象:qooViewer/Resources/* | R291、M/ui-terminology-glossary:14-35 |
| COD-302 | 補助ウインドウの名前は「<対象>の<動作>」の形にし、環境設定から開くボタンはウインドウ名に「…」を付ける。 | コミット | 表 | 対象:qooViewer/Resources/* | R292、M/ui-terminology-glossary:40-42 |
| COD-303 | 書き出し用の「カバー画像」と棚用の「コレクション表紙」を同じ語で呼ばない。 | 検査 | 機械:scripts/ci/check-api-bans.py | 対象:qooViewer/Resources/* | 別物(2026-09-11 に分けた)。R293、M/qooviewer-cover-vs-shelf-cover:8 |
| COD-304 | Xcode のビルドが `Localizable.xcstrings` に生んだ差分は、戻さずにコミットに含める。 | コミット | 表 | 対象:qooViewer/Resources/* | R294、M/xcstrings-build-diffs:11-20 |
| COD-305 | CLI で xcstrings にキーを足すときは JSON を書き直さず該当の位置へテキストで挿入し、JSON の単位で「削除 0・追加 N・変更 0」を確かめた結果を点検結果に書く。 | コミット | 表 | 対象:qooViewer/Resources/* | R295、M/xcstrings-build-diffs:22-31 |

## コメントと文書

| 番号 | 規則 | 関門 | 確かめ方 | 対象・行為 | 理由・出典 |
|---|---|---|---|---|---|
| COD-306 | 既存の「なぜ」のコメント(過去の不具合・退けた案・プラットフォームの癖。日付・「以前は」・「実測」を含むもの)の近くを編集するときは、消さずに保つか、内容を更新する。 | コミット | 表 |  | 本物の不具合の経緯を記録している。R296、C:955-958 |
| COD-307 | 設計の決定が変わったら、同じ変更で docs/ をコードと揃える。 | コミット | 表 |  | R297、C:790-792 |
| COD-308 | 未確認の原因を、コードの注釈・docs・コミットメッセージに原因として書かず、書くなら「未確認の仮説」と明記する。 | コミット | 表 |  | R298、M/evidence-before-root-cause-fix:37-38 |
| COD-309 | ログで判明したプラットフォームの事実は、「なぜその式か」としてコードのコメントに残す。 | コミット | 表 |  | R300、M/gui-diagnostics-via-container-log:34-35 |
| COD-310 | CHANGELOG.md の項目は、Keep a Changelog の形・日本語で、アプリの利用者に見える影響だけを、既存の粒度で書く。 | コミット | 表 | 対象:CHANGELOG.md | R302、C:835-837、M/docs-update-means-full-set:16 |
| COD-311 | `private-terms-allow.txt` に実在の固有名を足さない。 | コミット | 表 | 対象:*private-terms-allow.txt | R308、C:803、M/private-terms-leak-defense:21 |
