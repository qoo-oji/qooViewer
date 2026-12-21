import Foundation
import Testing

@testable import qooViewer

/// qooViewer に残る StackNest の文言(原文は英語、日本語の訳がカタログにあること)。参照ファイル・通信・書き戻しの知らせの
/// 文言は StackNestViewerKit の既定の英日の文言を使う(StackNestText。部品の試験が全件の英日を押さえ、qooViewer の言語と
/// アプリの名前で出すことは StackNestSessionsTests が押さえる)。
struct StackNestStringsTests {
    private let japanese = Locale(identifier: "ja")
    private let english = Locale(identifier: "en")

    @Test("渡した本の文言は渡したアプリの名前を差し込み、日本語の訳がある(2026-12-21。名前は文の外から)")
    func handedOverTextsAreTranslated() {
        #expect(english.text("(%@) %@", "StackNest", "Title") == "(StackNest) Title")
        #expect(japanese.text("(%@) %@", "StackNest", "Title") == "(StackNest) Title")
        #expect(english.text("“%@” came from %@. Open it again from %@.", "Title", "StackNest", "StackNest")
            == "“Title” came from StackNest. Open it again from StackNest.")
        #expect(japanese.text("“%@” came from %@. Open it again from %@.", "Title", "StackNest", "StackNest")
            == "「Title」は StackNest から受け取った本です。StackNest から開き直してください。")
        #expect(japanese.text("Nothing is saved for books from %@.", "StackNest") == "StackNest の本については何も保存しません。")
        #expect(japanese.text("Books from %@ leave no history or saved data.", "StackNest") == "StackNest の本は、履歴と保存データを残しません。")
        #expect(japanese.text("Open “%@” from the app that handed it over.", "Title") == "“Title”は渡したアプリから開いてください。")
    }
}
