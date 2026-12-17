import SwiftUI

/// 画面が保存データの行の窓口(`Records`)を受け取る口(2026-12-14 の段 1)。`.modelContainer` / `.modelContext` を注入している
/// シーンと同じ所で `QooViewerApp` が入れる(アプリに 1 つ ―― `AppStores.records`)。値ではなく参照なので、読む画面を描き直させない。
extension EnvironmentValues {
    @Entry var records: Records?
}

extension Records {
    /// 必ず入っている前提で取り出す。入れ忘れは落とす(既定の空のコンテキストが黙って 0 件を返した前例 ―― LibraryExportWindow の
    /// `backupStores` の assert と同じ考え方)。
    static func required(_ records: Records?, _ caller: StaticString = #fileID) -> Records {
        guard let records else { fatalError("\\.records が入っていない(\(caller)。QooViewerApp のシーンの注入)") }
        return records
    }
}
