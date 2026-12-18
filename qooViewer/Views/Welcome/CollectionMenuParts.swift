import SwiftUI

// コレクションの右クリックの「コレクショングループへ移動」と「名前を変更…」のシート(2026-12-18。
// docs/plans/duplicate-implementations-audit-2026-12-18.md の B11)。中央の札・左ペインの行・コレクションの中の画面が
// 同じものをそれぞれ書いていたのをまとめた。

/// 別のコレクショングループへ移す。グループが 1 つなら項目ごと出さない。
///
/// 移す先に同じ名前のコレクションがあるときは**選べないようにし、理由を名前に添える**。押しても何も起きない項目にするより、
/// なぜ選べないかがその場で分かるほうがよい(CollectionStore.canMove)。まとめて動かすときは**1つでも名前が衝突したらその
/// 行き先ごと選べない** ―― 選んだうちのどれが動いてどれが残ったのかが読めない状態を作らないため(CollectionStore.move(_:to:))。
///
/// 編集できないとき(シークレットウインドウなど)は淡色の項目にする。`.contextMenu` の中の `Menu` には `.disabled` が効かない
/// ので、押せない `Button` で描く(FileBrowserDisabledSubmenu の型コメント)。
struct CollectionMoveMenu: View {
    let targets: [CollectionRow]
    let library: LibraryRow
    let allowsEditing: Bool
    /// 移した後(移したものは今見えていないので選択から外し、開いていたなら一覧へ戻る。WelcomeLibraryState.collectionsMovedAway)。
    let onMoved: (Set<UUID>) -> Void

    @EnvironmentObject private var collectionStore: CollectionStore
    @Environment(\.locale) private var locale

    var body: some View {
        let others = collectionStore.libraries.filter { $0.id != library.id }
        if !allowsEditing {
            if !others.isEmpty {
                FileBrowserDisabledSubmenu(title: String(localized: "Move to Collection Group", language: locale))
            }
        } else if !others.isEmpty {
            Menu("Move to Collection Group") {
                ForEach(others, id: \.id) { target in
                    let canMove = targets.allSatisfy { collectionStore.canMove($0, to: target) }
                    Button {
                        guard collectionStore.move(targets, to: target) else { return }
                        onMoved(Set(targets.map(\.id)))
                    } label: {
                        if canMove {
                            Text(target.displayName(language: locale))
                        } else {
                            Text("\(target.displayName(language: locale)) (name already used)")
                        }
                    }
                    .disabled(!canMove)
                }
            }
        }
    }
}

/// コレクションの名前を変えるシートの中身。
struct CollectionRenameSheet: View {
    let collection: CollectionRow
    let library: LibraryRow

    @EnvironmentObject private var collectionStore: CollectionStore

    var body: some View {
        CollectionNameSheet(
            kind: .renameCollection,
            initialName: collection.name,
            isDuplicate: { name in
                collectionStore.hasCollectionNamed(name, in: library, excluding: collection)
            },
            onCommit: { name, _ in collectionStore.rename(collection, to: name) }
        )
    }
}

extension View {
    /// 名前を変えるシート。相手を解決できる間だけ出す(監査 H-3。以前は id の有無だけで出し、別のウインドウが消した・選択に
    /// 残った消えた棚だと、中身の無いシートが出た)。このグループにあるものだけを相手にし、解決できなくなったら id も捨てる。
    func collectionRenameSheet(
        renamingID: Binding<UUID?>, in library: LibraryRow, collectionStore: CollectionStore
    ) -> some View {
        let renaming: CollectionRow? = renamingID.wrappedValue
            .flatMap { collectionStore.collection(withID: $0) }
            .flatMap { $0.libraryID == library.id ? $0 : nil }
        return self
            .sheet(
                isPresented: Binding(
                    get: { renaming != nil },
                    set: { if !$0 { renamingID.wrappedValue = nil } }
                )
            ) {
                if let renaming {
                    CollectionRenameSheet(collection: renaming, library: library)
                }
            }
            .onChange(of: renamingID.wrappedValue != nil && renaming == nil) { _, isStale in
                if isStale { renamingID.wrappedValue = nil }
            }
    }
}
