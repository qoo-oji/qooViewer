import AppKit
import UniformTypeIdentifiers
import Combine
import Foundation
import SwiftUI

/// 「この本の表紙/カバーを何にするか」というユーザーの指定を扱う部品。
///
/// ■ 2つの別物を、同じ形で扱う(2026-09-11)
/// この部品が編集する対象は`Target`で決まる ―― EPUB/CBZ/PDFへ書き出す**カバー画像**か、
/// 棚に並ぶ**コレクション表紙**か。2つは別の列に保存され、片方を変えてももう片方は変わらない
/// (分けた理由はBookLayoutSettingsの型コメント)。選び方・表示名の出し方・既定の意味は
/// まったく同じなので、画面と手順はこの1つで賄い、**行き先だけ**を切り替える。
///
/// 元はBookExportViewModelの一部だった(EPUB/CBZ出力ウインドウのカバー列)。改善要望5で
/// コレクションが加わり、**本を開いていない画面**からも同じ選び方をしたくなったため、
/// 書き出しとは無関係な部分だけをここへ切り出してある:
///
/// - EPUB/CBZ書き出しウインドウのカバー列(ExportCoverCell、従来どおり)
/// - 「メタデータの編集」ウインドウのカバー列(§5.4)
/// - ウェルカム画面のメタデータ編集シート(§5.3)
///
/// 書き出し側に残したのは`BookExportViewModel.resolveCoverOverride`(BookLayoutSettingsを
/// Exporterの語彙へ詰め替えるところ)だけ。読み書きの相手はどちらもLayoutStoreなので、
/// この切り出しで「同じDBの行を2つの経路が別々に解釈する」形にはならない。
///
/// @MainActor: SwiftUIのView(@ObservedObject)から直接観測される。
@MainActor
final class CoverOverrideController: ObservableObject {
    /// この部品がどちらを編集するか。
    enum Target {
        /// EPUB/CBZ/PDFへ書き出すカバー画像(書き出しウインドウ、1冊書き出しシート)。
        case coverImage
        /// 棚・コレクションに出るコレクション表紙(「メタデータの編集」ウインドウ、
        /// ウェルカム画面のメタデータ編集シート)。
        case collectionCover
    }

    let target: Target
    private let layoutStore: LayoutStore
    private let preferences: AppPreferences

    /// bookIDから元ファイル/フォルダのURLを解決する手立て。呼び出し元ごとに手がかり
    /// (どのストアのブックマークを見るか)が違うため、閉包で受け取る
    /// (BookExportViewModel.resolveSourceURL / MetadataEditorModel.locateBook)。
    ///
    /// **非同期**(2026-10-11 の規約監査)。以前は同期の閉包で、書き出しウインドウ・メタデータの編集ウインドウのカバー列が、見えている
    /// 行ごとにメインでブックマークを解いて存在を確かめていた(ネットワークの本では行ごとに往復を待った)。渡す側は解決を `FileSystem` の
    /// 上で行う(`StoredBookLocator`)。
    private let resolveURL: @MainActor (String) async -> URL?

    /// 本を読むときにページ一覧のディスクキャッシュ(`BookPageListCache`)を読み書きするか。シークレットウインドウからの
    /// 1 冊書き出しでは false(`BookExportViewModel.usesPageListCache` が渡す)。false のときは既定のカバー名もキャッシュを見ずに読む。
    var usesPageListCache = true
    /// そのキャッシュの置き場所(BookDiskCaches。テストは一時フォルダのものを入れる)。
    var diskCaches: BookDiskCaches = .shared

    /// 「この本のカバーの見え方が変わった」ことだけを表す通し番号。**値そのものは誰も読まない。**
    ///
    /// カバーの指定(どの画像か / どこを残すか)はすべてDB(BookLayoutSettings)にあり、この
    /// コントローラは毎回そこから読む。LayoutStoreはこの種の変更で`objectWillChange`を
    /// 出さない(読み取りが頻繁なので、publishを「レイアウト情報を持つ本の集合が変わったとき」に
    /// 絞ってある。LayoutStore.refreshLayoutBookID参照)ため、**このコントローラを見ている画面が
    /// 描き直される契機が無かった。**
    ///
    /// ユーザー報告 2026-09-09: メタデータ編集シートでカバーの「切り取るときに残す位置」を
    /// 変えても、カバーもメニューのチェックマークも更新されない(閉じて開き直すと反映済み)。
    /// DBへの書き込みも読み戻しも成立していることは実測で確認済みで、古いのは表示だけだった。
    /// 当時のシートは`@State`のカウンタを自分で増やして描き直しを促していたが、`.contextMenu`の
    /// 中身は`@State`の変化だけでは組み直されないことがある ―― macOSのSwiftUIでは、メニュー系
    /// (MenuBarExtra・ToolbarItem・contextMenu)が`@State`の変化に追随しない事例が知られており、
    /// 回避策として案内されているのも「`@State`ではなく観測対象(ObservableObject)から描く」こと。
    /// そこで契機をこの`@Published`に一本化し、見る側は`@ObservedObject`で購読する。
    @Published private(set) var revision: UInt64 = 0

    /// カバーの見え方が変わったことを知らせる(このクラスの書き込み口と、外から届く
    /// `.layoutDataDidChange`の受け口 ―― `invalidateCoverNames` ―― が呼ぶ)。
    func noteCoverDidChange() {
        revision &+= 1
    }

    /// カバー名の控えの世代(全冊ぶん + 本ごと)。セルの `.task(id:)` に入れて、控えを捨てたら名前を求め直させる
    /// (`coverNameTaskID`)。求めている途中で世代が進んだら、その結果は書かない(古い指定で求めた名前で上書きしない)。
    private var allCoverNamesGeneration = 0
    @Published private(set) var coverNameGenerations: [String: Int] = [:]

    /// セルの `.task(id:)` に渡す値(本 + その本の控えの世代)。
    func coverNameTaskID(forBookID bookID: String) -> String {
        "\(bookID)\u{0}\(coverNameGeneration(forBookID: bookID))"
    }

    private func coverNameGeneration(forBookID bookID: String) -> Int {
        allCoverNamesGeneration &+ (coverNameGenerations[bookID] ?? 0)
    }

    /// カバー名の控えを捨てる(2026-10-04 の監査 TW-2)。`bookIDs` が nil なら全部。
    ///
    /// 控えは自分の書き込み口とセルの `.task(id: bookID)` でしか作り直していなかったので、**ほかのウインドウ**(もう 1 つの
    /// 書き出しウインドウ・1 冊書き出しシート)でカバーを変えても、ビューアで並べ替え・先頭ページを除外しても(既定のカバー =
    /// 実効の 1 ページ目が変わる)、保存データの読み込みでレイアウトを上書きしても、開いたままの列は古い名前を出し続けた
    /// (書き出しは DB を読むので最新で、画面だけが古い。実測で確認)。`.layoutDataDidChange` を受けて捨てる(`init`)。
    func invalidateCoverNames(forBookIDs bookIDs: Set<String>?) {
        if let bookIDs {
            for bookID in bookIDs {
                resolvedCoverNames.removeValue(forKey: bookID)
                coverNameGenerations[bookID, default: 0] &+= 1
            }
        } else {
            resolvedCoverNames = [:]
            allCoverNamesGeneration &+= 1
            // 全冊の世代は @Published でないので、本ごとの辞書を書いて描き直させる。
            coverNameGenerations = coverNameGenerations
        }
        noteCoverDidChange()
    }

    /// 求めた名前を控える。求め始めた後に控えを捨てていたら書かない。
    private func storeCoverName(_ name: String, forBookID bookID: String, generation: Int) {
        guard coverNameGeneration(forBookID: bookID) == generation else { return }
        resolvedCoverNames[bookID] = name
    }

    /// `.layoutDataDidChange` の購読(`invalidateCoverNames`)。
    private var layoutChangeSubscription: AnyCancellable?
    /// `.booksDidRelocate` の購読(`inFlightWriteTargets` と `pendingCropAnchors` を付いていかせる)。
    private var relocationSubscription: AnyCancellable?
    /// 行に添える手がかりを求めている書き込み(印 → 今の bookID)。待っている間に本が移ったら、知らせ(`BookRelocationNotice`)で
    /// 移った先へ付いていき、そちらへ書く(CLAUDE.md「書き込みの宛先は付け替えの知らせでだけ動かす」。2026-10-11 のレビュー)。
    private var inFlightWriteTargets: [UUID: String] = [:]

    /// カバー列に表示する名前のキャッシュ(bookID -> 表示名)。上書き設定がある場合は
    /// BookLayoutSettingsに保存済みの値をそのまま使えるが、既定(先頭ページ)の場合は本を
    /// 読み込んで確認する必要があるため、非同期で解決してここへキャッシュする
    /// (refreshCoverName(forBookID:)参照)。
    @Published private(set) var resolvedCoverNames: [String: String] = [:]

    /// カバーピッカーが開いている本のセキュリティスコープ付きアクセス(bookID → 開いたURL)。
    ///
    /// ピッカーは開いている間ずっとサムネイルを読むので、読み込みの後もアクセスを閉じられない。
    /// 閉じるのは**ピッカーが閉じたとき**(endCoverPicker)。
    ///
    /// ■ 経緯
    /// 最初は`_ = url.startAccessingSecurityScopedResource()`と開きっぱなしで、次にURLの集合に
    /// 控えてdeinitで閉じる形にした。ところがこの持ち主(書き出しウインドウ・「メタデータの編集」
    /// ウインドウのViewModel)はウインドウを閉じてもアプリ終了まで使い回されるので、deinitは
    /// 事実上来ない。しかもカバー列の表示名の解決(セルの.task)も同じ口で読み込んでいたため、
    /// 一覧をスクロールするだけで**表示した本の数だけ**アクセスが終了まで積み上がっていた
    /// (監査で指摘 2026-09-13。「メタデータの編集」は知っている本すべてを並べるので特に多い。
    /// Appleはスコープを漏らし続けるとサンドボックスへの追加が効かなくなると明記している)。
    /// いまは、表示名のための読み込みは読み終えた時点で閉じ(loadBookForCoverName)、
    /// 開いたままにするのはピッカーのぶんだけにしてある。
    ///
    /// bookID単位で1回だけ開くのは、スコープの開閉が参照カウント式のため
    /// (閉じる側の1回と釣り合わせる)。
    private var pickerScopedURLByBookID: [String: AccessScope] = [:]

    /// 表示名を求めるための本の読み込みを、同時に走らせてよい数。
    ///
    /// 読み込みは書庫の展開・フォルダの再帰走査を伴い、セルの.taskから行ごとに呼ばれる。
    /// 絞らないと、一覧をスクロールしただけで見えた行の数だけ本を同時に開くことになる
    /// (監査で指摘 2026-09-13。CollectionTileImageStore.maxConcurrentComposesと同じ考え方)。
    private static let maxConcurrentNameLoads = 2
    private var activeNameLoads = 0
    /// 枠を待っている呼び出し。待っている間に取り消されたものは列から外して起こす(`acquireNameLoadSlot`)。
    private var nameLoadWaiters: [(id: UUID, continuation: CheckedContinuation<Bool, Never>)] = []

    /// 枠を取った 1 冊の読み込みを待つ上限(2026-10-25 のハング・クラッシュの監査 #13)。応答しない共有の本 2 冊で枠が埋まると、
    /// ほかの本の名前・表紙がいつまでも出なかった。過ぎたら待つのをやめて枠を返す(読み込みには中止を伝える。I/O 自体は止まらない)。
    private static let bookLoadLimit: Duration = .seconds(60)

    init(
        target: Target, layoutStore: LayoutStore, preferences: AppPreferences,
        resolveURL: @escaping @MainActor (String) async -> URL?
    ) {
        self.target = target
        self.layoutStore = layoutStore
        self.preferences = preferences
        self.resolveURL = resolveURL
        // ほかの画面でのカバーの指定・並べ替え・除外で控えを捨てる(invalidateCoverNames)。知らせの "bookID" があればその本だけ、
        // 付け替えなら関わった本(古い・新しい bookID)、どちらも無ければ全部。
        layoutChangeSubscription = NotificationCenter.default.publisher(for: .layoutDataDidChange)
            .sink { [weak self] notification in
                MainActor.assumeIsolated {
                    if let bookID = notification.userInfo?["bookID"] as? String {
                        self?.invalidateCoverNames(forBookIDs: [bookID])
                    } else if let relocated = notification.userInfo?[BookRelocationPlan.relocatedBookIDsUserInfoKey] as? Set<String> {
                        self?.invalidateCoverNames(forBookIDs: relocated)
                    } else {
                        self?.invalidateCoverNames(forBookIDs: nil)
                    }
                }
            }
        relocationSubscription = NotificationCenter.default.publisher(for: .booksDidRelocate)
            .sink { [weak self] notification in
                MainActor.assumeIsolated {
                    guard let self, let notice = BookRelocationNotice(notification) else { return }
                    self.inFlightWriteTargets = self.inFlightWriteTargets.mapValues { notice.current($0) }
                    self.pendingCropAnchors = notice.rekeyed(self.pendingCropAnchors)
                }
            }
    }

    deinit {
        // 閉じ損ねたピッカーのぶん(pickerScopedURLByBookIDのコメント参照)。
        for scope in pickerScopedURLByBookID.values {
            scope.end()
        }
    }

    // MARK: - カバーの表示名

    /// カバー列の表示文字列。まだ解決できていない間は読み込み中であることが分かる文字列を返す。
    func coverDisplayName(forBookID bookID: String) -> String {
        resolvedCoverNames[bookID] ?? String(localized: "Loading…", language: preferences.effectiveLocale)
    }

    /// この本のカバー表示名を最新化する。呼び出し元(カバー列のセル)の.taskから、行の表示中に
    /// 一度だけ呼ぶ想定(BookmarkListView.PageRowViewのサムネイル読み込みと同じ考え方)。
    func refreshCoverName(forBookID bookID: String) async {
        let generation = coverNameGeneration(forBookID: bookID)
        guard let settings = layoutStore.bookLayoutSettings(forBookID: bookID) else {
            await resolveDefaultCoverName(forBookID: bookID, generation: generation)
            return
        }
        switch target {
        case .coverImage:
            if let externalName = settings.externalCoverFileName {
                storeCoverName(externalName, forBookID: bookID, generation: generation)
                return
            }
            if settings.coverPageKey != nil, let cached = settings.coverPageDisplayName {
                storeCoverName(cached, forBookID: bookID, generation: generation)
                return
            }
        case .collectionCover:
            // 画像指定の表紙は、元の画像をアプリの中へ複製してある(名前はこちらが振ったUUID)。
            // 利用者に見せるのはその機械的な名前ではなく、「画像を指定している」という事実
            // ―― 元のファイル名は複製した時点の名前でしかなく、指し示す先はもう無いかも
            // しれない(それがそもそも分離した理由。BookLayoutSettingsの型コメント参照)。
            if settings.shelfCoverImageFileName != nil {
                storeCoverName(
                    String(localized: "Selected Image", language: preferences.effectiveLocale),
                    forBookID: bookID, generation: generation
                )
                return
            }
            if settings.shelfCoverPageKey != nil, let cached = settings.shelfCoverPageDisplayName {
                storeCoverName(cached, forBookID: bookID, generation: generation)
                return
            }
        }
        await resolveDefaultCoverName(forBookID: bookID, generation: generation)
    }

    /// 既定(上書き無し)の場合のカバー名。実際に書き出したときと同じロジック
    /// (EffectivePageOrder)で実質的な先頭ページを求める。
    ///
    /// ユーザー報告と同じ構図の改善: 以前はここで必ずBookLoader.load(from:)を呼んでいた。
    /// 欲しいのは「実質的な先頭ページのファイル名」1つだけなのに、そのために書庫を全走査して
    /// いたことになる。しかもこれは一覧のカバー列のセルごと(=対象の本の数だけ)呼ばれるため、
    /// 本体が未接続の外付け/ネットワークボリューム上にあるとウインドウを開くだけで延々と
    /// 読み込みが続いていた。
    ///
    /// 並べ替え(pageOrderOverride)と除外(excluded)はDBから引けるので、必要な本体側の情報は
    /// ページの並び順とファイル名だけ。まずキャッシュ(BookPageListCache)を見て、あればそれで
    /// 済ませる。無い場合だけ従来どおり読み込む(その読み込み自体がBookLoader.load経由で
    /// キャッシュを埋めるため、次回以降は読み込み無しで解決できる)。
    private func resolveDefaultCoverName(forBookID bookID: String, generation: Int) async {
        // 行の値は待つ前に写し取る(待っている間に行が消えうる。本の場所の解決が非同期になって待ちが増えた ―― 2026-10-11 の規約監査)。
        let pageOrderOverride = layoutStore.bookLayoutSettings(forBookID: bookID)?.pageOrderOverride
        let excludedKeys = Set(
            layoutStore.pageOverrides(forBookID: bookID).filter { $0.state == .excluded }.map(\.pageKey)
        )

        if cachesPageList(forBookID: bookID),
           let cached = await diskCaches.pageLists.pageList(forBookID: bookID), !cached.pages.isEmpty {
            // キャッシュのEntryはpageOrderSourceを持たないため、本体を読まずに分かる情報
            // (bookID=パスの拡張子)から判定する。PDF/EPUBはファイル自身が持つページ順
            // (.document)なので名前順に並べ替えてはいけない(MangaBook.pageOrderSource参照。
            // 現状はPDF/EPUBのsortKeyがゼロ埋め連番(%06d)のため並べ替えても偶然同じ順に
            // なるが、その偶然に依存しないための明示)。
            let pageOrderSource: PageOrderSource =
                (isPDFFile(bookID) || isEpubFile(bookID)) ? .document : .fileName
            let ordered = EffectivePageOrder.orderedPages(
                for: cached.pages, pageOrderSource: pageOrderSource,
                pageOrderOverride: pageOrderOverride, excludedKeys: excludedKeys
            )
            if let first = ordered.first {
                // 書庫の中のフォルダ・入れ子の書庫の中にある画像は、ファイル名だけでは
                // どのページか区別できないため、本の直下からの相対パスで表示する
                // (PageLocation参照)。folderPathを持たない古いキャッシュではnilになり、
                // 従来どおりファイル名だけになる。
                //
                // EPUBをここでも改めて弾いているのは、**この経路だけが本体を読み直さない**ため。
                // EPUBのfolderPathを残していた頃のキャッシュが手元にあると、その本を開き直す
                // まで`OEBPS/Images/001.jpg`のままになってしまう。
                let folderPath = isEpubFile(bookID) ? nil : first.folderPath
                storeCoverName(
                    folderPath.map { "\($0)/\(first.displayName)" } ?? first.displayName,
                    forBookID: bookID, generation: generation
                )
                return
            }
        }

        guard let book = await loadBookForCoverName(bookID: bookID) else { return }
        let ordered = EffectivePageOrder.orderedPages(
            for: book, pageOrderOverride: pageOrderOverride, excludedKeys: excludedKeys
        )
        guard let first = ordered.first else { return }
        storeCoverName(first.location(inBookAt: book.sourceURL).fullPath, forBookID: bookID, generation: generation)
    }

    // MARK: - カバーの絵(プレビュー)

    /// いまカバーになる絵を、最大`maxPixelSize`で復号する(2026-09-23、ユーザー要望)。読めなければnil。
    ///
    /// 使うのは2か所: カバー列の名前にカーソルを乗せたときの吹き出しと、ページを選ぶ画面で
    /// まだページを選んでいない(既定・画像を指定している)ときの「いまのカバー」。
    ///
    /// 道筋は棚の表紙の抽出と同じ`CoverImageResolver.coverImage`(指定した画像 → 指定したページ →
    /// 実効1ページ目)。**別の式で「どれがカバーか」を決め直さない** ―― 名前の列と絵が食い違うのを避ける。
    /// 行き先(`target`)で読む列だけを替える。指定した画像を使う本は本体を開かない(未接続のボリュームでも出る)。
    ///
    /// アクセスはこの呼び出しの間だけ開く(表示名の読み込みと同じ。`pickerScopedURLByBookID`のコメント参照)。
    /// 呼び出し元が取り消されても`coverImage`が戻るまでは閉じない(awaitが戻ってからdeferが走る)。
    func coverPreviewImage(forBookID bookID: String, maxPixelSize: CGFloat) async -> CGImage? {
        let snapshot: CoverImageResolver.OverrideSnapshot
        switch target {
        case .collectionCover:
            // 保管庫の画像はアプリ自身の領域なので、アクセスの開始は要らない(OverrideSnapshotのコメント)。
            snapshot = layoutStore.shelfCoverSnapshot(forBookID: bookID)
        case .coverImage:
            let settings = layoutStore.bookLayoutSettings(forBookID: bookID)
            let excludedKeys = Set(
                layoutStore.pageOverrides(forBookID: bookID).filter { $0.state == .excluded }.map(\.pageKey)
            )
            // 行の値は待つ前に読む(待っている間に書き換わりうる)。
            let coverPageKey = settings?.coverPageKey
            let pageOrderOverride = settings?.pageOrderOverride
            snapshot = CoverImageResolver.OverrideSnapshot(
                coverPageKey: coverPageKey,
                chosenImage: await layoutStore.resolvedExternalCoverURL(forBookID: bookID).map { .external($0) },
                pageOrderOverride: pageOrderOverride,
                excludedKeys: excludedKeys,
                pageRotations: layoutStore.pageRotations(forBookID: bookID)
            )
        }
        var scopes: [AccessScope] = []
        defer { scopes.forEach { $0.end() } }
        // 書き出し用の外部カバーはブックマークで指している利用者のファイルなので、読む間だけ開く。
        if target == .coverImage, case .external(let imageURL)? = snapshot.chosenImage {
            scopes.append(FileSystem.beginAccess(imageURL))
        }
        let bookURL = snapshot.chosenImage == nil ? await resolveURL(bookID) : nil
        if let bookURL {
            scopes.append(FileSystem.beginAccess(bookURL))
        }
        guard snapshot.chosenImage != nil || bookURL != nil else { return nil }
        // 本を開く読み込みは、表示名の読み込みと同じ枠(同時に 2 冊)で順番を待つ。待っている間にカーソルが離れた
        // (呼び出し元が取り消された)なら始めない(2026-09-23 の 3 回目の監査の低: 以前は枠も取り消しの確かめも無く、名前の列を
        // なぞるだけで本の読み込みが何冊も重なった)。
        guard await acquireNameLoadSlot() else { return nil }
        defer { releaseNameLoadSlot() }
        guard !Task.isCancelled else { return nil }
        // シークレットフォルダの本かは BookLoader.load が決める(要求 Q38。ここでは重ねない)。
        let cachesPageList = usesPageListCache
        let caches = diskCaches
        return try? await FileSystem.withDeadline(Self.bookLoadLimit) {
            await CoverImageResolver.coverImage(
                bookAt: bookURL, snapshot: snapshot, maxPixelSize: maxPixelSize,
                cachesPageList: cachesPageList, caches: caches
            )
        }
    }

    // MARK: - 本の読み込み

    /// カバーピッカー(本のページ一覧を表示する画面)から呼ばれる。この本を読み込んで返す。
    /// セキュリティスコープ付きアクセスは、ピッカーが開いている間ずっとサムネイルを読めるよう
    /// 開いたままにする。**ピッカーを閉じたら必ずendCoverPicker(bookID:)を呼ぶこと**
    /// (pickerScopedURLByBookIDのコメント参照)。
    ///
    /// 返す本は居場所の事実(`sourceFacts`)を持つ ―― ページを選んだときに行を作る書き込み(`setCover`)がメインでファイルに触らない
    /// ように、読み込みの後に `FileSystem` の上で求めておく(2026-10-11 の規約監査)。
    func loadBookForCoverPicker(bookID: String) async -> MangaBook? {
        guard let url = await resolveURL(bookID), !Task.isCancelled else { return nil }
        if pickerScopedURLByBookID[bookID] == nil {
            let scope = FileSystem.beginAccess(url)
            if scope.isOpen { pickerScopedURLByBookID[bookID] = scope }
        }
        var book = try? await BookLoader.load(
            from: url, cachesPageList: usesPageListCache, caches: diskCaches
        )
        if let sourceURL = book?.sourceURL {
            book?.sourceFacts = await BookSourceFacts.gather(sourceURL, makesBookmark: allowsCoverChanges(forBookID: bookID))
        }
        // 読み込んでいる間にピッカーが閉じられていたら(.taskが取り消される)、endCoverPickerは
        // 既に通り過ぎている。ここで閉じないと終了まで残る。
        if Task.isCancelled {
            endCoverPicker(bookID: bookID)
            return nil
        }
        return book
    }

    /// ピッカーが閉じた。開いていたアクセスを閉じる。
    func endCoverPicker(bookID: String) {
        pickerScopedURLByBookID.removeValue(forKey: bookID)?.end()
    }

    /// 表示名を求めるためだけに本を読む。**読み終えたらアクセスを閉じる**(使うのはページの
    /// 並びと名前だけで、読み込んだ後に元のファイルへは触らない)。同時に走る数は絞る
    /// (maxConcurrentNameLoadsのコメント参照)。
    private func loadBookForCoverName(bookID: String) async -> MangaBook? {
        guard await acquireNameLoadSlot() else { return nil }
        defer { releaseNameLoadSlot() }
        // 順番を待っている間に行が画面外へ流れていたら、読まずに戻る(場所を解いている間に流れたときも)。
        guard !Task.isCancelled, let url = await resolveURL(bookID), !Task.isCancelled else { return nil }
        let scope = FileSystem.beginAccess(url)
        defer { scope.end() }
        let cachesPageList = usesPageListCache
        let caches = diskCaches
        return try? await FileSystem.withDeadline(Self.bookLoadLimit) {
            try await BookLoader.load(from: url, cachesPageList: cachesPageList, caches: caches)
        }
    }

    /// その本でページ一覧のキャッシュを読むか。シークレットフォルダの本は使わない(書き込みの可否と同じ `Recording.of` ―― 要求 Q38。
    /// 本を読み込む経路の書き込みは BookLoader.load が同じ判定で止める)。
    private func cachesPageList(forBookID bookID: String) -> Bool {
        Recording.of(bookID: bookID, leavesNoRecord: !usesPageListCache) == .kept
    }

    /// - Returns: 枠を取れたか。**待っている間に取り消されたら false**(枠は取っていないので `releaseNameLoadSlot` を呼ばない)。
    ///   以前は取り消されても列に残り、枠が空くまで起こされなかった(行が画面外へ流れるたびに待ちが積み上がった。2026-10-25 の監査 #13)。
    private func acquireNameLoadSlot() async -> Bool {
        if activeNameLoads < Self.maxConcurrentNameLoads {
            activeNameLoads += 1
            return true
        }
        // 起こされた時点で枠は自分のもの(releaseNameLoadSlotが数を減らさずに次を起こす)。
        // CollectionTileImageStore.acquireComposeSlotと同じ規約。
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(returning: false)
                    return
                }
                nameLoadWaiters.append((id, continuation))
            }
        } onCancel: {
            // 取り消しはどのスレッドからも届く。列はメインのものなので、メインで外す(列に入る前に届いたなら、入った後に外れる ――
            // 列に入れるのはこのメインの周回の中)。
            Task { @MainActor [weak self] in self?.cancelNameLoadWaiter(id) }
        }
    }

    private func cancelNameLoadWaiter(_ id: UUID) {
        guard let index = nameLoadWaiters.firstIndex(where: { $0.id == id }) else { return }
        nameLoadWaiters.remove(at: index).continuation.resume(returning: false)
    }

    private func releaseNameLoadSlot() {
        if !nameLoadWaiters.isEmpty {
            nameLoadWaiters.removeFirst().continuation.resume(returning: true)
        } else {
            activeNameLoads -= 1
        }
    }

    // MARK: - カバーの指定

    /// その本のカバーの指定を変えてよいか。シークレットフォルダの本は変えさせない(指定はレイアウトの行と元画像の複製として
    /// 残る。SecretFolderStore)。入り口は同じ判定で閉じ(書き出しのカバー列・1 冊の書き出しシートは淡色、インスペクタの表紙は
    /// 右クリックとドロップを付けずに、メタデータの欄と同じ注意書きを表紙の下に出す ―― 2026-10-04 の監査 X-5・決定 11。以前は
    /// ここに「インスペクタも淡色」と書いていたが、インスペクタは理由も無く消していた)、ここでも断る(どの入り口から来ても行を
    /// 作らないように)。
    /// 判定は書き込みの可否と同じ `Recording.of`(要求 Q38)。書く口へも同じ値を渡す(`recording(forBookID:)`)。
    func allowsCoverChanges(forBookID bookID: String) -> Bool {
        recording(forBookID: bookID) == .kept
    }

    /// カバーの指定を書く口へ渡す値。本の痕跡なので、書く瞬間のシークレットフォルダの一覧で決める(要求 Q38・決定 A)。
    private func recording(forBookID bookID: String) -> Recording {
        Recording.of(bookID: bookID, leavesNoRecord: false)
    }

    /// 本に含まれる既存ページをカバーに指定する。
    func setCover(forBookID bookID: String, book: MangaBook, page: PageRef) {
        guard allowsCoverChanges(forBookID: bookID) else { return }
        // 表示名は、書庫の中のフォルダ・入れ子の書庫まで含めた本の中での相対パスで持つ
        // (ファイル名だけでは、章ごとに001.jpgから振り直されている本でどのページを
        // カバーにしたのか分からないため。PageLocation参照)。
        let coverName = page.location(inBookAt: book.sourceURL).fullPath
        switch target {
        case .coverImage:
            layoutStore.setCoverPageKey(
                for: book, pageKey: page.sortKey, displayName: coverName, recording: recording(forBookID: bookID)
            )
        case .collectionCover:
            // 手がかりはピッカーが本を読んだときにメインの外で求めたもの(`loadBookForCoverPicker`)。
            layoutStore.setShelfCoverPageKey(
                forBookID: bookID, anchors: book.recordAnchors,
                pageKey: page.sortKey, displayName: coverName, recording: recording(forBookID: bookID)
            )
        }
        resolvedCoverNames[bookID] = coverName
        noteCoverDidChange()
    }

    /// 表紙にする画像ファイルを選ばせて、選ばれたら表紙にする(ホームのインスペクタ・表紙の編集・書き出しの表紙の欄。2026-12-18 に
    /// 3 つの写しをまとめた。docs/plans/duplicate-implementations-audit-2026-12-18.md の B26)。
    /// - Parameter onChosen: 選ばれたとき(表紙にする前)に呼ぶ(書き出しの欄がシートを閉じる)。
    func chooseCoverFile(forBookID bookID: String, locale: Locale, onChosen: (() -> Void)? = nil) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        panel.message = String(localized: "Choose an image to use as the cover.", language: locale)
        panel.prompt = String(localized: "Choose", language: locale)
        WindowSheet.beginChoosing(panel) { [weak self] urls in
            guard let self, let url = urls?.first else { return }
            Task { await self.setCoverFile(forBookID: bookID, fileURL: url) }
            onChosen?()
        }
    }

    /// 本に含まれない画像ファイルを指定する。行き先で扱いが違う:
    /// - `.coverImage`: そのファイルへのブックマークを持つ(従来どおり。書き出しのたびに
    ///   元ファイルを読み直すので、原寸のまま書き出せる)
    /// - `.collectionCover`: **画像をアプリの中へ複製する**(元ファイルがどうなっても表紙は
    ///   壊れない。CollectionCoverSourceStoreの型コメント参照)
    ///
    /// どちらの場合も、指定した画像は本の一部としては扱わない(ビューアのページ一覧には
    /// 現れない)。
    ///
    /// 本を読み込まずに呼べる(メタデータ編集シートへの画像のドロップ)。行がまだ無い本のために
    /// 元ファイルのURLを一緒に渡すが、解決できなくても指定自体は成立する
    /// (LayoutStore.existingOrNewSettings(forBookID:sourceURL:)参照)。
    ///
    /// **失敗したら知らせる**(2026-10-04 の監査 TW-14)。以前は `try?` で捨て、パネルで選んだ・落とした画像がカバーにならなくても
    /// 何も出なかった。知らせは操作したウインドウのシートのアラート(`WindowSheet`。表紙を選ぶ画面のポップオーバーからならアプリモーダル)。
    /// 入口は 5 つ(書き出しのカバー列・インスペクタの表紙 2 種の右クリックとドロップ)あるので、ここで 1 度だけ出す。
    @discardableResult
    func setCoverFile(forBookID bookID: String, fileURL: URL) async -> Bool {
        guard allowsCoverChanges(forBookID: bookID) else { return false }
        do {
            switch target {
            case .coverImage:
                let (target, anchors) = await rowAnchorsFollowingRelocation(forBookID: bookID)
                try await layoutStore.setExternalCover(
                    forBookID: target, anchors: anchors, fileURL: fileURL, recording: recording(forBookID: target)
                )
                resolvedCoverNames[target] = fileURL.lastPathComponent
            case .collectionCover:
                // 表紙は画像をアプリの中へ複製する(元ファイルが消えても壊れないようにするため。
                // CollectionCoverSourceStoreの型コメント参照)。画像として読めなければ失敗。
                let (target, anchors) = await rowAnchorsFollowingRelocation(forBookID: bookID)
                try await layoutStore.setShelfCoverImage(
                    forBookID: target, anchors: anchors, fileURL: fileURL, recording: recording(forBookID: target)
                )
                resolvedCoverNames[target] = String(
                    localized: "Selected Image", language: preferences.effectiveLocale
                )
            }
        } catch {
            reportCoverFileFailure(fileURL, error: error)
            return false
        }
        noteCoverDidChange()
        return true
    }

    /// 画像をカバーにできなかったことの知らせ(setCoverFile)。テストの中では、答える役(SheetScripting)が無ければ WindowSheet が
    /// 出さずに終える(以前はここで `isRunningTests` を見て出さなかったので、知らせることをテストで確かめられなかった)。
    private func reportCoverFileFailure(_ fileURL: URL, error: Error) {
        let locale = preferences.effectiveLocale
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(
            format: String(localized: "“%@” couldn’t be used as the cover.", language: locale), fileURL.lastPathComponent
        )
        alert.informativeText = error.localizedDescription
        // ボタンを足さないと AppKit が OS の言語の「OK」を付ける(表示言語の設定に従わない)。
        alert.addButton(withTitle: String(localized: "OK", language: locale))
        WindowSheet.begin(alert) { _ in }
    }

    /// カバーの上書きを解除し、既定(先頭ページ)に戻す。
    ///
    /// カバーの切り出し位置(setCropAnchor)はここでは消さない ―― あちらは「どの画像か」ではなく
    /// 「その画像のどこを見せるか」という本の属性で、カバーを既定に戻しても意味を失わない
    /// (LayoutStore.setCoverCropAnchorのコメント参照)。
    func resetCover(forBookID bookID: String) {
        guard allowsCoverChanges(forBookID: bookID) else { return }
        switch target {
        case .coverImage: layoutStore.clearCoverOverride(forBookID: bookID)
        case .collectionCover: layoutStore.clearShelfCover(forBookID: bookID)
        }
        resolvedCoverNames.removeValue(forKey: bookID)
        noteCoverDidChange()
        Task { await refreshCoverName(forBookID: bookID) }
    }

    /// ページごとの画像の向き(PageRotationOverride。表紙を選ぶ一覧のサムネイルをビューアで見たとおりの向きにする。2026-11-23)。
    func pageRotations(forBookID bookID: String) -> [String: Int] {
        layoutStore.pageRotations(forBookID: bookID)
    }

    /// いまカバーに指定されている本の中のページ(未指定・外部ファイル指定ならnil)。
    /// ページを選ぶ画面が「いまどれが選ばれているか」を出すために読む。
    func coverPageKey(forBookID bookID: String) -> String? {
        let settings = layoutStore.bookLayoutSettings(forBookID: bookID)
        switch target {
        case .coverImage: return settings?.coverPageKey
        case .collectionCover: return settings?.shelfCoverPageKey
        }
    }

    // MARK: - カバーの切り出し位置(コレクションのグリッド表示にだけ効く)

    /// 本ごとの切り出し位置の上書き(nil = そのライブラリの設定に従う)。書き込みを待っている指定があればそれ(`setCropAnchor`)。
    func cropAnchor(forBookID bookID: String) -> CoverCropAnchor? {
        if let pending = pendingCropAnchors[bookID] { return pending }
        return layoutStore.bookLayoutSettings(forBookID: bookID)?.coverCropAnchor
    }

    /// 行がまだ無い本で、行を作る手がかりを求めている間の指定(本 → 最後に選ばれた位置)。
    private var pendingCropAnchors: [String: CoverCropAnchor?] = [:]

    /// 行が既にある本はその場で書く。無い本は、行に添える手がかり(ブックマークと識別子)をメインの外で求めてから書く
    /// (2026-10-11 の規約監査。以前はメインで本の場所を解いて手がかりを作っていた)。待っている間に選び直されたら、
    /// 最後に選ばれた位置を書く(メニューのチェックもその値を出す ―― `cropAnchor`)。
    func setCropAnchor(forBookID bookID: String, _ anchor: CoverCropAnchor?) {
        guard allowsCoverChanges(forBookID: bookID) else { return }
        if layoutStore.bookLayoutSettings(forBookID: bookID) != nil, pendingCropAnchors[bookID] == nil {
            layoutStore.setCoverCropAnchor(
                forBookID: bookID, anchors: nil, anchor: anchor, recording: recording(forBookID: bookID)
            )
            noteCoverDidChange()
            return
        }
        // 「自動のままにする」で行の無い本には何も書かない(LayoutStore.setCoverCropAnchor と同じ)。待っている指定も無ければ。
        guard anchor != nil || pendingCropAnchors[bookID] != nil else { return }
        let isAlreadyWaiting = pendingCropAnchors[bookID] != nil
        pendingCropAnchors[bookID] = .some(anchor)
        noteCoverDidChange()
        guard !isAlreadyWaiting else { return }
        Task {
            let (target, anchors) = await rowAnchorsFollowingRelocation(forBookID: bookID)
            guard let latest = pendingCropAnchors.removeValue(forKey: target) else { return }
            // 待っている間にシークレットフォルダへ入った本は、書く口が止める(`recording` は書く瞬間に決める ―― 要求 Q38)。
            layoutStore.setCoverCropAnchor(
                forBookID: target, anchors: anchors, anchor: latest, recording: recording(forBookID: target)
            )
            noteCoverDidChange()
        }
    }

    /// `rowAnchors` を求め、その間に本が移っていれば移った先の bookID も返す(`inFlightWriteTargets`)。
    ///
    /// 移っていたら手がかりは捨てる(nil)。別のボリュームへ移した(写して消した)本では、古い場所の識別子と消えたファイルへの
    /// ブックマークになるため(MetadataGenerator.relocate と同じ。2026-10-11 のレビュー)。行の手がかりは、次にその本を開いたときの
    /// 補完が埋める。移った先に行が既にあれば(付け替えで運ばれた)、もともと手がかりは要らない。
    private func rowAnchorsFollowingRelocation(forBookID bookID: String) async -> (bookID: String, anchors: BookRowAnchors?) {
        let token = UUID()
        inFlightWriteTargets[token] = bookID
        let anchors = await rowAnchors(forBookID: bookID)
        let target = inFlightWriteTargets.removeValue(forKey: token) ?? bookID
        guard target == bookID, layoutStore.bookLayoutSettings(forBookID: target) == nil else { return (target, nil) }
        return (target, anchors)
    }

    /// 行がまだ無い本に添える手がかり。本の場所を解いて(`resolveURL`)、`FileSystem` の上で作る。行が既にあれば要らない(nil)。
    private func rowAnchors(forBookID bookID: String) async -> BookRowAnchors? {
        guard layoutStore.bookLayoutSettings(forBookID: bookID) == nil else { return nil }
        return await BookRowAnchors.gather(await resolveURL(bookID))
    }
}
