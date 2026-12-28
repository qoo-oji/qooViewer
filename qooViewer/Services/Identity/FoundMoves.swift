import Foundation

/// 同定・追従の共通部品の窓口 C の知らせ: **アプリの外で動いたのを見つけた項目**(古い場所 → 新しい場所)を渡す 1 本の口
/// (.claude/plans/identity-complete-plan-2026-12-13.md の C-3)。
///
/// 見つける所(コレクションの実在確認・起動後の掃き出し・フォルダの設定の控え・メタデータの編集ウインドウ・本を開いたとき)はどれもこれへ渡すだけで、
/// 受け手は `AppStores` の 1 か所(`AppStores.receiveFoundMoves`)。そこで、フォルダの設定(シークレットフォルダ・スマートライブラリの
/// 対象フォルダ・自動登録フォルダ・その控え)と本の保存データ(`BookRecordRelocator`)を、同じ知らせ(`FileSystemChange.foundOutsideTheApp`)
/// で付け替える。以前は見つけた所ごとに渡し先と見送りの決まり(開いている本・一度試した本)が違い、メタデータの編集ウインドウは付け替え役を
/// 直に呼んでいた。
///
/// テストでは渡さない(nil)か、テストが自分の受け手を作る。
@MainActor
struct FoundMoves {
    struct Outcome {
        /// 付け替えに回した項目の古いパス(開いている本・この起動ですでに試した本は見送る)。
        var accepted: Set<String> = []
        /// 付け替えの終わり(待つ所だけが待つ)。
        var done: Task<Void, Never>?
    }

    private let receive: @MainActor ([FileSystemChange.Relocation]) -> Outcome

    init(_ receive: @escaping @MainActor ([FileSystemChange.Relocation]) -> Outcome) {
        self.receive = receive
    }

    @discardableResult
    func report(_ relocations: [FileSystemChange.Relocation]) -> Outcome {
        guard !relocations.isEmpty else { return Outcome() }
        return receive(relocations)
    }
}
