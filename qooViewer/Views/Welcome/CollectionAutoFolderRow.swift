import AppKit
import SwiftUI

/// 自動登録フォルダを1つ選ぶための行(ユーザー要望 2026-09-09)。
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
/// (AppState.ensureAccess(toFolder:message:)と同じ形のNSOpenPanel)で許可してもらう。
/// 許可されるまで自動登録は静かに何もしない。
///
/// シート/ポップオーバーの中身はmacOSが不透明に描くので、すりガラス面の輪郭は要らない
/// (CLAUDE.md)。
struct CollectionAutoFolderRow: View {
    @Binding var folder: URL?
    /// 見つからないフォルダに「場所を指定…」を出すか(設定済みのフォルダを直す所 ―― コレクションの設定。作るときの名前のシートでは
    /// 出さない: まだ設定ではなく、選び直せばよい)。段 5。
    var offersLocating = false

    @EnvironmentObject private var folderAccess: FolderAccessStore
    /// 在るかの判定は同定の共通の判定(`FileRecordStore.judgeForUse`。段 5 ―― 以前は自前の `FolderExistenceProbe`)。
    @EnvironmentObject private var collectionStore: CollectionStore
    @Environment(\.dataUndoStack) private var dataUndo
    @Environment(\.locale) private var locale
    @State private var isDropTargeted = false
    /// 欄に見えている文字列。**打っている途中の状態を持つのはこちら**で、`folder`へは
    /// 前後の空白を除いたものを書き戻す(空なら自動登録なし = nil)。
    @State private var pathText = ""
    /// `folder`の場所の判定(共通の判定の答え)。nil = まだ確かめていない。
    ///
    /// 描画のたびに`fileExists`を呼んでいたのをやめた(監査で指摘 2026-09-09)。この欄は
    /// 1文字ごとに描き直されるので、落ちたネットワーク共有のパスを打つと1文字ごとに
    /// メインが止まる。確認はメインアクターの外で行い、結果だけをここへ写す。
    @State private var folderStatus: FileJudgement.Status?
    /// 在ると判定された物がフォルダでない(ファイルのパスを打った)。「見つかりません」を出す(共通の判定へ移す前の
    /// `FolderExistenceProbe.isDirectory` と同じ答え ―― 2026-12-06 のブランチのレビューで、移したときに抜けていたのを戻した)。
    @State private var folderIsNotDirectory = false
    /// 「選択…」で最後に選んだフォルダと、パネルを閉じた時点で見ていた場所(`panelStartDirectory`)。
    @State private var lastChoice: (chosen: URL, panelDirectory: URL)?

    /// この行が出す注意書き。上から順に見て、最初に当てはまったものだけを1行出す。
    private enum Advice {
        /// そこにフォルダが無い(打ち間違い、消された、別の端末のパス)。
        case notFound
        /// フォルダはあるが、列挙する権限が無い(落とされたファイルの親・打ったパス)。
        case needsAccess
    }

    private var advice: Advice? {
        // 確かめ終わるまでは何も言わない(存在しない前提で「見つかりません」を出さない)。未接続・確かめられない・ゴミ箱の中も言わない
        // (共通化に伴う新しい扱いの標準: 「見つかりません」は判定が「見つからない」の物だけ ―― 以前はボリュームを外しているだけでも
        // 「見つかりません」と出した)。
        guard let folder, let folderStatus else { return nil }
        switch folderStatus {
        case .missing: return .notFound
        case .present, .respelled, .moved:
            if folderIsNotDirectory { return .notFound }
            return folderAccess.isPathCovered(folder) ? nil : .needsAccess
        case .inTrash, .offline, .unverifiable: return nil
        }
    }

    /// 注意書きの文言。**`advice`がnilのときも出す**(見えないだけ。高さを予約するため)。
    private var adviceKey: LocalizedStringKey {
        advice == .notFound
            ? "That folder could not be found."
            : "qooViewer needs permission to read this folder."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                pathField
                Button("Choose…") { choose() }
                    .fixedSize()
            }

            // 注意書きは「何が起きていないか」を1行で。ここだけは文章を置く ―― 設定は
            // 入っているのに何も起きない状態を、画面から読めるようにするためで、飾りの説明
            // ではない。
            //
            // **高さは常に予約しておく**(名前欄の検証メッセージと同じ扱い)。パスを打っている
            // 最中は「見つかりません」が1文字ごとに出たり消えたりするので、そのたびに面の高さが
            // 跳ねると読めない。`reservesSpace`で2行ぶん取るのは、訳の長さや文字サイズで
            // 1行に収まるかどうかが変わるため ―― 収まる/収まらないでも跳ねさせない。
            HStack(spacing: 8) {
                Label(adviceKey, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2, reservesSpace: true)
                    .fixedSize(horizontal: false, vertical: true)
                // 「アクセスを許可」は**フォルダが実在するときだけ**押せる。無い場所への
                // 許可を求めるパネルは開いても意味が無い。場所は空けたまま隠す(上と同じ理由)。
                // 見つからないときは同じ場所に「場所を指定…」(段 5。設定済みのフォルダだけ ―― offersLocating)。
                ZStack {
                    Button("Grant Access") { if let folder { grantAccess(to: folder) } }
                        .disabled(advice != .needsAccess)
                        .opacity(advice == .needsAccess ? 1 : 0)
                    if offersLocating {
                        Button("Locate…") { if let folder { locate(folder) } }
                            .disabled(advice != .notFound)
                            .opacity(advice == .notFound ? 1 : 0)
                    }
                }
                .font(.caption)
                .fixedSize()
                Spacer(minLength: 0)
            }
            .opacity(advice == nil ? 0 : 1)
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
        // (2026-12-06 からは共通の判定 FileRecordStore.judgeForUse。期限を過ぎたら「確かめられない」)。
        .task(id: folder?.path ?? "") {
            folderStatus = nil
            folderIsNotDirectory = false
            guard let path = folder?.path else { return }
            // 待ち: 打っている間は確かめない(入力が止まってから)。
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            // 共通の判定(段 5)。応答しない共有の上は判定の期限で「確かめられない」になる(何も言わない)。
            let normalized = MountTable.normalized(path)
            let status = await collectionStore.fileRecords.judgeForUse(paths: [normalized])[normalized]
            guard !Task.isCancelled else { return }
            // 在ると答えたときだけ、フォルダかを見る(判定は種類を見ない)。在ると答えたのでボリュームは応答しているが、念のため期限つき
            // (過ぎたら分からない = 言わない)。リンクはたどる(以前の fileExists と同じ)。
            var isNotDirectory = false
            let existing: String? = switch status {
            case .present?: normalized
            case .respelled(let canonical)?: canonical
            default: nil
            }
            if let existing {
                let isDirectory = try? await FileIO.withDeadline(.seconds(5)) {
                    await FileIO.perform { () -> Bool in
                        var isDirectory: ObjCBool = false
                        return FileManager.default.fileExists(atPath: existing, isDirectory: &isDirectory) && isDirectory.boolValue
                    }
                }
                guard !Task.isCancelled else { return }
                isNotDirectory = isDirectory == false
            }
            folderIsNotDirectory = isNotDirectory
            folderStatus = status
        }
        // 外(パネル・ドロップ・別のウインドウ)から変わったときに欄を追従させる。
        //
        // **打っている最中の文字列を横から書き換えないこと。** 素朴に「`folder`のパスと欄の
        // 文字列が違えば揃える」と書くと、`URL(fileURLWithPath:)`が末尾の`/`を落とすせいで、
        // 「/Users/」まで打った瞬間に打った`/`が消える。欄の文字列を同じ経路に通した結果と
        // 比べれば、自分の入力が返ってきただけのときは何もしない。
        .onChange(of: folder?.path ?? "") { _, newValue in
            guard newValue != derivedPath(from: pathText) else { return }
            pathText = newValue
        }
        .onChange(of: pathText) { _, newValue in
            let derived = derivedPath(from: newValue)
            // 空にすれば自動登録なしへ戻る(「クリア」のボタンを置かない理由)。
            folder = derived.isEmpty ? nil : URL(fileURLWithPath: derived, isDirectory: true)
        }
        .fileURLDropTarget(isTargeted: $isDropTargeted) { urls in
            adoptDroppedFolder(urls)
        }
    }

    /// パスの欄。**直接打てる**(型コメント参照)。空にすれば自動登録なし。
    ///
    /// `.textFieldStyle(.plain)`にして地と枠を自前で描くのは、標準のベゼルがフォーカスリング用の
    /// 余白を内側に取るぶん見た目が痩せるため(BulkRenameBookmarksSheetの同種のコメント参照)。
    /// ここではドロップ中の枠を自分で太らせたい、という事情も重なる。
    private var pathField: some View {
        TextField(
            String(localized: "None (no auto-add)", language: locale), text: $pathText
        )
        .textFieldStyle(.plain)
        .lineLimit(1)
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
        .help(folder?.path ?? "")
    }

    /// 欄の文字列を`folder`へ入れるときに通る正規化(前後の空白を落とし、URLを一度通す)。
    /// 書き戻しの判定を同じ経路で行うために切り出してある(上のonChangeのコメント参照)。
    private func derivedPath(from text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "" : URL(fileURLWithPath: trimmed, isDirectory: true).path
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = panelStartDirectory()
        panel.prompt = String(localized: "Choose", language: locale)
        panel.message = String(
            localized: "Choose a folder whose new books are added to this collection.",
            language: locale
        )
        WindowSheet.beginChoosing(panel) { urls in
            guard let chosen = urls?.first else { return }
            // パネルで選んだ時点で権限は付いているので、そのままFolderAccessStoreへ預ける
            // (自前でstartAccessing…しないこと。FolderAccessStore参照)。
            let start = panel.directoryURL ?? chosen.deletingLastPathComponent()
            Task { @MainActor in
                // 許可の確かめが断った物(リンク・ゴミ箱の中)は、自動登録フォルダにもしない(仕様 §8「登録すると断って知らせる」)。
                let outcome = await folderAccess.add(url: chosen)
                await FolderAccessStore.report(outcome, name: chosen.lastPathComponent, locale: locale)
                if case .refused = outcome { return }
                folder = chosen
                lastChoice = (chosen, start)
            }
        }
    }

    /// 「選択…」のパネルをどこから始めるか。
    ///
    /// 以前はいまのフォルダそのものから始めていたので、隣のフォルダに替えるにも一度上がる必要があった(2026-09-17、ユーザー指摘)。
    /// よく使う項目の「＋」(FileBrowserActions.addFavoriteLocation)に揃えて、この欄のフォルダが直前にパネルで選んだままなら
    /// そのとき閉じた場所から、そうでなければ(打った・落とした・シートを開き直した)フォルダの親から始める。
    private func panelStartDirectory() -> URL? {
        guard let folder else { return nil }
        if let lastChoice, lastChoice.chosen.standardizedFileURL.path == folder.standardizedFileURL.path {
            return lastChoice.panelDirectory
        }
        return folder.deletingLastPathComponent()
    }

    /// 落とされたものからフォルダを1つだけ採る(ファイルは無視する ―― ここが受けるのは
    /// 「どのフォルダを見張るか」であって、本ではない)。
    ///
    /// フォルダかどうかは `FileIO` の上で確かめる(Finder から共有の上のフォルダを落とされても、メインを止めない。2026-10-11 の規約監査)。
    private func adoptDroppedFolder(_ urls: [URL]) {
        Task { @MainActor in
            let dropped = await FileIO.perform { () -> URL? in
                urls.first { url in
                    var isDirectory: ObjCBool = false
                    return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
                }
            }
            guard let dropped else { return }
            // 許可の確かめが断った物(リンク・ゴミ箱の中)は、自動登録フォルダにもしない(仕様 §8「登録すると断って知らせる」)。
            let outcome = await folderAccess.add(url: dropped)
            await FolderAccessStore.report(outcome, name: dropped.lastPathComponent, locale: locale)
            if case .refused = outcome { return }
            folder = dropped
        }
    }

    /// 権限の付いていないフォルダ(落とされたファイルの親など)への許可を求める。
    /// AppState.ensureAccess(toFolder:message:)と同じ形・同じ保存先。
    /// 「場所を指定…」(段 4 の `FileLocating`。フォルダの設定も同じ 1 つの操作)。付け替えはアプリの中の移動と同じ知らせで届き、設定・
    /// その中の本の保存データが付いていく。欄の下書きも新しい場所へ(下書きのまま閉じても、前の場所へ書き戻さない)。
    private func locate(_ folder: URL) {
        let locating = FileLocating(fileRecords: collectionStore.fileRecords, collectionStore: collectionStore,
                                    undo: dataUndo, locale: locale)
        Task { @MainActor in
            let outcome = await locating.locate(bookID: folder.path, name: folder.lastPathComponent)
            if case .relocated(_, let destination, _) = outcome {
                self.folder = URL(filePath: destination, directoryHint: .isDirectory)
            }
        }
    }

    private func grantAccess(to folder: URL) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = folder
        panel.prompt = String(localized: "Grant Access", language: locale)
        panel.message = String(
            localized: "Grant access to this folder.",
            language: locale
        )
        WindowSheet.beginChoosing(panel) { urls in
            guard let granted = urls?.first else { return }
            Task { @MainActor in
                await FolderAccessStore.report(await folderAccess.add(url: granted), name: granted.lastPathComponent, locale: locale)
            }
        }
    }
}
