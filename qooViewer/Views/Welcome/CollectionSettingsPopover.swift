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
/// いま持っているのは自動登録フォルダと、そのフォルダと同期するかどうか(2026-12-05。既定は足すだけ。同期にすると、フォルダから
/// 無くなった本が外れ、フォルダが無くなればコレクションも削除され、手での追加・削除はできなくなる ―― BookCollection.autoFolderSyncs):
/// - **自動登録フォルダ** … ここに指定したフォルダの直下へ本が増えると、ウェルカム画面を
///   見にきたタイミングでこのコレクションへ自動的に足される(CollectionAutoFolderScanner)。
///   拾う本の範囲は、そのフォルダを左ペインの一覧へドロップしてコレクションを作ったときとまったく同じ
///   (直下だけ。ShelfFolderResolver)。
///
/// LibrarySettingsPopoverと同じく**説明文は置かない**(ユーザー指示 2026-09-09)。例外は
/// アクセス権が無いときの1行だけで、あれは飾りではなく「設定は入っているのに何も起きない」
/// 状態を画面から読めるようにするためのもの(CollectionAutoFolderRow参照)。
///
/// ポップオーバーの中身はmacOSが不透明に描くので、すりガラス面の輪郭は要らない(CLAUDE.md)。
struct CollectionSettingsPopover: View {
    /// **モデルの参照ではなくidで持ち、使うたびに引き直す**(監査で指摘 2026-09-13)。
    /// 開いている間に別のウインドウがこのコレクションを消すと、一覧側が組み変わってこの面が
    /// 閉じ、`onDisappear`の書き込み(commitDraft)が走る。参照を持ったままだと、そこで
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

    /// 下書きのフォルダと同期したら外れる本の数(そのフォルダの直下に無い本。パスだけで数える)。
    private var outsideBookCount: Int {
        guard draftSyncs, let collection, let folder = draftFolder else { return 0 }
        return collection.items.filter { !CollectionStore.isDirectChild($0.bookID, of: folder.path) }.count
    }

    /// いまのコレクション(消されていればnil)。
    private var collection: BookCollection? {
        collectionStore.collection(withID: collectionID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Collection Settings")
                    .font(.headline)
                Text(collection?.name ?? "")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(collection?.name ?? "")
                    .frame(maxWidth: 300, alignment: .leading)
            }

            Divider()

            VStack(alignment: .leading, spacing: 2) {
                Text("Auto-Add Folder")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                CollectionAutoFolderRow(folder: $draftFolder)
                // 足すだけ(既定)か、フォルダと同期するか(2026-12-05、利用者の決定。BookCollection.autoFolderSyncs)。
                // 何が起きるかはツールチップで(この面には説明文を置かない)。フォルダが未設定の間は押せない。
                Toggle("Sync with This Folder", isOn: $draftSyncs)
                    .disabled(draftFolder == nil)
                    .help("Keeps the collection identical to the folder: books that leave the folder are removed from the collection, and deleting the folder deletes the collection. Books can no longer be added or removed by hand.")
                    .padding(.top, 4)
                // 同期すると外れる本があるなら、書き込む前に言う(同期するコレクションの中身はフォルダの直下の本だけ)。
                // 飾りの説明文ではなく、設定を入れた結果として本が消えることを画面から読めるようにする 1 行。
                if outsideBookCount > 0 {
                    Text("\(outsideBookCount) book(s) that aren’t in this folder will be removed from the collection.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 320, alignment: .leading)
                }
            }
        }
        .onAppear {
            draftFolder = collection?.autoFolderURL
            draftSyncs = collection?.autoFolderSyncs ?? false
        }
        // 打ち終わりの合図は2つ ―― Returnと、この面が閉じたとき。`.onSubmit`は下にある
        // TextFieldの確定を拾う(SwiftUIの確定は親へ伝わる)。パネルやドロップで選んだ場合も
        // 同じく閉じたときに書かれる ―― どのみち結果が見えるのは一覧へ戻ってからなので、
        // 入り口によって書く時機を変えない。
        .onSubmit { commitDraft() }
        .onDisappear { commitDraft() }
        .padding(12)
        // パスを出す欄があるので、ライブラリの設定より広めの下限を与える(それでも長いパスは
        // 中略されるが、末尾のフォルダ名は必ず見えるようにしてある)。
        .frame(minWidth: 340, alignment: .leading)
    }

    /// 下書きをDBへ書く。変わっていなければ何もしない。
    ///
    /// 書いた直後に走査を予約するのは、指定した瞬間にそのフォルダの本が入ってほしいため
    /// (次にアプリがアクティブになるまで何も起きないと、設定が効いているのか分からない)。
    ///
    /// LibrarySettingsPopoverのラジオは`@State`に写さず毎回DBを読んでいるが、こちらは
    /// 打っている途中という中間状態があるので下書きを持つ(draftFolderのコメント参照)。
    private func commitDraft() {
        guard let collection else { return }
        // フォルダを外したら、同期も外す(フォルダの無い同期は無い)。
        let syncs = draftSyncs && draftFolder != nil
        guard draftFolder?.path != collection.autoFolderPath || syncs != collection.autoFolderSyncs else { return }
        collectionStore.setAutoFolder(draftFolder, for: collection)
        collectionStore.setAutoFolderSyncs(syncs, for: collection)
        autoFolderScanner.scheduleScan()
    }
}
