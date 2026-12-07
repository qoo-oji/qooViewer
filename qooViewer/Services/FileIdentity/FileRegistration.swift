import Foundation

/// **登録の確かめ**(仕様 docs/plans/file-identity-spec-2026-12-06.md §2 の 1〜3)。本を開く・コレクションへ足す・フォルダを設定する・
/// 保存データを読み込む、のどれも、記録を作る前にここを通す。
///
/// | 順 | 確かめること | 当てはまったら |
/// |---|---|---|
/// | 1 | 物そのものが記号リンクか、Finder のエイリアスか | 断る |
/// | 2 | ゴミ箱の中か | 断る |
/// | 3 | 実体のパスを得る | 得られなければ渡されたパスのまま |
///
/// 4(記録が在ればそれを使う)は `FileRecordStore.register`。
///
/// ■ リンクを行き先へ直さず断る理由(review §5「削ったもの」の 2)
/// ブックマークはシステムが渡した URL からしか許可つきで作れず、リンクを渡されたときに行き先の URL を許可つきで得る手段が無い。
/// リンクから作ったブックマークはリンクという物を追う(実測 §4-4)ので、そのまま登録すると物を取り違える。なお `open`(Finder で
/// 開く経路)は、リンク・エイリアスを行き先に直してから渡す(実測 §4-8)ので、ここで断るのはアプリが自分でパスを持つ経路だけになる。
///
/// `nonisolated`・ブロッキング(`FileIO` の上で呼ぶ)。
nonisolated enum FileRegistration {
    enum Refusal: Sendable, Equatable {
        case symbolicLink
        case alias
        case inTrash
    }

    /// 断った 1 件を警告の題にする文(項目の名前つきの 1 文 ―― docs/09「ダイアログとシートの作法」。「場所を指定…」の断りと同じ文言)。
    /// トーストの共通の文言(`CollectionStore.refusedRegistrationMessage` ―― 件数と 2 文)は、警告の題には使わない(2026-12-07、同定の外の点検表)。
    static func refusalTitle(_ refusal: Refusal, name: String, locale: Locale) -> String {
        switch refusal {
        case .inTrash:
            String(format: String(localized: "“%@” can’t be used because it’s in the Trash.", language: locale), name)
        case .symbolicLink, .alias:
            String(format: String(localized: "“%@” can’t be used because it’s a link or an alias.", language: locale), name)
        }
    }

    /// 記録を作る材料(`FileRecordStore.register` が受ける)。
    struct Facts: Sendable, Equatable {
        /// 実体のパス(得られなければ渡されたパス。末尾の `/` は持たない)。
        var path: String
        var isDirectory: Bool
        var bookmark: Data?
        /// 番号が永続するボリュームのときだけ(`FileIdentityChecks.persistentNode`)。
        var node: FileIdentityChecks.PersistentNode?
    }

    enum Outcome: Sendable, Equatable {
        case accepted(Facts)
        case refused(Refusal)
        case notFound
    }

    /// 渡された物を確かめる。**システムが渡した URL**(パネル・ドロップ・開く・列挙)をそのまま受け取り、ブックマークはその URL から
    /// 作る(スコープを開けていないところで、パスから組み立てた URL からスコープ付きのブックマークを作ると失敗する ―― review §1-1・§4-8)。
    ///
    /// - Parameters:
    ///   - makesBookmark: ブックマークを作るか。作れなかったとき(許可が無い)は nil のまま受ける(パスだけで働く)。
    ///   - bookmarkOptions: 既定はスコープ付き。テストホストの中で作れない場合に備えて引数で受ける(計画 §14)。
    static func inspect(_ url: URL, makesBookmark: Bool,
                        bookmarkOptions: URL.BookmarkCreationOptions = .withSecurityScope) -> Outcome {
        FileIdentityChecks.assertOffMain()
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isAliasFileKey, .isDirectoryKey]
        // 物が無ければ resourceValues は失敗する(リンク切れのリンクは、リンクという物が在るので値が返る)。
        guard let values = try? url.resourceValues(forKeys: keys) else { return .notFound }
        // 1. リンクは `isAliasFile` も true を返す(実測 §4-4)ので、リンクを先に見る。
        if values.isSymbolicLink == true { return .refused(.symbolicLink) }
        if values.isAliasFile == true { return .refused(.alias) }
        // 3. 実体のパス。2 はこの後(途中のリンクの先がゴミ箱、の綴りも拾う)。
        let path = FileIdentityChecks.canonicalPath(of: url) ?? MountTable.normalized(url.path)
        // 2.
        if FileIdentityChecks.isInTrash(path: path) || FileIdentityChecks.isInTrash(url) { return .refused(.inTrash) }
        var bookmark: Data?
        if makesBookmark {
            bookmark = try? url.bookmarkData(options: bookmarkOptions, includingResourceValuesForKeys: nil, relativeTo: nil)
        }
        return .accepted(Facts(
            path: path, isDirectory: values.isDirectory ?? false, bookmark: bookmark,
            node: FileIdentityChecks.persistentNode(of: url)
        ))
    }
}
