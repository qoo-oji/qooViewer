import AppKit
import Combine
import SwiftUI
import Testing

@testable import qooViewer

/// 点検表 docs/plans/db-access-wait-checklist-2026-12-07.md §5 の確かめ(段 0、2026-12-07): SwiftUI の `.alert`・`.confirmationDialog`・
/// `.sheet` を出しているビューが消えたとき(窓を閉じる・`.id` で作り直す・機能の OFF でホームのモードが変わる = 条件で外れる)、
/// ボタンの閉包は呼ばれないか。点検表 §3 で「済(画面ごと消える)」「推測」と書いたマスは、これを前提にしている。
///
/// シートは `TestWindows.keepSheetsInvisible` で付いた時点で透明にする(SwiftUI が出すシートはテストの窓を通らないので)。
@MainActor
@Suite(.serialized)
struct SheetDisappearanceTests {
    nonisolated enum Presentation: String, CaseIterable, Sendable { case alert, confirmationDialog, sheet, sheetItem }
    nonisolated enum Disappearance: String, CaseIterable, Sendable {
        /// 窓を閉じる(`NSWindow.close()` ―― 赤いボタン・タブを閉じる経路の多くが呼ぶ)。
        case closeWindow
        /// `.id` を変えて作り直す。
        case rebuildByID
        /// 条件で外れる(ホームのモードが変わる・機能の OFF で画面が替わる)。
        case removedByCondition
    }

    /// ボタン・`onDismiss` が呼ばれたかの記録と、ビューの出し入れの旗。
    @MainActor
    final class Probe: ObservableObject {
        @Published var identity = 0
        @Published var showsPresenter = true
        private var pendingPresentation = true
        var calls: [String] = []

        /// 最初に現れたビューだけが出す(作り直した後のビューは出さない ―― 「消えた後に呼ばれるか」だけを見る)。
        func takePresentationRequest() -> Bool {
            defer { pendingPresentation = false }
            return pendingPresentation
        }
    }

    struct Root: View {
        @ObservedObject var probe: Probe
        let presentation: Presentation

        var body: some View {
            if probe.showsPresenter {
                Presenter(probe: probe, presentation: presentation).id(probe.identity)
            } else {
                Color.clear
            }
        }
    }

    struct Presenter: View {
        let probe: Probe
        let presentation: Presentation
        @State private var isPresented = false
        @State private var item: SheetItem?

        var body: some View {
            Color.clear
                .frame(width: 300, height: 200)
                .onAppear {
                    guard probe.takePresentationRequest() else { return }
                    if presentation == .sheetItem { item = SheetItem() } else { isPresented = true }
                }
                .modifier(Presenting(probe: probe, presentation: presentation, isPresented: $isPresented, item: $item))
        }
    }

    struct SheetItem: Identifiable {
        let id = UUID()
    }

    struct Presenting: ViewModifier {
        let probe: Probe
        let presentation: Presentation
        @Binding var isPresented: Bool
        @Binding var item: SheetItem?

        func body(content: Content) -> some View {
            switch presentation {
            case .alert:
                content.alert("qooViewer test", isPresented: $isPresented) {
                    Button("Write") { probe.calls.append("write") }
                    Button("Cancel", role: .cancel) { probe.calls.append("cancel") }
                }
            case .confirmationDialog:
                content.confirmationDialog("qooViewer test", isPresented: $isPresented) {
                    Button("Write") { probe.calls.append("write") }
                    Button("Cancel", role: .cancel) { probe.calls.append("cancel") }
                }
            case .sheet:
                content.sheet(isPresented: $isPresented, onDismiss: { probe.calls.append("onDismiss") }) {
                    VStack {
                        Button("Write") { probe.calls.append("write") }
                        Button("Cancel") { probe.calls.append("cancel") }
                    }
                    .frame(width: 200, height: 100)
                    .onDisappear { probe.calls.append("sheetContentDisappeared") }
                }
            case .sheetItem:
                // 環境設定の色のシート(AppearanceSettingsView・PanelSurfaceSettingsView)の形。
                content.sheet(item: $item, onDismiss: { probe.calls.append("onDismiss") }) { _ in
                    VStack {
                        Button("Write") { probe.calls.append("write") }
                        Button("Cancel") { probe.calls.append("cancel") }
                    }
                    .frame(width: 200, height: 100)
                }
            }
        }
    }

    // `@Test(arguments:)` のマクロはメインアクターの外から読むので nonisolated にする(2026-12-07、CI の警告=エラーで落ちた ―― 段 0 のレビュー R0-1)。
    nonisolated static let cases: [(Presentation, Disappearance)] = Presentation.allCases.flatMap { p in
        Disappearance.allCases.map { (p, $0) }
    }

    @Test("ビューが消えたとき、出していたアラート・確認・シートのボタンの閉包は呼ばれない(点検表 §5)", arguments: cases)
    func buttonActionsAreNotCalledWhenThePresenterDisappears(presentation: Presentation, disappearance: Disappearance) async throws {
        let window = TestWindows.window(size: NSSize(width: 300, height: 200), isShown: true)
        let observer = TestWindows.keepSheetsInvisible(on: window)
        let probe = Probe()
        window.contentView = NSHostingView(rootView: Root(probe: probe, presentation: presentation))
        defer {
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
            window.contentView = nil
            window.close()
            NotificationCenter.default.removeObserver(observer)
        }

        let presented = await eventuallyHere { window.attachedSheet != nil }
        try #require(presented, "シートが付かなかった(\(presentation.rawValue))")
        if let sheet = window.attachedSheet { TestWindows.makeInvisible(sheet) }

        switch disappearance {
        case .closeWindow:
            window.close()
        case .rebuildByID:
            probe.identity += 1
        case .removedByCondition:
            probe.showsPresenter = false
        }

        // 窓を閉じた場合は、シートが残っていても窓ごと見えない。作り直し・条件で外れた場合は、シートが外れるのを待つ。
        let sheetGone = await eventuallyHere { disappearance == .closeWindow || window.attachedSheet == nil }
        // 待ち: 起きないこと(消えた後に遅れて閉包が呼ばれないかを見る間。負荷が高いと誤って通ることはあっても、誤って落ちはしない)
        try await Task.sleep(for: .milliseconds(500))

        let calls = probe.calls
        print("SheetDisappearance \(presentation.rawValue) × \(disappearance.rawValue): sheetGone=\(sheetGone) attached=\(window.attachedSheet != nil) calls=\(calls)")
        #expect(!calls.contains("write"), "\(presentation.rawValue) × \(disappearance.rawValue): \(calls)")
        #expect(!calls.contains("cancel"), "\(presentation.rawValue) × \(disappearance.rawValue): \(calls)")
        #expect(sheetGone, "シートが外れなかった: \(presentation.rawValue) × \(disappearance.rawValue)")
    }
}
