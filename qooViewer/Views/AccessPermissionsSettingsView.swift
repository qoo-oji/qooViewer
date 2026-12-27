import SwiftUI
import AppKit

/// 環境設定ウインドウの「フォルダのアクセス権」画面。
///
/// サンドボックス下では、パネルやドラッグ&ドロップで直接選んだファイル/フォルダにしか
/// アクセスできない。ここで任意のフォルダ(ルートフォルダ・ホームフォルダ・外部ボリュームなど)を
/// あらかじめ許可しておくことで、個別のアーカイブファイルを直接開いた場合でも、
/// そのフォルダ配下では「同じフォルダのファイルを開く」「前の本/次の本」が正しく機能するようになる。
/// 許可はセキュリティスコープ付きブックマークとして保存されるため、次回起動後も有効。
///
/// 以前はこの「なぜ許可が必要なのか」という説明が画面上のどこにもなく、
/// ソースコードのコメントとNSOpenPanelのmessageにしか書かれていなかった。
/// パネルを開く前に読めなければ意味がないので、Sectionのfooterに出している。
struct AccessPermissionsSettingsView: View {
    @EnvironmentObject private var folderAccess: FolderAccessStore
    @EnvironmentObject private var preferences: AppPreferences

    var body: some View {
        SettingsPaneContainer {
            Section("Granted Folders") {
                // 並べるのは保存してある許可のすべて(2026-10-04 の監査 ST-3)。以前は解決できて開いたフォルダ(`entries`)だけで、
                // 外したボリューム・確認中・解決できなかった許可は見えず、取り消せなかった。開いていない許可は状態を添える。
                // 描くときにファイルには触らない(名前は作ったときに求めてある。ST-16)。
                if folderAccess.grants.isEmpty {
                    Text("No folders have been granted access yet.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(folderAccess.grants) { grant in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: grant.displayName)
                                    .foregroundStyle(grant.status == .active ? .primary : .secondary)
                                Text(verbatim: grant.path)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .toolTip(grant.path)
                                if let status = statusText(grant.status) {
                                    Text(status)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            Button {
                                folderAccess.remove(grant)
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.plain)
                            .toolTip("Revoke Access to This Folder")
                            .accessibilityLabel(Text("Revoke Access to This Folder"))
                        }
                        .padding(.vertical, 2)
                    }
                }

                Button("Add Folder…") {
                    addFolder()
                }
                // 「なぜ許可が必要なのか」はボタンのホバーで出す。
                // 以前はSectionのfooterに常時表示していたが、環境設定全体で説明文を
                // 画面に出さない方針になったため移した(ユーザーの指示)。
                // 消さずに残したのは、パネルを開く前にこれを読めないと意味がないため
                // (NSOpenPanelのmessageは開いた後にしか見えない)。
                .toolTip("qooViewer can only reach files you opened yourself. Granting a folder lets “Previous Book” and “Next Book” find the other files next to a book you opened directly. Access is remembered after you quit.")
            }
        }
    }

    /// 開いていない許可の状態(開いている許可は何も添えない)。
    private func statusText(_ status: FolderAccessStore.Grant.Status) -> LocalizedStringKey? {
        switch status {
        case .active: nil
        case .notConnected: "The volume isn’t connected. Access returns when you connect it."
        case .resolving: "Checking…"
        case .unresolvable: "The folder can’t be found."
        }
    }

    private func addFolder() {
        let locale = preferences.effectiveLocale
        Task {
            _ = await folderAccess.requestAccess(
                toFolder: nil,
                message: locale.text(
                    "Select a folder to grant qooViewer access to (e.g. your home folder, an external volume, or a drive's root folder)."
                ),
                locale: locale
            )
        }
    }
}

/// 本のウインドウの外の「アクセスを許可…」(本のウインドウでは `BookOpening` の札が待ちを見せる)。裏の解決を待っている間は、少し待ってから
/// 回転表示と「キャンセル」を出す。
struct GrantAccessButton: View {
    let title: LocalizedStringKey
    let folder: URL?
    let message: String
    var onGranted: () -> Void = {}
    @EnvironmentObject private var folderAccess: FolderAccessStore
    @Environment(\.locale) private var locale
    @State private var request: Task<Void, Never>?
    @State private var isShowingPanel = false

    var body: some View {
        if let request, !isShowingPanel {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Button("Cancel") {
                    request.cancel()
                    self.request = nil
                }
            }
            .shownAfterWaitDelay()
        }
        Button(title) {
            guard let folder else { return }
            isShowingPanel = false
            request = Task {
                let isGranted = await folderAccess.requestAccess(
                    toFolder: folder, message: message, locale: locale, willShowPanel: { isShowingPanel = true })
                guard !Task.isCancelled else { return }
                request = nil
                if isGranted { onGranted() }
            }
        }
        .disabled(request != nil)
    }
}
