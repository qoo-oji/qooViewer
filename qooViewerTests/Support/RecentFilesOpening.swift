import Foundation
@testable import qooViewer

extension RecentFilesStore {
    /// 履歴から開くのと同じ入口を通し、渡された URL か、窓に出た知らせの理由を値で返す(アプリに同じ関数は無い)。
    func resolveForOpening(_ entry: Entry) async -> Result<URL, BookOpenFailure> {
        let window = AppState(usesPageListCache: false)
        var opened: URL?
        await resolveForOpening(entry, reportingTo: window, replacesBook: false) { url, _ in opened = url }.value
        if let opened { return .success(opened) }
        let reasons: [BookOpenFailure] = [.volumeNotConnected, .inTrash, .missing, .unreadable, .timedOut, .opensFromItsApp(reason: nil)]
        guard let reason = reasons.first(where: {
            $0.toast(name: entry.displayName, locale: AppLanguage.currentLocale) == window.viewerNotice?.message
        }) else { fatalError("開けなかったのに理由を知らせていない") }
        return .failure(reason)
    }
}
