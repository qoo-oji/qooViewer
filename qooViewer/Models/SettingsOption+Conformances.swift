import SwiftUI

/// 既存の設定用enumを `SettingsOption` に適合させる。
///
/// 環境設定以外(「毎回確認」のシート)にも長い名前で出る列挙型だけが、`titleKey` と別に `shortTitleKey` を持つ。
/// enum本体のファイルを触らずにここへ集約しているのは、
/// 「表示文言の設計」を1ファイルで見渡して調整できるようにするため。

// MARK: - 開く

extension ReopenBehavior: SettingsOption {
    var titleKey: LocalizedStringKey {
        switch self {
        case .resume: return "Last Page"
        case .alwaysFromStart: return "Always First Page"
        case .fromStartIfFinishedLastTime: return "First Page if Finished"
        case .ask: return "Ask Each Time"
        }
    }
}

extension FinderOpenBehavior: SettingsOption {
    var titleKey: LocalizedStringKey {
        switch self {
        case .replaceCurrentBook: return "Replace Current Book"
        case .newTab: return "New Tab"
        case .newWindow: return "New Window"
        }
    }
}

extension SpreadBookmarkTargetBehavior: SettingsOption {
    var titleKey: LocalizedStringKey {
        switch self {
        case .defaultSide: return "Default Side"
        case .askEachTime: return "Ask Each Time"
        }
    }
}

extension DefaultReadingDirection: SettingsOption {
    var titleKey: LocalizedStringKey {
        switch self {
        case .followLanguage: return "Match Display Language"
        case .rightToLeft: return "Right-to-Left"
        case .leftToRight: return "Left-to-Right"
        }
    }
}

extension DisplayMode: SettingsOption {
    var titleKey: LocalizedStringKey {
        switch self {
        case .spread: return "Spread"
        case .single: return "Single Page"
        }
    }
}

// MARK: - 一般

extension AppLanguage: SettingsOption {}
extension AppAppearance: SettingsOption {}

extension AppearanceProfile: SettingsOption {
    var id: String { rawValue }
    var titleKey: LocalizedStringKey {
        switch self {
        case .normal: return "Normal Windows"
        case .privateWindow: return "Private Windows"
        }
    }
}

extension SidePanelPosition: SettingsOption {
    var titleKey: LocalizedStringKey {
        switch self {
        case .left: return "Left Side"
        case .right: return "Right Side"
        }
    }
}

extension SidePanelSortOrder: SettingsOption {
    var titleKey: LocalizedStringKey {
        switch self {
        case .foldersFirst: return "Folders First"
        case .mixedByName: return "Mixed by Name"
        }
    }
}

// MARK: - 描画

extension InterpolationQuality: SettingsOption {
    var titleKey: LocalizedStringKey {
        switch self {
        case .high: return "High"
        case .defaultQuality: return "Standard"
        }
    }
}

extension BackgroundColorOption: SettingsOption {}
extension ScalingMode: SettingsOption {}

// MARK: - 閲覧

extension FirstPageBehavior: SettingsOption {
    var shortTitleKey: LocalizedStringKey {
        switch self {
        case .previousBookLastPage: return "Previous Book (Last Page)"
        default: return titleKey
        }
    }
}

extension LastPageBehavior: SettingsOption {
    var shortTitleKey: LocalizedStringKey {
        switch self {
        case .nextBookFirstPage: return "Next Book (First Page)"
        default: return titleKey
        }
    }
}

extension WheelScrollBehavior: SettingsOption {}

// MARK: - 外観

extension ThumbnailCaptionStyle: SettingsOption {}
extension PageBorderColorOption: SettingsOption {}
extension FilmstripCaptionStyle: SettingsOption {}
extension CollectionCoverCaptionStyle: SettingsOption {}
extension CollectionTileBadgeSize: SettingsOption {}

// MARK: - レイアウト

extension MissingLayoutAutoLayout: SettingsOption {
    /// 「1ページ目を単ページとして」「1ページ目を見開きとして」まで書くと閉じた状態で
    /// 省略されるため、**何がその1ページ目になるか**だけを名前にしてある
    /// (行のラベルが「レイアウトの無い本を開いたとき」なので、これで意味が通る)。
    var titleKey: LocalizedStringKey {
        switch self {
        case .none: return "Do Nothing"
        case .firstPageSingle: return "First Page as Single"
        case .firstPageSpread: return "First Page as Spread"
        }
    }
}

extension BookExportDestinationMode: SettingsOption {
    var titleKey: LocalizedStringKey {
        switch self {
        case .askEachTime: return "Ask Each Time"
        case .fixedFolder: return "Set a Destination Folder"
        }
    }
}

extension BookExportCleanup: SettingsOption {
    var titleKey: LocalizedStringKey {
        switch self {
        case .keep: return "Do Nothing"
        case .delete: return "Delete"
        }
    }
}

extension BookExportCompletionBehavior: SettingsOption {
    /// `LastPageBehavior`の同じ選択肢と同じ短い名前を使う(片方だけ別の言い回しにしない)。
    var shortTitleKey: LocalizedStringKey {
        switch self {
        case .nextBookFirstPage: return "Next Book (First Page)"
        default: return titleKey
        }
    }
}
