import Foundation

/// アプリの置き場に持つディスクキャッシュ(ページのサムネイル・ファイルブラウザの絵・ページ一覧)の、設定と刈り込みの帳簿
/// (2026-12-18。docs/plans/duplicate-implementations-audit-2026-12-18.md の B5)。3 つのキャッシュが同じ規則をそれぞれ写して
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
        min(max(maxTotalBytes / 20, 1024 * 1024), 16 * 1024 * 1024)
    }

    /// キャッシュのファイル名(中身を表す文字列の SHA256 の 16 進)。パス・ボリュームの識別子はそのままではファイル名にできない
    /// (区切り文字・長さ・大文字小文字の扱い)。
    /// - Parameter sharded: 1 つのディレクトリにファイルが集中しないよう、先頭 2 文字のサブディレクトリの下に置く。
    static func entryName(hashing text: String, extension ext: String, sharded: Bool) -> String {
        let name = SHA256Hex.of(text) + "." + ext
        return sharded ? "\(name.prefix(2))/\(name)" : name
    }
}

/// ディスクキャッシュの置き場に対する、FileSystem の上で行う後始末(作る・刈り込む・合計・全削除)。ページのサムネイル・
/// ファイルブラウザの絵・ページ一覧の 3 つのキャッシュが同じ処理をそれぞれ写していたものをまとめた(2026-12-18。
/// docs/plans/duplicate-implementations-audit-2026-12-18.md の E4)。どれも actor の外(FileSystem の決まった実行先)で走る ――
/// actor の上で走らせると、走査・削除のあいだ他の本・他のウインドウの読み出しがすべて待たされる。
nonisolated struct DiskCacheFolder: Sendable {
    let folder: DocumentFolder
    /// 直下だけを数える・刈り込む(ページ一覧のキャッシュ)。
    var directChildrenOnly = false
    /// 全削除の後に空の置き場を作り直す(書き込みが親のフォルダを作らないキャッシュ。リソースモニタの行も「—」ではなく 0 になる)。
    var recreatesAfterRemovingAll = false

    /// 置き場のフォルダを、ここで頼んでメインの外で作る(待たない)。2026-12-17 までは起動の途中のメイン(`AppStores.Dependencies.live` が
    /// 最初に `BookDiskCaches.shared` に触る所)で作っていた(docs/plans/fs-commonization-plan-2026-12-17.md の表 2 の 6)。
    static func creating(_ folder: DocumentFolder?) -> DocumentFolder? {
        guard let folder else { return nil }
        FileSystem.submit(urgency: .soon) { access in try? folder.create(using: access) }
        return folder
    }

    /// 設定が変わった後の後始末(`DiskCacheBudget.configure` の答え)。完了は待たない(呼び出し元は環境設定のトグルで、待たせる意味が
    /// 無い)。OFF で消した後に空のフォルダを作り直さないのは、使われない殻だけが ~/Library/Caches に残り続けるのを避けるため。
    func follow(_ followUp: DiskCacheBudget.FollowUp) {
        switch followUp {
        case .nothing: return
        case .removeAll: Task { await FileSystem.run(urgency: .soon) { access in folder.removeAll(using: access) } }
        case .trim(let limit): Task { await trim(toFit: limit) }
        }
    }

    /// 上限に収まるよう刈り込む(書き足した後の点検 `DiskCacheBudget.claimTrim` の答え)。
    func trim(toFit limit: Int) async {
        await FileSystem.run(urgency: .soon) { access in
            folder.trim(toFit: limit, recursive: !directChildrenOnly, using: access)
        }
    }

    /// ディスクの上で確保されている量(刈り込みと同じ数え方)。
    func totalBytes() async -> Int {
        await FileSystem.run(urgency: .soon) { access in folder.totalBytes(recursive: !directChildrenOnly, using: access) }
    }

    /// 丸ごと消す。終わってから戻る(呼び出し側が使用量を測り直す)。
    func removeAll() async {
        await FileSystem.run(urgency: .soon) { access in
            folder.removeAll(using: access)
            if recreatesAfterRemovingAll { try? folder.create(using: access) }
        }
    }
}
