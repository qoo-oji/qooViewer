import Foundation

/// 実体の事実 ―― ファイル・フォルダの同定・追従の共通部品の窓口 B(.claude/plans/identity-complete-plan-2026-12-13.md)。
///
/// ファイルとボリュームに**触れて**分かる同定の素材を、ここ 1 か所で読む。
/// - `read(_:followsLink:)`: 1 回の `lstat` / `stat` で、デバイス・ファイル番号・作成日時・変更日時・大きさ・種類。
/// - `volumeUUID(of:)`: ボリュームの UUID(ローカルのボリュームの値。ネットワークの上は持たないことが多い)。
/// - `isSameEntry(_:_:)`: 2 つの綴りが同じ実体か(リンクそのものを比べる)。
/// - `resolvingLinks(_:access:mayRead:)`: 記号リンクを 1 段ずつ解く。触れてよいかは呼び出し元が渡す(遠いボリュームの手前で止まるなど)。
/// - `onDiskSpelling(_:)`: 名前の書き方(大小文字・Unicode の正規化)をディスクのものに揃える。
///
/// **どれもブロッキングする**(呼び出し元が `FileSystem` の上で呼ぶ。今までの読み手と同じ)。
///
/// 2026-12-13 まで、ファイル番号を読む所が 4 つ(`FileNodeIdentifier.current`・`FileIdentity.of`・サムネイルの鍵・`StagedFileSource.key`)、
/// リンクの解き方が 4 系統(`FileBrowserLinkResolver.walk`・`FileBrowserTreeWatchPlan.resolvedWithoutTouchingRemoteVolumes`・`realpath`・
/// `resolvingSymlinksInPath`)あった。違いは「リンクそのものか先か」「一緒に読む値」「どこで止まるか」「段の上限」だけだったので、
/// その違いを引数にして 1 つにした(計画の §4.1)。
nonisolated struct ItemFacts: Sendable, Equatable {
    /// `st_dev`。**マウントの順で変わる**(ボリュームの同定には `volumeUUID(of:)` か `VolumeTable.volumeIdentifier`)。
    let device: Int32
    /// ファイル番号(`st_ino`)。
    let inode: UInt64
    let birthSeconds: Int
    let birthNanoseconds: Int
    let modifiedSeconds: Int
    let modifiedNanoseconds: Int
    let size: Int64
    /// 種類(`st_mode` から)。
    let kind: ItemKind

    var isDirectory: Bool { kind == .folder }
    var isSymbolicLink: Bool { kind == .symbolicLink }

    /// 実体の事実を読む。`followsLink` が false なら記号リンクそのもの(`lstat`)、true ならリンクの先(`stat`)。無ければ nil。
    /// 読むのはファイルシステムの窓口の `info`(2026-12-17、段 4。以前はここで stat していた)。
    static func read(_ url: URL, followsLink: Bool, access: borrowing FileAccess) -> ItemFacts? {
        guard let info = try? access.info(url, followingLinks: followsLink, [.kind, .size, .node, .timestamps]).get(),
              let kind = info.kind, let size = info.size, let inode = info.inode, let device = info.device,
              let birth = info.createdStamp, let modified = info.modifiedStamp
        else { return nil }
        return ItemFacts(
            device: device, inode: inode,
            birthSeconds: birth.seconds, birthNanoseconds: birth.nanoseconds,
            modifiedSeconds: modified.seconds, modifiedNanoseconds: modified.nanoseconds,
            size: size, kind: kind
        )
    }

    /// ボリュームの UUID(`volumeUUIDStringKey`)。読めなければ nil。
    static func volumeUUID(of url: URL, access: borrowing FileAccess) -> String? {
        (try? access.info(url, followingLinks: false, [.volume]).get())?.volumeUUID
    }

    /// 項目の記録(窓口 C の `ItemRecord.mountVolume`)に置く、項目が載っているボリュームの同定(`VolumeTable.volumeIdentifier`。
    /// 止まりうるボリュームへは問い合わせない)。同期フォルダ・自動リネームの対象フォルダの記録が使う(2026-12-18、計画 fs-commonization の
    /// 段 6 の照合で、機能がそれぞれファイルシステムの窓口から読んでいたのをここへ寄せた。依頼者「A」)。
    static func mountVolume(of url: URL, access: borrowing FileAccess) -> String? {
        FileSystem.volumes().volumeIdentifier(of: url, access: access)
    }

    /// 2 つの綴りが同じ実体か(リンクそのものを比べる ―― デバイスとファイル番号)。どちらかが無ければ false。
    static func isSameEntry(_ lhs: URL, _ rhs: URL, access: borrowing FileAccess) -> Bool {
        guard let left = read(lhs, followsLink: false, access: access),
              let right = read(rhs, followsLink: false, access: access) else { return false }
        return left.device == right.device && left.inode == right.inode
    }

    // MARK: - リンクの解決

    /// リンクを辿った結果。
    enum LinkOutcome: Equatable, Sendable {
        /// 記号リンクの無い絶対パスに着いた(無い段から先は字面のまま。先が在るかは呼び出し元が見る)。
        case target(URL)
        /// 途中で `mayRead` が断った。
        case refused
        /// 辿れない(段の上限を超えた ―― 循環 ―― ・読めないリンク)。
        case unresolvable
    }

    /// 段の上限。カーネルの上限(`MAXSYMLINKS`)と同じ 32。
    static let maxLinkHops = 32

    /// `path` の各段を、`mayRead` で確かめてから `lstat` し、記号リンクなら先(字面)に差し替えて先頭からやり直す。
    /// 返すのは結果と、止まった時点のパス(`.target` ならその先、`.refused` なら断った段まで解いたパス ―― 断った段から先は字面のまま)。
    /// `.`・`..` は字面で畳む。`/private` を外さない(`/var/…` は `/private/var/…` になる。比べるときは `PlaceKey` が同じとみなす)。
    static func resolvingLinks(
        _ path: URL, maxHops: Int = maxLinkHops, access: borrowing FileAccess, mayRead: (URL) -> Bool = { _ in true }
    ) -> (outcome: LinkOutcome, reached: URL)
    {
        var components = lexicalComponents(of: path.path(percentEncoded: false))
        // 返す URL は前身(`FileBrowserLinkResolver.walk`)と同じ形(在るフォルダなら末尾に `/` が付く。呼び出し元は URL のまま比べる)。
        func current() -> URL { access.fileURL(path: "/" + components.joined(separator: "/")) }
        // 断られた先には触らない(`access.fileURL` は項目を確かめるので、応答しない共有で止まる)。
        func refused() -> URL { FileSystem.fileURL(path: "/" + components.joined(separator: "/"), isFolder: false) }
        var hops = 0
        var index = 0
        while index < components.count {
            let prefix = URL(filePath: "/" + components[0...index].joined(separator: "/"))
            guard mayRead(prefix) else { return (.refused, refused()) }
            guard let status = try? access.info(prefix, followingLinks: false, [.kind]).get() else { break }
            if status.kind == .symbolicLink {
                hops += 1
                guard hops <= maxHops,
                      let destination = try? access.linkTarget(of: prefix)
                else { return (.unresolvable, current()) }
                let replaced = lexicalComponents(of: symbolicLinkTarget(destination, linkAt: prefix, access: access).path(percentEncoded: false))
                components = replaced + components[(index + 1)...]
                index = 0
                continue
            }
            index += 1
        }
        // 無い段で止まった残りも含めて、最後のパス全体をもう一度確かめる(呼ぶ側はこのパスを stat する)。
        let target = current()
        return (mayRead(target) ? .target(target) : .refused, target)
    }

    /// 項目の場所を解く: 親のリンクだけを解き、名前はそのまま付ける(項目自身がリンクなら、リンクとして扱う所 ―― 運ぶ・消す・
    /// マウント先との比べ ―― が使う)。
    static func resolvingParentLinks(_ url: URL, access: borrowing FileAccess) -> URL {
        resolvingLinks(url.deletingLastPathComponent(), access: access).reached.appending(path: url.lastPathComponent)
    }

    /// `readlink` の値を絶対パスにする。相対ならリンクのあるフォルダから。`.`・`..` は**字面で**畳む。
    static func symbolicLinkTarget(_ destination: String, linkAt link: URL, access: borrowing FileAccess) -> URL {
        let absolute = destination.hasPrefix("/")
            ? destination
            : link.deletingLastPathComponent().path(percentEncoded: false) + "/" + destination
        return access.fileURL(path: "/" + lexicalComponents(of: absolute).joined(separator: "/"))  // 前身と同じ URL の形
    }

    /// パスの段(`.`・`..` を字面で畳んだもの)。
    private static func lexicalComponents(of path: String) -> [String] {
        var components: [String] = []
        for component in path.split(separator: "/", omittingEmptySubsequences: true) {
            switch component {
            case ".": continue
            case "..": _ = components.popLast()
            default: components.append(String(component))
            }
        }
        return components
    }

    // MARK: - ディスク上の綴り

    /// 実体のパス(自動登録フォルダが持つパス。2026-12-17 に `CollectionStore.AutoFolder.canonicalBlocking` の中身を移した)。
    /// **ブロッキングする**ので `FileSystem` の上で。記号リンクを途中の段も解き、名前の書き方(大小文字・Unicode の正規化)をディスクのものに
    /// 揃える。**ネットワークのボリュームの段には触らない**: リンクを辿る途中で着いたら、そこまで解いたパスにして、そこから先は渡したまま
    /// (共有のボリュームを指すリンクの下は共有のボリュームのパスになる。応答しない共有で止まらない)。綴りを直すのもローカルの上だけ。
    /// 辿れないリンク(ループ・読めない)は、渡したままにする。
    static func realPath(_ url: URL, mounts: VolumeTable, access: borrowing FileAccess) -> URL {
        let isRemote = { (candidate: URL) in NetworkVolumeReading.isOnNetworkVolume(candidate, mounts: mounts) }
        let walked = resolvingLinks(url, access: access) { !isRemote($0) }
        guard walked.outcome != .unresolvable else { return url }
        // 共有の上は綴りを読みに行かない。
        return isRemote(walked.reached) ? walked.reached : onDiskSpelling(walked.reached, access: access)
    }

    /// 名前の書き方を、ディスクの上のものに揃える(大小文字・Unicode の正規化。前身は `FileBrowserListing.onDiskSpelling(of:)`、
    /// 決まりはそのまま)。
    ///
    /// 各階層の名前は `nameKey`(ディスクに書かれた名前を返す。記号リンクは辿らずリンク自身の名前 ―― 実測)。**打った名前と大小文字・
    /// 正規化の違いしかないときだけ**置き換える: マウントポイントでは `nameKey` がボリューム名を返しうる(同じ名前のボリュームが 2 つ
    /// あると `/Volumes/X 1` の名前が `X`)。読めない階層はそのまま残す。
    ///
    /// **`standardizedFileURL` を通さない**(2026-10-10、CI で発覚)。あれは実在するパスの頭の `/private` を外す(`/private/var/…` が
    /// `/var/…` になる)ので、大小文字以外の書き方まで変わった。`.` や `..` の始末は呼び出し側が済ませている。
    static func onDiskSpelling(_ url: URL, access: borrowing FileAccess) -> URL {
        let components = url.pathComponents
        guard components.first == "/" else { return url }
        var current = URL(filePath: "/", directoryHint: .isDirectory)
        for component in components.dropFirst() {
            let typed = current.appending(component: component, directoryHint: .isDirectory)
            // Swift の `String` の `==` は正規化の違いを同じとみなすので、違いはスカラーの並びで見る。
            if let name = (try? access.info(typed, followingLinks: false, [.nameOnDisk]).get())?.nameOnDisk,
               !name.unicodeScalars.elementsEqual(component.unicodeScalars),
               name.compare(component, options: [.caseInsensitive]) == .orderedSame {
                current = current.appending(component: name, directoryHint: .isDirectory)
            } else {
                current = typed
            }
        }
        return current
    }
}
