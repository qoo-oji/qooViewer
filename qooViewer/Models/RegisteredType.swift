import UniformTypeIdentifiers

nonisolated extension UTType {
    /// 拡張子に登録されている種類。無ければ nil。
    ///
    /// `UTType(filenameExtension:)` は知らない拡張子にも `dyn.…` という**動的な型を作って返し、nil にはならない**ので、
    /// 「解決できたか」では登録の有無を判定できない。
    static func registered(forExtension ext: String) -> UTType? {
        UTType(filenameExtension: ext).flatMap { $0.isDynamic ? nil : $0 }
    }
}
