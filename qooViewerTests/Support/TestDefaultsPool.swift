import Foundation
import Synchronization

@testable import qooViewer
import Testing

/// テストが使う使い捨ての UserDefaults の領域(suite)を、**決まった少数の名前で使い回す**置き場(2026-09-22)。
///
/// ■ なぜ使い回すのか
/// 以前はテストのたびに `qooViewerTests.<label>.<UUID>` という新しい名前の領域を作り、最後に
/// `removePersistentDomain` で中身を消していた。ところが**設定ファイル自体はコンテナの Preferences フォルダに残る**
/// (cfprefsd が空のファイルを書き戻す。Web 上の複数の実測と一致)ので、Debug 版のコンテナには約 4 万個たまっていた。
/// 使い回せばファイルは増えない。
///
/// ■ 同時に借りる数の上限(2026-09-23)
/// 2026-09-21 夜と 09-23 朝に、テストの後で macOS の cfprefsd がすべてのアプリの設定の読み書きを断る状態になり、
/// Release 版が空の設定で起動した(再起動で直った)。09-22 の時点では「残ったファイルの数が引き金」と見ていたが、
/// それは裏付けの無い推測で、この置き場を入れた後に再発した。再起動後に測った事実(docs/02「テストと cfprefsd」):
/// - ユーザーごとの cfprefsd は開けるファイルが 512 まで(`/System/Library/LaunchAgents/com.apple.cfprefsd.xpc.agent.plist`)
/// - Swift Testing は既定で並行数に上限が無く、開始 2 秒で 127 のテストが走り出し、借りたまま返さない領域が約 490 に
///   なった。そのとき cfprefsd は Debug 版の設定フォルダを約 485 個開いていた(テストホストを止めると 9 に戻る)
/// - 上限に当たると「Too many open files」で読み書きが断られ、再起動まで戻らなかった(09-23 朝)
/// 領域 1 つにつき cfprefsd がフォルダを 1 つ開く仕組み自体は、公開資料では確かめられていない(数が一致するという実測だけ)。
/// そこで並行数をスキームの `SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH`(= 8。実測で開くのは最大 39)で絞り、
/// ここでも使われている領域の数を `maximumLeases` で止める。この変数は Swift Testing の「実験的」な設定なので、
/// 将来黙って効かなくなったとき、Mac 全体の設定を壊す前に**そのテストを失敗させて**知らせるための安全装置。
/// 上限を越えた分は新しい領域を作らず、共用の 1 つ(`overflowName`)を渡す ―― cfprefsd が開く数は増えず、
/// テストは失敗として記録されるので、中身が他のテストと混ざっても判定を誤らない。
/// テストホストを止める形(`precondition`)は、クラッシュ記録と「予期しない理由で終了」のダイアログが出るので
/// やめた(2026-09-23 ユーザー指示)。
/// 空くまで待たせないのは、`checkout()` が同期関数で、メインアクターのテストがそこで止まると抜けられないため。
///
/// ■ 使い方
/// `checkout()` で空の領域を 1 つ借り、終わったら `release()` で返す。返すときに中身を消す。同時に使われている数
/// ぶんの名前しか作らないので、ファイルの数はそれ以上に増えない。
/// 借りるときにも中身を消す(前の実行が落ちて返されなかった領域を、次の実行が使い回しても前の値が残らないように)。
///
/// ■ 番号が空くのは、渡した設定が解放されたとき(2027-01-01)
/// 借りたテストが終わっても、そのテストのストアや画面がしばらく残り、設定へ遅れて書くことがある(表紙の下ごしらえの「移行済み」の印など。
/// 全テスト 1 回で、別のテストが借りている領域へ 133 件書いていた ―― `ShelfCoverSeparationTests` がまれに落ちる形)。書く部品は必ず
/// 設定の実体を持っているので、実体が生きている間は番号を貸さなければ、どの部品が遅れて書いても別のテストには届かない。
nonisolated enum TestDefaultsPool {
    /// 番号ごとの、最後に渡した設定。解放されていれば、その番号は空いている(型コメント「番号が空くのは」)。
    private struct Issued { weak var store: UserDefaults? }
    private static let issued = Mutex<[Int: Issued]>([:])

    /// 同時に使われる領域の数の上限。全テスト(並行 8)で使うのは約 50(実測 2027-01-01。画面のテストの後片付けが遅れる分を含む)で、
    /// 82 まで使わせても cfprefsd が開いたファイルは最大 36 だった。cfprefsd の 512 より十分少なく、並行数の設定が効かなくなれば
    /// (約 490)必ず届く値にしてある(型コメント「同時に借りる数の上限」)。
    static let maximumLeases = 128

    static func name(ofSlot slot: Int) -> String { "qooViewerTests.pool.\(slot)" }

    /// 上限を越えたときに渡す共用の領域(型コメント「同時に借りる数の上限」)。
    static let overflowName = "qooViewerTests.pool.overflow"

    /// 空の領域を 1 つ借りる。返すのは `Lease.release()` か、`Lease` が解放されたとき。
    static func checkout() -> Lease {
        let lent = issued.withLock { issued -> (name: String, settings: SavedSettings)? in
            var slot = 0
            while issued[slot]?.store != nil { slot += 1 }
            // 上限を越えたら新しい領域を作らない: 作り続ければ cfprefsd の上限まで開かせ、Mac 全体の設定の
            // 読み書きが再起動まで止まる。
            guard slot < maximumLeases else { return nil }
            let name = name(ofSlot: slot)
            let settings = SavedSettings(suiteName: name)
            issued[slot] = Issued(store: settings.store)
            return (name, settings)
        }
        guard let lent else {
            let message: String =
                "UserDefaults の領域を同時に \(maximumLeases) 個より多く借りようとした。テストの並行数の上限"
                    + "(スキームの SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH)が効いていないか、テストの後で解放されないストア・画面が増えた可能性がある。"
                    + "新しい領域を作り続けると cfprefsd が上限に達し、すべてのアプリの設定が読み書きできなくなる"
                    + "(TestDefaultsPool 参照)。このテストには共用の領域を渡した"
            Issue.record(Comment(rawValue: message))
            return Lease(name: overflowName, defaults: SavedSettings(suiteName: overflowName))
        }
        lent.settings.removeAll(keeping: [])
        return Lease(name: lent.name, defaults: lent.settings)
    }

    /// 借りた領域 1 つ。自分が設定を持っている間は番号が空かないので、何度返しても、よその領域を消すことは無い。
    final class Lease: @unchecked Sendable {
        let name: String
        let defaults: SavedSettings

        fileprivate init(name: String, defaults: SavedSettings) {
            self.name = name
            self.defaults = defaults
        }

        /// 中身を消して返す(番号が空くのは、設定を持つ部品がすべて解放されたとき)。
        func release() {
            // 共用の領域は他のテストがまだ使っているので消さない(どのテストも失敗として記録済み)。
            guard name != TestDefaultsPool.overflowName else { return }
            defaults.removeAll(keeping: [])
        }

        deinit { release() }
    }
}
