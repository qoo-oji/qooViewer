import Foundation

// MARK: - 窓口の読み手(表 3 の openForReading)

/// 窓口の読み手。書庫・PDF・画像の中身を、ボリュームを問わずこれ 1 つで読む(2026-12-17、ファイルシステムの共通部品化の段 4b)。
///
/// 読む関数は `read(at:into:)` の 1 つだけ。SevenZip・Unrar の「位置を指定して読む」口、CoreGraphics・ImageIO の直接読み出しの
/// 提供役(`readableFileDataProvider`)、自前の zip の読み手(`CentralDirectoryZipReader`)が、どれもこれを受け取る。どう読むか
/// ―― 手元のボリュームなら pread、止まりうるボリューム(ネットワーク)なら読み込み層(下の `StagedFileSource`)、入れ子の書庫なら
/// メモリ ―― は窓口(`FileSystem.openForReading`)が決め、機能はボリュームの種類を知らない。
///
/// 以前は手元の 7z・rar はパッケージに、PDF は CoreGraphics に、画像の寸法とサムネイルは ImageIO に場所(URL)を渡して直接
/// 読ませ、読み手を渡すのはネットワーク上の書庫・PDF だけだった。同じ本が置き場所で別の経路を通り、手元の rar では読みの
/// 失敗が書庫の終わりとみなされても気づかなかった(`RarArchiveReader.ReadFailureLog`)。手元の 7z・rar・PDF を読み手で読む差は、
/// 120 ページ・約 360MB の合成の本で 1% 未満(2026-12-17 の計測)。
///
/// **取っ手(`FileAccess`)を受け取らない唯一の口**(計画の表 1 の 6・表 3)。パッケージ・CoreGraphics・ImageIO が解凍・描画の
/// 途中で同期に呼ぶので、開くのも読むのも呼んだ側のスレッドで行う ―― ビューア(`PageLoader`)は自分の actor の上で、ほかの機能は
/// `FileSystem.run` の中で。メインスレッドの上で開いたら Debug で止める。
///
/// nonisolated: BookLoader・PageLoader(actor)・`FileSystem.run` の中の reader から呼ばれる。1 つの読み手を同時に読むのは
/// 読み込み層が守る(手元の pread・メモリは同時に読んでも壊れない)。
nonisolated final class ReadableFile: @unchecked Sendable {
    let size: Int64
    private let source: any RandomAccessSource

    /// メモリ上のデータを読む(入れ子の書庫)。Data は保持するだけで写さない(`makeArchiveReader(kind:data:)` のコメント)。
    init(data: Data) {
        self.source = MemoryDataSource(data)
        self.size = Int64(data.count)
    }

    /// 出所から作る(窓口の中の `openForReading` と、読み方を差し替えて確かめるテストだけ)。
    init(source: any RandomAccessSource) {
        self.source = source
        self.size = Int64(clamping: source.size)
    }

    /// `offset` から `buffer` の大きさまで読み、読めた数を返す(ファイルの終わりでだけ短い。終わりより後ろなら 0)。失敗は -1。
    ///
    /// 失敗の扱いは受け取る側による: 7z・CoreGraphics・ImageIO は読み取りのエラーにするが、unrar は「書庫がそこで終わった」と
    /// みなすので、`RarArchiveReader` が失敗を覚えて投げ直す。
    func read(at offset: Int64, into buffer: UnsafeMutableRawBufferPointer) -> Int {
        guard offset >= 0 else { return -1 }
        return (try? source.read(at: UInt64(offset), into: buffer)) ?? -1
    }
}

nonisolated extension FileSystem {
    /// `url` のファイルを読み手として開く(表 3 の openForReading)。
    ///
    /// 止まりうるボリューム(ネットワーク)の上なら読み込み層(同じファイルなら共有)、手元なら pread。読み込み層を使えない
    /// (隠し設定で切ってある・一時ファイルの置き場所の空きが足りない・同一性を読めない)ときもネットワークのファイルを pread で読む
    /// (以前はパッケージ・CoreGraphics に場所を渡して直接読ませていた)。
    ///
    /// - Parameter expectsToReadAll: 始めから終わりまで読み進める見込みがある(本をめくる画面 ―― ビューア・ブックマークと
    ///   レイアウトの編集 ―― だけ)。ネットワーク上なら残りを裏で取り寄せる。一覧の絵・表紙・ComicInfo・画像の寸法のように最初の
    ///   数か所しか読まない読みでは、フォルダを表示しただけで中の本を丸ごと取り寄せないよう false。
    ///
    /// 段 6(2026-12-18): `followingLinks` が false ならリンクを開かない(O_NOFOLLOW ―― 圧縮の元のファイル)。`readsOnce` は「同じ所を
    /// 1 回だけ読む」の意味の引数(圧縮の元のファイルの全体、書き上げた zip の末尾の確かめ)(`expectsToReadAll` と同じく使い方を言うだけで、読み方は窓口が決める): 1 回だけ読むなら一時の
    /// 写しの得が無く、開くたびの空きの確かめ(約 15 ms)だけが乗る(表 2 の 9 の実測)ので、どのボリュームでも素の読みにする。
    static func openForReading(
        _ url: URL, expectsToReadAll: Bool = false, followingLinks: Bool = true, readsOnce: Bool = false
    ) throws(ItemProblem) -> ReadableFile {
        #if DEBUG
        assert(!Thread.isMainThread || RuntimeEnvironment.isRunningTests || FileSystem.isInsideOnCurrentThreadOnMain,
               "FileSystem.openForReading was called on the main thread; see ReadableFile")
        #endif
        if !readsOnce, followingLinks, let staged = NetworkVolumeReading.stagedSource(for: url, startsBackgroundFill: expectsToReadAll) {
            return ReadableFile(source: staged)
        }
        do {
            return ReadableFile(source: try LocalFileSource(url: url, followingLinks: followingLinks))
        } catch {
            throw ItemProblem(errno: error.errnoCode)
        }
    }
}

nonisolated extension FileAccess {
    /// `url` の中身(表 3 の read)。`range` が nil なら全体、あれば範囲(ファイルの終わりで短くなる。終わりより後ろなら空)。
    /// 写像しない(写像して読むのは文書の窓口が置き場の種類で決める ―― `DocumentRef.read(mapped:)`)。
    ///
    /// 全体の読みは今までの `Data(contentsOf:)` と同じく素の読み。範囲の読み(ファイルの先頭のヘッダー・写した後の確かめ)は窓口の読み手
    /// (`FileSystem.openForReading`)で読む ―― 止まりうるボリュームなら書庫・PDF と同じ読み込み層を通る(表 2 の 9。以前は素の `FileHandle`)。
    ///
    /// `mapped` は全体の読みだけ: 写像して読む(`.mappedIfSafe`。文書の窓口の置き場の種類で決める ―― 段 6 で文書の窓口から移した)。
    func read(_ url: URL, range: Range<UInt64>? = nil, mapped: Bool = false) throws(ItemProblem) -> Data {
        if mapped, range == nil {
            do {
                return try Data(contentsOf: url, options: .mappedIfSafe)
            } catch {
                throw ItemProblem(foundationError: error)
            }
        }
        guard let range else {
            do {
                let source = try LocalFileSource(url: url)
                return try source.read(at: 0, count: Int(clamping: source.size))
            } catch {
                throw ItemProblem(errno: error.errnoCode)
            }
        }
        let file = try FileSystem.openForReading(url)
        guard !range.isEmpty, range.lowerBound < UInt64(file.size) else { return Data() }
        var data = Data(count: Int(min(UInt64(range.count), UInt64(file.size) - range.lowerBound)))
        let read = data.withUnsafeMutableBytes { file.read(at: Int64(range.lowerBound), into: $0) }
        guard read >= 0 else { throw .ioError }
        if read < data.count { data.removeSubrange(read...) }
        return data
    }
}

// MARK: - 窓口の中の読み方

/// ネットワークボリューム上の書庫を、読み込み層(`StagedFileSource`)を通して読むかどうかの判定。
///
/// ■ 判定(docs/plans/network-volume-study.md §4.1)
/// - 書庫ファイルが**ネットワーク越しのボリューム**にある(マウントの `MNT_LOCAL` が立っていない。`VolumeTraits.mayStall`)。
///   SMB・AFP・NFS・WebDAV・macFUSE の既定などが当たる。ファイルシステムの型名の許可リストにはしない(FSKit のモジュールは
///   型名を自分で名乗る)。Apple の推奨も `MNT_LOCAL`(Q&A NW09)。マウント表は `getmntinfo` で読むので、ネットワークの
///   共有そのものには触らない(応答しない共有でも止まらない)。
/// - ローカル・外付けのディスクは pread で読む(`LocalFileSource`。USB の HDD は遅いが、往復は短く帯域はある)。
/// - 隠し設定 `qooViewer.pref.networkVolumeStagedReading` を false にすると、ネットワーク上でも従来の読み方になる
///   (pread で直接読む。不具合のときの逃げ道。既定は true。保存データの書き出しには接頭辞で自動的に入る)。
///
/// テストは実物のネットワークボリュームを使えないので、自分の作業フォルダを `treatAsRemoteForTesting` で「ネットワーク上」に
/// 見立てる。フォルダごとの登録なので、並行して走るほかのテストには影響しない。パスは `standardizedFileURL` で揃えない
/// (先頭の `/private` を外すかどうかが実在に依存する。docs/13)。登録する側と開く側が同じ組み立て方のパスを使う。
nonisolated enum NetworkVolumeReading {
    static let preferenceKey = "qooViewer.pref.networkVolumeStagedReading"

    private static let testLock = NSLock()
    nonisolated(unsafe) private static var testRemoteFolders: Set<PlaceKey> = []

    /// `url` の書庫を読み込み層で読むか。
    static func usesStagedReading(for url: URL) -> Bool {
        if isTreatedAsRemoteForTesting(url) { return true }
        if (SavedSettings.app.value(forKey: preferenceKey) as Bool?) == false { return false }
        return FileSystem.volumes().traits(of: url).mayStall
    }

    /// `url` がネットワークボリューム上か(隠し設定は見ない。読み方の逃げ道ではなく、ボリュームの種類そのものを聞きたいとき ――
    /// インスペクタのタグは見るだけ)。マウント表を読むだけで、共有には触らない。
    static func isOnNetworkVolume(_ url: URL, mounts: VolumeTable = FileSystem.volumes()) -> Bool {
        isTreatedAsRemoteForTesting(url) || mounts.traits(of: url).mayStall
    }

    /// 読み込み層(同じファイルなら共有)。使わない・作れないなら nil(`FileSystem.openForReading` が pread で読む)。
    ///
    /// 作れないのは、一時ファイルを置く場所の空きが本の大きさに足りないとき(裏の取り寄せで本 1 冊ぶんを書くため)と、
    /// ファイルを開けないとき。
    ///
    /// - Parameter startsBackgroundFill: 残りを裏で取り寄せる(本をめくる画面だけ)。そのときは頼み(`StagedFillLease`)に
    ///   包んで返す ―― 読み手(`ReadableFile`)を持つ reader・PDF の提供役が手放すと、裏の取り寄せも止まる(2026-09-27 の監査)。
    fileprivate static func stagedSource(for url: URL, startsBackgroundFill: Bool) -> RandomAccessSource? {
        guard usesStagedReading(for: url) else { return nil }
        guard hasRoomForStaging(url) else { return nil }
        guard let source = try? StagedFileRegistry.shared.source(for: url) else { return nil }
        return startsBackgroundFill ? StagedFillLease(source) : source
    }

    /// 一時ファイルの置き場所に、本の大きさ+余裕(1GB)の空きがあるか。分からなければ「ある」とみなす
    /// (大きさの問い合わせに失敗する書庫は、どのみち開く段階で失敗する)。空き容量は窓口の 2 つの値の大きい方(計画の表 2 の 12。
    /// 1 冊を開くときに 1 回 ―― 約 15 ms。裏の取り寄せの確かめ `hasFreeSpaceForFill` は statfs のまま ―― 依頼者の判断 2026-12-18)。
    private static func hasRoomForStaging(_ url: URL) -> Bool {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return true }
        guard let available = FileAccess.availableCapacity(of: FileManager.default.temporaryDirectory) else { return true }
        let margin: Int64 = 1 << 30
        // 大きさはサーバーの答え(macFUSE などでは任意の値)。`st_size + margin` と足さない(Int64 の上限近くで溢れて trap した。
        // 2026-10-25 のハング・クラッシュの監査 A2-5)。負の大きさは読み込み層では読めないので「空きが無い」側(直接開く)へ。
        guard st.st_size >= 0 else { return false }
        return Int64(available) - margin >= Int64(st.st_size)
    }

    // MARK: - テスト

    /// `folder` の下の書庫を「ネットワーク上」とみなす(テスト専用)。終わったら `endTreatingAsRemoteForTesting`。
    static func treatAsRemoteForTesting(_ folder: URL) {
        testLock.lock()
        testRemoteFolders.insert(PlaceKey(folder))
        testLock.unlock()
    }

    static func endTreatingAsRemoteForTesting(_ folder: URL) {
        testLock.lock()
        testRemoteFolders.remove(PlaceKey(folder))
        testLock.unlock()
    }

    private static func isTreatedAsRemoteForTesting(_ url: URL) -> Bool {
        testLock.lock()
        defer { testLock.unlock() }
        guard !testRemoteFolders.isEmpty else { return false }
        return PlaceKey(url).isAtOrUnder(anyOf: testRemoteFolders)
    }
}


/// 読み手が読むバイト列の出所(位置を指定して読む)。窓口の中だけで使う ―― 機能は `ReadableFile` だけを見る。
///
/// 手元のファイルは `LocalFileSource`(pread)、ネットワーク上は `StagedFileSource`(読み込み層)か、裏の取り寄せを頼む
/// `StagedFillLease`、入れ子の書庫は `MemoryDataSource`。
nonisolated protocol RandomAccessSource: AnyObject {
    var size: UInt64 { get }
    /// `offset` から最大 `count` バイト。ファイルの終わりでは短くなる(終わりより後ろなら空)。
    func read(at offset: UInt64, count: Int) throws -> Data
    /// `offset` から `buffer` の大きさまで読み、読めた数(ファイルの終わりでだけ短い)。既定は上の `read(at:count:)` から写す。
    func read(at offset: UInt64, into buffer: UnsafeMutableRawBufferPointer) throws -> Int
}

nonisolated extension RandomAccessSource {
    func read(at offset: UInt64, into buffer: UnsafeMutableRawBufferPointer) throws -> Int {
        let data = try read(at: offset, count: buffer.count)
        data.copyBytes(to: buffer)
        return data.count
    }
}

nonisolated enum RandomAccessSourceError: Error {
    case cannotOpen
    /// 開けなかった(open・fstat の errno)。
    case cannotOpenWithErrno(Int32)
    case readFailed(Int32)
    /// 読み込み層を止めた後の読み(本を閉じた・中止した)。
    case stopped
    /// 手元の一時ファイルへ書けなかった(空きが無いなど)。ネットワークからは読めている。
    case cacheWriteFailed(Int32)
}

private nonisolated extension Error {
    /// 開けなかった理由の errno(`openForReading` が `ItemProblem` へ写す)。分からなければ EIO。
    var errnoCode: Int32 {
        switch self as? RandomAccessSourceError {
        case .cannotOpenWithErrno(let code)?: return code
        case .readFailed(let code)?, .cacheWriteFailed(let code)?: return code
        default: return EIO
        }
    }
}

/// 手元のファイルを pread で読む出所(手元のボリュームのすべての読み手。zip は 2026-10-25 から、ほかは 2026-12-17 から)。
nonisolated final class LocalFileSource: RandomAccessSource {
    let size: UInt64
    private let fd: Int32

    init(url: URL, followingLinks: Bool = true) throws {
        fd = open(url.path, O_RDONLY | O_CLOEXEC | (followingLinks ? 0 : O_NOFOLLOW))
        guard fd >= 0 else { throw RandomAccessSourceError.cannotOpenWithErrno(errno) }
        var st = stat()
        // 負の大きさ(壊れた・細工されたファイルシステムの答え)は `UInt64(…)` で trap するので開けない扱い(2026-10-25 の監査 A2-5)。
        guard fstat(fd, &st) == 0, st.st_size >= 0 else {
            let code = errno
            close(fd)
            throw RandomAccessSourceError.cannotOpenWithErrno(st.st_size < 0 ? EINVAL : code)
        }
        size = UInt64(st.st_size)
    }

    deinit { close(fd) }

    func read(at offset: UInt64, count: Int) throws -> Data {
        try preadFully(fd: fd, offset: offset, count: count, size: size)
    }

    /// 呼んだ側のバッファへ直接読む(Data を挟まない。パッケージ・CoreGraphics・ImageIO の読みはどれもここを通る)。
    func read(at offset: UInt64, into buffer: UnsafeMutableRawBufferPointer) throws -> Int {
        guard let base = buffer.baseAddress, buffer.count > 0, offset < size else { return 0 }
        let length = Int(min(UInt64(buffer.count), size - offset))
        var done = 0
        while done < length {
            let n = pread(fd, base + done, length - done, off_t(offset) + off_t(done))
            if n < 0 {
                if errno == EINTR { continue }
                throw RandomAccessSourceError.readFailed(errno)
            }
            if n == 0 { break }
            done += n
        }
        return done
    }
}

/// メモリ上の Data を読む出所(入れ子の zip。`makeArchiveReader(kind:data:)`)。Data は保持するだけで写さない
/// (渡す Data は独立した実体であること ―― `makeArchiveReader(kind:data:)` のコメント)。
nonisolated final class MemoryDataSource: RandomAccessSource {
    let size: UInt64
    private let data: Data

    init(_ data: Data) {
        self.data = data
        size = UInt64(data.count)
    }

    func read(at offset: UInt64, count: Int) throws -> Data {
        guard count > 0, offset < size else { return Data() }
        let start = data.startIndex + Int(offset)
        let length = Int(min(UInt64(count), size - offset))
        return data.subdata(in: start..<(start + length))
    }
}

/// `offset` から `count` バイト(ファイルの終わりで短くなる)を、短い読みを繰り返して読み切る。
nonisolated func preadFully(fd: Int32, offset: UInt64, count: Int, size: UInt64) throws -> Data {
    guard count > 0, offset < size else { return Data() }
    let length = Int(min(UInt64(count), size - offset))
    var data = Data(count: length)
    var done = 0
    try data.withUnsafeMutableBytes { buffer in
        guard let base = buffer.baseAddress else { return }
        while done < length {
            let n = pread(fd, base + done, length - done, off_t(offset) + off_t(done))
            if n < 0 {
                if errno == EINTR { continue }
                throw RandomAccessSourceError.readFailed(errno)
            }
            if n == 0 { break }
            done += n
        }
    }
    if done < length { data.removeSubrange(done..<length) }
    return data
}

/// ネットワークボリューム上のファイルを、手元の一時ファイルへ写しながら読む「読み込み層」。
///
/// ■ なぜ要るのか(docs/plans/network-volume-study.md)
/// ネットワーク越しの読みは 1 回ごとに往復の待ちがかかる。書庫のライブラリは索引・ヘッダーを小さく飛び飛びに読み
/// (ZIPFoundation の一覧はエントリごとにローカルヘッダーを、unrar はファイルごとのヘッダーを「7 バイト+残り」で)、
/// 中身も 16〜256KB ずつ読むので、200 ページの本で数百〜数千回の往復になっていた。ここでは
/// - 足りない部分だけを**連続する並びごとに 1 回の大きな読み**で取り寄せ、手元に貯めて二度と取りに行かない、
/// - 順に読み進める読み(伸長)には先回りして大きく取り寄せ、
/// - 手が空いたら残りを順に取り寄せる(本を開いたときだけ。`startsBackgroundFill`)、
/// ことで、往復の数を「必要な飛び地の数」まで減らし、転送は帯域いっぱいの大きな読みにまとめる。全部揃えば、以後は
/// ローカルディスクと同じ速さになる。
///
/// ■ ブロックと読み方
/// - ファイルを `blockSize`(64KB)のブロックに分け、手元にあるブロックを覚える。飛び飛びの小さな読み(ヘッダー)は
///   64KB 単位で取る(1MB 単位だと、Quick Open の無い rar の一覧がファイル丸ごとの転送と同じ時間になった)。
/// - 前景(reader)の読みが前の読みの続きなら、**その順読みで実際に読んだ量**まで先読みする(上限 `readAhead`)。
///   呼び出しの回数で数えると、unrar の「7 バイト+残り」のような小さな続き読みのたびに大きく先読みして、一覧が
///   4.6 秒になった(量で数えて 1.7 秒。5ms・40MB/s の模擬、2026-09-24)。
/// - 同じブロックを 2 つのスレッドが同時に取りに行かない(取り寄せ中なら終わるのを待つ)。
///
/// ■ 裏の取り寄せ(`startsBackgroundFill`)
/// - 最初の前景の読みが済むまで始めない(開いた直後の索引の読みを邪魔しない)。
/// - 前景が**飛び飛びに**取り寄せている間(索引・ヘッダーを辿る間)は譲る。取り寄せ中のブロックを前景が待っている
///   ことも前景の需要に数える(数えないと、裏が 2MB ずつ取る後ろで前景のヘッダーの読みが待たされた)。
/// - 前景が**順に流れている**(先読みの幅が上限に達した)間は、その先を取りに行く。7z の伸長(CPU)と転送が重なる
///   (cb7 の通読: 16 秒 → 5.5 秒。ローカルは 4.9 秒)。
/// - 取り寄せる位置は、前景が最後に読んだ位置の先から。
///
/// ■ 寿命
/// - 一時ファイルは `TemporaryFileStore` のセッションのディレクトリ(異常終了しても次の起動で消える)。この層が
///   解放されたときに消す。**読み終えた写しは残さない**(利用者の判断 2026-09-24)。
/// - 全部揃ったらネットワーク上のファイルの記述子を閉じる(SMB のハンドルを握り続けない)。
/// - 裏の取り寄せのスレッドはこの層を**1 回の取り寄せの間だけ**強参照する。利用者が全員手放せば、次の区切りで止まる。
/// - **裏の取り寄せを頼んだ利用者(`StagedFillLease`)が全員手放しても、次の区切りで止まる**(2026-09-27 の監査)。以前は
///   一度始めたら止める人がおらず、表紙を 1 枚作るために開いた本も、登録簿の猶予(30 秒)の間は丸ごと取り寄せ続けた。
/// - 裏の取り寄せは、一時ファイルの置き場所の空きが `minimumFreeBytesForFill` を切ったら止める。手元へ書けなかった読みは、
///   ネットワークから読んだバイト列をそのまま返す(空きが尽きても、ページが読めなくならない)。
nonisolated final class StagedFileSource: RandomAccessSource, @unchecked Sendable {
    let size: UInt64
    let blockSize: Int
    private let readAhead: Int
    private let backgroundChunk: Int
    /// 手元の一時ファイルの記述子。**最初に取り寄せるときに作る**(一覧の絵のように、開いて索引を読むだけの利用でも
    /// 取り寄せは要るが、開いてすぐ閉じる reader の分まで先に作らない)。`lock` で守る。
    private var cacheFD: Int32 = -1
    /// 手元の一時ファイル(テストが後片付けを確かめるため internal)。
    let cacheURL: URL

    /// 以下は `lock` で守る。
    private let lock = NSCondition()
    private var remoteFD: Int32
    private var present: [Bool]
    private var presentCount = 0
    private var fetching: Set<Int> = []
    private var lastForegroundEnd: UInt64 = .max
    /// 先読みの幅(この順読みの並びで読んだ量。上限 `readAhead`)。飛び飛びの読みで 0 に戻る。
    private var sequentialWindow = 0
    private var sequentialRunBytes = 0
    /// 前景がネットワークから取り寄せている最中の数。
    private var foregroundFetching = 0
    /// 前景が、他のスレッドの取り寄せ中のブロックを待っている数。
    private var foregroundWaiting = 0
    private var lastForegroundFetchEnd = Date.distantPast
    private var hasForegroundRead = false
    private var stopped = false
    /// 裏の取り寄せを頼んでいる数(`beginBackgroundFill` / `endBackgroundFill`)。0 になったら裏は止まる。
    private var fillRequests = 0
    /// 裏の取り寄せのスレッドが動いているか(止まった後にまた頼まれたら、作り直す)。
    private var backgroundRunning = false

    /// 裏が前景に譲ったあと、取り寄せを再開するまでの間(飛び飛びの読みが続く間は割り込まない)。
    private static let idleGap: TimeInterval = 0.02
    /// 一度に取り寄せる並びの上限(前景)。
    private static let maxForegroundRun = 16 << 20

    /// 裏の取り寄せを続ける、一時ファイルの置き場所の空きの下限(これを切ったら裏の取り寄せをやめる。前景の読みは続く)。
    private static let minimumFreeBytesForFill: UInt64 = 1 << 30

    /// 前景・裏それぞれがネットワークから取り寄せた回数(テスト・計測用)。
    private(set) var foregroundFetchCount = 0
    private(set) var backgroundFetchCount = 0

    init(url: URL, blockSize: Int = 64 << 10, readAhead: Int = 4 << 20, backgroundChunk: Int = 2 << 20,
         cacheDirectory: URL? = nil) throws {
        let fd = open(url.path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { throw RandomAccessSourceError.cannotOpen }
        var st = stat()
        // 負の大きさは開けない扱い(LocalFileSource と同じ。`UInt64(…)` で trap した)。
        guard fstat(fd, &st) == 0, st.st_size >= 0 else {
            close(fd)
            throw RandomAccessSourceError.cannotOpen
        }
        remoteFD = fd
        size = UInt64(st.st_size)
        self.blockSize = blockSize
        self.readAhead = readAhead
        self.backgroundChunk = max(blockSize, backgroundChunk)
        if let cacheDirectory {
            try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
            cacheURL = cacheDirectory.appendingPathComponent(UUID().uuidString + ".staged")
        } else {
            cacheURL = TemporaryFileStore.makeFileURL(extension: TemporaryFileStore.stagedFileExtension)
        }
        let blocks = Int((size + UInt64(blockSize) - 1) / UInt64(blockSize))
        present = Array(repeating: false, count: blocks)
    }

    deinit {
        if remoteFD >= 0 { close(remoteFD) }
        if cacheFD >= 0 {
            close(cacheFD)
            unlink(cacheURL.path)
        }
    }

    /// 手元の一時ファイル(無ければ作る)。`lock` を持って呼ぶ。
    private func cacheDescriptor() throws -> Int32 {
        if cacheFD >= 0 { return cacheFD }
        let fd = open(cacheURL.path, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw RandomAccessSourceError.cacheWriteFailed(errno) }
        // 大きさだけ先に決める(APFS ではスパースになり、書いたブロックの分しか場所を取らない)。
        ftruncate(fd, off_t(size))
        cacheFD = fd
        return fd
    }

    var isComplete: Bool {
        lock.lock(); defer { lock.unlock() }
        return presentCount == present.count
    }

    var fractionComplete: Double {
        lock.lock(); defer { lock.unlock() }
        return present.isEmpty ? 1 : Double(presentCount) / Double(present.count)
    }

    /// 取り寄せをやめる。以後、手元に無い部分の読みは失敗する(本を閉じた後など)。
    func stop() {
        lock.lock()
        stopped = true
        lock.broadcast()
        lock.unlock()
    }

    /// 残りを裏で取り寄せ始める(取りやめない頼み。テストと、手放すまで取り寄せ続けてよい利用者のため)。
    /// 本を開く経路は `StagedFillLease`(手放したら頼みも取り下げる)を使う。
    func startBackgroundFill() {
        beginBackgroundFill()
    }

    /// 裏の取り寄せを頼む(`endBackgroundFill` と対にする)。揃っている・空のファイルでは何もしない(待つスレッドを作らない ――
    /// 以前は 0 バイトのファイルで、最初の前景の読みを永久に待つスレッドがこの層ごと残った)。
    func beginBackgroundFill() {
        lock.lock()
        fillRequests += 1
        let starts = !backgroundRunning && !stopped && presentCount < present.count
        if starts { backgroundRunning = true }
        lock.unlock()
        guard starts else { return }
        let thread = Thread { [weak self] in
            // 1 回の取り寄せの間だけ強参照する(利用者が全員手放したら、次の区切りで止まる)。
            while let source = self, source.backgroundStep() {}
        }
        thread.name = "qooViewer.StagedFileSource"
        thread.qualityOfService = .utility
        thread.start()
    }

    /// 裏の取り寄せの頼みを取り下げる。頼みが無くなれば、裏は次の区切りで止まる(待っている間なら、すぐ)。
    func endBackgroundFill() {
        lock.lock()
        fillRequests = max(0, fillRequests - 1)
        lock.broadcast()
        lock.unlock()
    }

    // MARK: - 前景の読み

    func read(at offset: UInt64, count: Int) throws -> Data {
        guard count > 0, offset < size else { return Data() }
        let end = min(size, offset + UInt64(count))
        let firstBlock = block(containing: offset)
        let lastBlock = block(containing: end - 1)

        lock.lock()
        if stopped, !(firstBlock...lastBlock).allSatisfy({ present[$0] }) {
            lock.unlock()
            throw RandomAccessSourceError.stopped
        }
        var fetchLast = lastBlock
        if offset == lastForegroundEnd {
            sequentialRunBytes += Int(end - offset)
            sequentialWindow = min(readAhead, sequentialRunBytes)
            if sequentialWindow >= blockSize {
                fetchLast = min(present.count - 1, block(containing: end - 1 + UInt64(sequentialWindow)))
            }
        } else {
            sequentialRunBytes = Int(end - offset)
            sequentialWindow = 0
        }
        lastForegroundEnd = end
        lock.unlock()

        defer {
            lock.lock()
            hasForegroundRead = true
            lock.broadcast()
            lock.unlock()
        }
        do {
            try ensure(blocks: firstBlock...fetchLast, required: firstBlock...lastBlock, isForeground: true)
        } catch RandomAccessSourceError.cacheWriteFailed {
            // 手元へ書けなかった(空きが無いなど)。ネットワークから直接読んで返す(ページが読めなくならないように)。
            return try readRemoteDirectly(offset: offset, count: Int(end - offset))
        }
        lock.lock()
        let fd = cacheFD
        lock.unlock()
        // 揃ったブロックがあるなら一時ファイルはある(作ってから取り寄せる)。
        return try preadFully(fd: fd, offset: offset, count: Int(end - offset), size: size)
    }

    /// 手元へ置かずに、ネットワーク上のファイルから直接読む(一時ファイルへ書けなかったとき)。記述子が閉じるのは全部揃った
    /// ときだけで、そのときは手元へ書けているのでここへは来ない。
    private func readRemoteDirectly(offset: UInt64, count: Int) throws -> Data {
        lock.lock()
        let fd = remoteFD
        lock.unlock()
        guard fd >= 0 else { throw RandomAccessSourceError.stopped }
        return try preadFully(fd: fd, offset: offset, count: count, size: size)
    }

    private func block(containing offset: UInt64) -> Int {
        Int(offset / UInt64(blockSize))
    }

    /// `blocks` のうち無いものを取り寄せる。`required` の範囲は、他のスレッドが取り寄せ中なら終わるのを待つ。
    /// 先読みの部分(`blocks` のうち `required` の外)は、誰かが取り寄せ中なら待たない。
    private func ensure(blocks: ClosedRange<Int>, required: ClosedRange<Int>, isForeground: Bool) throws {
        let maxRun = max(1, (isForeground ? Self.maxForegroundRun : backgroundChunk) / blockSize)
        while true {
            lock.lock()
            if stopped {
                let missing = required.contains { !present[$0] }
                lock.unlock()
                if missing { throw RandomAccessSourceError.stopped }
                return
            }
            // 自分が取りに行く並び(無く、誰も取りに行っていないブロック)を先頭から 1 つ。
            var run: ClosedRange<Int>?
            var index = blocks.lowerBound
            while index <= blocks.upperBound {
                if !present[index] && !fetching.contains(index) {
                    var last = index
                    while last + 1 <= blocks.upperBound, last + 1 - index < maxRun,
                          !present[last + 1], !fetching.contains(last + 1) {
                        last += 1
                    }
                    run = index...last
                    break
                }
                index += 1
            }
            if let run {
                for b in run { fetching.insert(b) }
                if isForeground { foregroundFetching += 1 }
                lock.unlock()
                var fetchError: Error?
                do {
                    try fetch(run)
                } catch {
                    fetchError = error
                }
                lock.lock()
                for b in run { fetching.remove(b) }
                if isForeground {
                    foregroundFetching -= 1
                    lastForegroundFetchEnd = Date()
                    foregroundFetchCount += 1
                } else {
                    backgroundFetchCount += 1
                }
                if fetchError == nil {
                    for b in run where !present[b] {
                        present[b] = true
                        presentCount += 1
                    }
                    closeRemoteIfComplete()
                }
                lock.broadcast()
                lock.unlock()
                if let fetchError { throw fetchError }
                continue
            }
            // 取りに行くものは無い。必要な範囲が揃うまで(他のスレッドの取り寄せを)待つ。
            if !required.contains(where: { !present[$0] }) {
                lock.unlock()
                return
            }
            if isForeground { foregroundWaiting += 1 }
            lock.wait()
            if isForeground {
                foregroundWaiting -= 1
                lastForegroundFetchEnd = Date()
            }
            lock.unlock()
        }
    }

    /// 全部揃ったら、ネットワーク上のファイルの記述子を閉じる(`lock` を持って呼ぶ)。
    private func closeRemoteIfComplete() {
        guard presentCount == present.count, remoteFD >= 0 else { return }
        close(remoteFD)
        remoteFD = -1
    }

    private func fetch(_ run: ClosedRange<Int>) throws {
        let start = UInt64(run.lowerBound) * UInt64(blockSize)
        let length = Int(min(size - start, UInt64(run.count) * UInt64(blockSize)))
        lock.lock()
        let fd = remoteFD
        let cfd: Int32
        do {
            cfd = try cacheDescriptor()
        } catch {
            lock.unlock()
            throw error
        }
        lock.unlock()
        // 取り寄せ中のブロックがある間は全部揃わないので、ここで記述子が閉じられることは無い。
        guard fd >= 0 else { throw RandomAccessSourceError.stopped }
        let data = try preadFully(fd: fd, offset: start, count: length, size: size)
        // 読んでいる間にファイルが短くなった(サーバ側で書き換えられた)。中途半端なブロックを手元に置かない。
        guard data.count == length else { throw RandomAccessSourceError.readFailed(EIO) }
        try data.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return }
            var done = 0
            while done < length {
                let n = pwrite(cfd, base + done, length - done, off_t(start) + off_t(done))
                if n < 0 {
                    if errno == EINTR { continue }
                    throw RandomAccessSourceError.cacheWriteFailed(errno)
                }
                done += n
            }
        }
    }

    // MARK: - 裏の取り寄せ

    /// 裏の取り寄せを 1 回ぶん進める。続けるなら true。
    private func backgroundStep() -> Bool {
        lock.lock()
        while !stopped && fillRequests > 0 {
            if !hasForegroundRead {
                lock.wait()
                continue
            }
            // 前景が順に流れている間は、その先を取りに行く(伸長と転送を重ねる)。
            if sequentialWindow >= readAhead { break }
            // 飛び飛びの読みの間は譲る。
            if foregroundFetching > 0 || foregroundWaiting > 0 {
                lock.wait()
                continue
            }
            let quiet = Date().timeIntervalSince(lastForegroundFetchEnd)
            if quiet >= Self.idleGap { break }
            _ = lock.wait(until: Date().addingTimeInterval(Self.idleGap - quiet))
        }
        if stopped || fillRequests == 0 || presentCount == present.count || !Self.hasFreeSpaceForFill(cacheURL) {
            // 止まる(また頼まれたら beginBackgroundFill がスレッドを作り直す)。
            backgroundRunning = false
            lock.unlock()
            return false
        }
        // 前景が最後に読んだ位置の先から、最初の「無く、取り寄せ中でもない」ブロック。
        let cursor = lastForegroundEnd < size ? block(containing: lastForegroundEnd) : 0
        var start: Int?
        for k in 0..<present.count {
            let b = (cursor + k) % present.count
            if !present[b] && !fetching.contains(b) {
                start = b
                break
            }
        }
        guard let start else {
            // 残りは他のスレッドが取り寄せ中。終わるのを待つ。
            lock.wait()
            lock.unlock()
            return true
        }
        let blocksPerChunk = max(1, backgroundChunk / blockSize)
        var end = start
        while end + 1 < present.count, end + 1 - start < blocksPerChunk, !present[end + 1], !fetching.contains(end + 1) {
            end += 1
        }
        lock.unlock()
        do {
            try ensure(blocks: start...end, required: start...start, isForeground: false)
        } catch {
            // 読めなかった(切断など)・手元へ書けなかった。裏の取り寄せはやめる(前景の読みは、それぞれの読みで失敗を受け取る)。
            lock.lock()
            backgroundRunning = false
            lock.unlock()
            return false
        }
        return true
    }

    /// 一時ファイルの置き場所に、裏の取り寄せを続けてよいだけの空きがあるか(`statfs` 1 回。分からなければ「ある」)。
    /// 2 つの値の大きい方(表 2 の 12)にしないのは、2 MB ごとに錠の中で呼ぶため(大きい方の問い合わせは 1 回 約 15 ms で、その間
    /// 前景の読みを待たせる。statfs は 0.0025 ms ―― 2026-12-18 の実測、依頼者の判断「A」)。
    private static func hasFreeSpaceForFill(_ cacheURL: URL) -> Bool {
        var fs = statfs()
        guard statfs(cacheURL.deletingLastPathComponent().path, &fs) == 0 else { return true }
        return UInt64(fs.f_bavail) * UInt64(fs.f_bsize) >= minimumFreeBytesForFill
    }
}

/// ネットワーク上の同じファイルを読む reader どうしで、1 つの `StagedFileSource` を共有する登録簿。
///
/// 1 冊を開くあいだに、BookLoader・PageLoader・サイドパネル下段・ComicInfo の取り込みは、それぞれ自分で書庫を開く。
/// 出所を共有すれば、誰かが一度取り寄せたブロック(一覧の索引など)は全員が手元から読める。
///
/// 最後の利用者が手放しても、`gracePeriod` の間は残す ―― BookLoader が読み終えて reader を手放した直後に PageLoader が
/// 開く、の間で写しを捨てないため。猶予を過ぎたら登録簿は手放し、利用者がいなければそこで一時ファイルが消える。
///
/// **猶予で残すのは直近の `maxHeld` 本だけ**。読み込み層は 1 本につきファイル記述子を 2 つ(ネットワーク上のファイルと
/// 手元の一時ファイル)持つので、ネットワーク上のフォルダを開いて一覧の絵を作るだけで、本の数 × 2 の記述子が猶予の間
/// 残り、ほかの書庫が開けなくなる(記述子の上限。テストを並べて走らせたとき、ほかのテストの書庫の読みがときどき
/// 失敗して見つかった、2026-09-25)。1 冊を開くあいだの受け渡しに要るのは数本なので、それより古いものは手放す。
///
/// 鍵はパス・大きさ・更新日時・ファイル番号(`FileStatKey`)。中身が差し替わった(大きさか更新日時が変わった)ファイルは
/// 別の鍵になり、古い写しは使われない。
nonisolated final class StagedFileRegistry: @unchecked Sendable {
    static let shared = StagedFileRegistry()

    let gracePeriod: TimeInterval

    private let lock = NSLock()
    private final class WeakSource {
        weak var source: StagedFileSource?
        init(_ source: StagedFileSource) { self.source = source }
    }
    private var live: [String: WeakSource] = [:]
    /// 猶予の間だけ持つ強参照と、その期限。
    private var holds: [String: (source: StagedFileSource, expiry: Date)] = [:]
    private var sweepTimer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "qooViewer.StagedFileRegistry")

    /// 猶予で残す(利用者のいない)読み込み層の本数の上限。
    let maxHeld: Int

    init(gracePeriod: TimeInterval = 30, maxHeld: Int = 4) {
        self.gracePeriod = gracePeriod
        self.maxHeld = maxHeld
    }

    /// ファイルの同一性の鍵。取れなければ nil(呼び出し側は読み込み層を使わずに開く)。
    /// 窓口の中の読み込み層なので、取っ手を通さずにここで stat する(同定の `ItemFacts` は窓口の上の層 ―― 下から上を呼ばない)。
    static func key(for url: URL) -> String? {
        var status = stat()
        guard stat(url.path, &status) == 0 else { return nil }
        return "\(url.path)|\(status.st_dev)|\(status.st_ino)|\(status.st_size)|\(status.st_mtimespec.tv_sec).\(status.st_mtimespec.tv_nsec)"
    }

    /// `url` の読み込み層(あれば共有、無ければ作る)。裏の取り寄せは頼まない(`StagedFillLease` が頼む)。
    ///
    /// **ネットワーク上のファイルを開く(`open`・`fstat`)のはロックの外で**(2026-09-27 の監査)。応答しない共有のファイルを
    /// 開くと SMB の時間切れ(約 30 秒)まで戻らないので、ロックを持ったままだと、ほかの(健全な共有の)本を開くすべての読みが
    /// その後ろで待たされた。同じファイルを 2 つのスレッドが同時に開いたら、先に登録したほうを使い、後のものは捨てる。
    func source(for url: URL) throws -> StagedFileSource {
        guard let key = Self.key(for: url) else { throw RandomAccessSourceError.cannotOpen }
        lock.lock()
        let existing = live[key]?.source
        lock.unlock()
        let opened = try existing ?? StagedFileSource(url: url)
        let source: StagedFileSource
        lock.lock()
        if let registered = live[key]?.source {
            source = registered
        } else {
            source = opened
            live[key] = WeakSource(source)
        }
        holds[key] = (source, Date().addingTimeInterval(gracePeriod))
        // 上限を超えたら、期限の早い(=古い)ものから手放す。今渡すものは呼び出し側が持つので消えない。
        var released: [StagedFileSource] = []
        while holds.count > maxHeld, let oldest = holds.min(by: { $0.value.expiry < $1.value.expiry }) {
            released.append(oldest.value.source)
            holds[oldest.key] = nil
        }
        scheduleSweepIfNeeded()
        lock.unlock()
        released.removeAll()  // 強参照はロックの外で手放す
        return source
    }

    /// 今この登録簿が知っている(生きている)読み込み層の数(テスト用)。
    var liveCount: Int {
        lock.lock(); defer { lock.unlock() }
        return live.values.filter { $0.source != nil }.count
    }

    /// `mountPoint` の上のファイルの猶予を今すぐ切る(ファイルブラウザのツリーのアンマウントの前。2026-10-25 のレビュー ――
    /// 本を閉じた直後は、ここが猶予の間その書庫の記述子を持っているので、アンマウントが「使用中」で失敗した)。使っている
    /// 読み手がいるもの(開いている本)は、読み手が持つので残る。
    func releaseHolds(onVolume mountPoint: String) {
        let prefix = mountPoint.hasSuffix("/") ? mountPoint : mountPoint + "/"
        lock.lock()
        var released: [StagedFileSource] = []
        for (key, hold) in holds {
            let path = key.split(separator: "|", maxSplits: 1).first.map(String.init) ?? ""
            if path.hasPrefix(prefix) {
                released.append(hold.source)
                holds[key] = nil
            }
        }
        live = live.filter { $0.value.source != nil || holds[$0.key] != nil }
        lock.unlock()
        // 強参照はロックの外で手放す(ここで記述子が閉じる)。
        released.removeAll()
    }

    /// 猶予を今すぐ切る(テスト用)。
    func expireAllHolds() {
        lock.lock()
        holds.removeAll()
        live = live.filter { $0.value.source != nil }
        lock.unlock()
    }

    /// `lock` を持って呼ぶ。
    private func scheduleSweepIfNeeded() {
        guard sweepTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + gracePeriod, repeating: gracePeriod / 2)
        timer.setEventHandler { [weak self] in self?.sweep() }
        sweepTimer = timer
        timer.resume()
    }

    private func sweep() {
        lock.lock()
        let now = Date()
        var released: [StagedFileSource] = []
        for (key, hold) in holds where hold.expiry <= now {
            released.append(hold.source)
            holds[key] = nil
        }
        live = live.filter { $0.value.source != nil || holds[$0.key] != nil }
        if holds.isEmpty {
            sweepTimer?.cancel()
            sweepTimer = nil
        }
        lock.unlock()
        // 強参照はここで手放す(利用者がいなければ、ここで一時ファイルが消える)。ロックの外で。
        released.removeAll()
    }
}

/// 裏の取り寄せの頼み 1 つ(2026-09-27 の監査)。**持っている間だけ**、読み込み層が残りを裏で取り寄せる。
///
/// 本をめくる画面(ビューア・ブックマークとレイアウトの編集)の reader が、読み込み層の代わりにこれを出所として持つ。reader が
/// 解放されれば頼みも取り下げられ、裏の取り寄せは次の区切りで止まる(登録簿の猶予で読み込み層そのものが残っていても)。
/// 読みはそのまま読み込み層へ回す。
nonisolated final class StagedFillLease: RandomAccessSource, @unchecked Sendable {
    let source: StagedFileSource

    init(_ source: StagedFileSource) {
        self.source = source
        source.beginBackgroundFill()
    }

    deinit { source.endBackgroundFill() }

    var size: UInt64 { source.size }

    func read(at offset: UInt64, count: Int) throws -> Data {
        try source.read(at: offset, count: count)
    }
}
