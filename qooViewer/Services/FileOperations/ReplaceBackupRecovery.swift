import AppKit

/// **起動時に、「置き換える」の途中で見失った項目を元の場所へ戻し、利用者に知らせる**
/// (改善要望7 段階 4b、2026-09-14。qooLibrary の同名の型を写したもの)。
///
/// 戻すのは窓口の `FileItems.recoverAtLaunch`(中身は `ReplaceBackupJournal.recoverAll()`)、ここは**いつ呼ぶかと、どう伝えるか**だけを持つ。
/// 通常時は記録のファイルが無く、何も起きない。
///
/// - Note: サンドボックスでは、退避のあるフォルダに今回の起動でも触れる必要がある。ファイルブラウザが書けるのは
///   `FolderAccessStore` の許可の下だけで、その許可は `AppStores` の生成時(この呼び出しより前)に開かれている。
///   許可を取り消していれば戻せず、`orphaned` として知らせて記録を残す(許可し直した次の起動で戻る)。
@MainActor
enum ReplaceBackupRecovery {
    /// `applicationDidFinishLaunching` から 1 回だけ。**テスト中は動かさない**(テストホストは本物のアプリなので、
    /// 起動のたびにモーダルのアラートを出しうる。記録もテスト用の置き場所を見る)。
    static func runAtLaunch(journal: ReplaceBackupJournal = .shared) {
        guard !RuntimeEnvironment.isRunningTests else { return }
        Task { @MainActor in
            // 戻す手順は窓口(`FileItems.recoverAtLaunch`。メインの外で)。ここは知らせだけ(表 3 の recoverAtLaunch)。
            let outcomes = await FileItems.recoverAtLaunch(journal: journal)
            // 知らせはこの Task の中で runModal する(メインのキューは閉じるまで進まない ―― 起動で開く本の窓も、閉じてから作られる)。
            // 2026-10-25 の監査の直しでいったんランループのブロックへ移したが、モーダルの間に作られた本の窓はキーにもメインにも
            // なれず、窓の置き場所を当てる見張り(BookWindowOpener.prepareNextNewWindowOnceShown・起動の窓を隠す見張り)が働かずに
            // 崩れて出るので戻した(同じ直しのレビュー)。見えないアラートで止まって見えた件は、見張りがアラートを窓と取り違えない
            // ようにして直してある(BookWindowOpener.isContentWindowCandidate)。
            for notice in notices(for: outcomes) {
                let alert = NSAlert()
                alert.alertStyle = notice.isWarning ? .warning : .informational
                alert.messageText = notice.title
                alert.informativeText = notice.message
                alert.addButton(withTitle: String(localized: "OK", language: AppLanguage.currentLocale))
                alert.runModal()
            }
        }
    }

    /// 見せる内容。**戻せたものも黙って済ませない**(利用者は前回「ファイルが消えた」と思っているかもしれない)。
    /// 戻せなかったものは利用者が動かないと直らないので警告にする。
    struct Notice: Equatable {
        let title: String
        let message: String
        let isWarning: Bool
    }

    static func notices(for outcomes: [ReplaceBackupJournal.Outcome]) -> [Notice] {
        let locale = AppLanguage.currentLocale
        var restored: [URL] = []
        var orphaned: [(backup: URL, target: URL, reason: String)] = []
        for outcome in outcomes {
            switch outcome {
            // 届かないものは記録を残してあり、繋がった次の起動で戻す。毎回の警告にはしない。
            case .alreadyClean, .unreachable: break
            case let .restored(target): restored.append(target)
            case let .orphaned(backup, target, reason): orphaned.append((backup, target, reason))
            }
        }
        var notices: [Notice] = []
        if !restored.isEmpty {
            notices.append(Notice(
                title: String(localized: "Items that were being replaced were put back.", language: locale),
                // 本文は戻した場所の一覧だけ(ダイアログの作法 ―― 題が何をしたかを言っている。docs/09)。
                message: listing(restored.map(\.path), locale: locale),
                isWarning: false
            ))
        }
        if !orphaned.isEmpty {
            notices.append(Notice(
                title: String(localized: "Some items that were being replaced couldn’t be put back.", language: locale),
                // 一覧は置き換え先の場所(利用者が知っている場所)で書く。以前は退避の隠しフォルダのパス
                // (`.qooViewer-replace-<UUID>/…`)をそのまま出し、4 行に折り返して読めなかった(2026-10-24 の実機確認)。
                // 隠しフォルダは同じフォルダにあると説明の文が言っている(Finder で隠しファイルを表示すれば見える)。
                message: String(
                    localized: "The originals are kept as hidden items in the same folder.", language: locale
                ) + "\n" + listing(orphaned.map {
                    // 同じフォルダに戻せなかった退避が 2 つ以上あっても見分けられるよう、隠しフォルダの名前を頭だけ添える(UUID まで
                    // 全部出すと 7 行に折り返した ―― 2026-10-24 の実機確認。頭の 8 字で Finder の一覧でも見分けられる)。
                    "\($0.target.path) (\(String($0.backup.deletingLastPathComponent().lastPathComponent.prefix(FileItems.replaceHolderPrefix.count + 8)))…): \($0.reason)"
                }, locale: locale),
                isWarning: true
            ))
        }
        return notices
    }

    private static func listing(_ lines: [String], locale: Locale) -> String {
        var shown = lines.prefix(FileBrowserProblem.listedFailureLimit).map { $0 }
        if lines.count > FileBrowserProblem.listedFailureLimit {
            shown.append(String(
                format: String(localized: "…and %lld more.", language: locale),
                lines.count - FileBrowserProblem.listedFailureLimit
            ))
        }
        return shown.joined(separator: "\n")
    }
}
