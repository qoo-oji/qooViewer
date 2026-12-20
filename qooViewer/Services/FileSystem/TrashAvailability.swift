import AppKit
import Foundation

/// その場所にゴミ箱があるか(改善要望7 段階 2、2026-09-13。qooLibrary の `TrashAvailability` を写し、判定を直したもの)。
///
/// SMB(Samba/QNAP・Apple・Windows の 3 系統すべて)にはゴミ箱が無い。そこで `NSWorkspace.recycle` を
/// 呼ぶと macOS が「すぐに削除されます」の確認を出し、承諾すると**完全削除して成功を返すが、ゴミ箱の中の
/// URL は 0 件**で返る ―― アプリの確認を通らず、しかも Undo が黙って何もしない。先に確かめれば 3 つとも
/// 消える(qooLibrary 実測)。
///
/// ■ `url(for: .trashDirectory, create: false)` だけで決めない(実測 2026-09-13、macOS 26.6、テストホスト = サンドボックスの中)
/// qooLibrary はこの問い合わせの成否だけで決めていたが、**まだ一度もゴミ箱を使っていないローカルのボリュームでも
/// 失敗する**(`.Trashes` がまだ無いため。NSCocoaErrorDomain 3328)。一方 `recycle` はそこで `.Trashes` を作って
/// 普通にゴミ箱へ入れる:
///
/// | 作ったばかりのボリューム | `create: false` | `create: true` | `recycle` |
/// |---|---|---|---|
/// | APFS | 3328 | ―― | `.Trashes/501/` へ入る |
/// | exFAT | 3328 | 3328(ENOTDIR) | `.Trashes/501/` へ入る |
/// | FAT32 | 3328 | 3328(ENOTDIR) | `.Trashes/501/` へ入る |
///
/// 問い合わせだけで決めると、買ってきたばかりの USB メモリで「すぐに削除されます」の確認が出てしまう。
/// そこで、問い合わせが通ればある、通らなければ**マウント表でローカルならある**(recycle が作る)、
/// ネットワーク越しならない、とする。ネットワークホームのようにネットワーク越しでもゴミ箱が働く場所は、
/// 問い合わせが通る(既に `.Trashes` がある)ので拾える。
///
/// - Note: ボリュームへの問い合わせなので、`FileSystem.run` で渡される窓を受け取る(メインの上から呼ぶとコンパイラが止める)。
nonisolated enum TrashAvailability {
    static func hasTrash(for url: URL, mounts: VolumeTable = FileSystem.volumes(), access: borrowing FileAccess) -> Bool {
        // create: false ―― 確かめたいだけで、利用者のボリュームに .Trashes を作らない。
        if (try? FileManager.default.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: url, create: false)) != nil {
            return true
        }
        // ネットワーク越しでなければある(`recycle` が `.Trashes` を作る)。
        return mounts.volume(containing: url)?.location == .thisMac
    }

    /// 1 つでもゴミ箱の無い場所にあれば false(混在で一部だけゴミ箱へ行くのは結果が読めないので、
    /// 全部まとめて「すぐに削除されます」の確認へ倒す)。マウントポイントごとに 1 回だけ尋ねる。
    static func hasTrash(
        forAll urls: [URL], access: borrowing FileAccess, using hasTrash: (URL, borrowing FileAccess) -> Bool
    ) -> Bool {
        let mounts = FileSystem.volumes()
        var checked: Set<String> = []
        for url in urls {
            let key = mounts.volume(containing: url)?.rootPath ?? "/"
            guard checked.insert(key).inserted else { continue }
            if !hasTrash(url, access) { return false }
        }
        return true
    }
}
