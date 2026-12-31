import Foundation

/// コレクションのフォルダとの同期の、行に触らない部分(型と判定。docs/14「同期」)。行を書くのは `CollectionStore`。
extension CollectionStore {
    /// 自動登録フォルダとして書くパス(2026-12-06、利用者の決定)。**実体のパス**: 記号リンクを(途中の段も)解き、名前の書き方
    /// (大小文字・Unicode の正規化)をディスクのものに揃えたもの。作れるのは `canonical(_:)` だけなので、自動登録フォルダを書く
    /// 入り口(設定の欄・コレクションの作成・本を追加のパネル・保存データの読み込み)はすべて、ここを通ってから `setAutoFolder` へ来る。
    ///
    /// 実体のパスで持つのは、走査役が足す本のパス・本のブックマークが解ける先(どちらも実体のパスとディスクの綴り)と、同期の確認
    /// (本がフォルダの直下か)・ボリュームの記録(フォルダの記録の `mountVolume`)を同じ綴りで比べるため。リンクの名前や打った綴りのまま持つと、
    /// 比べるたびにリンクを解き、大小文字を畳む必要があった(以前の作り)。
    ///
    /// **ネットワークのボリュームの段には触らない**(リンクを辿る途中で着いたら、そこまで解いたパスにして、そこから先は打ったまま ――
    /// 共有のボリュームを指すリンクの下は共有のボリュームのパスになり、本のブックマークが解ける先と揃う。応答しない共有で止まる ――
    /// `FinderTagStore` と同じ辿り方)。綴りを直すのもローカルの上だけ。辿れないリンク(ループ・読めない)は、打ったままにする。
    nonisolated struct AutoFolder: Sendable, Equatable {
        let url: URL

        private init(url: URL) { self.url = url }

        /// 実体のパスにする(**ブロッキングする**ので `FileSystem` の上で)。求め方は窓口 B(`ItemFacts.realPath`。2026-12-17 ―― 以前は
        /// ここが窓口 B の部品とネットワークの段で止まる決まりを自分で組んでいた)。
        static func canonicalBlocking(
            _ url: URL, mounts: VolumeTable = FileSystem.volumes(), access: borrowing FileAccess
        ) -> AutoFolder {
            AutoFolder(url: ItemFacts.realPath(url, mounts: mounts, access: access))
        }

        /// 実体のパスにする(`FileSystem` の上で確かめる)。応答しなければ、辿れないリンクと同じく打ったまま。
        static func canonical(_ url: URL) async -> AutoFolder {
            await FileSystem.read(at: url) { canonicalBlocking(url, access: $0) } ?? AutoFolder(url: url)
        }

        /// アプリの終了で使う `canonical(_:)`(この後はメインの Task が走らないので、その場で待つ)。
        @MainActor static func canonicalAtTermination(_ url: URL) -> AutoFolder {
            FileSystem.waitAtTermination { canonicalBlocking(url, access: $0) } ?? AutoFolder(url: url)
        }
    }

    /// 同期しているコレクションへ手で本を足そうとしたときの知らせ(`CollectionRow.isSynced`)。
    nonisolated static func syncedAddRefusal(collectionName: String, locale: Locale) -> String {
        locale.text("“%@” is synced with a folder, so books can’t be added to it by hand. Put them in that folder instead.", collectionName)
    }

    /// 同期しているコレクションから手で本を外そうとしたときの知らせ。
    nonisolated static func syncedRemoveRefusal(collectionName: String, locale: Locale) -> String {
        locale.text(
            "“%@” is synced with a folder, so books can’t be removed from it by hand. Move them out of that folder instead.", collectionName
        )
    }

    /// 本のパスが同期フォルダの直下か(文字列だけで見る。ファイルには触らない)。同期フォルダは実体のパス(`AutoFolder`)で持つので、
    /// 本のパス(ブックマークが解けた先)とそのまま比べられる。揃えるのは 2 つだけ: Unicode の正規化(ネットワークの共有の上の
    /// フォルダは打ったままの綴りで持つ ―― `AutoFolder`)と、頭の `/private` の有無(どちらも共通部品の `PlaceKey`)。
    ///
    /// 何冊もの本を同じフォルダと比べる(14 回目のコードレビュー): フォルダの鍵は 1 回だけ作り、本の親の
    /// 判定は親の文字列ごとに覚える(同じフォルダの本は親が同じ)。1 冊ごとにフォルダのパスを整え直すと、1 万冊の同期
    /// コレクションで走査のたび・設定の欄の 1 打鍵ごとに、メインアクターの上で万単位の正規化が走った。
    nonisolated struct DirectChildMatcher {
        private let folderKey: PlaceKey
        private var verdicts: [String: Bool] = [:]

        init(folderPath: String) {
            folderKey = PlaceKey(path: folderPath)
        }

        mutating func contains(_ bookID: String) -> Bool {
            let parent = (bookID as NSString).deletingLastPathComponent
            if let known = verdicts[parent] { return known }
            let verdict = PlaceKey(path: parent) == folderKey
            verdicts[parent] = verdict
            return verdict
        }
    }

    /// 同期フォルダの様子を決める材料(メインアクターで写し取って `FileSystem` へ渡す)。
    nonisolated struct SyncFolderProbe: Sendable {
        let path: String
        /// 記録したボリュームの同定(フォルダの記録の `mountVolume`)。
        let recordedVolume: String?
        let isAccessible: Bool
        let bookmark: Data?
    }

    /// 同期フォルダの様子(docs/14「同期」の状況の表)。
    nonisolated enum SyncFolderStatus: Sendable, Equatable {
        /// そのパスにフォルダが在る(表の 3)。フォルダの外の本・見つからない本を尋ねる。
        case present
        /// 削除された(表の 5・6: ボリュームは繋がっていて、パスに無く、ブックマークが「そのファイルは無い」か、ゴミ箱の中を指す ――
        /// 利用者にとって、ゴミ箱に入れた = 削除した。要求 Q43)。コレクションを削除するか尋ねる。
        case missing
        /// それ以外: ボリュームが繋がっていない(1)・許可が無い(2)・動いた(4。既存の付け替えを待つ)・
        /// 見分けられない(ボリュームの記録・ブックマークが無い)。何もしない。
        case unknown
    }

    /// 同期フォルダの様子を、状況の表の順に決める(**ブロッキングする**ので `FileSystem` の上で)。順番(ボリュームの接続を同定まで → 許可 →
    /// そのパスに在るか → ブックマーク)は窓口 C(`ItemStatus.judgeFolder`。自動リネームの対象フォルダ・自動登録フォルダの欄と同じ口)が
    /// 持ち、ここは答えを状況の表へ写すだけ(2026-12-17。以前はここが自分で順番と `fileExists` を持っていた)。動いた・ゴミ箱の中・削除
    /// されたは、同期フォルダのブックマークで見分ける(ブックマークはフォルダそのものを指すので、フォルダ自身の改名も、上のフォルダの改名も、
    /// 同じく「動いた」)。
    nonisolated static func syncFolderStatus(
        _ probe: SyncFolderProbe, volumes: ItemStatus.Volumes, access: borrowing FileAccess
    ) -> SyncFolderStatus {
        let status = ItemStatus.judgeFolder(
            atPath: probe.path, recordedVolume: probe.recordedVolume, hasAccess: probe.isAccessible, bookmark: probe.bookmark,
            followsLink: true, volumes: volumes, access: access
        )
        // 3. そのパスに在る(動いた先に在る ―― ブックマークの答え ―― は 4 で、何もしない)。比べるのは窓口 A の鍵。
        if case .present(let found) = status, PlaceKey(found) == PlaceKey(path: probe.path) { return .present }
        // ボリュームを記録していない・ブックマークが無いと、在るとき以外は見分けられない。
        guard probe.recordedVolume != nil, probe.bookmark != nil else { return .unknown }
        // 5・6. 削除された: ゴミ箱の中か、窓口 C が「無い」と言い切ったときだけ(docs/14 の表の 5・6)。ブックマークが解けて先がスコープの中で無いと分かったもの
        // ―― 消えたフォルダ ―― は「無い」。解けた先が許可の外で見えなかったもの(動いた先に在るのかもしれない)は窓口が「無い」と言わない
        // (2026-12-13 の見直し)。1・2・4 はどれも何もしない。
        switch status {
        case .inTrash, .absent: return .missing
        case .present, .volumeNotConnected, .notResponding, .noPermission, .undetermined, .opensFromItsApp: return .unknown
        }
    }
}
