import Foundation

/// Finder のタグの読み書き(2026-11-03、利用者の要望。ホームのインスペクタ。実測は docs/14「インスペクタ」の「タグ」)。
/// **どの関数もブロッキングする**ので `FileSystem` の上で呼ぶ。
///
/// ■ なぜ `URL.tagNames` を正にしないか(macOS 27 で実測)
/// - 許可の外のファイルでは**エラーにならず**、色付きのタグがあれば `FinderInfo` の色 1 つだけ(`['Blue']`)、色無しなら nil を返す。
///   「タグ無し」「タグが欠けている」と見分けが付かない。`getxattr` なら `EPERM` で分かる
/// - 色が取れない。壊れた値も黙って nil になる
///
/// ■ 書き方(どれも使い捨てのボリューム・NAS で実測)
/// - 足す・外す: `setxattr` で配列を書き、`FinderInfo` の色を Finder と同じ「最後の色付きのタグの色」に揃える。xattr だけ書くと
///   `FinderInfo` が古いままになる(`labelNumber` とタグの色がずれる)
/// - 全部外す: `NSURL` に空の配列を渡す(Finder の画面で外したときと同じ状態 = 空の配列 + 色 0。属性そのものは残る)。
///   **`removexattr` は使わない**: SMB の NAS では成功を返すのに消えず、`FinderInfo` の色も残る。空の配列を xattr で書くだけでも色が残り、
///   `tagNames` が `['Blue']` を返し続ける
/// - **書き込みの後は読み直して確かめる**(成功を返しても効いていないことがある ―― 上の `removexattr`)
/// - **ネットワークボリュームには書かない**(利用者の指定。読むだけ。画面が淡色にするだけでなく、ここでも断る)。判定は**リンクを段ごとに辿った先**で
///   (`followingLinksOnLocalVolumes`): パスの字面だけで見ると、`~/nas → /Volumes/NAS` の下の項目や共有を指すリンクを「ローカル」と読み違えて書いた
///
/// ■ 副作用
/// サンドボックスの中からタグを書くと、macOS がそのファイルに `com.apple.quarantine` を付ける(`setxattr` だけでも付く。読むだけなら
/// 付かない)。アプリからは消せない(`EPERM`)。`docs/14` を参照。
///
/// 値はファイルに書かれたもの(他のアプリも書く)なので信用しない: 配列でなければ「壊れている」とし、**空に読み替えない**
/// (空に読むと「タグ無し」と表示し、その上に足すと元の値を消す)。
nonisolated enum FinderTagStore {
    static let tagsAttribute = "com.apple.metadata:_kMDItemUserTags"
    static let finderInfoAttribute = "com.apple.FinderInfo"

    /// 読んだ結果。「読めなかった」を空の一覧にしない。
    enum Reading: Equatable, Sendable {
        case tags([FinderTag])
        /// ファイルが無い。
        case notFound
        /// サンドボックス・権限で読めない(`EPERM` / `EACCES`)。
        case denied
        /// 値が壊れている(文字列の配列でない)。
        case corrupted
        case failed(ItemProblem)
    }

    enum WriteError: Error, Equatable {
        /// ネットワークボリューム(利用者の指定で読むだけ)。
        case networkVolume
        /// 書く前に読めなかった。
        case unreadable(Reading)
        /// 書けなかった(`errno`)。
        case failed(Int32)
        /// 書いたはずの値が読めなかった(成功を返したのに効いていない)。
        case notApplied
    }

    /// ファイルの形の事実(編集できるかの判定の材料。呼ぶのは読むときに 1 回)。
    struct Location: Equatable, Sendable {
        var isOnNetworkVolume: Bool
        var isMountPoint: Bool
        /// 読み取り専用のボリュームにある、または書き込み権限が無い。ネットワークボリュームでは問い合わせない(どのみち書かない)。
        var isUnwritable: Bool
    }

    // MARK: - 読む

    /// - Parameter localization: 古いラベルだけのファイルのタグ名を引く言語(`FinderTagColor.finderLocalization`)。
    static func read(
        at url: URL, localization: String = FinderTagColor.finderLocalization(), access: borrowing FileAccess
    ) -> Reading {
        let raw: Data?
        switch access.extendedAttribute(tagsAttribute, of: url) {
        case .success(let value): raw = value
        case .failure(let problem): return reading(for: problem)
        }
        var tags: [FinderTag] = []
        if let raw, !raw.isEmpty {
            guard let list = (try? PropertyListSerialization.propertyList(from: raw, options: [], format: nil)) as? [String] else {
                return .corrupted
            }
            tags = list.map(FinderTag.init(rawValue:))
        }
        // タグの配列が無く色だけあるファイル(Finder のラベル時代のファイル)は、Finder も色の名前のタグとして見せる。
        if tags.isEmpty, case .success(let info?) = access.extendedAttribute(finderInfoAttribute, of: url),
           let color = FinderTagColor.fromFinderInfo([UInt8](info)) {
            tags = [FinderTag(name: color.name(localization: localization), color: color)]
        }
        return .tags(tags)
    }

    /// 読めなかった理由の読み分け(`.notSupported` = 拡張属性の無いファイルシステムなので、タグが無いのと同じ)。
    static func reading(for problem: ItemProblem) -> Reading {
        switch problem {
        case .notFound: .notFound
        case .notPermitted: .denied
        case .notSupported: .tags([])
        default: .failed(problem)
        }
    }

    /// `url` のリンク(途中の段も)を辿った本当の場所。ネットワーク越しの段に着いたら、**その段に触らずに** `.refused`。
    private static func followingLinksOnLocalVolumes(
        _ url: URL, mounts: VolumeTable, access: borrowing FileAccess
    ) -> FileBrowserLinkResolver.Outcome {
        FileBrowserLinkResolver.followSymbolicLinks(url, access: access) { !NetworkVolumeReading.isOnNetworkVolume($0, mounts: mounts) }
    }

    /// リンクを辿るとネットワークボリュームに着くか。共有には触らない。
    static func leadsToNetworkVolume(
        _ url: URL, mounts: VolumeTable = FileSystem.volumes(), access: borrowing FileAccess
    ) -> Bool {
        followingLinksOnLocalVolumes(url, mounts: mounts, access: access) == .refused
    }

    /// 編集できるかの材料を読む(リンクは先の場所について)。
    static func location(of url: URL, mounts: VolumeTable = FileSystem.volumes(), access: borrowing FileAccess) -> Location {
        let real: URL
        switch followingLinksOnLocalVolumes(url, mounts: mounts, access: access) {
        case .target(let target): real = target
        case .refused: return Location(isOnNetworkVolume: true, isMountPoint: false, isUnwritable: false)
        // リンクの輪・読めないリンク。どこへ書くか決まらない。
        case .unresolvable: return Location(isOnNetworkVolume: false, isMountPoint: false, isUnwritable: true)
        }
        let path = PlaceKey.trimmingTrailingSlashes(real.path)
        let readOnlyVolume = access.volumeDetails(of: URL(filePath: path))?.isReadOnly ?? false
        return Location(
            isOnNetworkVolume: false, isMountPoint: mounts.isMountPoint(path),
            // 書けるかは `access(2)`(窓口の `info` の `.accessibility`。項目が無ければ書けない側 ―― 今の `access` が -1 を返すのと同じ)。
            isUnwritable: readOnlyVolume
                || (try? access.info(URL(filePath: path), followingLinks: true, [.accessibility]).get())?.isWritable != true
        )
    }

    // MARK: - 書く

    /// 変更を当てて、書いた後の一覧を返す。**書く直前に読み直す**(開いている間に Finder で変えたタグを消さない)。
    @discardableResult
    static func apply(
        _ edit: FinderTagEdit, at url: URL, localization: String = FinderTagColor.finderLocalization(),
        access: borrowing FileAccess
    ) throws -> [FinderTag] {
        // リンクは先へ書く(`getxattr` はリンクを辿るが、`NSURL` の書き込みはリンク自身へ向かうことがあるので揃える)。
        let target: URL
        switch followingLinksOnLocalVolumes(url, mounts: FileSystem.volumes(), access: access) {
        case .target(let real): target = real
        case .refused: throw WriteError.networkVolume
        case .unresolvable: throw WriteError.unreadable(.failed(.tooManyLinks))
        }
        let current: [FinderTag]
        switch read(at: target, localization: localization, access: access) {
        case .tags(let tags): current = tags
        case let other: throw WriteError.unreadable(other)
        }
        guard let updated = edit.applied(to: current, localization: localization) else { return current }
        try write(updated, to: target, access: access)
        // 成功を返しても効いていないことがある(型コメント)。
        guard case .tags(let reread) = read(at: target, localization: localization, access: access),
              reread.map(\.name) == updated.map(\.name) else { throw WriteError.notApplied }
        return reread
    }

    /// 一覧を丸ごと書く。
    private static func write(_ tags: [FinderTag], to url: URL, access: borrowing FileAccess) throws {
        if tags.isEmpty {
            do {
                try access.setInfo(url, ItemInfoChange(finderTagNames: []))
            } catch {
                throw WriteError.failed(posixCode(of: error))
            }
            return
        }
        let data: Data
        do {
            data = try PropertyListSerialization.data(fromPropertyList: tags.map(\.rawValue), format: .binary, options: 0)
        } catch {
            throw WriteError.failed(EINVAL)
        }
        try setAttribute(tagsAttribute, data, of: url, access: access)
        try syncFinderInfo(with: tags, of: url, access: access)
    }

    /// `FinderInfo` の色を、Finder と同じ「最後の色付きのタグの色」に揃える(レッド → ブルーの順で付けると 4 = ブルー。実測)。
    private static func syncFinderInfo(with tags: [FinderTag], of url: URL, access: borrowing FileAccess) throws {
        let color = tags.last(where: { $0.color != nil })?.color
        var info = [UInt8](repeating: 0, count: 32)
        switch access.extendedAttribute(finderInfoAttribute, of: url) {
        case .success(let bytes?) where bytes.count == 32:
            info = [UInt8](bytes)
        case .success:
            // 色を付けないなら、無い属性をわざわざ作らない。
            if color == nil { return }
        case .failure(let problem):
            throw WriteError.failed(problem.representativeErrno)
        }
        let updated = FinderTagColor.settingFinderInfo(info, to: color)
        if updated != info { try setAttribute(finderInfoAttribute, Data(updated), of: url, access: access) }
    }

    /// `NSURL` の失敗の理由(許可の外は `NSOSStatusErrorDomain` -5000 で返る。実測)。
    private static func posixCode(of error: Error) -> Int32 {
        let error = error as NSError
        let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError
        if let posix = [error, underlying].compactMap({ $0 }).first(where: { $0.domain == NSPOSIXErrorDomain }) {
            return Int32(posix.code)
        }
        return error.domain == NSOSStatusErrorDomain && error.code == -5000 ? EACCES : EIO
    }

    // MARK: - 拡張属性

    // 読み書きは窓口(`FileAccess.extendedAttribute`・`setExtendedAttribute`。段 4・段 5)。失敗の文は今までどおり errno の文
    // (`strerror`)で、窓口の失敗の意味(`ItemProblem`)の代表の errno から出す(`representativeErrno`)。段 5 からは OS の errno そのもの
    // ではないので、EPERM は EACCES の文・ENOTEMPTY は EBUSY の文などになり、名前の付いていない errno(`E2BIG` など)は `EIO` の文になる
    // (計画 fs-commonization の表 2 の 20。依頼者 2026-12-18「A」)。

    private static func setAttribute(_ name: String, _ bytes: Data, of url: URL, access: borrowing FileAccess) throws {
        do {
            try access.setExtendedAttribute(name, bytes, of: url)
        } catch {
            throw WriteError.failed(error.representativeErrno)
        }
    }
}
