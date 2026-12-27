import SwiftUI

// コレクションの右クリックの「コレクショングループへ移動」と「名前を変更…」のシート(2026-12-18。
// .claude/plans/duplicate-implementations-audit-2026-12-18.md の B11)。中央の札・左ペインの行・コレクションの中の画面が
// 同じものをそれぞれ書いていたのをまとめた。

/// コレクションの右クリックのメニュー(中央の札と左ペインの行)。
/// 1つを相手にする操作は、複数選んでいる間は**選べないようにする**(ユーザー指摘
/// 2026-09-09)。押せてしまうと、右クリックした1つだけに効くのか選んだ全部に効くのかが
/// 画面から読めない。
struct CollectionMenuItems: View {
    let collection: CollectionRow
    /// 移す・消す相手(右クリックした `collection` を含む)。
    let targets: [CollectionRow]
    let library: LibraryRow
    let state: WelcomeLibraryState
    let allowsEditing: Bool
    let open: () -> Void
    let rename: () -> Void
    let delete: () -> Void

    var body: some View {
        let isSingle = targets.count == 1
        Button("Open", action: open)
            .disabled(!isSingle)
        Divider()
        Button("Add Books…") {
            state.addingBooks = .init(collection, libraryID: library.id)
        }
        // フォルダと同期しているコレクションには手で足せない(CollectionRow.isSynced)。
        .disabled(!isSingle || !allowsEditing || collection.isSynced)
        Divider()
        // 移したものは今見えていないので選択から外す(見えていないものをゴミ箱が消さないための決まり)。
        // 選択の外のタイルを右クリックして移したときは、関係ない選択を残す(2026-10-04 の監査 H-13。以前は
        // 選択を丸ごと捨てていた。ホーム ▸ 別のライブラリへ移動と共通の WelcomeLibraryState.collectionsMovedAway)。
        CollectionMoveMenu(targets: targets, library: library, allowsEditing: allowsEditing) {
            state.collectionsMovedAway($0)
        }
        Divider()
        Button("Rename…", action: rename)
            .disabled(!isSingle || !allowsEditing)
        Button("Delete…", role: .destructive, action: delete)
            .disabled(!allowsEditing)
    }
}

/// 別のコレクショングループへ移す。グループが 1 つなら項目ごと出さない。
///
/// 移す先に同じ名前のコレクションがあるときは**選べないようにし、理由を名前に添える**。押しても何も起きない項目にするより、
/// なぜ選べないかがその場で分かるほうがよい(CollectionStore.canMove)。まとめて動かすときは**1つでも名前が衝突したらその
/// 行き先ごと選べない** ―― 選んだうちのどれが動いてどれが残ったのかが読めない状態を作らないため(CollectionStore.move(_:to:))。
///
/// 編集できないとき(シークレットウインドウなど)は淡色の項目にする。`.contextMenu` の中の `Menu` には `.disabled` が効かない
/// ので、押せない `Button` で描く(DisabledSubmenu の型コメント)。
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
                DisabledSubmenu(title: locale.text("Move to Collection Group"))
            }
        } else if !others.isEmpty {
            Menu("Move to Collection Group") {
                ForEach(others, id: \.id) { target in
                    let canMove = targets.allSatisfy { collectionStore.canMove($0, to: target) }
                    Button {
                        guard collectionStore.move(targets, to: target) else { return }
                        onMoved(Set(targets.map(\.id)))
                    } label: {
                        CollectionMoveTargetLabel(name: target.displayName(language: locale), canMove: canMove)
                    }
                    .disabled(!canMove)
                }
            }
        }
    }
}

/// 移す先の名前。同じ名前のコレクションがあって選べないときは、理由を添える(右クリックと「ホーム」メニュー)。
struct CollectionMoveTargetLabel: View {
    let name: String
    let canMove: Bool

    var body: some View {
        if canMove { Text(verbatim: name) } else { Text("\(name) (name already used)") }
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
