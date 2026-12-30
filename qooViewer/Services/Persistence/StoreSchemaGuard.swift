import CoreData
import Foundation
import SwiftData

/// **古いqooViewerが、新しいqooViewerの保存データを開くのを止める**番人(2026-09-13)。
///
/// ■ 何が起きたか
/// 2026-09-11、1.55で足したコレクション表紙の3列(BookLayoutSettings.shelfCover*)が、
/// 131冊ぶん丸ごと消えた。原因は、**1.55で移行を済ませたストアを、`/Applications`に残っていた
/// 1つ前のqooViewerで開いた**こと(統一ログでアプリのパスを確認した)。SwiftDataはストアと
/// モデルが食い違うと、**向きを問わず**黙って軽量マイグレーションをかける ―― 新しい列を知らない
/// 古いモデルへ「移行」すると、その列は中身ごと削除される。エラーも警告も出ない
/// (ディスク上の使い捨てストアで再現済み: 新しいモデルで書く → 古いモデルで開く → 新しいモデルで
/// 開き直すと、新しい列だけが空になる)。1.55を入れ直して列は戻ったが中身は戻らず、起動時の
/// 孤児掃除が、参照を失った表紙の元画像まで消した。
///
/// 同じ種類の事故は以前にも一度あった(同じバンドルIDの古いビルドが同じストアを開いて
/// リレーションが壊れた。RecordStoreFiles.deleteStoreFilesのコメント)。どちらも「開けてしまう」
/// ことが原因で、利用者から見て防ぎようがない。
///
/// ■ どう止めるか
/// ストアを開く**前に**、次の2つで「このストアは、いま動いているqooViewerより新しい
/// qooViewerが書いたものか」を判定し、そうなら開かずに尋ねる(QooViewerApp.modelContainer)。
///
/// 1. **スキーマの世代の記録**(UserDefaults `qooViewer.store.schemaGeneration`)。ストアを
///    開けたら、そのアプリの世代(`currentGeneration`)を記録する(大きいほうを残す)。記録が
///    自分の世代より大きければ、新しいアプリが既にこのストアを使った、ということ
/// 2. **ストアのメタデータ**(`NSStoreModelVersionHashes`)。いまのモデルと一致すれば何も
///    起きないので開いてよい。いまのモデルが知らないエンティティを持っていれば、新しいアプリの
///    ストア(記録が消えていても分かる)
///
/// 世代は**モデルを変えるたびに1つ上げる**(`generations`へ行を足す)。上げ忘れは
/// `StoreSchemaGuardTests`が落とす ―― いまのモデルから計算した指紋が、表の最後の行と
/// 一致しなければならない。
///
/// ■ 限界
/// この番人を持たない古いバージョン(1.55以前)へ戻したときは止められない。止められるのは、
/// これ以降のバージョン同士の行き来だけ。
///
/// nonisolated: 起動の最初(メインアクターの外かもしれない静的初期化)から呼ぶため。
nonisolated enum StoreSchemaGuard {
    /// これまでのスキーマの世代と、その指紋(`fingerprint(of:)`)。**行を消したり書き換えたり
    /// しないこと** ―― 古い世代の指紋は、そのストアを「知っている古いストア」と判定するのに使う。
    ///
    /// - 1: 1.55(コレクション表紙の3列を足した時点)。この番人を入れた最初の世代
    /// - 2: `BookMetadata` に qooMeta の欄(2 人目以降の著者・ジャンル・イベント・原作・情報・並べ替え用の巻数)と欄の版を
    ///   足した時点(2026-09-21、ファイル名の解析を qooMeta へ置き換えたとき)。同じリリース前のブランチで
    ///   `BookReadingState.isAtLastPage` も足した(2026-09-22、スマートライブラリの「読み終えた」)。同じく
    ///   `BookMetadata` のロック・直した欄・ルールセット・取り込み済みの印も(2026-09-22、解析した本をすべて登録する)。1.66 でリリース済み
    ///   (**この行の指紋はもう書き換えない**)
    /// - 3: `BookLibrary.coverFitRaw`(ライブラリの「形の合わせ方」。切り取る/余白を付ける)を足した時点(2026-09-24)。
    ///   1.71 でリリース済み(**この行の指紋はもう書き換えない**。モデルを変えたら 4 を足す)
    /// - 4: `BookMetadata.extraValuesData`(原作・情報の 2 つ目からの値。qooMeta 0.3.0)を足した時点
    ///   (2026-10-01)。1.84 までにリリース済み(**この行の指紋はもう書き換えない**)
    /// - 5: お気に入り(`FavoriteBook` / `FavoriteFolder`)を機能ごと削除し、エンティティを外した時点(2026-10-24)。
    ///   1.85 でリリース済み(**この行の指紋はもう書き換えない**)
    /// - 6: ページごとの画像の向き(`PageRotationOverride`)を足した時点(2026-11-23)。1.90 までにリリース済み
    ///   (**この行の指紋はもう書き換えない**)
    /// - 7: `BookCollection.autoFolderSyncs`(自動登録フォルダと同期するか)と `autoFolderVolume`(同期フォルダが載っているボリューム)を足した時点(2026-12-05)。
    ///   1.91 でリリース済み(**この行の指紋はもう書き換えない**)
    /// - 8: 項目ごとの居場所の手がかりの記録 `ItemRecord`(窓口 C)を足した時点(2026-12-13)。4 つの表の識別子・ブックマークの列は
    ///   残してあるが、移行のほかは読み書きしない。1.91 でリリース済み(**この行の指紋はもう書き換えない**)
    /// - 9: 記録の `ItemRecord.mountVolume`(項目が載っているのを見たボリューム)と `BookLayoutSettings.externalCoverPath`(カバーの
    ///   専用ファイルのパス)を足した時点(2026-12-13)。`BookCollection.autoFolderVolume`・`externalCoverBookmarkData` は移行の元だけ。
    ///   1.91 でリリース済み(**この行の指紋はもう書き換えない**)
    /// - 10: 本ごとの 3 つの一覧の表 `RecentBook`・`CoverRedoBook`・`CorpusBook`(履歴・ライブラリ機能が OFF の間に表紙の指定が
    ///   変わった本・メタデータ生成の母体の記録。以前は UserDefaults と corpus.json)を足した時点(2026-12-16、DB 段 11)。
    ///   1.91 でリリース済み(**この行の指紋はもう書き換えない**)
    /// - 11: 同期フォルダのボリュームの以前の列 `BookCollection.autoFolderVolume` を外した時点(2026-12-17。値はフォルダの記録の
    ///   `ItemRecord.mountVolume`。同期フォルダは当時未リリースで互換を持たない ―― docs/06 の決まり 5 の例外)。
    ///   1.91 でリリース済み(**この行の指紋はもう書き換えない**)
    /// - 12: 記録の `ItemRecord.name`(パスでない鍵の項目の、一覧に出す名前。StackNest から渡された本)を足した時点(2026-12-21)。
    ///   1.91 でリリース済み(**この行の指紋はもう書き換えない**)
    /// - 13: 記録の `ItemRecord.reopenTicket`(StackNest から渡された本の、渡し直しを頼む券)を足した時点(2026-12-30)。
    static let generations: [Int: String] = [
        1: "82a1fb6d0d07bdc10cc4f297ac78096f48f6d101c0d8ec685ede6c0e803429d2",
        2: "507a48b2e004d8fbb926c846af2267835092ae6233def7f4da1da8917b7f3ad8",
        3: "5a187a191f25e719e0f38297ef1f72fc4cd9ee61c759b24ef0758995fdca60fa",
        4: "ce41991138ed8c0438c7609667c0344ef6a8dd173c0dbbd6cd1c2009461bac24",
        5: "1a1ae023bf8e522820c2897dbf3d2ecacc2216132a6f0828982478e1c679b03a",
        6: "165360dc895cd90f0689e18d91f1a701e74f3df991f6975b40abbfdea2059d30",
        7: "33d8ca2a767b348d608fc6cf7c7610ccca54696932b737afb63191b27e21e4a6",
        8: "90850aa4c4bcb70026b019af7d04925edce1e5a7fcf0a079fc4ce99b69c17ab1",
        9: "0980122a54bf393a370d57ff676df48e3f68bec55437e5dd70169c25ac4449e8",
        10: "fab1c3fe04f0d5ae3894057658384085f1ead38204061c502c3f4dc2b50beb35",
        11: "6281c7f8c8d21607607c181c4a3698e66db1061e9472c47b0d1ca1edea9a0673",
        12: "cb0819c89093e4f4a7663a344ae18a969fed33fcb811c346d75ad4901ef4cb7d",
        13: "678ecc2ff2f28cbb7fb7337b7483311a4f059139fe53f408f98ac304fff79fb5",
    ]

    /// 削除したエンティティの名前(2026-10-24)。古いストアにはまだあるので、「いまのモデルが知らないエンティティ = 新しいアプリの
    /// ストア」の判定から外す。**エンティティを外したら、ここへ名前を足すこと** ―― 足さないと、更新した全員のストアが「新しいアプリが
    /// 書いたもの」に見え、起動のたびに警告が出る(お気に入りを外したとき、テストで起動した Debug 版がこの警告を出して分かった)。
    static let retiredEntityNames: Set<String> = ["FavoriteBook", "FavoriteFolder"]

    /// いま動いているアプリの世代(表の最大)。
    static var currentGeneration: Int { generations.keys.max() ?? 0 }

    static let defaultsKey = "qooViewer.store.schemaGeneration"

    enum Verdict: Equatable {
        /// 開いてよい(ストアが無い・同じモデル・古いストアからの移行)。
        case proceed
        /// 新しいアプリが書いたストア。開くと、このアプリが知らないデータが消える。
        case newerStore
    }

    /// 判定の本体(純粋関数。テストから直接確かめる)。
    ///
    /// - Parameters:
    ///   - storeHashes: ストアのメタデータのエンティティごとの版の指紋。ストアが無ければnil。
    ///   - currentHashes: いまのモデルの同じもの。
    ///   - recordedGeneration: これまでに記録された最大の世代(記録が無ければnil)。
    static func verdict(
        storeHashes: [String: Data]?, currentHashes: [String: Data],
        recordedGeneration: Int?, currentGeneration: Int = currentGeneration,
        knownGenerations: [Int: String] = generations, retiredEntityNames: Set<String> = retiredEntityNames
    ) -> Verdict {
        guard let storeHashes else { return .proceed }
        // いまのモデルと同じなら、移行そのものが起きない。
        if storeHashes == currentHashes { return .proceed }
        // 新しいアプリが既にこのストアを使った。
        if let recordedGeneration, recordedGeneration > currentGeneration { return .newerStore }
        // 指紋が表の古い世代のどれかと同じ = このアプリより前の版のストア(エンティティを外した世代を越える移行もここで通る)。
        let storeFingerprint = fingerprint(of: storeHashes)
        if let generation = knownGenerations.first(where: { $0.value == storeFingerprint })?.key,
           generation <= currentGeneration {
            return .proceed
        }
        // いまのモデルが知らないエンティティがある = 新しいアプリのストア(記録が消えていても分かる)。
        // 削除したエンティティは古いストアの印なので数えない。
        let unknown = Set(storeHashes.keys).subtracting(currentHashes.keys).subtracting(retiredEntityNames)
        if !unknown.isEmpty { return .newerStore }
        // 古いストア(このアプリより前の世代、または番人を入れる前のバージョン)からの移行。
        return .proceed
    }

    /// エンティティごとの版の指紋から、スキーマ全体の指紋を作る(名前順に並べてSHA-256)。
    static func fingerprint(of hashes: [String: Data]) -> String {
        var data = Data()
        for (name, hash) in hashes.sorted(by: { $0.key < $1.key }) {
            data.append(Data(name.utf8))
            data.append(0)
            data.append(hash)
        }
        return SHA256Hex.of(data)
    }

    /// いまのモデルのエンティティごとの版の指紋(SwiftDataがストアのメタデータへ書くものと同じ)。
    static func currentHashes(for types: [any PersistentModel.Type]) -> [String: Data] {
        NSManagedObjectModel.makeManagedObjectModel(for: types)?.entityVersionHashesByName ?? [:]
    }

    /// ストアのメタデータに書かれた、エンティティごとの版の指紋。ストアが無い・読めなければnil。
    static func storeHashes(at url: URL, using access: borrowing FileAccess) -> [String: Data]? {
        guard access.exists(url, followingLinks: true),
              let metadata = try? NSPersistentStoreCoordinator.metadataForPersistentStore(
                  type: .sqlite, at: url
              )
        else { return nil }
        return metadata[NSStoreModelVersionHashesKey] as? [String: Data]
    }

    static func recordedGeneration(in defaults: SavedSettings) -> Int? {
        (defaults.value(forKey: defaultsKey) as Int?)
    }

    /// ストアを開けたあとに呼ぶ。記録は**大きいほうを残す**(古いアプリを「それでも開く」で
    /// 使ったあとも、新しいアプリが使った事実は消さない ―― 次にまた古いアプリで開いたときに
    /// もう一度尋ねるため)。
    static func recordOpened(in defaults: SavedSettings, generation: Int = currentGeneration) {
        let recorded = recordedGeneration(in: defaults) ?? 0
        guard generation > recorded else { return }
        defaults.set(generation, forKey: defaultsKey)
    }
}
