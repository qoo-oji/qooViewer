import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// **コレクション表紙の元画像**の保管庫。
/// `~/Library/Application Support/<bundle id>/CollectionCoverSources/<uuid>.jpg`
///
/// ■ CollectionCoverStoreとの違い
/// あちら(`CollectionCovers/<itemID>.jpg`)は**表示のために焼いた派生物**で、コレクションの
/// アイテム1件につき1枚、いつでも作り直せる前提の絵。こちらは**作り直しの元になる絵**で、
/// 本1冊につき1枚、利用者が「この画像を表紙にする」と指定したときにだけ増える。
///
/// ■ なぜ元画像をアプリの中へ複製するのか(2026-09-11)
/// 以前は利用者が選んだ画像をセキュリティスコープ付きブックマークで参照するだけだった。
/// 表示用の派生物はアプリの中にあるので、**元ファイルが消えても棚は何も変わらない** ――
/// 一方でEPUB/CBZの書き出しは毎回元ファイルを読み直すため、そちらだけが黙って既定へ戻る。
/// 実測(2026-09-11)では、外部ファイルを指定していた131冊すべてで元ファイルが失われていた
/// (置き場所は全件`~/Downloads`で、しかも`表紙.webp`のような使い回しの名前だった)。
/// 「これから消す場所に置いた画像を指定する」という自然な操作が、そのまま壊れる操作に
/// なっていたことになる。複製してしまえば、元をどう扱われても表紙は壊れない。
///
/// ■ Cachesではない
/// CollectionCoverStoreと同じ理由(あちらの型コメント参照)。消えると作り直せない
/// ―― 利用者が元ファイルを捨てていれば、この複製がその絵の最後の1枚になる。
///
/// ■ 保存するときに正規化する
/// 受け取った画像はそのままではなく、**復号してから長辺`maxPixelSize`までのJPEGへ焼き直して**
/// 保存する(`store(imageAt:)`)。理由は3つ:
/// - 表紙は最大でも768px(CollectionCoverStore.maxPixelSize)でしか使わないので、原寸を抱える
///   意味が無い。利用者が数十MBのTIFFを指定してもディスクは膨らまない
/// - 形式がJPEGに揃うので、読む側(CoverImageResolver)がImage I/Oの対応形式を気にしなくてよい
/// - 復号を1回通すので、**画像として読めないファイル・細工されたファイルはここで落ちる**。
///   ディスクへ届くのは常にこのアプリ自身がエンコードしたバイト列になる
/// 唯一の例外が`storeCopy(of:)`(下記)で、こちらは既にこのアプリが焼いたJPEGを引き取る移行
/// 専用の入り口。
///
/// nonisolated: 復号とファイルI/Oをメインアクターの外(CollectionCoverExtractorの抽出タスク、
/// LayoutStoreからの書き込み)から呼ぶため。
nonisolated struct CollectionCoverSourceStore: Sendable {
    /// 保存する元画像の最大辺。表示に使うのは768px(CollectionCoverStore.maxPixelSize)なので、
    /// その2倍を上限にしておく ―― 将来表示側の上限を上げても、既にある表紙を作り直さずに
    /// 済ませられるだけの余裕を持たせつつ、原寸を抱え込まない。
    static let maxPixelSize: CGFloat = 1536
    static let jpegQuality: CGFloat = 0.85

    /// 置き場(文書の窓口。段 10)。
    let folder: DocumentFolder

    /// - Parameter folder: nilなら実際のアプリの置き場(`DocumentFolder.collectionCoverSources`。ここではフォルダを作らない ――
    ///   最初の書き込み時に作る)。**テストは必ず使い捨ての置き場を渡すこと**
    ///   (既定のままだと利用者の表紙の元画像を触ってしまう。CollectionCoverStore.initと同じ)。
    ///   静的な差し替え口ではなくインスタンスにしてあるのは、テストが並列に走るため ――
    ///   グローバルな1個を書き換える形だと、同時に走るテスト同士で保存先を奪い合う。
    init(folder: DocumentFolder? = nil) {
        self.folder = folder ?? .collectionCoverSources
    }

    /// 保存済みファイル名から文書を求める(置き場の外の機能へ渡す参照)。
    ///
    /// **ファイル名は必ずここを通して組み立てる。** 保存名はこのアプリが振るUUIDなので普段は
    /// 問題にならないが、DBの値をそのまま名前として使う形にはしない ―― 将来zipから表紙を
    /// 読み込む機能を足したときに、外から来た名前がここへ流れ込む余地を作らないため
    /// (パス区切り・`..`・空文字を弾き、保管庫の直下の外を指せないようにする)。
    func document(forFileName fileName: String) -> DocumentRef? {
        guard Self.isValidFileName(fileName) else { return nil }
        return DocumentRef(folder: folder, name: fileName)
    }

    private static func isValidFileName(_ fileName: String) -> Bool {
        guard !fileName.isEmpty, fileName.count <= 255 else { return false }
        guard fileName != ".", fileName != ".." else { return false }
        guard !fileName.contains("/"), !fileName.contains("\0") else { return false }
        // 制御文字を含む名前は受け付けない。
        return !fileName.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
    }

    // MARK: - 書き込み

    enum StoreError: Error {
        /// 画像として読めなかった(形式が違う・壊れている・大きすぎる)。
        case notAnImage
        case encodeFailed
    }

    /// 利用者が指定した画像を保管庫へ取り込み、保存名を返す。
    ///
    /// **メインアクターの外で走らせる。** 復号と再エンコードは画像の大きさに比例して時間が
    /// かかるので、数十MBのファイルを指定されるとメインが目に見えて止まる。
    ///
    /// **`@concurrent`が要る**: このプロジェクトはApproachable Concurrencyが有効で、
    /// `nonisolated async`は呼び出し側のアクター(ここではMainActor)を引き継いで走る
    /// (CollectionCoverStore.image(for:)に同じ落とし穴の記録がある)。
    ///
    /// 呼び出し側は、セキュリティスコープが要るURL(利用者が選んだファイル)については
    /// あらかじめ`startAccessingSecurityScopedResource()`を済ませておくこと。あの許可は
    /// プロセス全体に効くので、開いたままこの関数を待てばよい(LayoutStore.setShelfCoverImage)。
    ///
    /// ファイルを読むのは `FileSystem` の上で(2026-10-25 のハング・クラッシュの監査 A6-6)。画像は利用者が選んだ任意の場所(ネットワーク上も)
    /// にあり、協調スレッドの上で読むと応答しない共有で 1 本が塞がった。復号はここ(協調スレッド)で、保管庫への書き込みは FileSystem の上
    /// (段 10)。
    @concurrent func store(imageAt fileURL: URL) async throws -> String {
        // 写像しない(窓口の read。以前は `.mappedIfSafe` ―― 読んだ Data はすぐ保管庫へ書くので、写像は長く持たれない)。
        let data = try await FileSystem.run { access in try access.read(fileURL) }
        return try await store(imageData: data)
    }

    /// 上のデータ版。復号 → 長辺maxPixelSizeまで縮小 → JPEGで書き出す。
    ///
    /// `ImageDecoder.decode`を通すので、画素数の上限(デコード爆弾よけ)もそちらの判断に乗る。
    func store(imageData data: Data) async throws -> String {
        guard let image = ImageDecoder.decode(data, maxPixelSize: Self.maxPixelSize) else {
            throw StoreError.notAnImage
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output, UTType.jpeg.identifier as CFString, 1, nil
        ) else { throw StoreError.encodeFailed }
        CGImageDestinationAddImage(
            destination, image, [kCGImageDestinationLossyCompressionQuality: Self.jpegQuality] as CFDictionary
        )
        guard CGImageDestinationFinalize(destination) else { throw StoreError.encodeFailed }
        let encoded = output as Data
        return try await FileSystem.run { access in try write(encoded, fileExtension: "jpg", access: access) }
    }

    /// 外から持ち込まれた画像(zipから読み込んだコレクション表紙)を取り込む。
    ///
    /// **検査に通れば元のバイトのまま保存する**(ImageIntegrityCheckの型コメント参照)。
    /// 上限より大きいものと、終端を確かめられない形式だけを焼き直す。検査に落ちたものは
    /// 取り込まず、理由を返して呼び出し側が一覧に出す ―― 黙って焼き直して通すことはしない。
    ///
    /// `@concurrent`が要る理由は`store(imageAt:)`と同じ。
    @concurrent static func inspectAndStore(
        imported data: Data, into store: CollectionCoverSourceStore
    ) async -> Result<(fileName: String, wasReencoded: Bool), ImageIntegrityCheck.Reason> {
        switch ImageIntegrityCheck.inspect(data, maxPixelSize: maxPixelSize) {
        case .verbatim(let fileExtension):
            // 書き込みは FileSystem の上で(段 10)。
            guard let fileName = await FileSystem.run({ access in try? store.write(data, fileExtension: fileExtension, access: access) }) else {
                return .failure(.unreadable)
            }
            return .success((fileName, false))
        case .reencode(let reason):
            guard let fileName = try? await store.store(imageData: data) else { return .failure(reason) }
            return .success((fileName, true))
        case .rejected(let reason):
            return .failure(reason)
        }
    }

    /// **このアプリが焼いたJPEGをそのまま引き取る**移行専用の入り口
    /// (CollectionCoverExtractor.migrateShelfCoverSeparationIfNeeded)。
    ///
    /// 復号し直さないのは、移行元が`CollectionCovers/<itemID>.jpg` ―― 既に長辺768pxまで
    /// 縮めてこのアプリがエンコードしたJPEG ―― だから。ここで焼き直すとJPEGの世代がもう1つ
    /// 増えるだけで、得るものが何も無い。複製元が無ければ投げる。
    func storeCopy(of source: DocumentRef, access: borrowing FileAccess) throws -> String {
        guard let data = source.read(mapped: true, using: access) else { throw CocoaError(.fileReadNoSuchFile) }
        return try write(data, fileExtension: "jpg", access: access)
    }

    /// バイト列をそのまま保管庫へ書き、保存名を返す。**内部用** ―― 外から来たバイト列を
    /// この入り口へ直接流さないこと(必ず`inspectAndStore`を通す)。
    /// 呼んだスレッドで書く(呼ぶ側が FileSystem の中から呼ぶ)。
    fileprivate func write(_ data: Data, fileExtension: String, access: borrowing FileAccess) throws -> String {
        let fileName = UUID().uuidString + "." + fileExtension
        guard let document = document(forFileName: fileName) else { throw StoreError.encodeFailed }
        // 書き込み途中のファイルを表示側が読まないように(窓口の `write` は原子的。CollectionCoverStore.writeと同じ)。
        // 記録するかは呼ぶ側(LayoutStore.setShelfCoverImage・表紙の分離の移行)が行の書き込みと一緒に決め、`.discarded` なら
        // ここへ来ない。保管庫の画像は行から参照される部品なので、ここでは常に `.kept`(要求 Q38)。
        try folder.write(data, as: document.name, recording: .kept, using: access)
        return fileName
    }

    // MARK: - 削除

    /// 1件消す。行(BookLayoutSettings)から参照を外す側が、**外す前に**名前を控え、**外した行の保存が済んでから**呼ぶこと
    /// (`LayoutStore.removeShelfCoverImageAfterSaving`。2026-12-17 のレビュー ―― 保存より先に消すと、落ちた・保存に失敗したときに
    /// 行が消えた画像を指したまま残る)。消すのは FileSystem の上で、終わりは待たない(段 10 ―― 以前は呼んだスレッド、
    /// LayoutStore のメインで消していた)。名前は UUID なので、後から同じ名前で書かれることは無い。
    func remove(fileName: String?) {
        guard let fileName, let document = document(forFileName: fileName) else { return }
        FileSystem.submit(urgency: .soon) { access in document.folder.remove(document.name, using: access) }
    }

    /// どの行からも参照されていないファイルを掃除する。起動時に1回だけ呼ぶ
    /// (CollectionCoverStore.sweepOrphansと同じ理由 ―― 削除の経路を丁寧に書いても、
    /// アプリが落ちれば参照だけ消えることはある)。
    ///
    /// ■ すぐには消さず、`orphanRetention`のあいだ隔離しておく(2026-09-13)
    /// ここにあるのは**作り直せない絵**(利用者が選んだ画像の複製で、元ファイルはもう無いことが
    /// 多い)。以前は参照が無ければその場で消していたが、2026-09-11に**参照のほうが間違って
    /// 消えた**(古いqooViewerがストアを開き、表紙の列を削除した。StoreSchemaGuardの型コメント)
    /// ときに、この掃除が131枚の元画像をまとめて消した。DBの記録が正しいとは限らない以上、
    /// 「参照が無い」は「要らない」の証明にならない。
    ///
    /// 隔離先は保管庫の中の`.orphaned/`。消すのは隔離してから`orphanRetention`を過ぎたものだけ。
    /// **参照が戻っていれば隔離から戻す**(DBをバックアップから戻した・修復した、など)。
    ///
    /// - Parameter now: 隔離した時刻と経過の判定に使う(**テストのための口**)。
    /// 呼んだスレッドで走る(呼ぶ側が FileSystem の中から呼ぶ)。
    func sweepOrphans(keeping fileNames: Set<String>, now: Date = Date(), access: borrowing FileAccess) {
        let quarantine = folder.subfolder(Self.quarantineFolderName)
        func quarantined(_ name: String) -> String { "\(Self.quarantineFolderName)/\(name)" }

        // 1. 参照が戻っているものを隔離から戻す(同名のファイルが保管庫に無いときだけ)。
        for entry in quarantine.entries(using: access) where fileNames.contains(entry.name) {
            guard !folder.exists(entry.name, using: access) else { continue }
            try? folder.move(quarantined(entry.name), to: entry.name, using: access)
        }

        // 2. 参照の無いものを隔離する。隔離した時刻を更新時刻に刻む(期限はそこから数える)。
        for entry in folder.entries(using: access) where !fileNames.contains(entry.name) {
            guard !entry.isFolder else { continue }
            // **書いたばかりのファイルは触らない**(`recentFileGrace`のコメント)。
            if let modified = entry.modified, abs(now.timeIntervalSince(modified)) < Self.recentFileGrace {
                continue
            }
            folder.remove(quarantined(entry.name), using: access)
            guard (try? folder.move(entry.name, to: quarantined(entry.name), using: access)) != nil else { continue }
            // **刻めなかったら隔離から戻す**(監査で指摘 2026-09-13)。刻めないまま置くと、
            // すぐ下の3.が元の更新時刻で期限を判定し、30日より古い画像をこの場で消してしまう
            // ―― 隔離の猶予がこの画像にだけ効かない。戻しておけば次の起動でやり直せる。
            do {
                try folder.setModified(quarantined(entry.name), to: now, using: access)
            } catch {
                try? folder.move(quarantined(entry.name), to: entry.name, using: access)
            }
        }

        // 3. 期限を過ぎた隔離を消す。
        for entry in quarantine.entries(using: access) where now.timeIntervalSince(entry.modified ?? now) > Self.orphanRetention {
            quarantine.remove(entry.name, using: access)
        }
    }

    /// 参照を失った元画像を消すまでの猶予(30日)。
    static let orphanRetention: TimeInterval = 30 * 24 * 60 * 60
    /// これより新しいファイルは、参照が無くても隔離しない(10分)。
    ///
    /// 表紙の画像を指定する経路(LayoutStore.setShelfCoverImage)は、**先にここへ書き、それから行に名前を書く**(途中で失敗しても
    /// いま出ている表紙を壊さないため)。掃除がその間に走ると、書いたばかりの画像を「参照が無い」として隔離してしまう。以前の掃除は
    /// 起動時の、まだ誰も画像を指定できない時点でしか走らなかったが、2026-09-21 から「ライブラリ機能を OFF で起動し、後で初めて ON に
    /// した」時点にも走る(AppStores.sweepLibraryOrphansIfNeeded)ようになり、この間に当たりうるようになった(同日の監査の L3)。
    /// 当たっても隔離なので消えはしないが、表紙が次の掃除まで欠ける。未来の日付のファイル(時計のずれ)も同じく見送る。
    static let recentFileGrace: TimeInterval = 10 * 60
    /// 隔離先のフォルダ名(保管庫の中)。先頭の`.`はFinderで見えなくするため。
    static let quarantineFolderName = ".orphaned"
}
