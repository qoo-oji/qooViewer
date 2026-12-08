import Foundation
import SwiftData

/// **ファイル・フォルダ 1 つにつき 1 つだけ持つ、同定の記録**(2026-12-06。仕様 docs/plans/file-identity-spec-2026-12-06.md §1)。
///
/// ■ なぜ表を 1 つ足すのか
/// 以前は、同じ本の「どこに在るか」の手がかり(ブックマーク・inode・ボリューム)を 4 つの表の行ごとに写して持ち、フォルダの設定は
/// それぞれの機能が自前の控えを持っていた。写しごとに付け替え・判定・比べ方が少しずつ違い、レビューのたびに同じ種類の指摘が出た
/// (docs/plans/file-identity-inventory-2026-12-06.md)。同定の情報はこの表**だけ**に置き、行の側はパスだけを持つ。
///
/// ■ 鍵
/// `path` は**実体のパス**(`FileIdentity.canonicalPath`: 途中のリンクを解き、大小文字・正規化をディスクの綴りにしたもの)。本の鍵
/// (`bookID`)・フォルダの設定のパスはこの値と同じで、行の側は記録への参照を持たない(パスで引く)。1 つのパスに記録は 1 つ ――
/// `FileRecordStore` が保つ。**`@Attribute(.unique)` は付けない**(同じ文脈で足して保存した直後にデータを失った件。CLAUDE.md)。
///
/// ■ 持たないもの
/// ボリュームの名前・UUID・最後のパスは、要るときにブックマークのデータから読む(取り外している間も読める ―― review §4-1)。
/// デバイス番号(st_dev)はマウント順で変わるので持たない(FileNodeIdentifier の型コメント)。
@Model
final class FileRecord {
    /// 実体のパス(末尾の `/` は持たない)。
    var path: String
    /// スコープ付きのブックマーク。付け替えたら取り直す。作れなかったときは nil(パスだけで働く)。
    var bookmarkData: Data?
    /// iノード番号。**番号が永続するボリューム(`volumeSupportsPersistentIDsKey` が true)でだけ入れる** ―― exFAT・FAT32・測った
    /// SMB の共有では、名前の変更・付け直しで番号が変わり、別の物を引きうる(review §4-1)。
    var inodeNumber: Int64?
    /// 同上の条件で入れるボリューム UUID。inode と組で「目の前のファイルから記録を引く鍵」になる。
    var volumeUUID: String?
    var isDirectory: Bool
    /// 最後に書き換えた時刻(登録・付け替え・ブックマークの取り直し)。
    var updatedAt: Date
    /// **フォルダのアクセス許可**(環境設定「フォルダのアクセス権」。2026-12-07、同定の共通化の段 10 ―― 利用者が案 A を選んだ)。
    /// 印の付いたフォルダの記録を、アプリが起動している間ずっと開けたままにする(`FolderAccessStore`。ブックマークはこの記録のもの)。
    /// 以前は許可だけが UserDefaults に別のブックマークの一覧を持ち、同じフォルダのブックマークが 2 か所にあった。起動時の記録の掃除は
    /// 印の付いた記録を残す。既定値は軽量マイグレーションで足した列のため(古いストアの記録はどれも許可でない)。
    var keepsAccessOpen: Bool = false

    init(path: String, bookmarkData: Data?, inodeNumber: Int64?, volumeUUID: String?, isDirectory: Bool, updatedAt: Date = Date()) {
        self.path = path
        self.bookmarkData = bookmarkData
        self.inodeNumber = inodeNumber
        self.volumeUUID = volumeUUID
        self.isDirectory = isDirectory
        self.updatedAt = updatedAt
    }
}

/// 同定の記録の値(窓口が外へ渡す形 ―― 2026-12-08、保存データの読み書きの共通化の段 5f)。保存する欄をすべて写す。**写し**なので、書いた後は窓口から
/// 取り直す(仕様 R14)。行は窓口(`FileRecordStore`)の中だけ。
struct FileRecordValue: Hashable, Sendable {
    let path: String
    let bookmarkData: Data?
    let inodeNumber: Int64?
    let volumeUUID: String?
    let isDirectory: Bool
    let updatedAt: Date
    let keepsAccessOpen: Bool
}

extension FileRecord {
    /// 行の値(窓口が外へ渡す形 ―― 段 5f)。
    var value: FileRecordValue {
        FileRecordValue(path: path, bookmarkData: bookmarkData, inodeNumber: inodeNumber, volumeUUID: volumeUUID,
                        isDirectory: isDirectory, updatedAt: updatedAt, keepsAccessOpen: keepsAccessOpen)
    }
}
