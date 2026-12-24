import SwiftUI

/// ウインドウの中身へ渡す共有ストア一式と表示言語。本のウインドウ 4 種・環境設定・補助ウインドウ 14 個が、それぞれ要るものだけを
/// 選んで写していた注入の連なりをまとめた(2026-12-18。.claude/plans/duplicate-implementations-audit-2026-12-18.md の E6)。
/// 渡しても、画面が `@EnvironmentObject` で読まない限り購読は起きない(描き直しは増えない)。足し忘れて開いた瞬間に落ちる
/// (`@EnvironmentObject` が見つからない)事故も無くなる。共有ストアを増やしたら、ここへ足す。
extension View {
    func appEnvironment(_ stores: AppStores, locale: Locale) -> some View {
        modifier(AppEnvironment(stores: stores, locale: locale))
    }
}

/// 修飾子の型にしてあるのは、注入の連なりが呼ぶウインドウごとに複製されないようにするため(`View` の拡張に直に書くと、渡す画面の
/// 型の数だけ同じコードができた ―― 2026-12-20 の実測で 16 個・50KB)。
private struct AppEnvironment: ViewModifier {
    let stores: AppStores
    let locale: Locale

    func body(content: Content) -> some View {
        content
            // 表示言語は Scene 側の `.environment(\.locale, ...)`(メニューバーの commands 用)とは別に、ウインドウの中身にも直接付ける。
            // Scene に付けただけでは中身の `Text` には届かない(監査で発覚)。
            .environment(\.locale, locale)
            .environmentObject(stores.preferences)
            .environmentObject(stores.preferences.appearance)
            .environmentObject(stores.keyBindingStore)
            .environmentObject(stores.recentFiles)
            .environmentObject(stores.folderAccess)
            .environmentObject(stores.favoriteLocations)
            .environmentObject(stores.smartLibraryStore)
            .environmentObject(stores.smartLibraryCatalog)
            .environmentObject(stores.secretFolderStore)
            .environmentObject(stores.bookmarkStore)
            .environmentObject(stores.layoutStore)
            .environmentObject(stores.metadataStore)
            .environmentObject(stores.collectionStore)
            .environmentObject(stores.collectionCoverExtractor)
            .environmentObject(stores.collectionAutoFolderScanner)
            .environmentObject(stores.fileBrowserThumbnails)
            .environmentObject(stores.autoRenameStore)
            .environmentObject(stores.autoRenameService)
            .environmentObject(stores.autoRenameLog)
            .environment(stores.metadataRulesStore)
            .environmentObject(stores.launchCoordinator)
            .environmentObject(stores.resourceSampler)
            .environmentObject(stores.homeMenuDirectory)
            .environmentObject(stores.appUpdater)
            // ビューア・サイドパネル・メタデータの編集の「コレクションに登録」(2026-09-23)。名前は写しから引き、ストアは購読しない
            // (CollectionAddingContext の型コメント)。
            .environment(\.collectionAdding, stores.collectionAddingContext)
            // 描画では読まないストアを購読せずに渡す(UnobservedStores。2026-10-05 の効率の監査 B9)。
            .environment(\.unobservedStores, stores.unobservedStores)
            // メタデータの編集の並べる本と値(MetadataGenerator)と、アプリの外で名前を変えた本の保存データの付け替え。
            .environment(\.metadataGenerator, stores.metadataGenerator)
            .environment(\.foundMoves, stores.foundMoves)
            // 保存データの行の窓口(2026-12-14 の段 1)。
            .environment(\.records, stores.records)
    }
}

extension AppStores {
    /// 購読せずに渡すストア(UnobservedStores)。
    var unobservedStores: UnobservedStores {
        UnobservedStores(
            collectionStore: collectionStore, coverExtractor: collectionCoverExtractor, bookmarkStore: bookmarkStore,
            layoutStore: layoutStore, metadataStore: metadataStore, recentFiles: recentFiles, folderAccess: folderAccess,
            launchCoordinator: launchCoordinator, autoRenameStore: autoRenameStore, autoRenameService: autoRenameService,
            smartLibraryStore: smartLibraryStore, secretFolderStore: secretFolderStore,
            networkServers: networkServers
        )
    }

    /// 「コレクションに登録」に要るもの(CollectionAddingContext)。
    var collectionAddingContext: CollectionAddingContext {
        CollectionAddingContext(
            collectionStore: collectionStore, coverExtractor: collectionCoverExtractor, preferences: preferences
        )
    }
}
