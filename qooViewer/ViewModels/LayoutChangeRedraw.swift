import Combine
import Foundation

/// レイアウトの DB が変わったら、持っているビューを描き直す(`@StateObject` で持つだけでよい)。
///
/// 表紙の切り出し位置は本ごとの上書き(BookLayoutSettings)から読んでいるが、LayoutStoreは
/// その変更で`objectWillChange`を出さない ―― レイアウトの読み取りは頻繁なので、published を
/// 「レイアウト情報を持つ本の集合が変わったとき」だけに絞ってある(LayoutStore.
/// refreshLayoutBookID のコメント)。そのため、知らせを自分で拾って body を組み直す必要がある。
/// 拾わないと、メタデータ編集で位置を変えても**次に何かをクリックするまで絵が変わらない**
/// (ユーザー指摘 2026-09-09)。
@MainActor
final class LayoutChangeRedraw: ObservableObject {
    private var subscription: AnyCancellable?

    init() {
        subscription = NotificationCenter.default.onMain(.layoutDataDidChange) { [weak self] _ in self?.objectWillChange.send() }
    }
}
