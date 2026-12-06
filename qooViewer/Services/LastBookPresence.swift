import Foundation

/// 「直前の本へ戻る」の戻り先が、開いたときの場所に今も在るか(2026-09-29。`AppState.refreshLastBookAvailability`)。
///
/// ■ 答えは共通の判定から(2026-12-06、同定の共通化の段 7)
/// 確かめは `FileRecordStore.judgeForUse`(記録の在るパスは判定の列で、記録の無いパス ―― 棚のフォルダ・画像をまとめた本・
/// シークレットウインドウの本 ―― はパスだけで)。以前はここが自前で stat していた。
///
/// ■ 「無い」と「分からない」を分ける
/// 無いと答えるのは、見つからない・ゴミ箱の中・未接続のときと、**動いた**とき。確かめられない(許可が無い・応答しない)は
/// 「分からない」で、ボタンの状態を変えない ―― 読めなかったことを「無い」に読み替えると、押せば開ける本のボタンが淡色になる。
///
/// ■ 確かめるのは開いたときのパス
/// ボタンが開くのは控えてある URL そのもの(`BookOpenRequest.urls`)なので、本がよそへ移っていれば、ボタンからは開けない ――
/// 判定が「動いた」と答えても「在る」にしてはいけない。
nonisolated enum LastBookPresence: Sendable, Equatable {
    case present
    case absent
    case unknown

    /// `statuses` は控えた URL ごとの判定の答え(答えの無いものは nil)。2 件以上なら画像をまとめた 1 冊で、1 枚でも残っていれば
    /// 開ける(`BookLoader.load(imageFiles:)` は無い画像を除いて開く)ので、**どれかが在れば在る**。どれも無ければ無い。
    static func from(_ statuses: [FileJudgement.Status?]) -> LastBookPresence {
        var sawUnknown = false
        for status in statuses {
            switch status {
            case .present?, .respelled?: return .present
            case .unverifiable?, nil: sawUnknown = true
            case .missing?, .inTrash?, .offline?, .moved?: break
            }
        }
        if statuses.isEmpty || sawUnknown { return .unknown }
        return .absent
    }
}

extension AppState.LastBookAvailability {
    /// 確かめの答えを受けたあとの状態(`AppState.LastBookAvailability` の各 case のコメント)。
    nonisolated func updated(by presence: LastBookPresence) -> AppState.LastBookAvailability {
        switch (self, presence) {
        case (_, .unknown): self
        case (_, .absent): .missing
        // 在るのに開けなかった本は、在ることを確かめ直しても押せる状態へ戻さない。
        case (.failedToOpen, .present): .failedToOpen
        case (_, .present): .available
        }
    }
}
