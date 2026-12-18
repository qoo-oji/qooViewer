import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// コレクションのカバー画像(本を登録した時点で1回だけ抽出したJPEG)の保管庫。
/// `~/Library/Application Support/<bundle id>/CollectionCovers/<itemID>.jpg`
///
/// ■ なぜCachesではなくApplication Supportなのか
/// ページサムネイル(ThumbnailDiskCache)は「消えても元ファイルから作り直せる」ためCaches配下に
/// 置いてあり、実際OSは容量が逼迫すると消してよい。カバーはそうではない ―― 消えると
/// ウェルカム画面のタイルが全部空になり、登録してある本の**全冊ぶん**を読み直すことになる
/// (未接続の外付けボリューム上の本なら作り直せもしない)。1冊あたり768px/JPEG品質0.8で
/// 百数十KB程度と小さく、上限を設けて刈り込む必要も無いため、消えては困るデータとして
/// Application Supportに置く。
///
/// ■ なぜSwiftDataの外部ストレージ(@Attribute(.externalStorage))ではないのか
/// 画像をモデルの属性として持つと、行を読むだけでBLOBが付いてくる(検討メモ §2.2)。
/// カバーは一覧のスクロールに合わせて出し入れしたいもので、行の読み込みと寿命を分けたい。
///
/// actorそのものは(このプロジェクトの既定のMainActor隔離とは無関係に)固有の隔離を持つため、
/// `nonisolated`の指定は不要かつ書けない。
actor CollectionCoverStore {
    /// 保存するカバーの最大辺。
    ///
    /// 決め手はタイルではなく**コレクションの中**の一覧で、こちらはセルの幅が最大300pt
    /// (WelcomeLibraryState.coverSizeRange)、Retinaの2倍で600px要る。さらにカバーは切らずに
    /// 保存する(CoverImageResolver.cropped(_:to:anchor:))ので、横長の画像から正方形(1:1)を
    /// 切り出すと**長辺の一部しか残らない** ―― 512pxだと目に見えて甘くなるため768pxにしてある。
    static let maxPixelSize: CGFloat = 768
    static let jpegQuality: CGFloat = 0.8

    /// 置き場(文書の窓口。段 10)。`nonisolated let`にしてあるのは、読み書きの本体(復号・JPEGエンコード・ファイル
    /// I/O)をこのactorの**外**(ファイルの読み書きは FileSystem の上)で実行するため(ThumbnailDiskCache.folderと同じ理由)。
    nonisolated let folder: DocumentFolder

    /// 復号済みのカバーのメモリキャッシュ(2026-09-25 の監査)。鍵は「item + 絵の差し替え回数 + 復号サイズ」
    /// (`memoryKey`)。
    ///
    /// ■ なぜ要るのか
    /// コレクションの中の一覧(CollectionCoverThumbnail)は、開くたび・本から戻るたび・画面外セルを手放すための作り直し
    /// (LazyCellImageBudget の予算超過)のたびに、見えている全セルが JPEG をディスクから読んで復号し直していた。棚の札は
    /// 焼いた絵のメモリキャッシュ(CollectionTileImageCache)で同じ問題を解いてあり(「スクロール時にカバー画像の読み込みが
    /// ランダムに発生する」)、同じ部品をこちらにも使う。ウインドウをまたいで 1 つなので、2 枚のウインドウで同じ
    /// コレクションを見ても復号は 1 回。
    ///
    /// 上限は棚の札のキャッシュより小さめ(セル 1 枚は長辺 256〜768px の段で、1 枚あたり 0.2〜2MB)。メモリ逼迫では
    /// 自分から空ける。
    nonisolated let memoryCache = CollectionTileImageCache(countLimit: 800, totalCostLimit: 64 * 1024 * 1024)

    /// メモリキャッシュの鍵。`revision` は絵の差し替え回数(CollectionStore.coverRevision)。書き直し(`write`)でも
    /// 同じ item の鍵をまとめて捨てるので、差し替え回数を知らない呼び出し側でも古い絵は出ない。
    nonisolated static func memoryKey(for itemID: UUID, revision: Int, maxPixelSize: CGFloat) -> String {
        "\(itemID.uuidString)|\(revision)|\(Int(maxPixelSize.rounded()))"
    }

    /// - Parameter folder: nilなら実際のアプリの置き場(`DocumentFolder.collectionCovers`。ここではフォルダを作らない ――
    ///   起動しただけで空フォルダを作らないため。Application Supportが取れなければ一時フォルダへ逃がす)。
    ///   **テストは必ず使い捨ての置き場を渡すこと**(既定のままだと利用者のカバー画像を消してしまう)。
    init(folder: DocumentFolder? = nil) {
        self.folder = folder ?? .collectionCovers
    }

    /// このitemのカバーの文書(置き場の外の機能へ渡す参照。ディスクには触れない)。
    nonisolated func document(for itemID: UUID) -> DocumentRef {
        DocumentRef(folder: folder, name: itemID.uuidString + ".jpg")
    }

    // MARK: - 読み書き

    /// 抽出済みのカバーを読む。無ければnil。
    ///
    /// `nonisolated`: ファイルの読み出しと復号をactorの上で行わない(folderのコメント参照)。読み出しと復号は FileSystem の上(段 10)。
    /// グリッドのセルごとに呼ばれるため、1枚の復号で他のセルの読み出しを待たせたくない。
    ///
    /// **`@concurrent`が要る**(監査で指摘 2026-09-09)。このプロジェクトはApproachable
    /// Concurrency(`NonisolatedNonsendingByDefault`)が有効で、`nonisolated async`関数は
    /// **呼び出し側のアクタを引き継いで**走る。付けないと、セルの`.task`(MainActor)から呼ばれた
    /// この復号がそのままメインスレッドで走り、一覧を流すたびにセルの数だけメインが止まる。
    /// `@concurrent`を付けて初めてグローバルエグゼキュータへ移る。
    ///
    /// - Parameter maxPixelSize: 指定するとその最大辺まで縮めて復号する(ImageIOのサムネイル
    ///   生成に任せる)。保存してあるのは常に768px(maxPixelSize)だが、コレクションのタイルの
    ///   中の1セルは実寸で50〜100pt程度しかない。等倍で復号すると1枚あたり1.5MB前後のビットマップ
    ///   になり、6枚×タイル数ぶんが画面に載る ―― LazyVGridは画面外のセルの保持物を手放さない
    ///   (LazyCellImageBudget参照)ため、表示に必要な大きさで復号することが効いてくる。
    @concurrent nonisolated func image(for itemID: UUID, maxPixelSize: CGFloat? = nil) async -> CGImage? {
        let document = document(for: itemID)
        return await FileSystem.run { (_: borrowing FileAccess) -> DecodedImage? in
            guard let source = document.imageSource() else { return nil }
            let image: CGImage?
            if let maxPixelSize {
                image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: max(1, maxPixelSize.rounded()),
                ] as CFDictionary)
            } else {
                image = CGImageSourceCreateImageAtIndex(source, 0, nil)
            }
            return image.map(DecodedImage.init)
        }?.image
    }

    /// `image(for:maxPixelSize:)` の、メモリキャッシュ(`memoryCache`)を通す版。コレクションの中の一覧のセルが使う。
    /// - Parameter revision: 絵の差し替え回数(CollectionStore.coverRevision(for:))。
    @concurrent nonisolated func cachedImage(for itemID: UUID, revision: Int, maxPixelSize: CGFloat) async -> CGImage? {
        let key = Self.memoryKey(for: itemID, revision: revision, maxPixelSize: maxPixelSize)
        if let cached = memoryCache.image(forKey: key) { return cached }
        guard let image = await image(for: itemID, maxPixelSize: maxPixelSize) else { return nil }
        memoryCache.store(image, forKey: key)
        return image
    }

    /// `cachedImage(for:revision:maxPixelSize:)` の**メモリだけを見る**同期版(ディスクには触れない。無ければ nil)。
    ///
    /// 2026-09-27、表示の切り替えの監査: ホームは本を開いている間は捨てられ、戻ると一覧のセル(CollectionCoverThumbnail)が
    /// `@State` の空から作り直される。絵がメモリに残っていても、非同期の `.task` が届くまでの数フレームは下地だけが見え、
    /// 戻るたびに表紙が一斉に「空 → 絵」と点滅していた。セルの body がこれで最初のフレームから絵を描く(棚の札の
    /// `CollectionTile.sheetImage(forKey:request:)` と同じ手)。ロック 1 回の辞書引きなのでメインから呼んでよい。
    nonisolated func memoryCachedImage(for itemID: UUID, revision: Int, maxPixelSize: CGFloat) -> CGImage? {
        memoryCache.image(forKey: Self.memoryKey(for: itemID, revision: revision, maxPixelSize: maxPixelSize))
    }

    /// カバーを保存する。呼び出し側(CollectionCoverExtractor)は失敗を
    /// `CollectionCoverStatus.failed`として記録する。
    ///
    /// 抽出そのものが同時1件で走る作り(CollectionCoverExtractor は 1 本の列)なので、書き込みは 1 件ずつ届く。
    /// 書き込みを FileSystem で待つ間は actor が空く(段 10 ―― 以前は actor の上で書いていた)が、同じ item の書き込みが
    /// 重なるのは抽出の列を通らない呼び出しだけで、その場合も後から書き終えた 1 枚が残るだけ(どちらも完成した JPEG)。
    func write(_ image: CGImage, for itemID: UUID) async throws {
        // 一度メモリ上でJPEGにしてから、窓口の `write`(原子的。置き場のフォルダも作る)で書き出す。
        // 直接ファイルへ書くと、書き込み途中のファイルを表示側(image(for:))が読みうる
        // (ThumbnailDiskCache.storeと同じ理由)。
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output, UTType.jpeg.identifier as CFString, 1, nil
        ) else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(
            destination, image,
            [kCGImageDestinationLossyCompressionQuality: Self.jpegQuality] as CFDictionary
        )
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        let data = output as Data, document = document(for: itemID)
        // 書き込みは FileSystem の上で(段 10 ―― 以前はこの actor の上で書いていた)。
        // コレクションの表紙はコレクションの項目(行は常に `.kept`)の部品。シークレットフォルダの本は抽出の側が断る
        // (CollectionCoverExtractor ―― 要求 Q38 の表 4「コレクションへの追加と表紙」)。
        try await FileSystem.run { access in try document.folder.write(data, as: document.name, recording: .kept, using: access) }
        memoryCache.removeAll(withPrefix: itemID.uuidString)
    }

    // MARK: - 削除

    /// 指定したitemのカバーを消す。行(CollectionItem)を消す側が、**消える前に**idを集めて
    /// 呼ぶこと(SwiftDataのcascadeはディスク上のファイルまでは面倒を見ない)。
    /// 消すのは FileSystem の上で(段 10)。
    func remove(_ itemIDs: [UUID]) async {
        for itemID in itemIDs {
            memoryCache.removeAll(withPrefix: itemID.uuidString)
        }
        let folder = folder
        let names = itemIDs.map { document(for: $0).name }
        await FileSystem.run(urgency: .soon) { access in for name in names { folder.remove(name, using: access) } }
    }

    /// フォルダごと消す(「すべてのデータを削除」/ JSONの上書き取り込み)。
    func removeAll() async {
        memoryCache.removeAll()
        let folder = folder
        await FileSystem.run(urgency: .soon) { access in folder.removeAll(using: access) }
    }

    /// 行が残っていないカバーファイルを掃除する。起動時に1回だけ呼ぶ(CollectionStoreの
    /// 読み込みが終わってから)。
    ///
    /// 削除の経路をいくら丁寧に書いても、アプリが落ちた・ストアを作り直した、といった理由で
    /// 行だけが消えることはありうる。放っておくと二度と参照されないJPEGが残り続けるため、
    /// 起動のたびに突き合わせておく。
    func sweepOrphans(keeping itemIDs: Set<UUID>) async {
        let folder = folder
        await FileSystem.run(urgency: .soon) { access in
            for entry in folder.entries(using: access) where (entry.name as NSString).pathExtension.lowercased() == "jpg" {
                let base = (entry.name as NSString).deletingPathExtension
                // UUIDとして読めないファイルは、このアプリが書いたものではないので触らない。
                guard let id = UUID(uuidString: base) else { continue }
                if !itemIDs.contains(id) {
                    folder.remove(entry.name, using: access)
                }
            }
        }
    }
}
