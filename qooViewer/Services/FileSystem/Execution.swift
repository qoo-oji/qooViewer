import Foundation

/// 待っている人がいるか(`FileSystem.run`・`submit` の急ぎ具合)。機能は GCD の型を持たず、意味だけを選ぶ。
nonisolated enum Urgency: Sendable {
    /// 利用者の操作に直結していて、結果を待っている(一覧を出す・ファイルを運ぶ・本を開く)。
    case userIsWaiting
    /// 誰にも待たれていない裏の仕事(先に作っておく絵・片付け・一度きりの移し替えの後の削除)。
    case soon

    /// 借りるスレッドの優先度(以前の `FileIO` の `.userInitiated`・`.utility` ―― 2026-12-17 の grep で使っていたのはこの 2 つだけ)。
    var qos: DispatchQoS {
        switch self {
        case .userIsWaiting: .userInitiated
        case .soon: .utility
        }
    }
}

/// 閉包が何に触るか(`FileSystem.run` の実行先を決める)。
nonisolated enum Reach: Sendable {
    /// どのボリュームにも触りうる(応答しない共有で止まりうる)。投入ごとに新しい直列の実行先で走らせる。
    case anyVolume
    /// アプリのコンテナの中だけに触り、互いの終わりを待たない。決まった 4 本の実行先で走らせる(`FileSystem.containerLanes`)。
    case appContainerOnly
}
