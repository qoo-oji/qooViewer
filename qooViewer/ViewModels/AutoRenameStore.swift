import Combine
import Foundation
import SwiftUI

/// 自動リネームの規則(2026-09-15、ユーザー要望。.claude/plans/auto-rename-study.md)。アプリ全体で 1 つ(AppStores)。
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

    private let defaults: SavedSettings
    /// 対象フォルダの居場所の手がかり(型コメント)。実行役(AutoRenameService)もここから読む。
    let records: ItemRecords

    init(defaults: SavedSettings = .app, records: ItemRecords) {
        self.defaults = defaults
        self.records = records
        rules = defaults.decoded([AutoRenameRule].self, forKey: Self.defaultsKey, keepsUnreadable: true) ?? []
        excludedPaths = (defaults.value(forKey: Self.excludedPathsKey) as [String]?) ?? []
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
        records.register(entries, owner: .autoRenameTarget, recording: .kept)
        changeTargets(.forgetVolume)
    }

    /// 以前の JSON の対象ごとのブックマーク(**セキュリティスコープの無い**もの)を記録へ移す(起動の後に 1 回。AppStores.prepareItemRecords)。
    ///
    /// 記録のブックマークはどれもセキュリティスコープ付き(窓口の `resolveBookmark` がスコープ付きで解く)なので、古いデータを
    /// そのまま入れず、**作り直す**: フォルダがパスに在ればそこから、無ければ古いブックマークの指す先(移った先)から。権限の無い場所では
    /// 作れず、その対象の記録はブックマークを持たない(移動の提案が「見つからない」になる)。記録がもうブックマークを持てば作らない。
    func adoptLegacyBookmarks() async {
        let legacy = Dictionary(rules.flatMap(\.targets).compactMap { target in target.bookmark.map { (target.path, $0) } },
                                uniquingKeysWith: { first, _ in first })
        guard !legacy.isEmpty else { return }
        let known = records.anchorsNow(for: Array(legacy.keys))
        let wanted = legacy.filter { known[$0.key]?.bookmarkData == nil }
        let mounts = FileSystem.volumes()
        let folders = wanted.filter { !mounts.isOnDisconnectedVolume(FileSystem.fileURL(path: $0.key, isFolder: true)) }.map { ($0.key, $0.value) }
        let created = zip(folders, await FileSystem.each(folders, at: \.0, urgency: .soon) { folder, access -> Data? in
            let url = URL(fileURLWithPath: folder.0, isDirectory: true)
            var source: URL?
            if access.kind(of: url, followingLinks: true) == .folder {
                source = url
            } else {
                // 以前のスコープの無いブックマークはスコープ付きでは解かない(`.diagnosis` ―― 指す場所だけを知る)。繋がっていない
                // ボリュームへは上で見送り、ここでも繋ぎに行かず画面も出さない。
                source = try? access.resolveBookmark(folder.1, purpose: .diagnosis).url
            }
            return source.flatMap { BookRowAnchors.probe($0, access: access).bookmarkData }
        })
        let current = Set(rules.flatMap(\.targets).map(\.path))
        var entries: [String: BookRowAnchors?] = [:]
        for ((path, _), data) in created where current.contains(path) { if let data = data ?? nil { entries[path] = BookRowAnchors(bookmarkData: data) } }
        records.register(entries, owner: .autoRenameTarget, recording: .kept)
        changeTargets(.forgetBookmark)
    }

    /// いまの対象フォルダのパス(記録の片付け `ItemRecords.keep` に渡す)。
    var targetPaths: Set<String> { Set(rules.flatMap(\.targets).map(\.path)) }

    func exclude(path: String) {
        let path = PlaceKey.spelling(of: path)
        guard !excludedPaths.contains(path) else { return }
        excludedPaths = Array((excludedPaths + [path]).suffix(Self.maxExcludedPaths))
        defaults.set(excludedPaths, forKey: Self.excludedPathsKey)
    }

    /// 移動・名前の変更に、除外したパスを付いていかせる(2026-09-22 の監査)。**名前がそのままのもの**だけ ――
    /// 親のフォルダの名前を変えた・その項目を別のフォルダへ移した。以前は付いていかず、利用者が明示的に戻した項目が、親の名前を
    /// 変えただけでまた自動で改名された。項目自身の名前が変わったもの(利用者が名前を変えた)は、今までどおり自然に外れる。
    /// - Returns: 書き換えたか。
    @discardableResult
    func relocateExcludedPaths(using change: FileSystemChange) -> Bool {
        guard !change.relocations.isEmpty, !excludedPaths.isEmpty else { return false }
        var relocated: [String] = []
        let relocator = change.relocator()  // 外で見つけた移動は本の数だけ組が来る
        for path in excludedPaths {
            let moved = relocator.relocatedPath(for: path).map { PlaceKey.spelling(of: $0) } ?? path
            let kept = (moved as NSString).lastPathComponent == (path as NSString).lastPathComponent ? moved : path
            if kept == path || !relocated.contains(kept) { relocated.append(kept) }
        }
        guard relocated != excludedPaths else { return false }
        excludedPaths = relocated
        defaults.set(excludedPaths, forKey: Self.excludedPathsKey)
        return true
    }

    /// 移動・名前の変更に、対象フォルダを付いていかせる(2026-09-22 の監査。以前はファイルブラウザで対象フォルダの
    /// 名前を変えると、対象が「見つからない」→ OFF → 移動の提案 →「更新」待ちになった。よく使う項目のほうは自動で付いていく)。
    /// 同じボリュームの中での移動だけ(ボリュームをまたぐと記録したボリュームの UUID が合わなくなるので、今までどおり移動の提案に任せる)。
    /// 確認の印は、付け替える前に確認済みだったなら新しいパスで付け直す(中身は同じなので、確認し直させない)。
    /// - Parameter foundOutside: アプリの外で動いたのを見つけた(2026-12-27。よく使う項目が付いていくので、対象も付いていく)。移動の提案の
    ///   「更新」(`relocate(targetIDs:to:anchors:)`)と同じ扱い: 確認の印は外し、「見つからない」にしていた対象は前の ON/OFF に戻す。
    /// - Returns: 書き換えた対象(古いパス → 新しいパス)。記録(ボリューム・ブックマーク)は呼ぶ側が付け替える(`AppStores.relocateSettings`)。
    @discardableResult
    func relocateTargets(using change: FileSystemChange, foundOutside: Bool = false, mounts: VolumeTable = FileSystem.volumes()) -> [String: String] {
        guard !change.relocations.isEmpty else { return [:] }
        var moves: [String: String] = [:]
        lazy var relocator = change.relocator()
        for ruleIndex in rules.indices {
            let rule = rules[ruleIndex]
            var targets = rule.targets
            for targetIndex in targets.indices {
                let old = targets[targetIndex]
                guard let moved = relocator.relocatedPath(for: old.path).map({ PlaceKey.spelling(of: $0) }), moved != old.path,
                      mounts.areOnSameVolume(URL(fileURLWithPath: old.path, isDirectory: false), URL(fileURLWithPath: moved, isDirectory: false)),
                      // ほかの対象も同じ知らせで動くなら、動いた先と比べる(番号の振り直し 2 → 3、1 → 2)。
                      !rule.targets.contains(where: {
                          $0.id != old.id && PlaceKey(path: relocator.relocatedPath(for: $0.path) ?? $0.path) == PlaceKey(path: moved)
                      }) else { continue }
                moves[old.path] = moved
                if foundOutside {
                    targets[targetIndex].follow(to: moved)
                } else {
                    targets[targetIndex].path = moved
                    targets[targetIndex].confirmedSignature = old.isConfirmed(for: rule) ? targets[targetIndex].signature(for: rule) : nil
                }
            }
            if targets != rule.targets { rules[ruleIndex].targets = targets }
        }
        if !moves.isEmpty { save() }
        return moves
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
    /// - Parameter importable: 取り込んでよい対象のパス(`BackupFolderPaths.importable` が先に確かめたもの)。
    func importBackup(rules importedRules: [AutoRenameRule], replacingExisting: Bool, importable: Set<String>) -> Int {
        if replacingExisting { rules = [] }
        var added = 0
        for imported in importedRules {
            guard canAddRule else { break }
            guard !rules.contains(where: { $0.id == imported.id }) else { continue }
            var rule = imported
            rule.targets = imported.targets.compactMap { target in
                // 繋がっているローカルのボリュームで無いフォルダだけ落とす(BackupFolderPaths。中 5)。
                guard importable.contains(target.path) else { return nil }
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
              rules[index].target(at: target.path) == nil
        else { return false }
        rules[index].targets.append(target)
        records.register(target.path, anchors: anchors, owner: .autoRenameTarget, recording: .kept)  // 規則の対象フォルダ(本の痕跡ではない)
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
        guard let target = rule(withID: ruleID)?.target(at: path) else { return }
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
        changeTargets(.markMissing, targetIDs)
    }

    /// 対象の書き換え(閉包で渡すと、呼び出しごとに `changeTargets` の本体が複製される)。
    private enum TargetChange {
        case forgetVolume, forgetBookmark, markMissing, confirm, suppressMoveSuggestion
    }

    /// 対象(`ids` が nil なら全部)を書き換え、変わったときだけ 1 回保存する。
    private func changeTargets(_ change: TargetChange, _ ids: Set<UUID>? = nil) {
        var updated = rules
        for (ruleIndex, rule) in rules.enumerated() {
            for (targetIndex, old) in rule.targets.enumerated() where ids?.contains(old.id) ?? true {
                var target = old
                switch change {
                case .forgetVolume: target.volumeUUID = nil
                case .forgetBookmark: target.bookmark = nil
                case .markMissing where target.state != .disabledMissing:
                    target.stateBeforeMissing = target.state
                    target.state = .disabledMissing
                    target.confirmedSignature = nil
                case .markMissing: break
                case .confirm:
                    target.awaitsReviewAfterImport = nil
                    target.confirmedSignature = target.signature(for: rule)
                case .suppressMoveSuggestion: target.suppressesMoveSuggestion = true
                }
                updated[ruleIndex].targets[targetIndex] = target
            }
        }
        guard updated != rules else { return }
        rules = updated
        save()
    }

    /// 今ある項目に掛けることを確認した(§8 の 2)。いまの中身で印を付ける。
    func confirm(targetIDs: Set<UUID>) {
        changeTargets(.confirm, targetIDs)
    }

    /// 移動の提案で「更新」した(§6.3)。パスを新しい場所で書き直し(ボリューム・ブックマークは新しいパスの記録へ)、見つからなくなる
    /// 前の ON/OFF に戻す。確認の印は外れる(パスが印の中身に入っている)ので、ON に戻った対象は確認し直してから掛かる。
    /// 古いパスの記録は残す(ほかの規則の同じパスの対象・ほかの機能が使っているかもしれない。使われなくなれば起動時の `keep` が消す)。
    func relocate(targetIDs: Set<UUID>, to path: String, anchors: BookRowAnchors?) {
        let normalized = PlaceKey.spelling(of: path)
        records.register(normalized, anchors: anchors, owner: .autoRenameTarget, recording: .kept, replacesIdentifier: true)
        var changed = false
        for ruleIndex in rules.indices {
            var targets = rules[ruleIndex].targets
            var removing: Set<UUID> = []
            for targetIndex in targets.indices where targetIDs.contains(targets[targetIndex].id) {
                // 同じ規則に移動先のパスが既にあれば、重複させずに見つからない方を外す。
                if targets.contains(where: { $0.id != targets[targetIndex].id && PlaceKey(path: $0.path) == PlaceKey(path: normalized) }) {
                    removing.insert(targets[targetIndex].id)
                    continue
                }
                targets[targetIndex].follow(to: normalized)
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
        changeTargets(.suppressMoveSuggestion, targetIDs)
    }

    /// そのパスを対象に持つか(右クリックのチェック)。
    func ruleContains(path: String, ruleID: UUID) -> Bool {
        rule(withID: ruleID)?.target(at: path) != nil
    }

    private func save() {
        defaults.encode(rules, forKey: Self.defaultsKey)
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

        var id = UUID()
        var date = Date()
        /// 項目があったフォルダ。
        var folderPath: String
        var originalName: String
        var outcome: Outcome
        /// かけた規則の表示名。
        var ruleNames: [String]
        /// 名前を変えた直後の実体(元に戻すとき、同じパスの別の項目に触らないため)。
        var identity: FileIdentity?
    }

    static let defaultsKey = "qooViewer.fileBrowser.autoRename.activityLog"
    static let maxEntries = 500

    @Published private(set) var entries: [Entry]

    private let defaults: SavedSettings

    init(defaults: SavedSettings = .app) {
        self.defaults = defaults
        entries = defaults.decoded([Entry].self, forKey: Self.defaultsKey) ?? []
    }

    /// まとめて足す(フォルダ 1 つぶんの結果ごと。1 件ずつ書くと 1000 件の名前の変更で 1000 回保存する)。
    func append(_ newEntries: [Entry]) {
        guard !newEntries.isEmpty else { return }
        entries = Array((newEntries.reversed() + entries).prefix(Self.maxEntries))
        save()
    }

    /// 移った・名前の変わったフォルダに、行のフォルダを付いていかせる(2026-12-28。以前は古い場所のままで、フォルダを移すと元の名前に
    /// 戻せなかった)。項目だけを動かした行はそのまま。
    func relocate(using relocator: FileSystemChange.Relocator) {
        var relocated = entries
        for index in relocated.indices {
            if let moved = relocator.relocatedPath(for: relocated[index].folderPath) { relocated[index].folderPath = PlaceKey.spelling(of: moved) }
        }
        guard relocated != entries else { return }
        entries = relocated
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
        defaults.encode(entries, forKey: Self.defaultsKey)
    }
}
