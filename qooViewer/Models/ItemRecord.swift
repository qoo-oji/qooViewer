import Foundation
import SwiftData

/// 項目(本のファイル・フォルダ、設定が指すフォルダ)1 つにつき 1 行の、居場所の手がかりの記録(同定・追従の共通部品の窓口 C。
/// .claude/plans/identity-complete-plan-2026-12-13.md)。
///
/// **機能はこの型を見ない。** 読み書きは `ItemRecords` の口(値の型 `BookRowAnchors` と鍵の文字列)だけを通し、`ItemRecords` は行の窓口
/// `Records` の値の型 `ItemRecordRow` を通す(2026-12-15、DB 段 6)。
///
/// 以前は同じ手がかり(セキュリティスコープ付きブックマーク・iノード・ボリューム)を、4 つのストアの行がそれぞれ写しで持っていた
/// (`BookLayoutSettings`・`Bookmark`・`BookMetadata`・`CollectionItem` の同名の列)。写しごとに更新の時期が違い、移動への追従・
/// 保存データの取り込みの照合は 3〜4 か所の写しを順に当たっていた。行の列はスキーマを変えないために残してあるが、読み書きしない
/// (古いアプリで開かれたときの戻り道としてだけ意味がある。下の移行)。
///
/// `@Attribute(.unique)` を付けない理由は Bookmark と同じ。鍵の重なりは `ItemRecords` が 1 か所で防ぐ。
@Model
nonisolated final class ItemRecord {
    // 段 5 までは鍵と iノードでこの索引を引いた。段 6 からは窓口の欄の索引(`Records.rows(_:where:equals:)`)で引くが、索引を外すと
    // スキーマが変わる(古いアプリで開かれたときの戻り道を変えない)ので残す。
    #Index<ItemRecord>([\.key], [\.inodeNumber])

    /// 鍵(`PlaceKey(path:).value`)。同じ項目の別の綴りは同じ行になる。
    var key: String
    /// 登録したときの綴り(機能の鍵そのもの。本なら bookID)。
    var spelling: String
    /// セキュリティスコープ付きブックマーク。
    var bookmarkData: Data?
    /// iノード・デバイス番号・ボリューム UUID(`FileNodeIdentifier` の 3 つ。型コメントのとおりデバイス番号は単独では当てにしない)。
    var inodeNumber: Int64?
    var volumeDeviceNumber: Int64?
    var volumeUUID: String?
    /// その項目が載っているのを見たボリューム(`VolumeTable.volumeIdentifier`: ローカルはボリューム UUID、共有はマウント元の要約)。
    /// 上の `volumeUUID` (ファイルノードの識別子の一部。共有では無いことが多い)とは別物で、「記録したボリュームがその位置に繋がっているか」
    /// の判定(同期フォルダ・自動リネームの対象フォルダ)だけに使う。鍵をボリュームの外へ付け替えると消える(`ItemRecords.rekey`)。
    /// 以前は `BookCollection.autoFolderVolume` と `AutoRenameTarget.volumeUUID` が機能ごとに写しを持っていた(2026-12-13 に統合)。
    var mountVolume: String?
    /// 鍵が名前を持たない項目(パスでない鍵 ―― StackNest から渡された本の `stacknest:<同一性>`)の、一覧に出す名前(2026-12-21)。
    /// 本を開いて行を書くときに本の題名から書く(`BookRowAnchors.name`)。ファイルを指す鍵の項目は nil(名前はパスから作る)。
    var name: String?
    /// 渡したアプリへ渡し直しを頼む券(部品の `StackNestReopenTicket` の JSON。2026-12-30)。期限の無い**秘密**なので、保存データの書き出しにも
    /// ログにも出さない。本を開くたびに新しい券で置き換え、券の付かない渡され方では前の券を残す。
    var reopenTicket: Data?
    /// この記録を使っている機能の札(`ItemRecords.Owner` の rawValue を `,` で挟んだもの。例 `,layout,collection,`)。
    /// どの札にも残っていない記録は `ItemRecords.keep` が消す。
    var owners: String
    var updatedAt: Date

    init(key: String, spelling: String) {
        self.key = key
        self.spelling = spelling
        self.owners = ","
        self.updatedAt = Date()
    }
}
