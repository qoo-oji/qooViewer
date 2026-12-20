import SwiftUI
import UniformTypeIdentifiers

extension View {
    /// このビューを、ファイル/フォルダをドロップして本を開けるドロップ先にする。
    ///
    /// ウェルカム画面(WelcomeView)とビューア画面(ViewerView)の両方で使う。
    /// **ドロップの受け口はこの1か所にまとめること。** 画面ごとに`.onDrop`を書くと、
    /// 複数ファイルの扱い・並び順・失敗したアイテムの数え方といった細部が経路ごとに
    /// 食い違い、「ウェルカム画面なら複数開けるがビューア画面では1枚しか開けない」といった
    /// 差が生まれる(実際に、Finderからの`application(_:open:)`とウェルカム画面のドロップが
    /// どちらも先頭1件しか見ていなかった、という状態が長く残っていた)。
    ///
    /// 何をどう1冊にまとめるか(全部画像なら1冊 / それ以外は先頭のみ)の判定自体は、さらに
    /// その先の`BookOpenRequest.init(openingCandidates:)`が一手に引き受ける。ここが担うのは
    /// 「ドロップされたNSItemProviderの束から、URLの配列を漏れなく取り出す」ところまで。
    ///
    /// - Parameters:
    ///   - isTargeted: ドロップ先として反応している間trueになる(呼び出し側が見た目の強調に使う)。
    ///   - refusesDrop: ドロップの瞬間に訊く「受け取らないか」(ホームから運び出している本を同じウインドウへ落とした。
    ///     HomeBookDragTracker)。URLの取り出しは非同期で、終わる頃にはドラッグ元の記録が下りているので、ここで先に訊く。
    ///   - openURLs: 取り出せたURLをまとめて渡す。1つも取り出せなかった場合は空配列で呼ぶ。
    func bookFileDropTarget(
        isTargeted: Binding<Bool>, refusesDrop: @escaping () -> Bool = { false }, openURLs: @escaping ([URL]) -> Void
    ) -> some View {
        fileURLDropTarget(isTargeted: isTargeted, refusesDrop: refusesDrop) { urls, _ in openURLs(urls) }
    }

    /// 落とされたファイル/フォルダのURLを受け取るだけのドロップ先(本を開くとは限らない版)。
    ///
    /// 本を開く経路は必ず`bookFileDropTarget`を通ること。こちらを直に使うのは、いずれも
    /// **本を開かない**ホームの受け口だけ:
    ///
    /// - 「本を追加」パネル(AddBooksPanel) ―― 落とされた本をコレクションへ登録する。シート = 別のNSWindowで、
    ///   ウインドウ本体に付けた1つの受け口(ContentView.applyFileDropTarget)がドロップを拾えないため、自前で受ける
    /// - インスペクタの表紙(BookCoverEditAreas.swift。2026-09-30 まではメタデータ編集シートの表紙) ―― 落とされた画像1枚を
    ///   カバーにする。ウインドウ本体の受け口(本を開く)より手前で受ける
    ///
    /// - Parameters:
    ///   - isEnabled: 使えないときは受け口を付けない ―― 付けたまま断ると、ウインドウ全体の受け口へ回らない。
    ///   - receiveURLs: 2 つめは、ホームから始まった本のドラッグだったか(HomeBookDragTracker)。**落とした時点で**訊いておく ――
    ///     URL の取り出しは非同期で、終わる頃にはドラッグ元の記録が下りている。
    ///
    /// NSItemProviderからURLを取り出すところは`loadDroppedFileURLs`の1か所に残してある(`DropDelegate`で受ける
    /// インスペクタの列 ―― HomeInspectorDropDelegate ―― もそれを使う)。
    @ViewBuilder
    func fileURLDropTarget(
        isEnabled: Bool = true, isTargeted: Binding<Bool>, refusesDrop: @escaping () -> Bool = { false },
        receiveURLs: @escaping (_ urls: [URL], _ isFromHome: Bool) -> Void
    ) -> some View {
        if isEnabled {
            onDrop(of: [.fileURL], isTargeted: isTargeted) { providers in
                guard !providers.isEmpty, !refusesDrop() else { return false }
                let isFromHome = HomeBookDragTracker.isDraggingFromHome
                // providersを1つも捨てずに全部からURLを取り出してからまとめて開く
                // (ユーザー要望: Finderで複数選択した画像をまとめて開く)。
                //
                // 1件ずつ順番にawaitしている。loadObjectのコールバックは任意のスレッドから順不同で
                // 呼ばれるうえ、URLを取り出せず失敗するアイテムも混ざりうるため、コールバックの
                // 到着順に頼らない形にしておきたい。並列化しない代わりに集計コードが要らず、
                // 実際の待ち時間もペーストボードの読み出しだけなので問題にならない
                // (大量選択の主な経路はFinder/Dockからのapplication(_:open:)で、そちらはそもそも
                // NSItemProviderを経由しない)。
                Task { @MainActor in
                    receiveURLs(await loadDroppedFileURLs(from: providers), isFromHome)
                }
                return true
            }
        } else {
            self
        }
    }
}

/// 落とされたNSItemProviderの束から、URLを1つも捨てずに取り出す(取り出せなかったものは飛ばす。並びは束の順)。
/// **ドロップからURLを取り出すのはここだけ**(`fileURLDropTarget`の型コメント)。
@MainActor
func loadDroppedFileURLs(from providers: [NSItemProvider]) async -> [URL] {
    var droppedURLs: [URL] = []
    for provider in providers {
        if let url = await FileURLTransfer.fileURL(from: provider) {
            droppedURLs.append(url)
        }
    }
    return droppedURLs
}
