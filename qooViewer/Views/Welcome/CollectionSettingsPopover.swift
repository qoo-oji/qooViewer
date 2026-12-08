import AppKit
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
    @Environment(\.locale) private var locale

    /// 欄で編集している最中の値。**DBへはまだ書かない**(下書き)。
    ///
    /// パスは直接打てる(CollectionAutoFolderRow)ので、1文字ごとにDBへ書くと、そのたびに
    /// save() と `.collectionsDidChange` の通知と `reload()` が走り、後ろの一覧が描き直される。
    /// 打ち終わりを待って1回だけ書く。
    @State private var draftFolder: URL?
    /// 同期するか(下書き。フォルダと一緒に、閉じたとき・Return で書く)。
    @State private var draftSyncs = false
    /// 前の書き込み(Return と閉じたときの 2 回が続きうる)。次の書き込みはこれを待ってから決める ―― 書く順を確定した順に揃える
    /// (2026-12-06 のコードレビュー。以前はそれぞれが別々に実体のパスを確かめ、遅れて終わった古い下書きが新しい方を上書きしえた)。
    @State private var commitTask: Task<Void, Never>?
    /// いまのコレクション(消されていればnil)。
    private var collection: BookCollectionValue? {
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
                CollectionAutoFolderRow(folder: $draftFolder, offersLocating: true)
                // 足すだけ(既定)か、フォルダと同期するか(2026-12-05、利用者の決定。BookCollection.autoFolderSyncs)。
                // 何が起きるかはツールチップで(この面には説明文を置かない)。フォルダが未設定の間は押せない。
                Toggle("Sync with This Folder", isOn: $draftSyncs)
                    .disabled(draftFolder == nil)
                    .help("Keeps the collection identical to the folder: books that leave the folder and a folder that can’t be found are listed for you to review and remove. Books can no longer be added or removed by hand.")
                    .padding(.top, 4)
            }
        }
        // フォルダを外したら、同期の下書きも外す(押せない間も ON のまま残ると、別のフォルダを選び直したときに、選んでいない
        // 同期が入る)。
        .onChange(of: draftFolder == nil) { _, isEmpty in
            if isEmpty { draftSyncs = false }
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
        guard collection != nil else { return }
        // フォルダを外したら、同期も外す(フォルダの無い同期は無い)。
        let syncs = draftSyncs && draftFolder != nil
        // フォルダは共通の登録の確かめに通してから書く(CollectionStore.AutoFolder.prepared。メインの外で)。リンクそのもの・ゴミ箱の中は
        // 断って知らせ、設定は変えない。同期の印は同じ回に書く ――
        // 実体のパスになる前のフォルダで同期を始めない。待つ間にコレクションが消えたら何もしない。変わったかどうかは、前の書き込みが
        // 済んでから比べる(commitTask)。
        let id = collectionID
        let folder = draftFolder
        let store = collectionStore
        let scanner = autoFolderScanner
        let locale = locale
        let previous = commitTask
        commitTask = Task {
            await previous?.value
            guard let current = store.collection(withID: id),
                  folder?.path != current.autoFolderPath || syncs != current.autoFolderSyncs
            else { return }
            var canonical: CollectionStore.AutoFolder?
            if let folder {
                let preparation = await CollectionStore.AutoFolder.prepared(folder, registeringIn: store.fileRecords)
                // 待つ間にコレクション機能が切られたら、書かず・尋ねない(CLAUDE.md「await の後で旗を確かめ直す」。2026-12-07、
                // 同定の外の点検表の G3)。
                guard store.isLibraryFeatureEnabled else { return }
                switch preparation {
                case .accepted(let accepted):
                    canonical = accepted
                case .refused(let refusal):
                    await Self.reportRefusal(refusal, name: folder.lastPathComponent, locale: locale)
                    return
                }
            }
            guard store.isLibraryFeatureEnabled, let collection = store.collection(withID: id) else { return }
            store.setAutoFolder(canonical, forCollectionID: collection.id)
            store.setAutoFolderSyncs(syncs, forCollectionID: collection.id)
            scanner.scheduleScan()
        }
    }
}

extension CollectionSettingsPopover {
    /// 自動登録フォルダを断った理由を知らせる(共通の文言 ―― `CollectionStore.refusedRegistrationMessage`。CLAUDE.md「断ったら知らせる」)。
    @MainActor
    static func reportRefusal(_ refusal: FileRegistration.Refusal, name: String, locale: Locale) async {
        let alert = NSAlert()
        // 題は項目の名前つきの 1 文(docs/09「ダイアログとシートの作法」。「場所を指定…」の断りと同じ形 ―― 2026-12-07、同定の外の点検表)。
        alert.messageText = FileRegistration.refusalTitle(refusal, name: name, locale: locale)
        alert.addButton(withTitle: String(localized: "OK", language: locale))
        _ = await WindowSheet.run(alert)
    }
}
