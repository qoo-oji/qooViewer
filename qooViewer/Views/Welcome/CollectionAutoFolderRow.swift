import AppKit
import SwiftUI

/// 自動登録フォルダを1つ選び、同期するかを決める欄(見出し・パス・チェックボックス。ユーザー要望 2026-09-09)。
///
/// コレクションを作るときの名前入力シート(CollectionNameSheet)と、コレクションの中の
/// 歯車(CollectionSettingsPopover)の両方が同じ部品を使う ―― 選び方・解除の仕方・
/// アクセス権の求め方が入り口によって違うと、同じ設定に見えなくなるため。
///
/// ■ パスは直接打てる(ユーザー要望 2026-09-09)
/// 最初はパネルとドロップでしか選べない読み取り専用の欄にしていた ―― 手で打ったパスには
/// アクセス権が伴わないので「打てば動くように見えて動かない」と考えたため。**これは撤回した。**
/// 権限が無い状態は元から起こりうる(落とされたファイルの親フォルダ)ので、そのための
/// 「アクセスを許可」は既にこの行にある。打った場合も同じ道を通るだけで、新しい行き止まりは
/// 生まれない。欄を空にすれば自動登録なしに戻るので、**「クリア」のボタンも要らなくなった**。
///
/// `~` は展開しない。サンドボックスの中では `~` がコンテナを指すので、展開すると打った人の
/// 意図と違う場所(`~/Library/Containers/…`)になる。絶対パスで打つか、パネル/ドロップで選ぶ。
///
/// ■ アクセス権
/// 選んだフォルダは必ずFolderAccessStoreへ足す。サンドボックスでフォルダを列挙する権限は
/// あそこが一手に持っており(FolderAccessStore.accessedURLsByPathのコメント参照)、
/// 走査する側もisPathCoveredにだけ訊く(CollectionAutoFolderScanner)。
///
/// **落とされたファイルの入っていたフォルダにも、打ったパスにも権限は付いてこない。**
/// その場合は「アクセスを許可」を出して、既存の導線
/// (FolderAccessStore.requestAccess。本の「同じフォルダ」の許可と同じ口)で許可してもらう。
/// 許可されるまで自動登録は静かに何もしない。
///
/// シート/ポップオーバーの中身はmacOSが不透明に描くので、すりガラス面の輪郭は要らない
/// (.claude/rules/text-tooltips-surfaces.md)。
struct CollectionAutoFolderRow: View {
    @Binding var folder: URL?
    /// このフォルダと同期するか(BookCollection.autoFolderSyncs)。フォルダが未設定の間は押せない。
    @Binding var syncs: Bool

    @EnvironmentObject private var folderAccess: FolderAccessStore
    @Environment(\.locale) private var locale
    @State private var isDropTargeted = false
    /// 欄に見えている文字列。**打っている途中の状態を持つのはこちら**で、`folder`へは
    /// `derivedPath` を通したものを書き戻す(空なら自動登録なし = nil)。
    @State private var pathText = ""
    /// `folder`の場所に実際にフォルダがあるか。nil = まだ確かめていない。
    ///
    /// 描画のたびに`fileExists`を呼んでいたのをやめた(監査で指摘 2026-09-09)。この欄は
    /// 1文字ごとに描き直されるので、落ちたネットワーク共有のパスを打つと1文字ごとに
    /// メインが止まる。確認はメインアクターの外で行い、結果だけをここへ写す。
    @State private var folderExists: Bool?
    /// 「選択…」で最後に選んだフォルダと、パネルを閉じた時点で見ていた場所(`choose`)。
    @State private var lastChoice: PanelPlace?
    /// 選んだ・落としたフォルダは、その順に欄へ入れる(許可を預ける待ちが長引いた先の分が、後から選んだ分を上書きしないように)。
    @State private var choices = SerialWork()

    /// この行が出す注意書き。上から順に見て、最初に当てはまったものだけを1行出す。
    private enum Advice {
        /// そこにフォルダが無い(打ち間違い、消された、別の端末のパス)。
        case notFound
        /// フォルダはあるが、列挙する権限が無い(落とされたファイルの親・打ったパス)。
        case needsAccess
    }

    private var advice: Advice? {
        // 確かめ終わるまでは何も言わない(存在しない前提で「見つかりません」を出さない)。
        guard let folder, let folderExists else { return nil }
        guard folderExists else { return .notFound }
        return folderAccess.isPathCovered(folder) ? nil : .needsAccess
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Auto-Add Folder")
                .font(.subheadline)
                .fontWeight(.semibold)
            HStack(spacing: 8) {
                pathField
                Button("Choose…") {
                    Self.choose(from: folder, lastChoice: lastChoice, locale: locale, folderAccess: folderAccess, in: choices) {
                        folder = $0
                        lastChoice = $1
                    }
                }
                    .fixedSize()
            }

            // 足すだけ(既定)か、フォルダと同期するか(2026-12-05、利用者の決定。BookCollection.autoFolderSyncs)。
            // 何が起きるかはツールチップで(この面には説明文を置かない)。フォルダの欄のすぐ下に置く。
            Toggle("Sync with This Folder", isOn: $syncs)
                .disabled(folder == nil)
                .toolTip("Keeps the collection identical to the folder: books that leave the folder and a folder that can’t be found are listed for you to review and remove. Books can no longer be added or removed by hand.")

            adviceNote
        }
        .onAppear { pathText = folder?.path ?? "" }
        // フォルダの有無をメインアクターの外で確かめる(folderExistsのコメント参照)。
        // パスが変わるたびにやり直し、前の確認は取り消される。
        //
        // **打っている間は確かめない・確かめるのは1本ずつ**(監査で指摘 2026-09-13)。以前は1文字
        // ごとに`Task.detached`で`fileExists`を投げていた。`.task`を取り消しても外へ出した仕事は
        // 止まらず、`fileExists`自体も途中で止められないので、到達できない共有
        // (`/Volumes/落ちた共有/…`)を打っている間、1文字ごとにSwift Concurrencyのスレッドが
        // 1本ずつタイムアウトまで塞がれていた。そのスレッドは数に限りがあり(コア数程度)、
        // 十数文字でページの復号・実体確認・表紙の抽出までまとめて止まる。いまは入力が止まって
        // から確かめ、確かめる本体はスレッドプールの外の直列キューで1本ずつ走らせる
        // (FolderExistenceProbe。期限を過ぎたら「分からない」= nil のまま)。
        .task(id: folder?.path ?? "") {
            folderExists = nil
            guard let path = folder?.path else { return }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let exists = await FolderExistenceProbe.isDirectory(atPath: path)
            guard !Task.isCancelled else { return }
            folderExists = exists
        }
        // 外(パネル・ドロップ・別のウインドウ)から変わったときに欄を追従させる。
        //
        // **打っている最中の文字列を横から書き換えないこと。** 素朴に「`folder`のパスと欄の
        // 文字列が違えば揃える」と書くと、`URL(fileURLWithPath:)`が末尾の`/`を落とすせいで、
        // 「/Users/」まで打った瞬間に打った`/`が消える。欄の文字列を同じ経路に通した結果と
        // 比べれば、自分の入力が返ってきただけのときは何もしない。
        //
        // フォルダを外したら、同期の下書きも外す(押せない間も ON のまま残ると、別のフォルダを選び直したときに、選んでいない
        // 同期が入る)。`.onChange(of: folder == nil)` を別に足さないこと ―― 演算子の入った引数がこの連なりに増えると、macOS 15 の
        // CI(Xcode 26.3)が時間内に型を決められない(2026-12-31)。
        .onChange(of: folder?.path ?? "") { _, newValue in
            if newValue.isEmpty { syncs = false }
            guard newValue != derivedPath(from: pathText) else { return }
            pathText = newValue
        }
        .onChange(of: pathText) { _, newValue in
            let derived = derivedPath(from: newValue)
            // 空にすれば自動登録なしへ戻る(「クリア」のボタンを置かない理由)。
            folder = derived.isEmpty ? nil : URL(fileURLWithPath: derived, isDirectory: true)
        }
        .fileURLDropTarget(isTargeted: $isDropTargeted) { urls, _ in
            // 落とされたものからフォルダを1つだけ採る(ファイルは無視する ―― ここが受けるのは
            // 「どのフォルダを見張るか」であって、本ではない)。
            //
            // フォルダかどうかは `FileSystem` の上で確かめる(Finder から共有の上のフォルダを落とされても、メインを止めない。2026-10-11 の規約監査)。
            choices.add {
                let areFolders: [Bool?] = await FileSystem.each(urls, at: \.path) { url, access in
                    access.kind(of: url, followingLinks: true) == .folder
                }
                guard let dropped = zip(urls, areFolders).first(where: { $1 == true })?.0 else {
                    return BookOpenFailure.alertNotResponding(zip(urls, areFolders).filter { $1 == nil }.map(\.0))
                }
                await folderAccess.add(url: dropped)
                folder = dropped
            }
        }
    }

    /// 注意書きは「何が起きていないか」を1行で。ここだけは文章を置く ―― 設定は
    /// 入っているのに何も起きない状態を、画面から読めるようにするためで、飾りの説明
    /// ではない。
    ///
    /// 高さは予約しない ―― 予約した2行分が、出ていない間ずっと余白に見えた(2026-12-30、利用者の指摘)。打っている最中は
    /// 出ない(有無は入力が止まってから確かめる)ので、1文字ごとに高さが跳ねることはない。
    ///
    /// `body` から分けてあるのも、同じ型の決まりを軽くするため。
    @ViewBuilder
    private var adviceNote: some View {
        if let advice {
            let note: LocalizedStringKey = advice == .notFound
                ? "That folder could not be found."
                : "qooViewer needs permission to read this folder."
            HStack(spacing: 8) {
                Label(note, systemImage: "exclamationmark.triangle")
                    .secondaryNote()
                    .fixedSize(horizontal: false, vertical: true)
                // 「アクセスを許可」は**フォルダが実在するときだけ**。無い場所への
                // 許可を求めるパネルは開いても意味が無い。
                if advice == .needsAccess {
                    GrantAccessButton(title: "Grant Access", folder: folder, message: locale.text("Grant access to this folder."))
                        .font(.caption)
                        .fixedSize()
                }
                Spacer(minLength: 0)
            }
        }
    }

    /// フォルダを選ぶパネルを出し、選んだフォルダの許可を預けてから渡す(この欄の「選択…」と、「コレクションの管理」の一覧の「変更…」)。
    ///
    /// 以前はいまのフォルダそのものから始めていたので、隣のフォルダに替えるにも一度上がる必要があった(2026-09-17、ユーザー指摘)。
    /// よく使う項目の「＋」(FileBrowserTreeView.Coordinator.addFavorite)に揃えて、いまのフォルダが直前にパネルで選んだままなら
    /// そのとき閉じた場所から、そうでなければ(打った・落とした・シートを開き直した)フォルダの親から始める。
    /// - Parameter queue: 選んだ順に渡すための、呼ぶ側の列(許可を預ける待ちから並べる)。
    static func choose(
        from folder: URL?, lastChoice: PanelPlace? = nil, locale: Locale, folderAccess: FolderAccessStore,
        in queue: SerialWork, onChoose: @escaping (URL, PanelPlace) async -> Void
    ) {
        let panel = ChoosingPanel.open(
            .folders,
            prompt: locale.text("Choose"),
            message: locale.text("Choose a folder whose new books are added to this collection."),
            startingAt: folder.flatMap { lastChoice?.startDirectory(for: $0) ?? $0.deletingLastPathComponent() }
        )
        WindowSheet.beginChoosing(panel) { urls in
            guard let chosen = urls?.first else { return }
            // パネルで選んだ時点で権限は付いているので、そのままFolderAccessStoreへ預ける
            // (自前でstartAccessing…しないこと。FolderAccessStore参照)。
            let place = PanelPlace(chosen: chosen, seen: panel.directoryURL)
            queue.add {
                await folderAccess.add(url: chosen)
                await onChoose(chosen, place)
            }
        }
    }

    /// パスの欄。**直接打てる**(型コメント参照)。空にすれば自動登録なし。
    ///
    /// `.textFieldStyle(.plain)`にして地と枠を自前で描くのは、標準のベゼルがフォーカスリング用の
    /// 余白を内側に取るぶん見た目が痩せるため(BulkRenameBookmarksSheetの同種のコメント参照)。
    /// ここではドロップ中の枠を自分で太らせたい、という事情も重なる。
    private var pathField: some View {
        TextField(
            locale.text("None (no auto-add)"), text: $pathText
        )
        .textFieldStyle(.plain)
        .lineLimit(1)
        .truncationMode(.middle)
        .autocorrectionDisabled()
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(
                    isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.3),
                    lineWidth: isDropTargeted ? 2 : 1
                )
        )
        .toolTip(folder?.path ?? "")
    }

    /// 欄の文字列を`folder`へ入れるときに通る正規化(`typedPath` にし、URLを一度通す)。
    /// 書き戻しの判定を同じ経路で行うために切り出してある(上のonChangeのコメント参照)。
    private func derivedPath(from text: String) -> String {
        let typed = text.typedPath
        return typed.isEmpty ? "" : URL(fileURLWithPath: typed, isDirectory: true).path
    }
}

/// フォルダの有無を、**Swift Concurrencyのスレッドプールの外で**確かめる(CollectionAutoFolderRowの`.task`のコメント参照)。
///
/// 到達できないネットワーク上のパスでは`fileExists`がタイムアウトまで返ってこない(hard マウントの NFS では返らない)。以前は自前の
/// 直列の DispatchQueue に載せていた(塞がるのはそのキューの 1 本だけ)。2026-12-17 の段 3 で、ほかのブロッキングする確かめと同じ
/// `FileSystem.run` に載せた(判定の窓口 C がファイルへ触る取っ手を受け取るため。欄が確かめるのはフォルダを選び直したときだけ)。
///
nonisolated enum FolderExistenceProbe {
    /// - Returns: フォルダがあるか。応答しなければ nil。
    static func isDirectory(atPath path: String) async -> Bool? {
        await FileSystem.read(at: URL(filePath: path)) { access in
            // 判定は窓口 C(`ItemStatus.judgeFolder`。同期フォルダ・自動リネームの対象フォルダと同じ口。2026-12-17 ―― 以前は
            // `fileExists` を自分で呼んでいた)。欄は許可を問わず、そのパスにフォルダが在るかだけを答える(案内は欄が許可を別に見る)。
            if case .present = ItemStatus.judgeFolder(
                atPath: path, recordedVolume: nil, hasAccess: true, bookmark: nil, followsLink: true, volumes: .current(),
                access: access
            ) { return true }
            return false
        }
    }
}
