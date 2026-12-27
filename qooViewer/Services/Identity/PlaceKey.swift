import Foundation

/// 場所の鍵 ―― ファイル・フォルダの同定・追従の共通部品の窓口 A(.claude/plans/identity-minimal-design-2026-12-13.md §4)。
///
/// 「同じ場所か・下にあるか」を、**ファイルに触れずに文字列だけで**答える。本当に同じ項目を指す綴りの違いのうち、文字列だけで
/// 決まるものをすべて同じとみなす(同値の表は計画の §4.1)。
/// - E1 末尾のスラッシュ
/// - E2 起動ボリュームのデータ側の頭(`/System/Volumes/Data`)
/// - E3 `/private/var`・`/private/tmp`・`/private/etc`(ルートの `/var`・`/tmp`・`/etc` はそこへのリンク)
/// - E5 `.` と `..` の成分(文字列で畳む。手前がリンクのときの `..` は畳むと誤るが、`standardizedFileURL` で比べていた所と同じ答え)
/// - E6 Unicode の正規化 ―― 鍵は **NFC にそろえて持つ**。Swift の `String` の比べ方は正準等価で比べるが、`NSString.isEqual`・
///   `NSDictionary`・バイト列(SQLite・JSON)は比べないので、鍵が辞書・DB に入っても同じ答えになるように(2026-12-13 に確かめた)。
///
/// 2026-12-13 まで、この規則は 12 か所にばらばらにあり(`comparisonKey`・`AutoRename.canonicalPath`・`BookExistenceProbe.comparablePath`・
/// `LastUsedFolderMemory.comparable` ほか)、それぞれが出会った綴りの違いだけを足していた。規則を 1 つ選んで合わせると、ほかの所で
/// 「同じ」だった答えが変わるので、正しい同値の和を取った(どの所でも、変わるのは「違う」から「同じ」へ、本当に同じ項目の組でだけ)。
/// `/private` を**すべて**外す規則(`/private/x` と `/x`)は正しくない同値なので入れない(`/private` の下は etc・tmp・var・tftpboot で、
/// `/tftpboot` は無い ―― 差の出る組は実在しない)。
///
/// **鍵はファイルに触れるのに使わない**。開く・書く・表示する綴りは受け取ったままを使う(正規化を区別するボリュームでは、NFC へ
/// 変えた名前では開けない)。登録・表示する綴りが要る所は `spelling(of:)`(NFC にしない)を使う。
nonisolated struct PlaceKey: Hashable, Sendable, CustomStringConvertible {
    /// 鍵の文字列(NFC)。比べるためだけのもので、ファイルの綴りではない。
    let value: String

    init(path: String) {
        value = Self.spelling(of: path).precomposedStringWithCanonicalMapping
    }

    init(_ url: URL) {
        self.init(path: url.path(percentEncoded: false))
    }

    var description: String { value }

    /// この鍵の場所そのものか、その下か。素の `hasPrefix` だと `/Volumes/A` が `/Volumes/AB` に一致するので、区切りまで見る。
    func isAtOrUnder(_ ancestor: PlaceKey) -> Bool {
        // 鍵は NFC にそろえてあるので、UTF-8 のバイト列で比べてよい(`String` の `hasPrefix` は正準等価で比べるので遅い ―― 5 万冊 × 5 フォルダで
        // 約 0.4 秒、バイト列なら約 0.07 秒。2026-10-04 の監査)。まず区切りの 1 バイトを見て、ほとんどの「違う」をそこで決める。
        let (path, folder) = (value.utf8, ancestor.value.utf8)
        guard path.count > folder.count else { return value == ancestor.value }
        let slash = UInt8(ascii: "/")
        guard folder.last == slash || path[path.index(path.startIndex, offsetBy: folder.count)] == slash else { return false }
        return path.starts(with: folder)
    }

    /// この鍵の場所が `ancestors` のどれかそのものか、その下か。祖先を辿って深さぶんだけで答える(数万の場所を数千の祖先と比べる所で
    /// 2 乗にならないように。`path(_:isAtOrUnderAnyOf:)` と同じ作り)。
    func isAtOrUnder(anyOf ancestors: Set<PlaceKey>) -> Bool {
        !ancestors.isEmpty && Self.anyAncestor(of: value) { ancestors.contains(PlaceKey(value: $0)) }
    }

    /// 親の鍵("/" の親は "/"、相対パスの鍵は自分)。
    var parent: PlaceKey {
        guard value != "/", let slash = value.lastIndex(of: "/") else { return self }
        return PlaceKey(value: slash == value.startIndex ? "/" : String(value[..<slash]))
    }

    /// この鍵と、その祖先の鍵(深い方から "/" まで)。相対パスの鍵は自分だけ。
    var selfAndAncestors: [PlaceKey] {
        var keys: [PlaceKey] = []
        _ = Self.anyAncestor(of: value) { keys.append(PlaceKey(value: $0)); return false }
        return keys
    }

    /// 成分の数(`/` は 0)。
    var depth: Int { value.split(separator: "/").count }

    private init(value: String) { self.value = value }

    // MARK: - 同じかもしれないか(大文字小文字を畳む)

    /// 「同じかもしれない」の鍵 ―― 場所の鍵に、大文字小文字を畳む同値を足したもの。大文字小文字を区別しないボリューム(APFS の既定)
    /// では本当に同じ項目だが、区別するボリュームでは別の項目なので、**一致したら実体で確かめる前提**の問いにだけ使う
    /// (ファイル操作の重なり・開いている本の保護。`FileItems.comparisonKey` の規則をそのまま引き取った)。
    /// 畳んだ結果は形が変わるので、畳んでから NFC にそろえる(`FileNameValidation.foldedForComparison` と同じ順)。
    struct Candidate: Hashable, Sendable {
        let value: String

        init(_ key: PlaceKey) {
            value = key.value.folding(options: .caseInsensitive, locale: nil).precomposedStringWithCanonicalMapping
        }

        init(path: String) { self.init(PlaceKey(path: path)) }

        func isAtOrUnder(_ ancestor: Candidate) -> Bool {
            PlaceKey.path(value, isAtOrUnder: ancestor.value)
        }

        /// どちらかがもう一方そのものか、その下か。
        func mayOverlap(_ other: Candidate) -> Bool {
            isAtOrUnder(other) || other.isAtOrUnder(self)
        }
    }

    // MARK: - 綴り

    /// 記録の鍵がファイル・フォルダ(絶対パス)を指すか。ファイルに触れない。指さない鍵は、ファイルでない本(StackNest から渡された本の
    /// `stacknest:<同一性>`)と、本の中で閉じたページの鍵。ファイルの本だけを扱う所(掃除・移動の追従・メタデータ・表紙の照合・書き出し)は
    /// これで絞る(2026-12-21。以前は `PageKeyRelocation` と `spelling` がそれぞれ `hasPrefix("/")` を書いていた)。
    static func pointsToFile(_ key: String) -> Bool { key.hasPrefix("/") }

    /// 鍵と同じ同値(E1・E2・E3・E5)を当てた綴り。**NFC にはしない**(受け取った文字の形のまま)ので、記録してファイルに触れるのに
    /// 使ってよい。相対パス(`/` で始まらない)は末尾のスラッシュだけを外す。
    static func spelling(of path: String) -> String {
        guard pointsToFile(path) else { return trimmingTrailingSlashes(path) }
        var components = components(of: path)
        // E2: データ側の頭(`FileBrowserState.dataVolumePrefix`)。その下のパスだけを書き直す(頭そのものは触らない)。
        if components.count > 3, components[0] == "System", components[1] == "Volumes", components[2] == "Data" {
            components.removeFirst(3)
        }
        // E3: `/private` の var・tmp・etc。
        if components.count > 1, components[0] == "private", ["var", "tmp", "etc"].contains(components[1]) {
            components.removeFirst()
        }
        return "/" + components.joined(separator: "/")
    }

    /// パスの段(`.`・`..` を字面で畳んだもの)。
    static func components(of path: String) -> [Substring] {
        path.split(separator: "/").reduce(into: []) { components, component in
            switch component {
            case ".": break
            case "..": _ = components.popLast()
            default: components.append(component)
            }
        }
    }

    /// `URL` 版。`path(percentEncoded: false)` の綴りから。
    static func spelling(of url: URL) -> String {
        spelling(of: url.path(percentEncoded: false))
    }

    /// 綴りの書き直し: `path` が `resolvedRoot`(リンクを解いた根)そのものかその下なら、根を `spelledRoot`(利用者の綴りの根)に替えた
    /// パスを返す。下に無ければ nil。根より下の成分は `path` の綴りのまま(NFC にしない)。
    /// リンクを解いた形で届くパス(FSEvents・`realpath`)を、利用者が登録した綴りの下へ戻すのに使う。
    static func respell(_ path: String, from resolvedRoot: String, to spelledRoot: String) -> String? {
        let spelled = spelling(of: path)
        let root = PlaceKey(path: resolvedRoot)
        guard PlaceKey(path: spelled).isAtOrUnder(root) else { return nil }
        let rest = spelled.split(separator: "/").dropFirst(root.depth)
        let base = trimmingTrailingSlashes(spelledRoot)
        guard !rest.isEmpty else { return base }
        return (base == "/" ? "" : base) + "/" + rest.joined(separator: "/")
    }

    // MARK: - 綴りのままの文字列の比べ方(鍵にしない所)

    // 以下は、鍵(E2・E3・E5・E6 の同値)を通さず、受け取った綴りのまま比べる所の共通の手順(ファイルシステムの窓口の段 2、
    // 2026-12-17 に `VolumeTable` の文字列の関数を移した。答えは移す前と同じ)。

    /// 末尾のスラッシュだけを落とす。`standardizingPath` / `resolvingSymlinksInPath()` は先頭の `/private` を外す特別扱いを持つので
    /// 使わない(docs/13 の standardizedFileURL の件と同じ罠)。
    static func trimmingTrailingSlashes(_ path: String) -> String {
        var trimmed = path
        while trimmed.count > 1, trimmed.hasSuffix("/") { trimmed.removeLast() }
        return trimmed
    }

    /// `path` が `ancestor` そのものかその配下か。素の hasPrefix だと `/Volumes/A` が `/Volumes/AB` に一致するので、区切りまで含めて見る。
    static func path(_ path: String, isAtOrUnder ancestor: String) -> Bool {
        if ancestor == "/" { return path.hasPrefix("/") }
        return path == ancestor || path.hasPrefix(ancestor + "/")
    }

    /// `path` が `ancestors` のどれかそのものか、その配下か。`path` の祖先を辿ってパスの深さぶんだけで答える(`ancestors` を
    /// 1 つずつ比べると件数ぶん回る ―― 数万のパスを数千の祖先と比べる所で 2 乗になった。2026-09-23 の 3 回目の監査の低)。
    /// `ancestors` は `trimmingTrailingSlashes` 済みのパスで渡す。
    static func path(_ path: String, isAtOrUnderAnyOf ancestors: Set<String>) -> Bool {
        !ancestors.isEmpty && anyAncestor(of: trimmingTrailingSlashes(path), where: ancestors.contains)
    }

    /// `path` 自身から "/" まで、祖先を深い方から順に `isMatch` に渡し、当たったら止まる。相対パスは自分と、その中の祖先だけ。
    private static func anyAncestor(of path: String, where isMatch: (String) -> Bool) -> Bool {
        var current = path
        while !isMatch(current) {
            guard current != "/", let slash = current.lastIndex(of: "/") else { return false }
            current = slash == current.startIndex ? "/" : String(current[..<slash])
        }
        return true
    }

    /// ほかの場所の配下にある場所を除いたもの(上のフォルダから歩けば届く)。`paths` は `trimmingTrailingSlashes` 済みのパスで渡す。
    static func outermost(_ paths: some Sequence<String>) -> Set<String> {
        paths.sorted { $0.count < $1.count }.reduce(into: []) { kept, path in
            if !Self.path(path, isAtOrUnderAnyOf: kept) { kept.insert(path) }
        }
    }

    /// `path` の、`root` より下の部分(先頭の `/` は付かない)。`root` 自身・`root` の外なら nil。
    static func relativePath(of path: String, under root: String) -> String? {
        guard path != root, Self.path(path, isAtOrUnder: root) else { return nil }
        return String(path.dropFirst(root == "/" ? 1 : root.count + 1))
    }

    /// パスが載っているボリュームの入口 `/Volumes/<名前>`。起動ボリューム上なら nil。純粋な文字列処理。
    static func volumeRoot(of path: String) -> String? {
        let prefix = "/Volumes/"
        guard path.hasPrefix(prefix) else { return nil }
        let name = path.dropFirst(prefix.count).prefix { $0 != "/" }
        guard !name.isEmpty else { return nil }
        return prefix + name
    }
}
