---
name: update-docs
description: 「ドキュメントを更新して」と頼まれたとき、または README・MANUAL・CHANGELOG・docs を書くとき、画面の文言(xcstrings)を足すときに使う。更新する範囲と書き方。
---

# 文書を更新する

- README・MANUAL・CHANGELOG は、明示の指示があるときだけ変える。**「ドキュメントを更新」はその指示**で、CHANGELOG(`[Unreleased]`)・MANUAL・README・docs/ の全部と、必要なら CLAUDE.md を含む。版の変更とリリースは含まない。
- 対象を聞き返さず、該当する章を全部読んでソースと照らし、その場で直す。
- `docs/` は人が読む仕様書だけ。Claude の作業手順・操作の表・測り方は、使うスキルの `references/` に、理由・経緯・実測は `.claude/notes/` に置く。文書を短くするときは、消さずに移す。設計の判断を変えたら、指示が無くてもコードと揃える。作業メモは `.claude/plans/` に置く。計画・監査の記録は「ドキュメント」に含まない。
- **CHANGELOG**: 日本語、Keep a Changelog 形式。main との差のうち、利用者に見える影響だけを短く書く。
- 用語は `docs/01`「用語表」とスキル design-ui の表に合わせる。
- 取り下げた決まり・古い記述は残さない。
- 確かめ: `scripts/ci/check-docs-links.sh`

## 画面の文言(Localizable.xcstrings)
- `xcodebuild` はキーを足さない。日本語が出ないままになるので、自分で足す。
- JSON を読み直して全体を書き出さず、該当の位置へテキストで挿入する。削除0・変更0を確かめる。
- Xcode が書き戻した並べ替えなどの差分は、戻さずそのままコミットに含める。
