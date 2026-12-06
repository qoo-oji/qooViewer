import Combine
import Foundation

/// **見つからないフォルダの設定**の値の写し(2026-12-06、計画の段 5。仕様 §4・§7)。アプリで 1 つ(AppStores)。
///
/// 自動登録フォルダ・スマートライブラリの対象・シークレットフォルダ・よく使う項目は、どれも同定の記録(`FileRecord`)に登録してあり、
/// 在るかは共通の判定の答え(`FileRecordStore.statusByPath`)で決まる。各画面(設定の一覧・ツリーの行・「見つからない項目…」の一覧)は
/// ここから「見つからない」設定だけを読む ―― 判定の答えは本の数だけ大きく、確かめのたびに publish するので、画面が直に購読すると
/// 関係の無い本の確かめでも描き直される。ここは**見つからない設定の顔ぶれが変わったときだけ** publish する(HomeMenuDirectoryStore と
/// 同じ考え方)。
///
/// 「見つからない」は判定が `.missing` の物だけ(`FileJudgement.Status.offersLocating` ―― ゴミ箱の中・未接続・確かめられないは何もしない。
/// 仕様 §4 の表)。並べるのは ON の機能の設定だけ(機能の切り替えの決まり。シークレットフォルダは機能のスイッチが無いので常に)。
@MainActor
final class MissingFolderSettings: ObservableObject {
    /// 設定の種類(一覧の行の説明に出す)。
    enum Kind: Hashable, Sendable {
        /// 自動登録フォルダ(同期していないもの。同期フォルダは同期の確認の一覧が「削除の候補」として扱う)。
        case autoAdd(collectionName: String)
        case smartLibrary
        case secret
        case favorite
        /// 自動リネームの対象(段 6)。説明は対象にしている規則の名前。
        case autoRename(ruleNames: [String])
        /// フォルダのアクセス許可(段 10 の決定 3)。
        case folderAccess
    }

    struct Entry: Hashable, Identifiable, Sendable {
        let kind: Kind
        let path: String
        var id: String { "\(kind)|\(path)" }
    }

    /// いま見つからない設定(パスの順)。
    @Published private(set) var entries: [Entry] = []
    /// 見つからない設定のパス(画面の印に使う)。
    @Published private(set) var paths: Set<String> = []

    private let fileRecords: FileRecordStore
    /// 今の設定の一覧(ON の機能のものだけ。AppStores が渡す)。
    private let settings: @MainActor () -> [Entry]
    private var subscriptions: [AnyCancellable] = []
    private var isRefreshScheduled = false

    init(fileRecords: FileRecordStore, settings: @escaping @MainActor () -> [Entry],
         changes: [AnyPublisher<Void, Never>]) {
        self.fileRecords = fileRecords
        self.settings = settings
        fileRecords.$statusByPath
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.scheduleRefresh() } }
            .store(in: &subscriptions)
        for change in changes {
            change.sink { [weak self] _ in MainActor.assumeIsolated { self?.scheduleRefresh() } }
                .store(in: &subscriptions)
        }
        refresh()
    }

    func isMissing(_ path: String) -> Bool {
        paths.contains(MountTable.normalized(path))
    }

    /// 同じランループの中の変化はまとめて 1 回(`@Published` は値が変わる前に届くので、1 回待ってから読む)。
    private func scheduleRefresh() {
        guard !isRefreshScheduled else { return }
        isRefreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.isRefreshScheduled = false
                self?.refresh()
            }
        }
    }

    /// 設定の数だけ判定の答えを引く(本の数には比例しない。記録の属性は読まない)。
    func refresh() {
        let statuses = fileRecords.statusByPath
        let missing = settings()
            .map { Entry(kind: $0.kind, path: MountTable.normalized($0.path)) }
            .filter { statuses[$0.path]?.offersLocating == true }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        var seen = Set<Entry>()
        let unique = missing.filter { seen.insert($0).inserted }
        if unique != entries { entries = unique }
        let missingPaths = Set(unique.map(\.path))
        if missingPaths != paths { paths = missingPaths }
    }
}
