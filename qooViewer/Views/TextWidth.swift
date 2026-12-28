import AppKit
import SwiftUI

extension StringProtocol {
    /// 1 行で描いたときの幅(NSString の実測)。
    func width(in font: NSFont) -> CGFloat {
        (String(self) as NSString).size(withAttributes: [.font: font]).width
    }
}

extension Sequence where Element: StringProtocol {
    /// いちばん長いものの幅。1 つも無ければ 0。
    func widest(in font: NSFont) -> CGFloat {
        lazy.map { $0.width(in: font) }.max() ?? 0
    }
}

extension BinaryFloatingPoint {
    /// この大きさの文字 1 行の高さの概算(一覧の見えている行数を見積もるため)。
    var estimatedLineHeight: Self { (self * 13 / 10).rounded(.up) }

    /// 割合(1 = 100%)の表示。「%」は文字列の側で付ける(`Text("\(値)%")` の形だと、補間の直後の「%」が書式指定と衝突して
    /// String Catalog の鍵が素直に引けない)。
    var percentText: String { "\(Int((self * 100).rounded()))%" }
}

/// 1 行に収め、入らなければ省く文字(既定は中ほど ―― パスは先頭も末尾も見分けるのに要る)。指すと全体を出す。
struct TruncatedText: View {
    let text: String
    let mode: Text.TruncationMode

    init(_ text: String, _ mode: Text.TruncationMode = .middle) {
        self.text = text
        self.mode = mode
    }

    var body: some View {
        Text(verbatim: text).lineLimit(1).truncationMode(mode).toolTip(text)
    }
}
