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
    /// 同期するか(下書き。フォルダと一緒に、閉じたとき・Return・アプリの終了で書く)。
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
        // 打ち終わりの合図は3つ ―― Returnと、この面が閉じたときと、出したままアプリを終えるとき。`.onSubmit`は下にある
        // TextFieldの確定を拾う(SwiftUIの確定は親へ伝わる)。パネルやドロップで選んだ場合も
        // 同じく閉じたとき(か終えるとき)に書かれる ―― どのみち結果が見えるのは一覧へ戻ってからなので、
        // 入り口によって書く時機を変えない。
        .onSubmit { commitDraft() }
        .auxiliaryWindowPresence { isPresented in
            if !isPresented { commitDraft() }
        }
        .onFinishingWrites {
            commitDraft()
            // ストアも同じ知らせで書くが、この面より先に受けることがある。
            collectionStore.finishFolderChangesAtTermination()
        }
        .padding(12)
        // 幅は固定する。下限だけだと、パスの欄に引かれて面がパスの長さまで広がった(2026-12-30。名前のシートと同じ決め)。
        .frame(width: 340, alignment: .leading)
        // 出たときの焦点は面そのものが受ける。欄が受けると入力中の表示になり、長いパスの末尾(フォルダの名前)が切れて見えなかった
        // (2026-12-30 の実機。中央の省略は、入力中の欄には効かない)。
        .focusable()
        .focusEffectDisabled()
    }

    /// 下書きをDBへ書く(書く手順と順番は `CollectionStore.changeAutoFolder`)。この面で変えたものだけを渡し、変えていなければ何もしない。
    ///
    /// LibrarySettingsPopoverのラジオは`@State`に写さず毎回DBを読んでいるが、こちらは
    /// 打っている途中という中間状態があるので下書きを持つ(draftFolderのコメント参照)。
    private func commitDraft() {
        let choseFolder = draftFolder.map(PlaceKey.init) != loadedFolder.map(PlaceKey.init)
        let choseSyncs = draftSyncs != loadedSyncs
        guard choseFolder || choseSyncs else { return }
        loadedFolder = draftFolder
        loadedSyncs = draftSyncs
        collectionStore.changeAutoFolder(
            of: collectionID, to: choseFolder ? .some(draftFolder) : nil, syncs: choseSyncs ? draftSyncs : nil, scanner: autoFolderScanner)
    }
}
