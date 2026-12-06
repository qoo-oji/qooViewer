import Foundation

/// **同定の共通の部品の、いちばん下の問い合わせ**(2026-12-06。仕様 docs/plans/file-identity-spec-2026-12-06.md)。
///
/// 実体のパス・ゴミ箱・ボリュームの見分けを、機能ごとに書かず、ここだけで答える(CLAUDE.md「No feature manages file or folder paths
/// on its own」)。登録(`FileRegistration`)と判定(`FileJudgement`)はこの上に乗る。
///
/// 名前が `FileIdentity` でないのは、ファイル操作の確かめに同じ名前の型(FileOperationTypes.swift、inode とデバイス番号で
/// 「操作の間に同じ物か」を見る)が既にあるため。
///
/// `nonisolated` で状態を持たない。ファイルシステムに触る関数はブロッキングしうる(応答しない共有では秒単位)ので、`FileIO` の上で呼ぶ。
nonisolated enum FileIdentityChecks {
    /// **ブロッキングする関数がメインスレッドから呼ばれたら、Debug のアプリを止める**(2026-12-06。段 2 で判定をメインで同期に呼ぶ
    /// 実装を入れ、利用者に「なぜ繰り返すの」と言われた ―― CLAUDE.md の決定 18: ブロッキングするファイル I/O はメインで同期に
    /// 走らせない。規約を読んでも書く手が守らなかったので、守れなかったら気づく形にした)。応答しない共有では 30 秒、hard の NFS では
    /// 戻らない。`FileIO.perform` の上で呼ぶこと。
    ///
    /// テストの中では止めない(テストは材料を直に組んでメインから確かめる ―― ここで止めると判定の単体テストが書けない)。アプリの
    /// 経路は Debug のアプリ(実機の確認・ふだんの開発)で捕まえる。Release では何もしない。
    static func assertOffMain(_ function: StaticString = #function) {
        #if DEBUG
        guard Thread.isMainThread, !RuntimeEnvironment.isRunningTests else { return }
        assertionFailure("\(function) blocks on file I/O. Call it on FileIO, never on the main thread (CLAUDE.md decision 18).")
        #endif
    }

    /// 実体のパス(`canonicalPathKey`)。途中のリンクを解き、大小文字・Unicode の正規化をディスクの綴りにしたもの。得られなければ nil
    /// (末端が無いとき)。末尾の `/` は持たない。
    ///
    /// 実測(review §4-5・§4-8): 1 回 6〜7 µs。**サンドボックスの中でも、許可の無いパスに答える**(隣のファイル・親フォルダ・新しい
    /// 起動での記録したパス)。**末端のリンクは解かない**(リンクという物のパスを返す。途中のリンクは解く)ので、物そのものがリンクか
    /// どうかは先に `isSymbolicLink` で見る(`FileRegistration.inspect`)。`/private/tmp` の `/private` は残す(ブックマークの解決先と同じ綴り)。
    static func canonicalPath(of url: URL) -> String? {
        assertOffMain()
        guard let path = (try? url.resourceValues(forKeys: [.canonicalPathKey]))?.canonicalPath else { return nil }
        return MountTable.normalized(path)
    }

    /// ゴミ箱の中のパスか。ホームの `~/.Trash` と、ボリュームごとの `/.Trashes/<uid>/`。**パスの綴りだけで見る**
    /// (`FileManager.getRelationship(_:of: .trashDirectory, …)` は付けたばかりのボリュームで問い合わせに失敗する ―― 実測)。
    /// ファイルシステムには触らない。
    ///
    /// 実測(review §4-8): `open` で渡されたゴミ箱の中の物は `.Trashes/501/…` のまま届き、ゴミ箱へ入れた物のブックマークは
    /// `.Trashes/501/…` へ解ける。どちらもここで当たる。
    static func isInTrash(_ url: URL) -> Bool {
        isInTrash(path: url.path)
    }

    static func isInTrash(path: String) -> Bool {
        path.split(separator: "/").contains { $0 == ".Trash" || $0 == ".Trashes" }
    }

    /// 本を開く入口の解決の結果から、ゴミ箱の中まで追った場所を外す(nil = 見つからない)。保存データの行のブックマークはゴミ箱へ
    /// 送った本にも付いていくので、編集ウインドウ(ブックマーク・レイアウト / メタデータ)の「開く」だけがゴミ箱の中の本を開き、開いた
    /// ときの付け替えで保存データがゴミ箱の中のパスへ移っていた(2026-10-04 の監査 O-11)。棚・履歴・前回の本と同じく「無い」にそろえる。
    /// (`FileIdentityChecks.outsideTrash` から移した。2026-12-06)
    static func outsideTrash(_ url: URL?) -> URL? {
        guard let url, !isInTrash(url) else { return nil }
        return url
    }

    /// その物が載っているボリュームが、永続する番号(inode)を持つか(`volumeSupportsPersistentIDsKey`)。
    ///
    /// 実測(review §4-1): APFS・HFS+ は true、exFAT・FAT32・測った SMB の共有は false。**この旗が、ブックマークが名前の変更・移動に
    /// 付いていけるかと一致した。** false のボリュームの inode は、名前の変更や付け直しで変わりうるので記録しない。
    static func supportsPersistentIDs(_ url: URL) -> Bool {
        assertOffMain()
        return (try? url.resourceValues(forKeys: [.volumeSupportsPersistentIDsKey]))?.volumeSupportsPersistentIDs ?? false
    }

    /// 目の前の物から記録を引く鍵(inode + ボリューム UUID)。**番号が永続するボリュームのときだけ**値を返す(上の旗)。
    /// デバイス番号は使わない(マウント順で変わる ―― FileNodeIdentifier の型コメント)。
    struct PersistentNode: Sendable, Hashable {
        var inodeNumber: Int64
        var volumeUUID: String
    }

    static func persistentNode(of url: URL) -> PersistentNode? {
        assertOffMain()
        guard let values = try? url.resourceValues(forKeys: [.volumeSupportsPersistentIDsKey, .volumeUUIDStringKey]),
              values.volumeSupportsPersistentIDs == true, let uuid = values.volumeUUIDString
        else { return nil }
        // `lstat`: リンクなら行き先ではなくリンク自身の番号(登録はリンクを断るので、ここへ来るのは普通の物だけ)。
        var status = stat()
        guard lstat(url.path, &status) == 0 else { return nil }
        return PersistentNode(inodeNumber: Int64(bitPattern: UInt64(status.st_ino)), volumeUUID: uuid)
    }

    /// いま付いているローカルのボリュームの UUID(1 回の判定の束で 1 度だけ数えて使い回す)。
    ///
    /// マウントの一覧は `MountTable`(カーネルの控えを写すだけで、ファイルシステムに問い合わせない)。UUID を読みにいくのは
    /// **ローカルのボリュームだけ** ―― 応答しない共有で止まらないため(`BookLocationResolver.mountedVolumeUUIDs` の 2026-09-13 の実測。
    /// そこから移した)。
    static func mountedVolumeUUIDs(_ mounts: MountTable) -> Set<String> {
        assertOffMain()
        return Set(mounts.entries.filter(\.isLocal).compactMap { mount in
            (try? URL(fileURLWithPath: mount.mountPoint, isDirectory: true)
                .resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString
        })
    }

    /// ブックマークのデータが覚えているボリュームの UUID(無ければ nil ―― SMB の共有など)。データを読むだけで、ファイルシステムには
    /// 触らない(取り外している間も読める ―― review §4-1)。
    static func volumeUUID(inBookmark bookmark: Data) -> String? {
        URL.resourceValues(forKeys: [.volumeUUIDStringKey], fromBookmarkData: bookmark)?.volumeUUIDString
    }

    /// 記録が指していたボリュームが、いま付いているか(判定の 3 段目。仕様 §3)。
    ///
    /// ブックマークのデータが覚えているボリューム UUID が在れば、それが付いているローカルのボリュームに在るか(別の場所に付いて
    /// いても付いている)。UUID が無ければ(SMB の共有・ブックマークが無い記録)、ブックマークが覚えているボリュームの入口、
    /// それも無ければ記録したパスの `/Volumes/<名前>` が、マウント表に在るか。**ファイルシステムには触らない**(マウント表と
    /// ブックマークのデータだけを見る。未接続のボリュームのパスに触ると、ディスクイメージは自動で付き直す ―― docs/12)。
    static func isVolumeConnected(bookmark: Data?, recordedPath: String, mounts: MountTable,
                                  mountedVolumeUUIDs: Set<String>) -> Bool {
        if let bookmark,
           let values = URL.resourceValues(forKeys: [.volumeUUIDStringKey, .volumeURLKey], fromBookmarkData: bookmark) {
            if let uuid = values.volumeUUIDString { return mountedVolumeUUIDs.contains(uuid) }
            if let volume = values.volume, volume.path != "/" {
                return mounts.isMounted(volume.path)
            }
        }
        return !mounts.isOnAnUnmountedVolume(URL(filePath: recordedPath))
    }
}
