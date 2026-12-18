import Foundation

/// 本を開いていないウインドウ・タブのタイトル(2026-09-14、ユーザー要望)。
///
/// 以前は本を開いていなければ一律「qooViewer」で、「ファイルブラウザで開く」で新規タブを何枚も開くと、どれがどのフォルダか
/// 見分けが付かなかった。いま画面の上の段に出ている名前をそのままタイトルにする(新しく見せる情報は増やさない):
///
/// | 表示 | タイトル |
/// |---|---|
/// | ファイルブラウザ | いまのフォルダの名前(Finder と同じ)。コンピュータなら「コンピュータ」、起動ディスクの `/` はボリューム名 |
/// | 本棚(コレクションの一覧) | ライブラリの名前 |
/// | コレクションの中 | コレクションの名前 |
///
/// シークレットの印は呼び出し側(ContentView.windowTitle)が付ける。
nonisolated enum WindowTitle {
    /// 起動ディスクの名前。窓口がメインの外で読んで持つ表示名(`VolumeInfo.name`。ファイルブラウザの上の段と同じ出どころ ―― 以前は
    /// 初めて使うときにメインで問い合わせていた。計画の表 2 の 4)。読む前は "/"。
    static var startupVolumeName: String {
        FileSystem.volumes().all.first { $0.rootPath == "/" }?.name ?? "/"
    }

    /// ファイルブラウザのいまのフォルダの名前。名前はパスの綴りのまま(パスバーと同じ。`FileManager.displayName(atPath:)` は
    /// ファイルシステムに問い合わせ、ネットワークで止まりうるので使わない)。
    static func folderName(_ folder: URL?, computerTitle: String, startupVolumeName: String = startupVolumeName) -> String {
        guard let folder else { return computerTitle }
        return folder.path == "/" ? startupVolumeName : folder.lastPathComponent
    }

    /// ファイルブラウザのいまの場所の名前(FileBrowserLocation)。
    static func locationName(
        _ location: FileBrowserLocation, computerTitle: String, startupVolumeName: String = startupVolumeName
    ) -> String {
        folderName(location.folder, computerTitle: computerTitle, startupVolumeName: startupVolumeName)
    }

    /// 本を開いていないウインドウのタイトル。名前が引けない(ライブラリがまだ無い一瞬など)ときはアプリ名。
    static func welcome(
        mode: WelcomeMode, folderName: String, libraryName: String?, collectionName: String?,
        smartLibraryName: String? = nil
    ) -> String {
        switch mode {
        case .browser:
            return folderName
        case .smart:
            return smartLibraryName ?? String(localized: "Smart Library", language: AppLanguage.currentLocale)
        case .shelf:
            let name = collectionName ?? libraryName
            guard let name, !name.isEmpty else { return appName }
            return name
        case .classic:
            return appName
        }
    }

    static let appName = "qooViewer"
}
