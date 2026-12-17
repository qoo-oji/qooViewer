import Foundation

/// **ファイルへ同期に触ってよいことを示す取っ手**(ファイルシステムの窓口。`FileSystem` の型コメント)。
///
/// 作れるのは `FileSystem.run`・`submit`・`onCurrentThread` だけで、閉包へ借用で渡す。`~Copyable` なので閉包の外へ持ち出せず、
/// 写す・逃がす閉包で捕まえるとコンパイルが通らない ―― ファイルへ同期に触る口をこの型のメソッドにすれば、メインの上から
/// 触る呼び出しはコンパイラが止める(要求 Q41)。
nonisolated struct FileAccess: ~Copyable {
    init(_ grant: FileSystem.Grant) {}
}
