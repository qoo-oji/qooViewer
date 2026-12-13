import Combine
import Foundation
import SwiftUI

/// 自動リネームの規則(2026-09-15、ユーザー要望。docs/plans/auto-rename-study.md)。アプリ全体で 1 つ(AppStores)。
///
/// ■ 持つのは規則だけ
/// 対象フォルダが「いま使えるか」(よく使う項目の配下か・ボリュームが繋がっているか・権限・読み取り専用モード)は保存せず、
/// 実行役(AutoRenameService)が毎回見る(検討メモ §4)。ここに残るのは、利用者が決めたことと、自動で OFF にした事実
/// (`disabledMissing`)と、今ある項目に掛けることを確認した印(`confirmedSignature`)だけ。
///
/// ■ 確認の印が外れる場面(§8 の 2)
/// 検索文字列・置換文字列・大文字小文字・フォルダの名前も変えるか・サブフォルダを含めるかが変わると、印の中身と合わなくなって
/// 自然に外れる(AutoRenameTarget.isConfirmed)。規則や対象を OFF にしたときは、ここで印を消す ―― ON に戻したら確認し直す。
///
/// ■ 対象フォルダの居場所の手がかり(2026-12-13)
/// 対象フォルダのボリューム(「ボリュームは繋がっているのにフォルダが無い」の判定)とブックマーク(移動の提案)は、項目ごとの記録
/// (窓口 C の `ItemRecords`、札 `.autoRenameTarget`)に置く。同じフォルダがフォルダの設定(同期フォルダなど)でもあれば同じ記録。
/// 規則の JSON は対象のパスだけを持つ(以前の `volumeUUID`・`bookmark` は移行の元だけ ―― `init`・`adoptLegacyBookmarks`)。
///
/// 保存は `UserDefaults` の JSON。「すべてのデータを削除」はドメインごと消すので一緒に消え、「初期設定に戻す」の対象ではない
/// (よく使う項目と同じ。§8 の 10)。`AppStores.allObjectWillChangePublishers` には**足さない**(メニューバーに現れない)。
@MainActor
final class AutoRenameStore: ObservableObject {
    static let defaultsKey = "qooViewer.fileBrowser.autoRename.rules"
    static let excludedPathsKey = "qooViewer.fileBrowser.autoRename.excludedPaths"
    /// 除外するパスの上限(古いものから捨てる)。
    static let maxExcludedPaths = 2000

    @Published private(set) var rules: [AutoRenameRule]
    /// 実行ログから元の名前に戻した項目のパス。規則はこれらの名前を変えない(戻した直後にまた変えないため)。
    /// 利用者が後で名前を変えればパスが変わるので、自然に外れる。
    @Published private(set) var excludedPaths: [String]

    private let defaults: UserDefaults
    /// 対象フォルダの居場所の手がかり(型コメント)。実行役(AutoRenameService)もここから読む。
    let records: ItemRecords

    init(defaults: UserDefaults = .standard, records: ItemRecords) {
        self.defaults = defaults
        self.records = records
        if let data = defaults.data(forKey: Self.defaultsKey),
           let decoded = try? JSONDecoder().decode([AutoRenameRule].self, from: data) {
            rules = decoded
        } else {
            rules = []
        }
        excludedPaths = defaults.stringArray(forKey: Self.excludedPathsKey) ?? []
        adoptLegacyVolumes()
    }

    /// 以前の JSON の対象ごとのボリュームを記録へ移す(値の写しだけ。記録が値を持っていれば記録を採る)。実行役が最初に対象を
    /// 確かめるより前に済ませるため、作った直後に同期で。
    private func adoptLegacyVolumes() {
        let legacy = rules.flatMap(\.targets).filter { $0.volumeUUID != nil }
        guard !legacy.isEmpty else { return }
        let known = records.anchorsNow(for: legacy.map(\.path))
        var entries: [String: BookRowAnchors?] = [:]
        for target in legacy where known[target.path]?.mountVolume == nil {
            entries[target.path] = BookRowAnchors(mountVolume: target.volumeUUID)
        }
        records.register(entries, owner: .autoRenameTarget)
        records.save()
        for ruleIndex in rules.indices {
            for targetIndex in rules[ruleIndex].targets.indices { rules[ruleIndex].targets[targetIndex].volumeUUID = nil }
        }
        save()
    }

    /// 以前の JSON の対象ごとのブックマーク(**セキュリティスコープの無い**もの)を記録へ移す(起動の後に 1 回。AppStores.prepareItemRecords)。
    ///
    /// 記録のブックマークはどれもセキュリティスコープ付き(`BookmarkResolution` が `.withSecurityScope` で解く)なので、古いデータを
    /// そのまま入れず、**作り直す**: フォルダがパスに在ればそこから、無ければ古いブックマークの指す先(移った先)から。権限の無い場所では
    /// 作れず、その対象の記録はブックマークを持たない(移動の提案が「見つからない」になる)。記録がもうブックマークを持てば作らない。
    func adoptLegacyBookmarks() async {
        let legacy = Dictionary(rules.flatMap(\.targets).compactMap { target in target.bookmark.map { (target.path, $0) } },
                                uniquingKeysWith: { first, _ in first })
        guard !legacy.isEmpty else { return }
        let known = records.anchorsNow(for: Array(legacy.keys))
        let wanted = legacy.filter { known[$0.key]?.bookmarkData == nil }
        let created = await FileIO.perform(qos: .utility) { () -> [String: Data] in
            let mounts = MountTable.current()
            var created: [String: Data] = [:]
            for (path, oldData) in wanted {
                let url = URL(fileURLWithPath: path, isDirectory: true)
                guard !mounts.isOnAnUnmountedVolume(url), !mounts.isRemote(url) else { continue }
                var isDirectory: ObjCBool = false
                var source: URL?
                if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue {
                    source = url
                } else {
                    var isStale = false
                    // 以前のスコープの無いブックマークは `BookmarkResolution`(`.withSecurityScope`)では解かない。繋がっていない
                    // ボリュームへは上で見送り、ここでも繋ぎに行かず画面も出さない。
                    source = try? URL(resolvingBookmarkData: oldData, options: [.withoutUI, .withoutMounting], relativeTo: nil,  // qoo-allow: COD-111 以前のスコープの無いブックマークを移行のためだけに解く(権限は使わない)
                                      bookmarkDataIsStale: &isStale)
                }
                if let source, let data = BookSourceFacts.makeBookmark(for: source) { created[path] = data }
            }
            return created
        }
        let current = Set(rules.flatMap(\.targets).map(\.path))
        var entries: [String: BookRowAnchors?] = [:]
        for (path, data) in created where current.contains(path) { entries[path] = BookRowAnchors(bookmarkData: data) }
        records.register(entries, owner: .autoRenameTarget)
        records.save()
        for ruleIndex in rules.indices {
            for targetIndex in rules[ruleIndex].targets.indices { rules[ruleIndex].targets[targetIndex].bookmark = nil }
        }
        save()
    }

    /// いまの対象フォルダのパス(記録の片付け `ItemRecords.keep` に渡す)。
    var targetPaths: Set<String> { Set(rules.flatMap(\.targets).map(\.path)) }

    func exclude(path: String) {
        let path = PlaceKey.spelling(of: path)
        guard !excludedPaths.contains(path) else { return }
        excludedPaths = Array((excludedPaths + [path]).suffix(Self.maxExcludedPaths))
        defaults.set(excludedPaths, forKey: Self.excludedPathsKey)
    }

    /// アプリの中での移動・名前の変更に、除外したパスを付いていかせる(2026-09-22 の監査)。**名前がそのままのもの**だけ ――
    /// 親のフォルダの名前を変えた・その項目を別のフォルダへ移した。以前は付いていかず、利用者が明示的に戻した項目が、親の名前を
    /// 変えただけでまた自動で改名された。項目自身の名前が変わったもの(利用者が名前を変えた)は、今までどおり自然に外れる。
    /// - Returns: 書き換えたか。
    @discardableResult
    func relocateExcludedPaths(using change: FileSystemChange) -> Bool {
        guard !change.relocations.isEmpty, !excludedPaths.isEmpty else { return false }
        var changed = false
        var relocated: [String] = []
        for path in excludedPaths {
            guard let moved = change.relocatedPath(for: path).map({ PlaceKey.spelling(of: $0) }), moved != path,
                  (moved as NSString).lastPathComponent == (path as NSString).lastPathComponent else {
                relocated.append(path)
                continue
            }
            changed = true
            if !relocated.contains(moved) { relocated.append(moved) }
        }
        guard changed else { return false }
        excludedPaths = relocated
        defaults.set(excludedPaths, forKey: Self.excludedPathsKey)
        return true
    }

    /// アプリの中での移動・名前の変更に、対象フォルダを付いていかせる(2026-09-22 の監査。以前はファイルブラウザで対象フォルダの
    /// 名前を変えると、対象が「見つからない」→ OFF → 移動の提案 →「更新」待ちになった。よく使う項目のほうは自動で付いていく)。
    /// 同じボリュームの中での移動だけ(ボリュームをまたぐと記録したボリュームの UUID が合わなくなるので、今までどおり移動の提案に任せる)。
    /// 確認の印は、付け替える前に確認済みだったなら新しいパスで付け直す(中身は同じなので、確認し直させない)。
    /// - Returns: 書き換えたか。
    @discardableResult
    func relocateTargets(using change: FileSystemChange, mounts: MountTable = .current()) -> Bool {
        guard !change.relocations.isEmpty else { return false }
        var changed = false
        var moves: [String: String] = [:]
        for ruleIndex in rules.indices {
            let rule = rules[ruleIndex]
            var targets = rule.targets
            for targetIndex in targets.indices {
                let old = targets[targetIndex]
                guard let moved = change.relocatedPath(for: old.path).map({ PlaceKey.spelling(of: $0) }), moved != old.path,
                      mounts.areOnSameVolume(URL(fileURLWithPath: old.path, isDirectory: false), URL(fileURLWithPath: moved, isDirectory: false)),
                      !targets.contains(where: { $0.id != old.id && $0.path == moved }) else { continue }
                let wasConfirmed = old.confirmedSignature == old.signature(for: rule)
                moves[old.path] = moved
                targets[targetIndex].path = moved
                targets[targetIndex].confirmedSignature = wasConfirmed ? targets[targetIndex].signature(for: rule) : nil
            }
            if targets != rule.targets {
                rules[ruleIndex].targets = targets
                changed = true
            }
        }
        // 記録(ボリューム・ブックマーク)も新しいパスへ。同じボリュームの中だけなのでボリュームの記録はそのまま残る(ItemRecords.rekey)。
        // フォルダの設定の控えが先に付け替えていれば、古い鍵にはもう記録が無く何もしない。
        if !moves.isEmpty {
            records.rekey(moves, mounts: mounts)
            records.save()
        }
        if changed { save() }
        return changed
    }

    var canAddRule: Bool { rules.count < AutoRename.maxRules }

    func rule(withID id: UUID) -> AutoRenameRule? {
        rules.first { $0.id == id }
    }

    // MARK: - 保存データの取り込み(2026-09-23)

    /// バックアップ(保存データの JSON)から規則を取り込む。
    ///
    /// **対象フォルダは、繋がっているローカルのボリュームで無いものだけを落とし(`BackupFolderPaths`)、確認の印
    /// (`confirmedSignature`)は必ず落とす** ―― 別の端末で「いまその中に何があるかを確認した」
    /// 印を持ち込むと、取り込んだ直後から中身を見ずに名前を変え始めることになる(§8 の 2)。
    /// 印が無ければ、利用者が確認し直すまで自動リネームは何もしない ―― 変えるものが今は無い対象も
    /// (`awaitsReviewAfterImport`。以前はそこで黙って確認済みになり、以後届いたファイルの名前を変え始めた)。ボリューム UUID と
    /// ブックマークも端末ごとの値なので落とす(その端末で登録し直されたときに入る)。
    ///
    /// - Returns: 取り込んだ規則の数。
    @discardableResult
    func importBackup(rules importedRules: [AutoRenameRule], replacingExisting: Bool) -> Int {
        if replacingExisting { rules = [] }
        var added = 0
        let mounts = MountTable.current()
        for imported in importedRules {
            guard canAddRule else { break }
            guard !rules.contains(where: { $0.id == imported.id }) else { continue }
            var rule = imported
            rule.targets = imported.targets.compactMap { target in
                // 繋がっているローカルのボリュームで無いフォルダだけ落とす(BackupFolderPaths。中 5)。
                guard BackupFolderPaths.shouldImport(target.path, mounts: mounts) else { return nil }
                var target = target
                target.bookmark = nil
                target.volumeUUID = nil
                target.confirmedSignature = nil
                // 変えるものが無くても、利用者が確認するまで待つ(黙って確認済みにしない。中 6)。
                target.awaitsReviewAfterImport = true
                return target
            }
            rule.targets = Array(rule.targets.prefix(AutoRename.maxTargetsPerRule))
            rules.append(rule)
            added += 1
        }
        if added > 0 || replacingExisting { save() }
        return added
    }

    // MARK: - 規則

    /// 規則を末尾に足す。上限なら nil。
    @discardableResult
    func addRule(targets: [AutoRenameTarget] = []) -> AutoRenameRule? {
        guard canAddRule else { return nil }
        let rule = AutoRenameRule(targets: Array(targets.prefix(AutoRename.maxTargetsPerRule)))
        rules.append(rule)
        save()
        return rule
    }

    func removeRule(id: UUID) {
        guard rules.contains(where: { $0.id == id }) else { return }
        rules.removeAll { $0.id == id }
        save()
    }

    /// 並べ替え(一覧のドラッグ)。`List.onMove` の引数そのまま。
    func moveRules(fromOffsets source: IndexSet, toOffset destination: Int) {
        var reordered = rules
        reordered.move(fromOffsets: source, toOffset: destination)
        guard reordered != rules else { return }
        rules = reordered
        save()
    }

    /// 規則の中身を書き換える(名前・検索/置換・大文字小文字・フォルダ・ON/OFF)。対象の列は `update(target:inRule:)` などで変える
    /// ―― ここで渡された `targets` は使わない(画面が古い写しを持ったまま書き戻して、裏で OFF にした対象を ON に戻さないように)。
    func update(rule updated: AutoRenameRule) {
        guard let index = rules.firstIndex(where: { $0.id == updated.id }) else { return }
        var rule = updated
        rule.targets = rules[index].targets
        if !rule.isEnabled {
            for targetIndex in rule.targets.indices { rule.targets[targetIndex].confirmedSignature = nil }
        }
        guard rule != rules[index] else { return }
        rules[index] = rule
        save()
    }

    // MARK: - 対象

    /// 対象を足す。上限・同じパスが既にあるときは false。
    /// - Parameter anchors: そのフォルダの手がかり(ボリューム・ブックマーク。`AutoRenameService.anchors(for:)`)。記録へ書く。
    @discardableResult
    func add(target: AutoRenameTarget, anchors: BookRowAnchors? = nil, toRule ruleID: UUID) -> Bool {
        guard let index = rules.firstIndex(where: { $0.id == ruleID }),
              rules[index].targets.count < AutoRename.maxTargetsPerRule,
              !rules[index].targets.contains(where: { $0.path == target.path })
        else { return false }
        rules[index].targets.append(target)
        records.register(target.path, anchors: anchors, owner: .autoRenameTarget)
        records.save()
        save()
        return true
    }

    func removeTarget(id targetID: UUID, fromRule ruleID: UUID) {
        guard let index = rules.firstIndex(where: { $0.id == ruleID }) else { return }
        let before = rules[index].targets.count
        rules[index].targets.removeAll { $0.id == targetID }
        guard rules[index].targets.count != before else { return }
        save()
    }

    /// そのパスを対象に持つ規則から、そのパスの対象を外す(右クリックのチェックを外したとき)。
    func removeTarget(path: String, fromRule ruleID: UUID) {
        let path = PlaceKey.spelling(of: path)
        guard let target = rule(withID: ruleID)?.targets.first(where: { $0.path == path }) else { return }
        removeTarget(id: target.id, fromRule: ruleID)
    }

    /// 対象の設定(ON/OFF・サブフォルダを含める)を書き換える。OFF にしたら確認の印を消す。
    func update(target updated: AutoRenameTarget, inRule ruleID: UUID) {
        guard let ruleIndex = rules.firstIndex(where: { $0.id == ruleID }),
              let targetIndex = rules[ruleIndex].targets.firstIndex(where: { $0.id == updated.id })
        else { return }
        var target = updated
        if target.state != .enabled {
            target.confirmedSignature = nil
        }
        if target.state != .disabledMissing {
            target.stateBeforeMissing = nil
        }
        guard target != rules[ruleIndex].targets[targetIndex] else { return }
        rules[ruleIndex].targets[targetIndex] = target
        save()
    }

    /// ON/OFF だけを切り替える(チェックボックス)。
    func setTarget(id targetID: UUID, inRule ruleID: UUID, enabled: Bool) {
        guard var target = rule(withID: ruleID)?.targets.first(where: { $0.id == targetID }) else { return }
        target.state = enabled ? .enabled : .disabledByUser
        update(target: target, inRule: ruleID)
    }

    /// 見つからなかった対象を自動で OFF にする(§6.2)。ON のものだけ。同じパスの対象は規則をまたいでそろって OFF になる
    /// (呼び出し側がパスで集めて渡す)。
    func markMissing(targetIDs: Set<UUID>) {
        var changed = false
        for ruleIndex in rules.indices {
            for targetIndex in rules[ruleIndex].targets.indices where targetIDs.contains(rules[ruleIndex].targets[targetIndex].id) {
                guard rules[ruleIndex].targets[targetIndex].state != .disabledMissing else { continue }
                rules[ruleIndex].targets[targetIndex].stateBeforeMissing = rules[ruleIndex].targets[targetIndex].state
                rules[ruleIndex].targets[targetIndex].state = .disabledMissing
                rules[ruleIndex].targets[targetIndex].confirmedSignature = nil
                changed = true
            }
        }
        if changed { save() }
    }

    /// 今ある項目に掛けることを確認した(§8 の 2)。いまの中身で印を付ける。
    func confirm(targetIDs: Set<UUID>) {
        var changed = false
        for ruleIndex in rules.indices {
            let rule = rules[ruleIndex]
            for targetIndex in rule.targets.indices where targetIDs.contains(rule.targets[targetIndex].id) {
                if rules[ruleIndex].targets[targetIndex].awaitsReviewAfterImport != nil {
                    rules[ruleIndex].targets[targetIndex].awaitsReviewAfterImport = nil
                    changed = true
                }
                let signature = rule.targets[targetIndex].signature(for: rule)
                guard rules[ruleIndex].targets[targetIndex].confirmedSignature != signature else { continue }
                rules[ruleIndex].targets[targetIndex].confirmedSignature = signature
                changed = true
            }
        }
        if changed { save() }
    }

    /// 移動の提案で「更新」した(§6.3)。パスを新しい場所で書き直し(ボリューム・ブックマークは新しいパスの記録へ)、見つからなくなる
    /// 前の ON/OFF に戻す。確認の印は外れる(パスが印の中身に入っている)ので、ON に戻った対象は確認し直してから掛かる。
    /// 古いパスの記録は残す(ほかの規則の同じパスの対象・ほかの機能が使っているかもしれない。使われなくなれば起動時の `keep` が消す)。
    func relocate(targetIDs: Set<UUID>, to path: String, anchors: BookRowAnchors?) {
        let normalized = PlaceKey.spelling(of: path)
        records.register(normalized, anchors: anchors, owner: .autoRenameTarget, replacesIdentifier: true)
        records.save()
        var changed = false
        for ruleIndex in rules.indices {
            var targets = rules[ruleIndex].targets
            var removing: Set<UUID> = []
            for targetIndex in targets.indices where targetIDs.contains(targets[targetIndex].id) {
                // 同じ規則に移動先のパスが既にあれば、重複させずに見つからない方を外す。
                if targets.contains(where: { $0.id != targets[targetIndex].id && $0.path == normalized }) {
                    removing.insert(targets[targetIndex].id)
                    continue
                }
                targets[targetIndex].path = normalized
                targets[targetIndex].state = targets[targetIndex].stateBeforeMissing ?? .enabled
                targets[targetIndex].stateBeforeMissing = nil
                targets[targetIndex].confirmedSignature = nil
                targets[targetIndex].suppressesMoveSuggestion = false
            }
            targets.removeAll { removing.contains($0.id) }
            if targets != rules[ruleIndex].targets {
                rules[ruleIndex].targets = targets
                changed = true
            }
        }
        if changed { save() }
    }

    /// 「この提案を表示しない」。
    func suppressMoveSuggestion(targetIDs: Set<UUID>) {
        var changed = false
        for ruleIndex in rules.indices {
            for targetIndex in rules[ruleIndex].targets.indices where targetIDs.contains(rules[ruleIndex].targets[targetIndex].id) {
                guard !rules[ruleIndex].targets[targetIndex].suppressesMoveSuggestion else { continue }
                rules[ruleIndex].targets[targetIndex].suppressesMoveSuggestion = true
                changed = true
            }
        }
        if changed { save() }
    }

    /// そのパスを対象に持つか(右クリックのチェック)。
    func ruleContains(path: String, ruleID: UUID) -> Bool {
        let path = PlaceKey.spelling(of: path)
        return rule(withID: ruleID)?.targets.contains { $0.path == path } ?? false
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(rules) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }
}

/// 自動リネームの実行ログ(§8 の 7・9。画面の呼び名は「実行ログ」。「履歴」は本の履歴に使っているので使わない)。
/// 新しい順に `maxEntries` 件まで `UserDefaults` に持つ。
@MainActor
final class AutoRenameActivityLog: ObservableObject {
    nonisolated struct Entry: Codable, Identifiable, Equatable, Sendable {
        nonisolated enum Outcome: Codable, Equatable, Sendable {
            case renamed(newName: String)
            /// 名前を変えなかった(理由の文を持つ。文は書いた時点の表示言語)。
            case skipped(result: String, reason: String)
            case failed(newName: String, message: String)
            /// 実行ログから元の名前に戻した。`fromName` は自動で付けていた名前。
            case restored(fromName: String)
        }

        var id: UUID
        var date: Date
        /// 項目があったフォルダ。
        var folderPath: String
        var originalName: String
        var outcome: Outcome
        /// かけた規則の表示名。
        var ruleNames: [String]
        /// 名前を変えた直後の実体(元に戻すとき、同じパスの別の項目に触らないため)。
        var identity: FileIdentity?

        init(
            id: UUID = UUID(), date: Date = Date(), folderPath: String, originalName: String, outcome: Outcome,
            ruleNames: [String], identity: FileIdentity? = nil
        ) {
            self.id = id
            self.date = date
            self.folderPath = folderPath
            self.originalName = originalName
            self.outcome = outcome
            self.ruleNames = ruleNames
            self.identity = identity
        }
    }

    static let defaultsKey = "qooViewer.fileBrowser.autoRename.activityLog"
    static let maxEntries = 500

    @Published private(set) var entries: [Entry]

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.defaultsKey),
           let decoded = try? JSONDecoder().decode([Entry].self, from: data) {
            entries = decoded
        } else {
            entries = []
        }
    }

    /// まとめて足す(フォルダ 1 つぶんの結果ごと。1 件ずつ書くと 1000 件の名前の変更で 1000 回保存する)。
    func append(_ newEntries: [Entry]) {
        guard !newEntries.isEmpty else { return }
        entries = Array((newEntries.reversed() + entries).prefix(Self.maxEntries))
        save()
    }

    func removeAll() {
        guard !entries.isEmpty else { return }
        entries = []
        save()
    }

    func replace(_ entry: Entry) {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        entries[index] = entry
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }
}
