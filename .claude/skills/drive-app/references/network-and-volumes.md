# ネットワークの共有と使い捨てボリューム

## テスト用の使い捨てボリューム
`scripts/test/test-volumes.sh attach` / `detach`(`/Volumes/qooViewerTest-{apfs,exfat,fat32,tiny,unmount}`)。スキームの Test の前後で自動で走る。
- xcodebuild を途中で止めると残るので、`detach` で片付ける。止めるときの `pkill -f` は Debug のテストホストだけに当てる(Release 版を落とさない)。
- この 5 本に手で物を置かない。実機の検証には、自分で作ったボリュームを使う([file-browser.md](file-browser.md)「用意と後始末」)。

## SMB へ書く操作
使い捨てボリュームと、サンドボックスの無い CLI では再現しない(隠しの印、更新日が「今」に戻る、`F_FULLFSYNC` が断られる)。**置く手順を変えたら実機の共有で確かめる。**
どの共有のどこを使ってよいかを先に利用者へ尋ねる。合成名のファイルだけを、共有の中に作った確認用のフォルダへ、コピー・移動・置き換え・名前の変更・圧縮・展開・書き出しで置き、中身・作成日と更新日・
隠しの印(`ls -lO`)・残った仮の名前を、元と比べる。終わったら、自分が作ったフォルダだけを消す。

## 応答しないボリューム
テストでは `StallTesting`。OS の実際の止まり方を見るときだけ、次で作る。
```bash
python3 scripts/dev/webdav-server.py <公開するフォルダ> 18089 &
/sbin/mount_webdav -S http://127.0.0.1:18089/ <マウント先>   # アプリに触らせるなら、コンテナの tmp/ の中
kill -STOP <サーバのpid>    # まだ取得していないパスへの stat が 40〜90 秒止まる
kill -CONT <サーバのpid>    # 解放。終わったら umount <マウント先>
```
- 一度応答したパスは、次に止めてもすぐ返る。比べるビルドごとに新しい名前を使う。属性も数十秒は覚えているので、止めてから 40 秒待って起動する。
- `sample <pid> 2` の `stat` / `getattrlist` を含むスタックを数え、キュー名でどこが握っているかを見る(`com.apple.root.*.cooperative` は Swift Concurrency のプール)。
