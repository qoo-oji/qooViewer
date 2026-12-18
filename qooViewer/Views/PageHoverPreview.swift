import SwiftUI

/// カーソルを乗せてから環境設定の遅延(AppPreferences.thumbnailHoverPreviewDelay)の後にだけ吹き出しを出す(2026-12-18。
/// docs/plans/duplicate-implementations-audit-2026-12-18.md の B7)。ページ一覧・サイドパネルのページ・「ブックマーク・
/// レイアウトの編集」のページ行・カバーを選ぶ画面の行・書き出しのカバー列が、同じ「待つ Task を持ち、離れたら取り消して閉じる」
/// をそれぞれ書いていたのをまとめた。
///
/// ホバーした瞬間に出さないのは、一覧を縦に通り抜けるだけの動きで次々吹き出しが開くのと、ドラッグで並べ替える掴み始めを
/// 吹き出しが妨げる(ブックマークの編集のページ行。ユーザー報告)のを避けるため。指を置いてすぐ動かすドラッグでは、遅延の間に
/// カーソルが離れて取り消され、吹き出しは出ない。
@MainActor
@Observable
final class DelayedHover {
    var isPresented = false
    @ObservationIgnored private var task: Task<Void, Never>?

    /// - Parameters:
    ///   - hovering: カーソルが乗っているか(出してよい条件もここへ畳む)。false なら待ちを取り消して閉じる。
    ///   - canPresent: 待ち終えた時点でまだ出してよいか(書き出しのカバー列: 選ぶ画面を開いていない)。
    func update(hovering: Bool, delayNanoseconds: UInt64, canPresent: @escaping @MainActor () -> Bool = { true }) {
        task?.cancel()
        guard hovering else {
            task = nil
            isPresented = false
            return
        }
        task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delayNanoseconds)
            guard !Task.isCancelled, canPresent() else { return }
            self?.isPresented = true
        }
    }

    func dismiss() {
        task?.cancel()
        task = nil
        isPresented = false
    }
}

/// 拡大プレビューの絵と、それを読んだ解像度。一度読めば同じセルを何度ホバーしても読み直さないよう、セルが `@State` に持つ
/// (素早くホバーを出し入れしたときのちらつき防止)。環境設定「プレビューの大きさ」を上げると読む解像度
/// (AppPreferences.thumbnailHoverPreviewPixelSize)も上がるので、違えば読み直す。
struct PagePreviewImage {
    private(set) var image: CGImage?
    private var pixelSize: CGFloat = 0

    func needsLoad(at pixelSize: CGFloat) -> Bool {
        image == nil || self.pixelSize != pixelSize
    }

    mutating func store(_ image: CGImage, pixelSize: CGFloat) {
        self.image = image
        self.pixelSize = pixelSize
    }

    mutating func reset() {
        image = nil
        pixelSize = 0
    }
}

/// サムネイルをホバーしたときの吹き出しの中身。拡大した絵と、ファイル名(書庫の中のフォルダ・入れ子の書庫の中の画像は、本の
/// 直下からの相対パスを一段弱い見た目で上に添える ―― 章ごとに 001.jpg から振り直されている本で、どの章のページか分かるように)。
/// 吹き出しは表示のたびに中身を作り直すので、表示されるたびに `load` が走る(読むかどうかは呼び出し側の PagePreviewImage が決める)。
struct PageHoverPreviewContent: View {
    let image: CGImage?
    let sideLength: CGFloat
    let folderPath: String?
    let fileName: String
    let fullPath: String
    let load: @MainActor () async -> Void

    var body: some View {
        VStack(spacing: 8) {
            Group {
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                } else {
                    ProgressView()
                }
            }
            .frame(width: sideLength, height: sideLength)

            VStack(spacing: 2) {
                if let folderPath {
                    Text(folderPath)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Text(fileName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: sideLength)
            // 2 行に収まらない名前の全体(2026-10-12)。
            .help(fullPath)
        }
        .padding(12)
        .task { await load() }
    }
}
