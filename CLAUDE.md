# CLAUDE.md

qooViewer is a macOS 15+ manga/comic viewer app (SwiftUI + AppKit + SwiftData), inspired by cooViewer.
It supports folders, zip/cbz, rar/cbr, 7z/cb7, PDF, and EPUB (fixed-layout, image-based comic EPUB only).

## 最初に: 場面のスキルを使う

作業の手順と、過去の誤りから決めたことは `.claude/skills/` にある。**該当する場面に入る前に Skill ツールで呼ぶ。** 覚えているつもりで省かない。

| 場面 | スキル |
|---|---|
| 設計・計画・提案・大きめの実装の前 | `plan-work` |
| 不具合・失敗・クラッシュ・API の疑問を調べる | `investigate` |
| 画面・文言・設定を変える | `design-ui` |
| テストを流す・書く | `run-tests` |
| 実物のアプリ、自作の計測、負荷の高い操作、外部ソフトの導入の前 | `drive-app` |
| アプリのコードを変えた後(報告の前) | `after-change` |
| レビューの指摘を直す前 | `triage-review` |
| コミット・プッシュ・PR・CI・リリースの前 | `commit-and-push` |
| 文書の更新 | `update-docs` |
| OS やライブラリの挙動で迷ったとき | `platform-facts` |

**新しい教訓は、メモリやこのファイルに足さず、該当するスキルの行を書き換える。** 同じ決まりを2か所に置かない。

## Working conventions

- **個人情報の流出防止**: 蔵書のフォルダ名・ファイル名(ボリューム名は除く)を、コード・文書・テスト・コミット・画像・会話のどこにも書かない。
- **コミット・プッシュ・タグ・README/MANUAL/CHANGELOG の変更は、その変更への明示の指示があるときだけ。**
- 依頼の範囲だけを変える。各機能がパスを独自に管理しない。共通部品にあるものを新しく実装しない。
- サブエージェントに渡すのは、結果を機械で確かめられる作業だけ(確かめ方を先に決める)。判断は自分でする。例外は照合役 `.claude/agents/spec-conformance-reviewer.md`。
- 既存のコメントは日本語で「なぜ」を書いている。消さずに保ち、変えたら直す。取り下げた決まりは残さない。

## Build

```bash
xcodebuild -project qooViewer.xcodeproj -scheme qooViewer -configuration Debug build   # Release も同じ形
scripts/ci/check-all.sh       # CI と同じ検査。コミットの前に
scripts/ledger/local.sh       # 資源アクセス台帳(docs/16)。アプリのコードを変えたコミットの前に
```

- Debug builds use their own bundle id (`com.qooProject.qooViewer.debug`) and sandbox container; real data is only in the Release app.
- Distribution builds use Xcode 27; CI (`.github/workflows/`) builds with warnings as errors. No SwiftLint/SwiftFormat.

## Architecture (overview)

MVVM: `App/`, `Models/`, `Services/`, `ViewModels/`, `Views/`, `Resources/`. Default actor isolation is `MainActor`; code used off the main actor is `nonisolated`.

- Blocking file I/O goes through `FileSystem.run` (`Services/FileSystem/`), never `Task.detached` and never on main. Places that may not respond are read with `FileSystem.each`/`read(at:)`/`ReadTurns` (`StalledReads.swift`), never with a feature's own time limit.
- Saved-data rows go through the row window `Records` (`Services/Persistence/`); one shared `ModelContext`, owned by its executor off main.
- Files the app keeps in its container go through the document window `DocumentFolder` (same folder), called inside `FileSystem.run`.
- Operations on the user's files and folders go through `actor FileItems` (`Services/FileItems/`); anything written into a user folder goes through its one placing procedure (`beginPlacing` / `finishPlacing`: real name, never a hidden temporary one).
- Paths, bookmarks, inodes and volume identity go through `Services/Identity/` and `Services/FileSystem/`: one identity record per file or folder.
- Archive formats — reading, extracting, compressing and every zip write (`ZipWriter`) — live only in `Services/Archives/`.

**Detailed rules are in `.claude/rules/`**, loaded when a matching file is read or edited. When planning before opening code, read the ones for the areas the work touches:
`tests-and-verification-ports`, `build-ci-dependencies-release`, `stacknest-books`, `book-loading-and-pages`, `network-servers-file-browser-tree`, `concurrency-io-sandbox-localization`,
`persistence-and-saved-data`, `efficiency-rules`, `home-collections-file-browser`, `auto-rename`, `relocation-and-feature-switches`, `metadata`, `smart-library-and-inspector`,
`opening-books-and-home-transfer`, `windows-menus-appearance`, `ui-and-privacy-conventions`.

## Docs

- `docs/` — 仕様書(日本語)。`docs/README.md` から。設計の判断を変えたらコードと揃える。
- `README.md` / `MANUAL.md` / `CHANGELOG.md` — 利用者向け。
- `.claude/requirements.md` — 依頼者の恒常の要求。`.claude/plans/` — 作業の計画と記録。
- clone してそのままビルドできる。`DEVELOPMENT_TEAM` は置かず、各自の Team ID は gitignore 済みの `Configurations/Local.xcconfig` に書く。
