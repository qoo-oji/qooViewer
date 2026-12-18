import CryptoKit
import Foundation

/// ファイルブラウザの絵の鍵(改善要望7 段階 7a)。**`<ボリューム>-<inode>-<更新日時>-<サイズ>`**(検討メモ §6.3)。
///
/// パスではなく inode で持つのは、名前を変えた・移動した項目の絵を作り直さないため。inode だけにしないのは、
/// 外で中身を差し替えたファイルに古い絵が出続けるのと、消した項目の inode が別の項目に使い回されて無関係な絵が
/// 出るのを避けるため(qooLibrary はこれで誤った絵が残った)。ボリュームは `VolumeTable.volumeIdentifier`
/// (マウント順で変わらない UUID。`st_dev` は他のボリュームを先に挿すだけで変わる)。
nonisolated struct FileBrowserThumbnailKey: Hashable, Sendable, Codable {
    let volume: String
    let inode: UInt64
    /// 更新日時(ナノ秒)。
    let modified: Int64
    let size: Int64
    /// 同じ項目から作る別の絵(コレクション表紙に指定した本の中のページ。`"shelfPage:<ページのキー>"`)と、動画の絵の作り方の世代
    /// (`VideoThumbnailer.cacheVariant`)。
    /// nil は項目の先頭の絵(従来の鍵。**nil のときはファイル名の計算に入れない**ので、既存のキャッシュはそのまま当たる)。
    var variant: String? = nil

    /// 絵の作り方の世代。**選び方や大きさを変えたら上げる**(古い絵は鍵が合わなくなり、刈り込みで消える)。
    static let generation = 1

    /// 項目の今の状態から鍵を作る。**リンクを辿らない**(lstat)。ブロッキングするので FileSystem の上で呼ぶ。
    static func of(_ url: URL, mountTable: VolumeTable, access: borrowing FileAccess) -> FileBrowserThumbnailKey? {
        guard let facts = ItemFacts.read(url, followsLink: false, access: access),
              let volume = mountTable.volumeIdentifier(of: url, access: access) else { return nil }
        return FileBrowserThumbnailKey(
            volume: volume, inode: facts.inode,
            // **桁あふれで落とさない**(2026-09-14 の監査 12)。APFS は mtime をクランプするが、SMB / NFS / 他社ドライバの壊れた日時では
            // `tv_sec * 10^9` が Int64 を超えてトラップした。鍵は同じ日時に同じ値が出れば足りるので、折り返す演算で作る。
            modified: Int64(facts.modifiedSeconds) &* 1_000_000_000 &+ Int64(facts.modifiedNanoseconds),
            size: facts.size
        )
    }

    /// 動画の絵の鍵。`of` に作り方の世代を足したもの(提供役と、先に作っておく役が同じ鍵を使う)。
    static func ofVideo(_ url: URL, mountTable: VolumeTable, access: borrowing FileAccess) -> FileBrowserThumbnailKey? {
        var key = of(url, mountTable: mountTable, access: access)
        key?.variant = VideoThumbnailer.cacheVariant
        return key
    }

    /// ディスクの上のファイル名。ボリュームの識別子には `/` や `:` が入りうるので、ハッシュにする。
    var fileName: String {
        var text = "\(Self.generation)|\(volume)|\(inode)|\(modified)|\(size)"
        if let variant { text += "|\(variant)" }
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined() + ".jpg"
    }
}

/// ファイルブラウザの絵のディスクキャッシュ(改善要望7 段階 7a、2026-09-14)。
/// `~/Library/Caches/<bundle id>/FileBrowserThumbnails/<先頭 2 文字>/<鍵のハッシュ>.jpg`(長辺 512px、JPEG 0.8)。
///
/// ■ ページサムネイル(ThumbnailDiskCache)と違い、**既定で有効**(上限 200MB)
/// あちらは「黙って数百 MB になっていた」という報告で既定を OFF にした。こちらは書庫の多いフォルダを開くたびに
/// 全冊の索引を読み直すことになるので、ユーザーの判断(2026-09-14)で既定を ON にし、代わりに環境設定「キャッシュ」に
/// ON/OFF・上限・使用量・削除を並べて**見える**ようにした。OFF にするとその場で消える。
///
/// 刈り込みの規則(上限を超えたら最終アクセスの古い順に 8 割まで)と、読み書きを actor の外で行う作りは
/// ThumbnailDiskCache と同じ(刈り込み・使用量・消すのは文書の窓口の `trim`・`totalBytes`・`removeAll`。読み書きは FileSystem の上 ―― 段 10)。
actor FileBrowserThumbnailDiskCache {
    static let shared = FileBrowserThumbnailDiskCache()

    static let maxPixelSize: CGFloat = 512
    static let jpegQuality: CGFloat = 0.8

    struct Configuration: Sendable, Equatable {
        var isEnabled: Bool
        var maxTotalBytes: Int
    }

    /// configure が届くまでは無効(起動直後、設定を読む前に書き始めない。ThumbnailDiskCache と同じ)。
    private var configuration = Configuration(isEnabled: false, maxTotalBytes: 200 * 1024 * 1024)
    private var hasConfigured = false
    private var lastConfigurationGeneration: UInt64 = 0
    private var hasTrimmed = false
    private var bytesWrittenSinceTrim = 0

    /// 置き場(文書の窓口。段 10)。`nil` なら常にミスする。
    nonisolated let folder: DocumentFolder?

    private init() {
        folder = .browserThumbnails
    }

    /// 置き場を指定して作る。**テストのための口**(実物のキャッシュに書かない)。`isEnabled` の既定は有効。
    init(folder: DocumentFolder?, configuration: Configuration = Configuration(isEnabled: true, maxTotalBytes: 200 * 1024 * 1024)) {
        self.folder = folder
        self.configuration = configuration
        hasConfigured = true
    }

    /// 置き場の中の名前(先頭 2 文字の下の段)。
    private nonisolated static func entryName(for key: FileBrowserThumbnailKey) -> String {
        let name = key.fileName
        return "\(name.prefix(2))/\(name)"
    }

    // MARK: - 読み書き

    /// 保存してある JPEG。無ければ nil。読めたら最終アクセスとして更新日時を触る(刈り込みの基準。古くなったときだけ ――
    /// 窓口の `touchIfStale`)。
    /// `@concurrent`: 呼び出し側(メインアクター)の上でファイルを読まない(ThumbnailDiskCache.thumbnail のコメント)。読むのは FileSystem の決まった実行先の上(段 10。`FileSystem.run(touching: .appContainerOnly)` のコメント)。
    @concurrent nonisolated func data(for key: FileBrowserThumbnailKey) async -> Data? {
        guard await isEnabled, let folder else { return nil }
        let name = Self.entryName(for: key)
        return await FileSystem.run(touching: .appContainerOnly) { access in
            guard let data = folder.read(name, using: access) else { return nil }
            folder.touchIfStale(name, using: access)
            return data
        }
    }

    /// 保存してあるか(読まず、最終アクセスも触らない)。先に作っておく役(FileBrowserVideoThumbnailWarmer)が、作り済みの
    /// 動画を飛ばすのに使う ―― 数千本を見て回るたびに JPEG を読んだり刈り込みの順番を動かしたりしない。
    @concurrent nonisolated func contains(_ key: FileBrowserThumbnailKey) async -> Bool {
        guard await isEnabled, let folder else { return false }
        let name = Self.entryName(for: key)
        return await FileSystem.run(touching: .appContainerOnly) { access in folder.exists(name, using: access) }
    }

    /// `recording` が `.discarded`(シークレットウインドウのセルだけが待つ絵・シークレットフォルダの中の項目)なら書かない
    /// (決めるのは呼ぶ側 ―― 要求 Q38)。
    @concurrent nonisolated func store(_ data: Data, for key: FileBrowserThumbnailKey, recording: Recording) async {
        guard recording == .kept, await isEnabled, let folder else { return }
        let name = Self.entryName(for: key)
        // 書き込み途中のファイルを読み手に見せない(窓口の `write` は原子的)。
        let written = await FileSystem.run(urgency: .soon) { access in
            (try? folder.write(data, as: name, recording: recording, using: access)) != nil
        }
        guard written else { return }
        // 書いている間に OFF になった(その場で消した後に書いた)なら、書いたものも消す(2026-09-14 の 2 回目の監査。以前は OFF にした
        // 瞬間に走っていた書き込みが、空にしたはずのキャッシュに残った)。
        guard await isEnabled else {
            await FileSystem.run(urgency: .soon) { access in folder.remove(name, using: access) }
            return
        }
        guard let limit = await claimTrim(afterWriting: data.count) else { return }
        await FileSystem.run(urgency: .soon) { access in folder.trim(toFit: limit, using: access) }
    }

    var isEnabled: Bool { configuration.isEnabled }

    /// 先に作っておく役(FileBrowserVideoThumbnailWarmer)が、1 回の掃引で書いてよいバイト数。**上限の半分から、いまの使用量を引いた残り**
    /// (2026-09-14 の 2 回目の監査 22)。以前の先読み役は上限を知らずに書き続け、上限を超える量の動画がよく使う項目にあると、刈り込みが
    /// 作ったばかりの絵やアイコン表示の絵を追い出し、次の起動でまた作り直す、を繰り返した。残りの半分はアイコン表示が見たものに空けておく。
    /// 使用量はディスクを数える(掃引の始めに 1 回だけ呼ぶ)。
    @concurrent nonisolated func bytesAvailableForWarming() async -> Int {
        guard let folder else { return 0 }
        let limit = await configuration.maxTotalBytes
        return max(0, limit / 2 - (await FileSystem.run(urgency: .soon) { access in folder.totalBytes(using: access) }))
    }

    // MARK: - 設定(AppPreferences が押し込む)

    /// OFF になったらその場で消し、有効化・上限を下げたときは書き込みを待たずに刈り込む。起動後の最初の 1 回は
    /// 値が変わっていなくても後始末を走らせる。古い世代の呼び出しは捨てる(ThumbnailDiskCache.configure と同じ)。
    func configure(isEnabled: Bool, maxTotalBytes: Int, generation: UInt64) {
        guard generation > lastConfigurationGeneration else { return }
        lastConfigurationGeneration = generation
        let previous = configuration
        let isFirst = !hasConfigured
        hasConfigured = true
        configuration = Configuration(isEnabled: isEnabled, maxTotalBytes: maxTotalBytes)
        guard let folder, isFirst || previous != configuration else { return }
        guard isEnabled else {
            hasTrimmed = false
            bytesWrittenSinceTrim = 0
            // 消す・刈り込むのは FileSystem の上で(CLAUDE.md「ブロックするファイル I/O は FileSystem を通す、Task.detached は使わない」。アプリの領域だが決まりに揃えた。2026-10-11 の規約監査)。
            Task { await FileSystem.run(urgency: .soon) { access in folder.removeAll(using: access) } }
            return
        }
        guard isFirst || !previous.isEnabled || maxTotalBytes < previous.maxTotalBytes else { return }
        hasTrimmed = true
        bytesWrittenSinceTrim = 0
        Task {
            await FileSystem.run(urgency: .soon) { access in folder.trim(toFit: maxTotalBytes, using: access) }
        }
    }

    private func claimTrim(afterWriting bytes: Int) -> Int? {
        guard configuration.isEnabled else { return nil }
        bytesWrittenSinceTrim += bytes
        guard !hasTrimmed || bytesWrittenSinceTrim >= ThumbnailDiskCache.trimThreshold(for: configuration.maxTotalBytes)
        else { return nil }
        hasTrimmed = true
        bytesWrittenSinceTrim = 0
        return configuration.maxTotalBytes
    }

    // MARK: - 使用量と削除(環境設定「キャッシュ」)

    /// 大きさはディスクの上で確保されている量で数える(窓口の `totalBytes`。刈り込みと同じ)。走査は FileSystem の上(段 10)。
    @concurrent nonisolated func totalBytes() async -> Int {
        guard let folder else { return 0 }
        return await FileSystem.run(urgency: .soon) { access in folder.totalBytes(using: access) }
    }

    /// 丸ごと消す。削除は actor の外で行い、終わってから戻る(呼び出し側が使用量を測り直す)。
    func removeAll() async {
        guard let folder else { return }
        await FileSystem.run(urgency: .soon) { access in folder.removeAll(using: access) }
        hasTrimmed = false
        bytesWrittenSinceTrim = 0
    }
}
