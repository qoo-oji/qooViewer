import Foundation
import SwiftData

/// 保存先の部品 (a) SwiftData(2026-12-07、保存データの読み書きの共通化の段 1 ―― 仕様 docs/plans/db-access-spec-2026-12-07.md の M5(a)・R10・R11・V3)。
///
/// 窓口(`BookmarkStore`・`LayoutStore`・`BookMetadataStore`・`CollectionStore`・`FileRecordStore`、段 2 から読書位置の窓口も)は、全件の読み出しと
/// 保存をこの部品だけに頼む。以前は各ストアが同じ 1 行(`(try? modelContext.fetch(FetchDescriptor<T>())) ?? []`)を約 20 か所で書き、保存は
/// `try?` で黙って捨てる所と、失敗を残す所(`LayoutStore`・`BookMetadataStore` だけ。それも `NSLog` する所としない所があった)が混ざっていた(表 D の D-28)。
///
/// - **全件を読んでから Swift の側で選ぶ**(`#Predicate` で絞らない ―― R10。`#Predicate` が 0 件を返すことがあった経緯は docs/06 の規約 3)。
/// - **保存の失敗は `lastSaveErrorMessage` に残して `NSLog` し、画面には出さない**(R11、docs/06 の規約 7)。行はメモリの上で変わったままで、次の保存で
///   書かれる。失敗しても、呼び出し側は今までどおり知らせを出し、控えを直す(失敗で振る舞いを変えるのは、結果で済み印を決める表紙の分離の移行だけ)。
/// - `ModelContext` は作らず、渡された 1 つを持つだけ(CLAUDE.md: コンテキストを分けると、別のコンテキストの行への変更が黙って効かない)。
///   `lastSaveErrorMessage` は窓口ごと(部品を窓口ごとに 1 つ持つ)。コンテキストは共有なので、ある窓口の保存が失敗した後に別の窓口の保存が
///   通ると、前の窓口の変更もそこで書かれる(前の窓口の文は次にその窓口が保存するまで残る ―― 今の `LayoutStore`・`BookMetadataStore` と同じ)。
/// - `insert`・`delete` は窓口が今までどおり `context` に頼む(行の出し入れの層は作らない ―― 仕様 §4 の「作らないもの」)。
final class SwiftDataStorage {
    let context: ModelContext
    /// 失敗の文に入れる持ち主の名前(`"LayoutStore"` など)。文は「qooViewer: <持ち主>.<操作> failed: <エラー>」(段 1 の前の LayoutStore・
    /// BookMetadataStore の文とは語順が少し違う。文を読むのは `lastSaveErrorMessage == nil` の判定だけ ―― MetadataDraftStore)。
    private let ownerName: String

    /// 直近の保存が失敗したときの文(成功で nil に戻る)。画面には出さない ―― Console.app で「qooViewer」を検索すると同じ文が見つかる。
    private(set) var lastSaveErrorMessage: String?
    /// 今この部品が保存している最中か(保存の知らせ `ModelContext.didSave` は保存の中で同期に届く ―― 窓口が「自分の保存」を見分けて写しを捨てないため。
    /// 2026-12-08、段 3)。
    private(set) var isSaving = false
    /// 保存した回数(**テストのための口**。まとめて扱う経路が保存 1 回で済んでいるか・途中で譲るたびに保存しているかを数える。2026-12-08、段 2)。
    private(set) var saveCount = 0

    init(context: ModelContext, ownerName: String) {
        self.context = context
        self.ownerName = ownerName
    }

    // MARK: - 読む

    /// その型の行を全部(絞らない ―― R10)。**読めなければ nil**: 「行が 1 つも無い」と区別したい所(参照の無いファイルの掃除・一度きりの移行)が使う
    /// (失敗を空に潰すと、掃除が全部を消し、移行が済んだことになる ―― 2026-09-09・09-13 の監査)。
    func fetchAll<T: PersistentModel>(_ type: T.Type) -> [T]? {
        try? context.fetch(FetchDescriptor<T>())
    }

    /// その型の行を全部。読めなければ空(写しを作る所。今までの `(try? …) ?? []` と同じ)。
    func all<T: PersistentModel>(_ type: T.Type) -> [T] {
        fetchAll(type) ?? []
    }

    // MARK: - 保存する

    /// 保存する。失敗は残して `NSLog` する(R11)。
    /// - Parameter operation: 文に入れる「何の保存か」(例: `"applyBookRelocation()"`・`"save() for bookID=…"` ―― 文は「qooViewer: LayoutStore.save() for bookID=… failed: …」になる)。
    /// - Returns: 保存できたか(失敗で振る舞いを変える所だけが見る)。
    @discardableResult
    func save(_ operation: @autoclosure () -> String) -> Bool {
        saveAfter(operation()) {}
    }

    /// 変更(投げうる一括削除など)をしてから保存する。変更か保存のどちらかが投げたら、それを残して `NSLog` する(R11)。変更が投げたら保存はしない
    /// (一括削除の 1 つ目が失敗したら残りも消さない ―― 今の `LayoutStore.deleteAllLayoutData` の形)。
    @discardableResult
    func saveAfter(_ operation: @autoclosure () -> String, _ changes: () throws -> Void) -> Bool {
        saveCount += 1
        do {
            try changes()
            isSaving = true
            defer { isSaving = false }
            try context.save()
            lastSaveErrorMessage = nil
            return true
        } catch {
            let message = "qooViewer: \(ownerName).\(operation()) failed: \(error)"
            lastSaveErrorMessage = message
            #if DEBUG
            print(message)
            #endif
            NSLog("%@", message)
            return false
        }
    }
}
