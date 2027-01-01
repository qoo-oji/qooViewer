import AppKit
import SwiftUI

/// コレクションへ本を入れるシート(改善要望5)。「＋」で新しいコレクションを作った直後と、
/// 既存のコレクションへ本を足すとき(コレクションの中の「＋」・右クリックの「本を追加…」)の両方で出る。
///
/// ■ 「まだ行の無いコレクション」を相手にすることがある
/// 1冊も入らないコレクションは作らない方針(CollectionStore.createCollection参照)なので、
/// 「＋」で名前を決めた直後はまだ行が無い。1冊目が入った時点で`createCollection`が行を作り、
/// 2冊目以降は`add(_:to:)`。1冊も入れずに閉じれば何も残らない ―― つまり空のまま閉じる操作が
/// そのまま取り消しになる。
///
/// ■ 一覧に出るのは**作った時点で入った本と、この面で入れたぶんだけ**
/// 以前は入れ先のコレクションの中身を丸ごと並べていたが、既に入っている本が並んでいると、
/// いま落とした本がどれなのか読めない(ユーザー指摘 2026-09-09: 「すでに追加済みのファイルは
/// 表示しないでほしい。まぎらわしい」)。この面を開いてから入った本だけを、入った順に積む。
/// 「＋」で自動登録フォルダを選んで作った直後は、そのフォルダの本がもう入っているので、それも並べる
/// (2026-12-30、利用者の要望: 空の一覧が出ると、何も登録されていないように見える)。
/// 棚全体の冊数は見出しのコレクション名の隣に出ているので、そちらで分かる。
///
/// 既に入っている本を落としたときは、`CollectionStore.add(_:to:)`がパス/iノードで弾くため
/// 行は増えない ―― 「追加済みは出さない」がそのまま成り立つ。
///
/// ■ ドロップを自前で受ける理由
/// シートは別のNSWindowなので、ウインドウ本体に付けた唯一のドロップ受け口
/// (ContentView.windowBody)には届かない。URLの取り出しだけは共通の
/// `fileURLDropTarget`を通す(BookFileDropTarget.swiftのコメント参照)。
///
/// シートの中身はmacOSが不透明に描くので、すりガラス面の輪郭は要らない(.claude/rules/text-tooltips-surfaces.md 参照)。
struct AddBooksPanel: View {
    @EnvironmentObject private var collectionStore: CollectionStore
    @EnvironmentObject private var coverExtractor: CollectionCoverExtractor
    @EnvironmentObject private var layoutStore: LayoutStore
    @EnvironmentObject private var preferences: AppPreferences
    /// 表紙の切り出し位置が変わったら描き直す。
    @StateObject private var layoutChange = LayoutChangeRedraw()
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss

    /// 対象。1冊目が入ると`collectionID`が埋まる。
    @Binding var target: WelcomeLibraryState.AddBooksTarget

    @State private var isDropTargeted = false
    /// 追加の判定(フォルダの列挙を伴う)が走っている間。二重に走らせない。
    @State private var isAdding = false
    /// 今の回。「キャンセル」で打ち切る。
    @State private var addingTask: Task<Void, Never>?
    /// 振り分けている間に落とされた分(2026-10-04 の監査 H-7)。今の回が終わったら続けて足す。以前は受け口が強調して受け取った
    /// うえで `add` の `!isAdding` で黙って捨てていた(NAS 上の大きなフォルダを落とした直後にもう 1 つ落とすと、2 つ目が消えた)。
    @State private var queuedURLs: [URL] = []
    /// 最後の追加で入れなかったもの(本でない・既に入っていた)の知らせ。無ければ nil(2026-09-27。以前は黙っていた)。
    @State private var notice: String?

    private var collection: CollectionRow? {
        target.collectionID.flatMap { collectionStore.collection(withID: $0) }
    }

    /// 入れ先のライブラリ。カバーの縦横比だけのために引く(この一覧の22ptのセルも、
    /// 一覧に並んだときと同じ形で出したい)。
    private var library: LibraryRow? {
        collectionStore.library(withID: target.libraryID)
    }

    /// 一覧に並べる本(型コメント参照)。外された本は黙って落ちる。
    private var items: [CollectionItemRow] {
        target.addedItemIDs.compactMap { collectionStore.item(withID: $0) }
    }

    /// 見出しに出す冊数。こちらは**棚全体**の冊数(一覧と違い、入れ先が今どれだけ持っているか)。
    private var collectionCount: Int {
        collection.map { collectionStore.itemCount(in: $0) } ?? 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("Add Books")
                    .font(.headline)
                    .fixedSize()
                TruncatedText(collection?.name ?? target.name)
                    .foregroundStyle(.secondary)
                // 冊数は名前のすぐ隣に置く ―― 下に裸の数字だけを置いても何の数か読めない
                // (サイドパネルの各見出しと、コレクションの中の見出しと同じ並べ方)。
                Text("\(collectionCount)")
                    .monospacedDigit()
                    .secondaryNote()
                    .fixedSize()
                Spacer(minLength: 8)
                Button("Add Books…") {
                    let panel = ChoosingPanel.open(
                        .filesAndFolders, allowsMultiple: true,
                        prompt: locale.text("Add"),
                        message: locale.text("Choose books to add to this collection.")
                    )
                    // このウインドウのシート(2026-09-27。WindowSheet)。その間にライブラリ機能が切られていたら足さない。
                    WindowSheet.beginChoosing(panel) { urls in
                        guard let urls, preferences.libraryFeatureEnabled else { return }
                        add(urls)
                    }
                }
                    .disabled(isAdding)
                    .fixedSize()
            }

            bookList

            HStack(alignment: .firstTextBaseline) {
                if let notice {
                    Text(verbatim: notice)
                        .secondaryNote(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                // 足している途中は Esc で閉じさせない(完了と同じく、足した本はもう入っている)。
                SheetCloseButton(title: "Done", acceptsEscape: !isAdding) { dismiss() }
            }
        }
        .padding(20)
        .frame(width: 480, height: 420)
        // 待つ間は、ウインドウの札と同じもの(応答しない場所の本では長く待つ)。
        .overlay {
            BookLoadingOverlay(progress: isAdding ? BookLoadProgress() : nil, purpose: .adding) {
                addingTask?.cancel()
                queuedURLs = []
                isAdding = false
            }
        }
    }

    private var bookList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(items, id: \.id) { item in
                    HStack(spacing: 8) {
                        CollectionCoverThumbnail(
                            item: item,
                            coverStore: collectionStore.coverStore,
                            aspectRatio: library?.coverAspectRatio ?? .portrait,
                            anchor: library.map { layoutStore.coverCropAnchor(for: item, in: $0) } ?? .center,
                            fit: library?.coverFit ?? .crop,
                            displayWidth: 22,
                            exists: collectionStore.cachedFileExists(for: item),
                            isExtracting: coverExtractor.inFlightItemIDs.contains(item.id),
                            coverRevision: collectionStore.coverRevision(for: item)
                        )
                        .frame(width: 22)
                        Text(item.title)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 0)
                        FormatBadgeView(bookID: item.bookID)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .toolTip(item.bookID)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
        )
        .overlay {
            if items.isEmpty {
                Text("Drag books here, or use “Add Books…”.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(24)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(
                    isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.3),
                    lineWidth: isDropTargeted ? 3 : 1
                )
                .allowsHitTesting(false)
        }
        .fileURLDropTarget(isTargeted: $isDropTargeted) { urls, _ in
            add(urls)
        }
    }

    // MARK: - 追加

    /// 落とされた/選ばれたURLから本だけを拾って登録する。棚(本の並んだフォルダ)は中の本へ
    /// 展開する(CollectionDropClassifier.booksToAdd参照)。
    ///
    /// 入れ先は**落とされた時点のもの**(`into` が無ければ今のパネルの対象)を控えて使う(2026-10-05 の監査 A6-F1)。振り分けを待つ間に
    /// パネルが閉じられ、別のコレクションの「本を追加」が開いても、落とされたコレクションへ入れる。パネルへの書き戻し(作った
    /// コレクションの id)は、パネルの対象が同じ(`AddBooksTarget.id`)ときだけ。
    private func add(_ urls: [URL], into given: WelcomeLibraryState.AddBooksTarget? = nil) {
        guard !urls.isEmpty else { return }
        // 足している最中なら積んでおき、終わってから足す(queuedURLs のコメント)。
        guard !isAdding else {
            queuedURLs.append(contentsOf: urls)
            return
        }
        isAdding = true
        let order = preferences.siblingBookOrder
        let locale = locale
        let dropTarget = given ?? target
        addingTask = RunningWorkRegistry.start(.save) {
            var into = dropTarget
            defer {
                // 1 回ぶんを足し終えたら、その間に積まれた分を続けて足す(H-7)。待つ間にライブラリ機能が切られていたら足さずに捨てる
                // (パネルを出したままでも、切った後に登録しない ―― 選ぶパネルの戻りと同じ確かめ)。
                //
                // 積まれた分は**今の回と同じ入れ先へ**足す(`into`。今の回で作ったコレクションの id も入っている ―― 2026-10-05 の監査 A6-F1。以前は
                // 続けて足すときに入れ先をバインディングから読み直したので、待つ間にパネルを閉じて別のコレクションで開き直すと、そちらへ入った)。
                if !Task.isCancelled {
                    isAdding = false
                    let next = queuedURLs
                    queuedURLs = []
                    if !next.isEmpty, preferences.libraryFeatureEnabled { add(next, into: into) }
                }
            }
            let classified = await CollectionDropClassifier.classify(urls, order: order)
            let books = CollectionDropClassifier.booksToAdd(from: classified)
            // ブックマークの生成はメインアクターの外で(CollectionStore.makePendingItemsのコメント参照)。
            let made = await CollectionStore.makePendingItems(for: books)
            guard !Task.isCancelled else { return }
            // 入れなかったものを知らせる(本でない・応答しない・シークレットフォルダの本)。
            let ignored = WelcomeDropHandling.refusal(for: classified, locale: locale)
            var parts = [ignored, made.refusal(locale: locale)]
            defer { notice = parts.compactMap(\.self).isEmpty ? nil : parts.compactMap(\.self).joined(separator: " ") }
            guard !made.items.isEmpty else { return }

            // 待つ間にこのパネル(同じ対象)が別の回でコレクションを作っていれば、それへ入れる。
            let isPanelTarget = target.id == into.id
            if isPanelTarget, into.collectionID == nil, let created = target.collectionID { into.collectionID = created }
            let result: CollectionBookAdding.Result
            if let collectionID = into.collectionID {
                guard let placed = CollectionBookAdding.place(
                    made, in: collectionID, collectionStore: collectionStore, coverExtractor: coverExtractor, locale: locale
                ) else { return }
                result = placed
            } else if let library = collectionStore.library(withID: into.libraryID),
                      let (created, added) = CollectionBookAdding.create(
                          name: into.name, in: library, items: made.items, autoFolder: into.autoFolder,
                          collectionStore: collectionStore, coverExtractor: coverExtractor) {
                into.collectionID = created.id
                if isPanelTarget { target.collectionID = created.id }
                result = CollectionBookAdding.Result(
                    addedTitles: added.map(\.title), requestedCount: made.items.count, collectionName: created.name,
                    refusal: made.refusal(locale: locale), addedItemIDs: added.map(\.id))
            } else {
                return
            }
            // 入った順に積む。既に入っていた本はストアが弾いて返さないので、ここには来ない。
            if isPanelTarget { target.addedItemIDs.append(contentsOf: result.addedItemIDs) }
            if result.requestedCount == 0 {
                parts = [result.message(locale: locale)]  // 足せないコレクション(同期している・消えた)
            } else if result.addedTitles.count < result.requestedCount {
                parts = [ignored, result.message(locale: locale)]  // 全部入ったなら言わない(このパネルの一覧に並ぶ)
            }
        }
    }
}

extension View {
    /// 「本を追加」パネルのシート(ホームと「コレクションの管理」ウインドウ)。
    func addBooksSheet(_ addingBooks: Binding<WelcomeLibraryState.AddBooksTarget?>) -> some View {
        sheet(isPresented: addingBooks.isPresent) {
            if let target = addingBooks.wrappedValue {
                AddBooksPanel(
                    target: Binding(
                        get: { addingBooks.wrappedValue ?? target },
                        // 閉じた後に書き戻さない ―― 追加の途中(フォルダの振り分けを待っている間)に
                        // 閉じると、終わった時点の書き戻しでパネルがもう一度開いていた。
                        set: { if addingBooks.wrappedValue != nil { addingBooks.wrappedValue = $0 } }
                    )
                )
            }
        }
    }
}
