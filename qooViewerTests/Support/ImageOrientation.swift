import Foundation
import ImageIO
@testable import qooViewer

extension OrientationBaking {
    /// 書き出した画像のバイト列に残っている向きの指定(1〜8)。画像として読めなければ 1。
    static func orientation(of data: Data) -> Int {
        CGImageSourceCreateWithData(data as CFData, nil).map { orientation(of: $0) } ?? 1
    }
}
