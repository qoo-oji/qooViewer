import SwiftUI

/// コレクション1つ分の設定(ユーザー要望 2026-09-09)。コレクションの中を見ているときに、
/// 右上のスライダーの右の歯車から出す。
///
/// **一覧ではライブラリの設定(LibrarySettingsPopover)が同じ場所から出る。** 以前は
/// コレクションの中でも一覧と同じライブラリの設定が出ていたが、開いている棚があるのに
/// その外側の設定が出るのは筋が通らない、というユーザーの判断で分けた。カバーの見せ方
/// (縦横比・切り出す位置・地の色)はライブラリ単位の設定のままなので、変えるときは
/// 一覧へ戻る。
///
/// いま持っているのは自動登録フォルダと、そのフォルダと同期するかどうか(2026-12-05。既定は足すだけ。同期にすると、フォルダの外へ
/// 移した本・見つからない本・フォルダは確認の一覧で選んで外す・削除し、手での追加・削除はできなくなる ―― docs/14「同期」):
/// - **自動登録フォルダ** … ここに指定したフォルダの直下へ本が増えると、ウェルカム画面を
///   見にきたタイミングでこのコレクションへ自動的に足される(CollectionAutoFolderScanner)。
///   拾う本の範囲は、そのフォルダを左ペインの一覧へドロップしてコレクションを作ったときとまったく同じ
///   (直下だけ。ShelfFolderResolver)。
///
/// LibrarySettingsPopoverと同じく**説明文は置かない**(ユーザー指示 2026-09-09)。例外は
/// アクセス権が無いときの1行だけで、あれは飾りではなく「設定は入っているのに何も起きない」
/// 状態を画面から読めるようにするためのもの(CollectionAutoFolderRow参照)。
///
/// ポップオーバーの中身はmacOSが不透明に描くので、すりガラス面の輪郭は要らない(.claude/rules/text-tooltips-surfaces.md)。
struct CollectionSettingsPopover: View {
    /// **モデルの参照ではなくidで持ち、使うたびに引き直す**(監査で指摘 2026-09-13)。
    /// 開いている間に別のウインドウがこのコレクションを消すと、一覧側が組み変わってこの面が
    /// 閉じ、閉じたときの書き込み(commitDraft)が走る。参照を持ったままだと、そこで
    /// 削除済みのSwiftDataモデルに触れて落ちうる(他の画面が削除・リネームの対象をidで
    /// 持っているのと同じ理由。CollectionGridView.renamingCollectionID参照)。
    let collectionID: UUID

    @EnvironmentObject private var collectionStore: CollectionStore
    @EnvironmentObject private var autoFolderScanner: CollectionAutoFolderScanner

    /// 欄で編集している最中の値。**DBへはまだ書かない**(下書き)。
    ///
    /// パスは直接打てる(CollectionAutoFolderRow)ので、1文字ごとにDBへ書くと、そのたびに
    /// save() と `.collectionsDidChange` の通知と `reload()` が走り、後ろの一覧が描き直される。
    /// 打ち終わりを待って1回だけ書く。
    @State private var draftFolder: URL?
    /// 同期するか(下書き。フォルダと一緒に、閉じたとき・Return で書く)。
    @State private var draftSyncs = false
    /// 下書きの元の値。この面で変えていなければ書かない ―― 「コレクションの管理」の一覧では、面を出したまま行のチェックボックスで
    /// 同期を変えられ、フォルダは名前を変える・移すと記録が付いていくので、閉じるときの古い下書きがそれを戻していた。
    @State private var loadedFolder: URL?
    @State private var loadedSyncs = false
    /// いまのコレクション(消されていればnil)。
    private var collection: CollectionRow? {
        collectionStore.collection(withID: collectionID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Collection Settings")
                    .font(.headline)
                TruncatedText(collection?.name ?? "")
                    .secondaryNote(.subheadline)
                    .frame(maxWidth: 300, alignment: .leading)
            }

            Divider()

            CollectionAutoFolderRow(folder: $draftFolder, syncs: $draftSyncs)
        }
        .onAppear {
            draftFolder = collection?.autoFolderURL
            loadedFolder = draftFolder
            draftSyncs = collection?.autoFolderSyncs ?? false
            loadedSyncs = draftSyncs
        }
        // 打ち終わりの合図は2つ ―― Returnと、この面が閉じたとき。`.onSubmit`は下にある
        // TextFieldの確定を拾う(SwiftUIの確定は親へ伝わる)。パネルやドロップで選んだ場合も
        // 同じく閉じたときに書かれる ―― どのみち結果が見えるのは一覧へ戻ってからなので、
        // 入り口によって書く時機を変えない。
        .onSubmit { commitDraft() }
        .auxiliaryWindowPresence { isPresented in
            if !isPresented { commitDraft() }
        }
        .onFinishingWrites { commitDraft(atTermination: true) }
        .padding(12)
        // 幅は固定する。下限だけだと、パスの欄に引かれて面がパスの長さまで広がった(2026-12-30。名前のシートと同じ決め)。
        .frame(width: 340, alignment: .leading)
        // 出たときの焦点は面そのものが受ける。欄が受けると入力中の表示になり、長いパスの末尾(フォルダの名前)が切れて見えなかった
        // (2026-12-30 の実機。中央の省略は、入力中の欄には効かない)。
        .focusable()
        .focusEffectDisabled()
    }

    /// 下書きをDBへ書く。変わっていなければ何もしない。
    ///
    /// 書いた直後に走査を予約するのは、指定した瞬間にそのフォルダの本が入ってほしいため
    /// (次にアプリがアクティブになるまで何も起きないと、設定が効いているのか分からない)。
    ///
    /// LibrarySettingsPopoverのラジオは`@State`に写さず毎回DBを読んでいるが、こちらは
    /// 打っている途中という中間状態があるので下書きを持つ(draftFolderのコメント参照)。
    ///
    /// - Parameter atTermination: 面を出したままアプリを終える。下の列はこの後もう進まないので、その場で書く(走査は次の起動でする)。
    private func commitDraft(atTermination: Bool = false) {
        // 終了では、確定済みでも列に残っている変更は書かれないので、下書きを丸ごと書く。
        let writesAll = atTermination && !collectionStore.folderChanges.isEmpty
        let chosenSyncs = draftSyncs == loadedSyncs && !writesAll ? nil : draftSyncs
        loadedSyncs = draftSyncs
        let choseFolder = writesAll || draftFolder.map(PlaceKey.init) != loadedFolder.map(PlaceKey.init)
        loadedFolder = draftFolder
        let id = collectionID
        let folder = draftFolder
        let store = collectionStore
        let scanner = autoFolderScanner
        if atTermination {
            var canonical: CollectionStore.AutoFolder?
            if choseFolder, let folder {
                canonical = FileSystem.waitAtTermination { CollectionStore.AutoFolder.canonicalBlocking(folder, access: $0) }
                // 応答しない場所なら書かない。
                guard canonical != nil else { return }
            }
            return Self.store(choseFolder ? .some(canonical) : nil, syncs: chosenSyncs, to: id, in: store)
        }
        // 書く順を確定した順に揃える(Return と閉じたときの 2 回が続きうる。2026-12-06 のコードレビュー ―― 以前はそれぞれが別々に実体の
        // パスを確かめ、遅れて終わった古い下書きが新しい方を上書きしえた)。変わったかどうかも、前の書き込みが済んでから比べる。
        store.folderChanges.add {
            let folder = choseFolder ? folder : store.collection(withID: id)?.autoFolderURL
            await Self.write(folder: folder, syncs: chosenSyncs, to: id, in: store, scanner: scanner)
        }
    }

    /// フォルダと同期を書き、走査を予約する。変わっていなければ何もしない(「コレクションの管理」の一覧の「変更…」も使う)。
    ///
    /// フォルダは実体のパスにしてから書く(CollectionStore.AutoFolder。リンクを解くのでメインの外で)。同期の印は同じ回に書く ――
    /// 実体のパスになる前のフォルダで同期を始めない。待つ間にコレクションが消えたら何もしない。
    /// - Parameter syncs: nil なら今のまま。
    static func write(
        folder: URL?, syncs: Bool?, to id: UUID, in store: CollectionStore, scanner: CollectionAutoFolderScanner
    ) async {
        guard let current = store.collection(withID: id) else { return }
        let changesFolder = folder.map(PlaceKey.init) != current.autoFolderPath.map(PlaceKey.init(path:))
        guard changesFolder || ((syncs ?? current.autoFolderSyncs) && folder != nil) != current.autoFolderSyncs else { return }
        var canonical: CollectionStore.AutoFolder?
        if changesFolder, let folder { canonical = await CollectionStore.AutoFolder.canonical(folder) }
        Self.store(changesFolder ? .some(canonical) : nil, syncs: syncs, to: id, in: store)
        scanner.scheduleScan()
    }

    /// 書く本体(アプリの終了でも使う)。
    /// - Parameter folder: nil なら今のまま(同期だけを変えたとき。実体のパスを待つ間に変わったフォルダを、古い方へ戻さない)。
    private static func store(
        _ folder: CollectionStore.AutoFolder??, syncs: Bool?, to id: UUID, in store: CollectionStore
    ) {
        if let folder, let current = store.collection(withID: id) { store.setAutoFolder(folder, for: current) }
        // 待つ間に一覧のチェックボックスで変えた同期を戻さないよう、引き直した値から決める。フォルダを外したら、同期も外す。
        guard let collection = store.collection(withID: id) else { return }
        store.setAutoFolderSyncs((syncs ?? collection.autoFolderSyncs) && collection.autoFolderPath != nil, for: collection)
    }
}
