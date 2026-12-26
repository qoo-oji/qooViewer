import Foundation

/// 1.94 までの版が「置き換える」の途中で落ちて残した元の項目を、起動時に元の場所へ戻す(2026-09-14)。
///
/// 1.94 までは、既存の項目を同じフォルダの `.qooViewer-replace-<UUID>/<元の名前>` へ退避してから書き、退避の場所をここに記録していた。
/// 今は書き終えるまで元の項目に触らない(`FileItems.exchange`)ので、**新しい記録は作らない**。古い記録が残っている間だけ働き、
/// 無ければ 1 回の stat で終わる。
///
/// 同期 API(呼ぶのは FileSystem.run の中)。
nonisolated final class ReplaceBackupJournal: @unchecked Sendable {
    /// 本番の記録。テスト中はプロセスごとの一時フォルダ(`DocumentRef.replaceBackups`)。
    static let shared = ReplaceBackupJournal()

    /// 記録 1 件。**退避先と戻す場所の両方**を持つ(片方だけでは戻せない)。
    struct Entry: Codable, Hashable, Sendable {
        let backupPath: String
        let targetPath: String
    }

    /// 起動時の復旧で起きたこと。利用者へ伝えることがケースごとに違う。
    enum Outcome: Equatable, Sendable {
        /// 退避が既に無い(正常に片付いていた)。記録だけが残っていた。
        case alreadyClean
        /// 元の場所へ戻した。**利用者から見れば「消えていたファイルが戻った」。**
        case restored(target: URL)
        /// 戻せなかった。退避はその名前のまま残っていて、記録も残す(次の起動でもう一度試す)。
        case orphaned(backup: URL, target: URL, reason: String)
        /// 退避のある場所に今は届かない(ボリュームが外れている・読めない)。**記録を残して黙る**(繋ぎ直した次の起動で戻す)。
        /// 知らせないのは、外付けを繋がずに起動するたびに警告が出続けるため。
        case unreachable(backup: URL)
    }

    private let lock = NSLock()
    /// 退避用の隠しフォルダの名前の頭。
    static let holderPrefix = ".qooViewer-replace-"
    /// 記録のファイル(文書の窓口。段 10)。
    let document: DocumentRef

    /// - Parameter document: 記録の置き場所。**書き込み先のボリュームには置かない**(切断されたボリュームの
    ///   記録を、そのボリュームの上から読むことはできない)。読み書きは呼ぶ側の FileSystem の上(ファイル操作のエンジンと復旧)。
    init(document: DocumentRef = .replaceBackups) {
        self.document = document
    }

    // MARK: - 起動時の復旧

    /// 起動時に 1 回だけ呼ぶ(FileSystem の上で。退避先が応答しない共有のことがある)。
    ///
    /// **元の場所に何も無いときだけ戻す。** 何かあるなら「書き込みは実は済んでいた(新しい内容)」か
    /// 「利用者が後から別のものを置いた」で、どちらも上書きしてはならない。退避を残したまま `orphaned` で報告する。
    func recoverAll(access: borrowing FileAccess) -> [Outcome] {
        let entries = load(access: access)
        guard !entries.isEmpty else { return [] }
        let locale = AppLanguage.currentLocale
        let mounts = FileSystem.volumes()
        var outcomes: [Outcome] = []
        var survivors: [Entry] = []

        for entry in entries {
            let backup = access.fileURL(path: entry.backupPath)
            let target = access.fileURL(path: entry.targetPath)
            let holder = backup.deletingLastPathComponent()
            // 存在はリンクを辿らずに見る(リンク切れのシンボリックリンクも「ある」)。
            //
            // **「無い」と「今は見えない」を分ける**(2026-09-14 の監査で発見)。退避先のボリュームが外れたまま起動すると
            // lstat は ENOENT を返すので、以前はここで「片付いていた」として記録を捨てていた。繋ぎ直しても元の項目は
            // `.qooViewer-replace-<UUID>/` に隠れたまま二度と知らされない。サンドボックスの許可を取り消したときの
            // EPERM / EACCES も同じく「見えない」側。
            switch Self.presence(of: backup, mounts: mounts, access: access) {
            case .present:
                break
            case .unreachable:
                outcomes.append(.unreachable(backup: backup))
                survivors.append(entry)
                continue
            case .absent:
                // 退避用の隠しフォルダだけが残っていることがある(作った直後に落ちた)。空なら片付ける。
                Self.removeHolderIfEmpty(holder, access: access)
                outcomes.append(.alreadyClean)
                continue
            }
            if FileItems.itemExists(at: target, access: access) {
                outcomes.append(.orphaned(
                    backup: backup, target: target,
                    reason: locale.text("An item with the same name already exists.")
                ))
                survivors.append(entry)
                continue
            }
            do {
                try FileItems.moveIntoPlace(backup, to: target, unlocking: true, access: access)
                Self.removeHolderIfEmpty(holder, access: access)
                outcomes.append(.restored(target: target))
            } catch {
                outcomes.append(.orphaned(backup: backup, target: target, reason: PosixFailure.reason(error)))
                survivors.append(entry)
            }
        }
        // **自分が処理した記録だけを取り除く。** 丸ごと差し替えると、復旧の間(ネットワークなら遅い)に
        // 新しい「置き換える」が書いた記録を消してしまう(qooLibrary で監査により発見)。
        let survivorSet = Set(survivors)
        mutate(access: access) { current in
            current.removeAll { entries.contains($0) && !survivorSet.contains($0) }
        }
        return outcomes
    }

    enum Presence: Equatable {
        case present
        /// 確かに無い(載っているボリュームは繋がっていて、lstat が ENOENT / ENOTDIR)。
        case absent
        /// あるかどうか分からない(ボリュームが外れている、読めない)。
        case unreachable
    }

    /// 退避があるか。**確かに無いと言えるときだけ `.absent`**(記録を捨ててよいのはそのときだけ)。
    static func presence(of backup: URL, mounts: VolumeTable, access: borrowing FileAccess) -> Presence {
        // lstat の ENOENT・ENOTDIR は窓口の答えでは `.notFound`。
        switch access.info(backup, followingLinks: false) {
        case .success: return .present
        case .failure(.notFound): break
        case .failure: return .unreachable
        }
        return mounts.isOnDisconnectedVolume(backup) ? .unreachable : .absent
    }

    /// 退避用の隠しフォルダ(`.qooViewer-replace-<UUID>`)が空なら消す。rmdir は中身があれば失敗するので、
    /// 利用者のファイルを巻き込むことはない。
    static func removeHolderIfEmpty(_ holder: URL, access: borrowing FileAccess) {
        guard holder.lastPathComponent.hasPrefix(Self.holderPrefix) else { return }
        try? access.remove(holder, .emptyFolderOnly)
    }

    // MARK: - 永続化
    //
    // 壊れていたら空として扱い、**元のファイルは退避して残す**(中身は利用者のファイルの居場所そのもの)。

    private func load(access: borrowing FileAccess) -> [Entry] {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked(access: access)
    }

    private func loadLocked(access: borrowing FileAccess) -> [Entry] {
        guard let data = document.read(using: access) else { return [] }
        guard let entries = try? JSONDecoder().decode([Entry].self, from: data) else {
            // 読めない記録は写しを隣に残す(規則の settings.json と同じ形。段 10、計画の表 2 の 3 ―― 以前は
            // `<名前>.corrupt-<UUID>` へ移した)。元のファイルは次の書き込みで上書きされ、空なら消える。
            _ = document.folder.keepAside(document.name, using: access)
            return []
        }
        return entries
    }

    private func mutate(access: borrowing FileAccess, _ change: (inout [Entry]) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        var entries = loadLocked(access: access)
        change(&entries)
        saveLocked(entries, access: access)
    }

    private func saveLocked(_ entries: [Entry], access: borrowing FileAccess) {
        // 空になったらファイルごと消す(起動時の読み込みが「無い」で終わる)。
        guard !entries.isEmpty else {
            document.folder.remove(document.name, using: access)
            return
        }
        // 書けなくても操作は止めない。**記録は保険であって目的ではない。**
        guard let data = try? JSONEncoder().encode(entries) else { return }
        // 置き換えの退避はファイル操作を戻すための記録で、本の痕跡ではない(常に `.kept` ―― 要求 Q38)。
        try? document.folder.write(data, as: document.name, recording: .kept, using: access)
    }
}
