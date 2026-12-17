import AppKit
import Combine
import Foundation
import Testing

@testable import qooViewer

/// ボリュームの表と知らせ(ファイルシステムの窓口の段 2。Services/FileSystem/Volumes.swift)。
///
/// 見るのは「最長一致」と「外れたボリュームの判定」の 2 つの罠 ―― どちらも素直に書くと、知りたい場面でだけ逆を答える(`/` は常に
/// 接頭辞なので、何もかもが起動ボリュームに見える)。以前の `MountTable` のテスト(MountTableTests)の期待値はそのまま。
struct VolumeTests {
    private static func mount(
        _ mountPoint: String, _ type: String = "apfs", local: Bool = true, from: String = "/dev/x", hidden: Bool = false
    ) -> VolumeTable.Mount {
        VolumeTable.Mount(mountPoint: mountPoint, mountedFrom: from, fileSystemType: type, isLocal: local, isHiddenFromBrowsing: hidden)
    }

    // MARK: - 表(以前の MountTable と同じ答え)

    @Test("起動ボリュームのパスは / に載っている。使い捨てボリュームの中はそのボリューム(以前の MountTable と同じ答え)")
    func volumesMatchesMountTable() throws {
        let table = FileSystem.volumes()
        #expect(table.volume(containing: "/Users")?.rootPath == "/")
        #expect(table.isMountPoint("/"))
        guard let volume = DisposableVolume.make(.apfs, "volume-table") else { return }
        let fresh = FileSystem.volumes()
        // まだ無いパスも / へ後退しない。
        let info = try #require(fresh.volume(containing: volume.file("not/yet/created.txt")))
        #expect(info.rootPath == volume.mountPoint.path)
        #expect(!fresh.areOnSameVolume(volume.file("a"), URL(fileURLWithPath: "/Users")))
        #expect(fresh.areOnSameVolume(volume.file("a"), volume.file("b/c")))
        #expect(!fresh.isOnDisconnectedVolume(volume.file("a")))
        #expect(fresh.isMountPoint(volume.mountPoint.path))
        #expect(fresh.containsMountPoint(atOrUnder: "/Volumes"))
    }

    @Test("マウントポイントを含むかはパスの区切りで見る(完全削除の断り)")
    func containsMountPointMatchesWholeComponents() {
        let table = VolumeTable(mounts: [Self.mount("/"), Self.mount("/Volumes/X"), Self.mount("/Users/someone/Mounted/Image")])
        #expect(FileOperationService.containsMountPoint(path: "/Volumes/X", mounts: table))
        #expect(FileOperationService.containsMountPoint(path: "/Volumes/X/", mounts: table))
        #expect(FileOperationService.containsMountPoint(path: "/Volumes", mounts: table))
        #expect(FileOperationService.containsMountPoint(path: "/Users/someone/Mounted", mounts: table), "中にマウントされたボリュームへ降りる")
        #expect(!FileOperationService.containsMountPoint(path: "/Volumes/X/Book", mounts: table), "ボリュームの中の項目は消せる")
        #expect(!FileOperationService.containsMountPoint(path: "/Volumes/XY", mounts: table))
        #expect(!FileOperationService.containsMountPoint(path: "/Users/someone/Books", mounts: table), "/ は配下に数えない")
    }

    @Test("表に居ない /Volumes/<名前> の下は「外れたボリューム」")
    func absentVolumeIsReportedAsUnmounted() {
        let table = FileSystem.volumes()
        let absent = URL(fileURLWithPath: "/Volumes/qooTest-absent-\(UUID().uuidString)/book.cbz")
        // 最長一致は / まで後退する ―― だからこちらでは判定しない、を固定する。
        #expect(table.volume(containing: absent)?.rootPath == "/")
        #expect(table.isOnDisconnectedVolume(absent))
        #expect(!table.isOnDisconnectedVolume(URL(fileURLWithPath: "/Users/someone/book.cbz")))
        // データ側の頭の付いた綴りでも同じ答え(綴りは窓口 A。2026-12-13 の 2 回目のレビューの F5 ―― 以前は頭が残って「繋がっている」)。
        #expect(table.isOnDisconnectedVolume(URL(filePath: FileBrowserState.dataVolumePrefix + absent.path(percentEncoded: false))))
    }

    @Test("パスの文字列の関数は以前の MountTable と同じ答え(接頭辞が同じだけの別の場所は配下とみなさない)")
    func pathHelpersMatchMountTable() {
        #expect(PlaceKey.path("/Volumes/XY/x", isAtOrUnder: "/Volumes/XY"))
        #expect(!PlaceKey.path("/Volumes/XYZ/x", isAtOrUnder: "/Volumes/XY"))
        #expect(PlaceKey.path("/Volumes/XY", isAtOrUnder: "/Volumes/XY"))
        #expect(PlaceKey.path("/anything", isAtOrUnder: "/"))
        #expect(PlaceKey.trimmingTrailingSlashes("/Volumes/XY///") == "/Volumes/XY")
        #expect(PlaceKey.trimmingTrailingSlashes("/") == "/")
        #expect(PlaceKey.volumeRoot(of: "/Volumes/XY/c/d") == "/Volumes/XY")
        #expect(PlaceKey.volumeRoot(of: "/Users/x") == nil)
        #expect(PlaceKey.path("/a/b/c/", isAtOrUnderAnyOf: ["/x", "/a/b"]))
        #expect(!PlaceKey.path("/a/bc", isAtOrUnderAnyOf: ["/x", "/a/b"]))
        #expect(!PlaceKey.path("/a", isAtOrUnderAnyOf: []))
    }

    // MARK: - ボリュームの情報と性質

    @Test("使い捨てボリュームの情報: この Mac の、止まりえない、Finder に出さないボリューム")
    func volumeOfDisposableVolume() throws {
        guard let volume = DisposableVolume.make(.exfat, "volume-info") else { return }
        let info = try #require(FileSystem.volume(of: volume.file("x")))
        #expect(info.rootPath == volume.mountPoint.path)
        #expect(info.root == URL(fileURLWithPath: volume.mountPoint.path, isDirectory: true))
        #expect(info.location == .thisMac)
        #expect(info.server == nil)
        // スキームの前処理は -nobrowse で付ける(利用者の Finder に出さない)ので、一覧には並ばない。
        #expect(info.isHiddenFromBrowsing)
        #expect(!info.traits.mayStall)
        #expect(info.traits.trustsModificationDate)
        #expect(!info.traits.tracksStatusChange, "exFAT の ctime は更新日時そのもの")
        #expect(!FileSystem.volumes().browsable.contains { $0.rootPath == info.rootPath })
        // ボリュームへ問い合わせて分かる値(段 4 の `volumeDetails`)。
        let details = try #require(FileSystem.onCurrentThread { $0.volumeDetails(of: volume.mountPoint) })
        #expect(!details.isReadOnly)
        #expect((details.totalCapacity ?? 0) > 0)
        #expect((FileSystem.onCurrentThread { $0.availableCapacity(of: volume.mountPoint) } ?? 0) > 0)
    }

    @Test("種類ごとの性質が、以前の分岐(isRemote・isLocal・smbfs の名前の長さ・msdos/exfat の ctime・smbfs のホスト)と同じ")
    func volumeTraitsTable() {
        let table = VolumeTable(mounts: [
            Self.mount("/"),
            Self.mount("/Volumes/smb", "smbfs", local: false, from: "//user@nas.local:445/share"),
            Self.mount("/Volumes/nfs", "nfs", local: false, from: "nas:/export"),
            Self.mount("/Volumes/dav", "webdav", local: false, from: "https://dav.example/x"),
            Self.mount("/Volumes/afp", "afpfs", local: false, from: "//user@afp.local/share"),
            Self.mount("/Volumes/hfs", "hfs"),
            Self.mount("/Volumes/fat", "msdos"),
            Self.mount("/Volumes/exf", "exfat"),
        ])
        func traits(_ path: String) -> VolumeTraits { table.traits(ofPath: path + "/x") }
        for remote in ["/Volumes/smb", "/Volumes/nfs", "/Volumes/dav", "/Volumes/afp"] {
            #expect(traits(remote).mayStall, "\(remote)")
            #expect(!traits(remote).trustsModificationDate, "\(remote)")
            #expect(table.volume(containing: remote)?.location == .network)
        }
        for local in ["/Users", "/Volumes/hfs", "/Volumes/fat", "/Volumes/exf"] {
            #expect(!traits(local).mayStall, "\(local)")
            #expect(traits(local).trustsModificationDate, "\(local)")
            #expect(table.volume(containing: local)?.location == .thisMac)
        }
        #expect(traits("/Volumes/smb").maxNameLength == 255)
        #expect(["/", "/Volumes/nfs", "/Volumes/dav", "/Volumes/afp", "/Volumes/hfs", "/Volumes/fat", "/Volumes/exf"]
            .allSatisfy { traits($0).maxNameLength == nil })
        #expect(!traits("/Volumes/fat").tracksStatusChange)
        #expect(!traits("/Volumes/exf").tracksStatusChange)
        #expect(traits("/Volumes/hfs").tracksStatusChange)
        #expect(traits("/").tracksStatusChange)
        #expect(table.volume(containing: "/Volumes/smb")?.server == "nas.local")
        #expect(table.volume(containing: "/Volumes/afp")?.server == nil, "ホストを取るのは SMB だけ(以前と同じ)")
        // 表が空(読めなかった)のときは、以前の MountTable と同じく止まりうるとせず、更新日時も信じない。
        #expect(VolumeTable(mounts: []).traits(ofPath: "/x") == .unknown)
        #expect(!VolumeTraits.unknown.mayStall && !VolumeTraits.unknown.trustsModificationDate)
    }

    @Test("ボリュームの同定: 止まりえないボリュームは UUID、共有はマウント元の要約(以前の MountTable と同じ値)")
    func volumeIdentifierMatchesMountTable() throws {
        guard let volume = DisposableVolume.make(.apfs, "volume-identifier") else { return }
        let uuid = try #require(ItemFacts.volumeUUID(of: volume.mountPoint))
        #expect(FileSystem.volumes().volumeIdentifier(of: volume.file("a")) == uuid)
        let shared = VolumeTable(mounts: [Self.mount("/"), Self.mount("/Volumes/Xs", "smbfs", local: false, from: "//u@h/s")])
        let identifier = try #require(shared.volumeIdentifier(of: URL(fileURLWithPath: "/Volumes/Xs/a")))
        // FNV-1a の 64 ビット(起動をまたいで同じ値)。
        #expect(identifier == "mount:" + String(Self.fnv1a("//u@h/s"), radix: 16))
    }

    private static func fnv1a(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return hash
    }

    // MARK: - 一覧の顔ぶれと表示名

    @Test("一覧の顔ぶれ: MNT_DONTBROWSE で絞ったものは、以前のサイドパネルの skipHiddenVolumes と同じ(計画の表 2 の 10)")
    func volumeListMatchesBetweenSkipHiddenAndDontBrowse() {
        let skipHidden = Set((FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? [])
            .map { PlaceKey.trimmingTrailingSlashes($0.path) })
        let browsable = Set(FileSystem.volumes().browsable.map(\.rootPath))
        #expect(skipHidden == browsable)
    }

    @Test("表示名はパスバー・ファイルブラウザの「コンピュータ」で同じ出どころ(窓口が読んで持つ名前)")
    @MainActor
    func volumeNameIsLocalizedEverywhere() {
        let table = VolumeTable(mounts: [Self.mount("/"), Self.mount("/Volumes/Xnet", "smbfs", local: false, from: "//u@h/net")],
                                names: ["/": "Test HD", "/Volumes/Xnet": "Shared Name"])
        #expect(FileBrowserPathBar.Coordinator.components(of: URL(fileURLWithPath: "/Users", isDirectory: true), volumes: table)
            .first?.title == "Test HD")
        #expect(FileBrowserPathBar.Coordinator.components(of: URL(fileURLWithPath: "/Volumes/Xnet/a", isDirectory: true), volumes: table)
            .first?.title == "Shared Name")
        let entries = FileBrowserListing.volumeEntries(mountTable: table)
        #expect(entries.first { $0.url.path == "/" }?.displayName == "Test HD")
        #expect(entries.first { $0.url.path == "/Volumes/Xnet" }?.displayName == "Shared Name")
    }

    /// 表示名を読むのはテストのホストの起動(`prepareAtLaunch`)。テストはプロセスで共有の名前を書かず、読み終えるのを待つだけ
    /// (書くと、ほかのテストの購読へ `.renamed` が流れる ―― 共有の状態に触らない決まり)。
    @Test("パスバーの根: 表示名を読む前は綴りの名前、メインの外で読んだ後は表示名(計画の表 2 の 4)")
    @MainActor
    func pathBarUsesVolumeNameReadOffMain() async throws {
        let unread = VolumeTable.reading(names: [:])
        #expect(FileBrowserPathBar.Coordinator.components(of: URL(fileURLWithPath: "/Users", isDirectory: true), volumes: unread)
            .first?.title == "/")
        #expect(await eventuallyHere { FileSystem.volumes().all.first { $0.rootPath == "/" }?.name != nil })
        let expected = await FileSystem.run { _ in
            (try? URL(fileURLWithPath: "/", isDirectory: true).resourceValues(forKeys: [.volumeLocalizedNameKey]))?.volumeLocalizedName
        }
        let name = try #require(expected)
        #expect(FileBrowserPathBar.Coordinator.components(of: URL(fileURLWithPath: "/Users", isDirectory: true)).first?.title == name)
        #expect(WindowTitle.startupVolumeName == name)
        // Finder に出さないボリューム(使い捨てボリュームは -nobrowse で付ける)の入口も読む ―― 以前はローカルなら問い合わせていた。
        guard let volume = DisposableVolume.make(.apfs, "volume-name") else { return }
        let root = volume.mountPoint.path
        #expect(await eventuallyHere { FileSystem.volumes().all.first { $0.rootPath == root }?.name != nil })
        let volumeName = FileSystem.volumes().all.first { $0.rootPath == root }?.name
        #expect(FileBrowserPathBar.Coordinator.components(of: volume.url).first?.title == volumeName)
    }

    // MARK: - 知らせ

    @Test("着脱・改名の知らせは種類で絞って、メインで届く")
    @MainActor
    func volumeChangesFollowWorkspaceNotices() async {
        let center = NotificationCenter()
        let notices = VolumeNotices(center: center, readsNames: false)
        var received: [VolumeChange] = []
        var onMain = true
        let all = notices.changes([.mounted, .unmounted, .renamed]).sink { change in
            onMain = onMain && Thread.isMainThread
            received.append(change)
        }
        var mountedOnly: [VolumeChange] = []
        let mounts = notices.changes([.mounted]).sink { mountedOnly.append($0) }
        center.post(name: NSWorkspace.didMountNotification, object: nil)
        center.post(name: NSWorkspace.didUnmountNotification, object: nil)
        center.post(name: NSWorkspace.didRenameVolumeNotification, object: nil)
        #expect(await eventuallyHere { received.count == 3 })
        #expect(received == [.mounted, .unmounted, .renamed])
        #expect(mountedOnly == [.mounted])
        #expect(onMain)
        _ = (all, mounts)
    }
}
