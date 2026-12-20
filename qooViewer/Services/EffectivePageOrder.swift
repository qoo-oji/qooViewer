import Foundation

/// PageOrderOverride(設計コンセプト2.3節)の反映と、除外(excluded、2.2節)ページの除去を行う、
/// ViewerViewModel.applyLayoutDataと同じロジックの独立実装。
///
/// JSON入出力(6節)で、Bookmark.pageIndex(実際の読書順に並んだ配列のインデックス)と
/// PageLayoutOverride.pageKey(ファイル名/アーカイブ内エントリパス相当の文字列)を相互変換する
/// ために使う。ViewerViewModel.applyLayoutDataは`private static`のため直接は再利用できず、
/// また独立したJSON入出力サービス(LibraryImportExportService)にViewerViewModelそのものへの
/// 依存(book/pageLayoutStatesなどインスタンス状態)を持たせたくないため、あえて別実装にしている。
/// ロジック自体は意図的に同一に保っているため、一方を変更した場合はもう一方にも反映すること。
///
/// バグ修正(ビルド時のエラー): このプロジェクトは既定でメインアクターに隔離される設定に
/// なっているため、明示的な注釈が無いこの型は本来メインアクター隔離になる。しかし中身は
/// MangaBook/PageRefという純粋な値を変換するだけの同期処理で、UIやアクター束縛の状態には
/// 一切触れないため、ImageExporter/EpubExporterと同じく`nonisolated`にしておく方が実態に
/// 合っている。これにより、`nonisolated enum EpubExporter`(非メインアクターの文脈)から
/// 同期的に呼び出せるようにする(以前はここが原因で「メインアクター隔離のメソッドをアクターの
/// 外から呼べない」というエラーになっていた)。
/// 並べ替え・除外の対象になれるページ。sortKeyさえ持っていればよい。
///
/// PageRef(本体を読み込んで得られるもの)と BookPageListCache.Entry.Page(ディスクキャッシュ
/// から得られるもの)の両方を、同じ1つの実装で扱えるようにするためのもの。以前はこの2つに
/// 対して同じアルゴリズムを2本書き、「一方を変更した場合はもう一方にも反映すること」という
/// 注意書きで運用していたが、この並べ替え・除外はBookmark.pageIndexが指す位置そのものを
/// 決めるため、片方だけがずれると気付きにくい形で壊れる。
nonisolated protocol PageOrderSortable {
    var sortKey: String { get }
}

// このプロジェクトの既定のアクター隔離はMainActorのため、extension自体にも`nonisolated`を
// 付けないと「メインアクター隔離の準拠」になり、nonisolatedな文脈(EpubExporterなど)から
// 使えない(Services/Archives/ArchiveReading.swift冒頭のコメント参照)。
nonisolated extension PageRef: PageOrderSortable {}
nonisolated extension BookPageListCache.Entry.Page: PageOrderSortable {}
// 「ブックマーク・レイアウトの編集」ウインドウの右ペインの行の材料。ビューアと同じ実効順で
// 行を並べるため(BookLayoutEditorViewModel.rebuildRows参照)。
nonisolated extension BookLayoutEditorViewModel.PageDescriptor: PageOrderSortable {}

nonisolated enum EffectivePageOrder {
    /// 実際の読書順に並んだページの一覧(除外ページは含まない)。
    ///
    /// pageOrderOverrideに書かれている順に並べ、そこに含まれないページ(保存後に増えたページ)は
    /// 元の並びのまま末尾へ回す。pageOrderOverrideにあって実際には存在しないページは無視する。
    ///
    /// PageRefとBookPageListCache.Entry.Pageの両方をこの1つの実装で扱う(PageOrderSortable
    /// のコメント参照)。前者はEPUB書き出しが画像の複製・見開き配置のために実際のPageRef
    /// (source)を必要とする経路で、後者は本体を読み込まずに「実質的な先頭ページのファイル名」
    /// だけを知りたい経路(EPUB出力ウインドウのカバー名列)で使う。
    static func orderedPages<Page: PageOrderSortable>(
        for pages: [Page], pageOrderSource: PageOrderSource = .fileName,
        pageOrderOverride: [String]?, excludedKeys: Set<String>,
        usesLegacyOrder: Bool = false
    ) -> [Page] {
        order(of: pages.map(\.sortKey), pageOrderSource: pageOrderSource, pageOrderOverride: pageOrderOverride,
              excludedKeys: excludedKeys, usesLegacyOrder: usesLegacyOrder).map { pages[$0] }
    }

    /// 並べた順の番号(ページの型の数だけ複製されないよう、鍵だけで決める)。
    private static func order(
        of keys: [String], pageOrderSource: PageOrderSource, pageOrderOverride: [String]?, excludedKeys: Set<String>,
        usesLegacyOrder: Bool
    ) -> [Int] {
        // 渡ってくるpagesは必ず**正準順**(BookLoader/構造キャッシュが持つ順。
        // PageOrder.swift冒頭の「並び順の全体設計」参照)。すでに並べ替え済みの一覧を渡すと、
        // ユーザーの並べ替え(pageOrderOverride)を名前順で踏み潰すため**渡してはならない**。
        // 呼び出し元は全員、BookLoader.loadの結果かキャッシュのページ一覧か、
        // ViewerViewModelのrawPagesを渡している。
        //
        // それでも並べ直すのは、呼び出し元が持つ一覧が「正準順で並んでいるはず」に頼らないため
        // (従来順で並べる`usesLegacyOrder`の経路と式を1本にしておく意味もある)。
        //
        // PDF・EPUB(.document)はファイル自身が持つページ順なので並べ替えない。
        var ordered = Array(keys.indices)
        if pageOrderSource == .fileName {
            let compare = usesLegacyOrder ? compareLegacyPageOrder : compareCanonicalPageOrder
            ordered.sort { compare(keys[$0], keys[$1]) == .orderedAscending }
        }
        if let pageOrderOverride {
            // 同じ鍵のページは、その鍵が書かれた回数だけ、元の並びの順に 1 枚ずつ割り当てる(2026-10-25 のハング・クラッシュの監査
            // A1-6)。鍵はページ数より多くは使わない: 保存データの JSON(手で直されうる)に重なった鍵があっても同じページを 2 回並べず、
            // 本の側に同じ sortKey のページが 2 枚ある(入れ子の `a.zip` と `a.zip/` フォルダの同居)なら、鍵が 2 度書かれていれば
            // 2 枚とも並ぶ。以前は鍵 → 最後のページの 1 対 1 で、前者では同じページが 2 回並び、後者では先のページが消えた。
            var pagesByKey: [String: [Int]] = [:]
            for page in ordered { pagesByKey[keys[page], default: []].append(page) }
            var usedCount: [String: Int] = [:]
            var reordered: [Int] = []
            for key in pageOrderOverride {
                guard let candidates = pagesByKey[key] else { continue }
                let used = usedCount[key] ?? 0
                guard used < candidates.count else { continue }
                reordered.append(candidates[used])
                usedCount[key] = used + 1
            }
            // 並べ替えに書かれていなかったページ(書かれた回数を超えた同じ鍵のページを含む)は、元の並びのまま後ろへ。
            var skip = usedCount
            for page in ordered {
                if let remaining = skip[keys[page]], remaining > 0 {
                    skip[keys[page]] = remaining - 1
                    continue
                }
                reordered.append(page)
            }
            ordered = reordered
        }
        return ordered.filter { !excludedKeys.contains(keys[$0]) }
    }

    /// MangaBookを受け取る版(呼び出し側の大半はこちら)。並べ替えの可否は本の
    /// pageOrderSourceから決まるので、呼び出し側が意識する必要は無い。
    static func orderedPages(
        for book: MangaBook, pageOrderOverride: [String]?, excludedKeys: Set<String>
    ) -> [PageRef] {
        orderedPages(
            for: book.pages, pageOrderSource: book.pageOrderSource,
            pageOrderOverride: pageOrderOverride, excludedKeys: excludedKeys
        )
    }

    /// 実際の読書順に並んだpageKeyの一覧(除外ページは含まない)。
    /// この配列のインデックスが、そのままBookmark.pageIndexの値と対応する
    /// (ViewerViewModelがbook.pagesとして保持する配列のインデックスと同じ空間)。
    static func pageKeys(
        for book: MangaBook, pageOrderOverride: [String]?, excludedKeys: Set<String>
    ) -> [String] {
        orderedPages(for: book, pageOrderOverride: pageOrderOverride, excludedKeys: excludedKeys).map(\.sortKey)
    }

    /// **1.36以前の並び**(従来順。`compareLegacyPageOrder`)で
    /// 並べたページキー。
    ///
    /// 用途は1つだけ ―― 鍵を持たない古いBookmark.pageIndex / BookReadingState.lastPageIndexを
    /// 鍵へ変換すること。あの番号は必ずこの並びで記録されている(Bookmark.pageKeyのコメント参照)。
    /// **今の設定で引いてはいけない。** 別のページの鍵を焼き込み、元の対応が復元できなくなる。
    static func legacyOrderedPageKeys(
        for book: MangaBook, pageOrderOverride: [String]?, excludedKeys: Set<String>
    ) -> [String] {
        orderedPages(
            for: book.pages, pageOrderSource: book.pageOrderSource,
            pageOrderOverride: pageOrderOverride, excludedKeys: excludedKeys,
            usesLegacyOrder: true
        ).map(\.sortKey)
    }
}
