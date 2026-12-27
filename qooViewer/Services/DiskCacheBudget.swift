import Foundation

/// アプリの置き場に持つディスクキャッシュ(ページのサムネイル・ファイルブラウザの絵・ページ一覧)の、設定と刈り込みの帳簿
/// (2026-12-18。.claude/plans/duplicate-implementations-audit-2026-12-18.md の B5)。3 つのキャッシュが同じ規則をそれぞれ写して
/// いたものをまとめた。キャッシュ(actor)はこれを 1 つ持ち、何をするか(消す・刈り込む)はここが決め、ファイルに触るのは
/// キャッシュが FileSystem の上で行う(読み書きを actor の上で行わないため ―― ThumbnailDiskCache.folder のコメント)。
///
/// 規則:
/// - `configure` が届くまでは無効(起動直後、設定を読む前に書き始めない)。
/// - OFF になったらその場で消す。有効化された・上限が下がったときは、書き込みを待たずに刈り込む。起動後の最初の 1 回は、値が
///   変わっていなくても後始末を走らせる(以前の版が黙って作った数百 MB を残さないため ―― ThumbnailDiskCache の報告)。
/// - 古い世代の `configure` は捨てる(AppPreferences は didSet のたびに独立した Task で送ってくるので、到着順が保証されない)。
/// - 書き込みのたびには刈り込まない(点検はディレクトリの全走査)。起動後の最初の書き込みと、そこから `trimThreshold` 書き足した
///   ときだけ点検する。
nonisolated struct DiskCacheBudget: Sendable {
    struct Configuration: Sendable, Equatable {
        var isEnabled: Bool
        var maxTotalBytes: Int
    }

    /// 設定を受けたあとにキャッシュがすること。
    enum FollowUp: Equatable {
        case nothing
        case removeAll
        case trim(toFit: Int)
    }

    private(set) var configuration: Configuration
    private var hasConfigured: Bool
    private var lastConfigurationGeneration: UInt64 = 0
    /// 起動後に一度でも容量の刈り込みを行ったか。
    private var hasTrimmed = false
    /// 前回の刈り込み以降に書き込んだバイト数。
    private var bytesWrittenSinceTrim = 0

    /// - Parameter configured: 設定を受け取り済みとして始める(テストの置き場・設定の無いページ一覧のキャッシュ)。
    init(_ configuration: Configuration, configured: Bool = false) {
        self.configuration = configuration
        hasConfigured = configured
    }

    var isEnabled: Bool { configuration.isEnabled }

    /// 環境設定「キャッシュ」の内容を受け取る。
    /// - Parameter generation: 呼び出し側が単調増加させる世代番号。これより新しい設定を既に受け取っていれば無視する。
    mutating func configure(isEnabled: Bool, maxTotalBytes: Int, generation: UInt64) -> FollowUp {
        guard generation > lastConfigurationGeneration else { return .nothing }
        lastConfigurationGeneration = generation
        let previous = configuration
        let isFirst = !hasConfigured
        hasConfigured = true
        configuration = Configuration(isEnabled: isEnabled, maxTotalBytes: maxTotalBytes)
        guard isFirst || previous != configuration else { return .nothing }
        guard isEnabled else {
            didRemoveAll()
            return .removeAll
        }
        guard isFirst || !previous.isEnabled || maxTotalBytes < previous.maxTotalBytes else { return .nothing }
        // ここで点検したぶんを「起動後の1回目」として数える(直後の書き込みで全走査がもう一度走らないように)。
        hasTrimmed = true
        bytesWrittenSinceTrim = 0
        return .trim(toFit: maxTotalBytes)
    }

    /// 書いたあと、いま容量の点検を行ってよければ、そのときの上限を返す(不要なら nil)。走査はキャッシュが actor の外で行う。
    mutating func claimTrim(afterWriting bytes: Int) -> Int? {
        guard configuration.isEnabled else { return nil }
        bytesWrittenSinceTrim += bytes
        guard !hasTrimmed || bytesWrittenSinceTrim >= Self.trimThreshold(for: configuration.maxTotalBytes) else { return nil }
        hasTrimmed = true
        bytesWrittenSinceTrim = 0
        return configuration.maxTotalBytes
    }

    /// 丸ごと消したあと(次の書き込みで点検し直す)。
    mutating func didRemoveAll() {
        hasTrimmed = false
        bytesWrittenSinceTrim = 0
    }

    /// 前回の点検からこれだけ書き足したら、もう一度点検する。
    ///
    /// 上限の5%を目安にしつつ、上下に歯止めを置いてある。上限が小さいときに全走査が
    /// 頻発しないよう最低1MB、上限が大きいときに上限からの超過が広がりすぎないよう最大16MB。
    /// 実際の使用量は「上限の8割(刈り込みの目標値)〜上限 + この値」の範囲に収まる。
    /// ページ一覧のキャッシュは 2026-12-18 まで自前の「上限の 1 割」で点検していた(上限 50MB で 5MB → 2.5MB)。
    ///
    /// リソースモニタの異常判定(ResourceAnomalyDetector)が「上限を超えている」の境目をここと同じ式で引く
    /// (刈り込みの余裕ぶんを誤報にしない)。
    static func trimThreshold(for maxTotalBytes: Int) -> Int {
        (1024 * 1024...16 * 1024 * 1024).clamping(maxTotalBytes / 20)
    }

    /// キャッシュのファイル名(中身を表す文字列の SHA256 の 16 進)。パス・ボリュームの識別子はそのままではファイル名にできない
    /// (区切り文字・長さ・大文字小文字の扱い)。
    /// - Parameter sharded: 1 つのディレクトリにファイルが集中しないよう、先頭 2 文字のサブディレクトリの下に置く。
    static func entryName(hashing text: String, extension ext: String, sharded: Bool) -> String {
        let name = SHA256Hex.of(text) + "." + ext
        return sharded ? "\(name.prefix(2))/\(name)" : name
    }
}

/// ページのサムネイル・ファイルブラウザの絵・ページ一覧の 3 つのディスクキャッシュが共有する、設定と後始末(作る・刈り込む・合計・全削除)。
///
/// 実際に actor の隔離が要るのは帳簿(`budget`)だけなので、読み書きの本体と後始末はどれも actor の**外**(FileSystem の決まった実行先)で
/// 行う ―― actor の上で走らせると、書き込み・走査・削除のあいだ他の本・他のウインドウの読み出しがすべて待たされる。
nonisolated protocol DiskCache: Actor {
    /// 置き場(文書の窓口。段 10)。`nil`(Caches が取れなかった)ならこのキャッシュは「常にミスする」だけの無害な存在になる。
    nonisolated var folder: DocumentFolder? { get }
    var budget: DiskCacheBudget { get set }
    /// 置き場の直下だけに置き、書き込みが親のフォルダを作らない(ページ一覧)。数える・刈り込むのも直下だけにし、全削除の後は空の置き場を
    /// 作り直す(リソースモニタの行も「—」ではなく 0 になる)。ほかのキャッシュで作り直さないのは、使われない殻だけが ~/Library/Caches に
    /// 残り続けるのを避けるため。
    nonisolated static var isFlat: Bool { get }
}

nonisolated extension DiskCache {
    static var isFlat: Bool { false }

    /// 置き場のフォルダを、ここで頼んでメインの外で作る(待たない)。2026-12-17 までは起動の途中のメイン(`AppStores.Dependencies.live` が
    /// 最初に `BookDiskCaches.shared` に触る所)で作っていた(.claude/plans/fs-commonization-plan-2026-12-17.md の表 2 の 6)。
    static func creating(_ folder: DocumentFolder?) -> DocumentFolder? {
        guard let folder else { return nil }
        FileSystem.submit(urgency: .soon) { access in try? folder.create(using: access) }
        return folder
    }

    /// 1 件を書いて、容量を点検する。書き込み途中のファイルを読み手に見せない(窓口の `write` は原子的)。
    @concurrent func store(_ data: Data, as name: String, recording: Recording) async {
        guard let folder else { return }
        let written = await FileSystem.run(urgency: .soon) { access in (try? folder.write(data, as: name, recording: recording, using: access)) != nil }
        guard written else { return }
        // 書いている間に OFF になった(その場で消した後に書いた)なら、書いたものも消す(2026-09-14 の 2 回目の監査。以前は OFF にした
        // 瞬間に走っていた書き込みが、空にしたはずのキャッシュに残った)。
        guard await isEnabled else {
            await FileSystem.run(urgency: .soon) { access in folder.remove(name, using: access) }
            return
        }
        await trimIfNeeded(afterWriting: data.count)
    }

    /// 書き足した後の容量の点検。毎回走らせるほどの頻度は不要(点検自体がディレクトリ全走査になる)なので、起動後の 1 回目と、そこから
    /// 一定量を書き足したときだけ走らせる。
    @concurrent func trimIfNeeded(afterWriting bytes: Int) async {
        guard let folder, let limit = await claimTrim(afterWriting: bytes) else { return }
        await Self.trim(folder, toFit: limit)
    }

    private static func trim(_ folder: DocumentFolder, toFit limit: Int) async {
        await FileSystem.run(urgency: .soon) { access in folder.trim(toFit: limit, recursive: !isFlat, using: access) }
    }

    /// いまディスクの上で確保されている量(刈り込みと同じ数え方)。環境設定「キャッシュ」が、「どれだけ溜まっているのか」を実際の数字で
    /// 見せるために使う(サムネイルのキャッシュを作り直した発端が「気づかないうちに数百MB」だったので、見えること自体に意味がある)。
    @concurrent func totalBytes() async -> Int {
        guard let folder else { return 0 }
        return await FileSystem.run(urgency: .soon) { access in folder.totalBytes(recursive: !Self.isFlat, using: access) }
    }
}

extension DiskCache {
    /// 設定でONかどうか。読み書きの入口が最初に見る値。
    var isEnabled: Bool { budget.isEnabled }

    private func claimTrim(afterWriting bytes: Int) -> Int? {
        budget.claimTrim(afterWriting: bytes)
    }

    /// 環境設定「キャッシュ」の内容を受け取る。AppPreferencesが、起動時に一度と、
    /// ユーザーがトグル/スライダーを動かすたびに呼ぶ。後始末の完了は待たない(呼び出し元を待たせる意味が無い)。
    ///
    /// ■ OFFにされたら「速やかに」消す
    /// これは単に書き込みを止めるだけでは足りない。この設定を入れる前のqooViewerは
    /// 黙ってページのサムネイルのキャッシュを作り続けていたので、**この版を初めて起動した時点で既に数百MBが
    /// 溜まっている**ユーザーがいる(まさにこの機能の発端になった報告)。そちらの既定はOFFなので、
    /// 起動直後にここへOFFが届き、そのぶんが自動的に片付く。
    ///
    /// ■ 上限を下げたときもその場で刈り込む
    /// 「次にサムネイルを1枚書いたら効く」では、設定した本人には効いていないように見える。
    /// 有効化された瞬間と、上限が下がった瞬間には、書き込みを待たずに点検する。
    ///
    /// - Parameter generation: 呼び出し側が単調増加させる世代番号。これより新しい設定を
    ///   既に受け取っていれば、この呼び出しは無視する(DiskCacheBudget のコメント参照)。
    func configure(isEnabled: Bool, maxTotalBytes: Int, generation: UInt64) {
        // 予算(有効か・上限・世代)は置き場所が無くても受け取る。
        let followUp = budget.configure(isEnabled: isEnabled, maxTotalBytes: maxTotalBytes, generation: generation)
        guard let folder else { return }
        switch followUp {
        case .nothing: return
        case .removeAll: Task { await FileSystem.run(urgency: .soon) { access in folder.removeAll(using: access) } }
        case .trim(let limit): Task { await Self.trim(folder, toFit: limit) }
        }
    }

    /// 丸ごと捨てる(環境設定の「キャッシュ」画面と「リセット」画面から使う)。削除が終わってから戻る(呼び出し側が使用量を
    /// 測り直すため)。上限は2000MBまで設定でき、数秒かかりうるが、`await`で待つあいだはactorが解放されるので、他の読み書きは通る。
    func removeAll() async {
        if let folder {
            await FileSystem.run(urgency: .soon) { access in
                folder.removeAll(using: access)
                if Self.isFlat { try? folder.create(using: access) }
            }
        }
        budget.didRemoveAll()
    }
}
