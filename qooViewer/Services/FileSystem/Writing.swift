import Foundation

// MARK: - 書く口(計画 fs-commonization の表 3 の write・WriteTarget)

/// 書いてよい所(表 3 の `WriteTarget`)。**機能が書けるのは窓口の一時の場所の中だけ**で、利用者の場所に残すものは書き上げてから
/// `FileItems.place` で置く(表 2 の 14)。任意の URL(`anyPlace`)へ書くのは窓口の中と保存データの窓口だけ(表 1 の 8)。
nonisolated enum WriteTarget: Sendable {
    /// 窓口が払い出した一時の項目(`FileAccess.temporaryFile`)。
    case temporary(TemporaryFile)
    /// 任意の場所(窓口の中と保存データの窓口だけ)。
    case anyPlace(URL)

    var url: URL {
        switch self {
        case .temporary(let file): file.url
        case .anyPlace(let url): url
        }
    }
}

nonisolated extension FileAccess {
    /// `data` を書く(表 3 の write)。`atomically` なら書き終えるまで元の項目を残す(`Data.WritingOptions.atomic`)。失敗は OS の
    /// エラーのまま投げる(利用者に見せる文面を今と変えない)。
    func write(_ data: Data, to target: WriteTarget, atomically: Bool = true) throws {
        try data.write(to: target.url, options: atomically ? .atomic : [])
    }
}

// MARK: - 作る・移す・写す・消す(表 3 の createFolder・move・copy・remove)

nonisolated extension FileAccess {
    /// フォルダを作る(表 3 の createFolder。既定は `createDirectory(withIntermediateDirectories: true)` と同じ ―― 在れば何もしない)。
    /// `ownerOnly` は所有者だけが読み書きできるフォルダ(0o700 ―― 「置き換える」の退避の入れ物。書いている途中を他人に見せない。段 6)。
    func createFolder(_ url: URL, intermediate: Bool = true, failsIfExists: Bool = false, ownerOnly: Bool = false) throws {
        let attributes: [FileAttributeKey: Any]? = ownerOnly ? [.posixPermissions: 0o700] : nil
        if intermediate, !failsIfExists {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: attributes)
            return
        }
        if intermediate { try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true) }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false, attributes: attributes)
    }

    /// 移す(表 3 の move)。宛先が在れば置き換えずに失敗する(`moveItem`)。失敗は OS のエラーのまま。使うのは文書の窓口
    /// (利用者の項目を移すのは `FileItems` の手順 ―― 表 7)。
    func move(_ source: URL, to destination: URL) throws {
        try FileManager.default.moveItem(at: source, to: destination)
    }

    /// 写す(表 3 の copy。今使うのはアプリの置き場の中の控え ―― 文書の窓口の `keepAside`。利用者の項目を写すのは `FileItems.transfer`)。
    func copy(_ source: URL, to destination: URL) throws {
        try FileManager.default.copyItem(at: source, to: destination)
    }

    /// 中身ごと消す(表 3 の remove。使うのは文書の窓口)。
    func remove(_ url: URL) throws {
        try FileManager.default.removeItem(at: url)
    }
}

// MARK: - 項目の情報を変える(表 3 の setInfo・ItemInfoChange)

/// 変える情報(表 3 の `ItemInfoChange`)。nil の欄は変えない。
nonisolated struct ItemInfoChange: Sendable {
    /// 更新日時。
    var modified: Date?
    /// Finder のタグの名前(空の一覧はタグを外す ―― `NSURL` に空の配列を渡す。xattr を空で書くだけでは色が残る。`FinderTagStore` の型コメント)。
    var finderTagNames: [String]?
    /// Finder の「ロック」(`uchg`)。**項目そのものへ**(lchflags ―― リンクの先のロックを外してしまわない。段 6、利用者の項目の操作)。
    var locked: Bool?

    init(modified: Date? = nil, finderTagNames: [String]? = nil, locked: Bool? = nil) {
        self.modified = modified
        self.finderTagNames = finderTagNames
        self.locked = locked
    }
}

nonisolated extension FileAccess {
    /// 項目の情報を変える(表 3 の setInfo)。日時とタグはリンクの先へ、ロックは項目そのものへ書く。日時とタグの失敗は OS のエラーのまま
    /// 投げる(利用者に見せる文面を今と変えない)。ロックの失敗は `ItemProblem`(既にその状態なら何もしない)。
    func setInfo(_ url: URL, _ change: ItemInfoChange) throws {
        if let locked = change.locked {
            var status = stat()
            guard lstat(url.path, &status) == 0 else { throw ItemProblem(errno: errno) }
            let flags = locked ? status.st_flags | UInt32(UF_IMMUTABLE) : status.st_flags & ~UInt32(UF_IMMUTABLE)
            if flags != status.st_flags, lchflags(url.path, flags) != 0 { throw ItemProblem(errno: errno) }
        }
        if let modified = change.modified {
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
        }
        if let names = change.finderTagNames {
            try (url as NSURL).setResourceValue(names, forKey: .tagNamesKey)
        }
    }
}
