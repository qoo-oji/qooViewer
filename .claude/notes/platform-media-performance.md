# 画像・動画・計測の実測

`.claude/skills/platform-facts/references/media-performance.md` にあった記録の全文(2027-01-01 に移した)。守る手順は `.claude/skills/`、アプリの仕様は `docs/` が正。

## 目次
- macos-image-memory-accounting
- image-rendering-measurements
- process-resource-metrics-macos
- video-thumbnail-real-measurement
- network-volume-simulation-harness
- file-browser-open-timing-measurement

## macos-image-memory-accounting

qooViewer のメモリ調査(2026-08-23)で実測した、macOS の画像メモリの挙動。推測すると必ず外れるので
`footprint -p`(Dirty=アクティビティモニタの数字)、`vmmap -v`(PURGE=V / (empty) のタグ)、
`heap -addresses all`(大ノードの所有者)、`top -stats mem,purg` の4つで数える。

## 表示した CGImage は 3×
- **表示した CGImage は 3×**: ビットマップ + `CoreAnimation`(テクスチャ) + `CG raster data`
  (CAが CGDataProviderCopyData で作る中間コピー)。後2つは **CGImage が生きている限り残る**
  (画面から外れても消えない)。NSCache に CGImage を入れるとコスト計算の3倍になる。
  対策は 「PagePixelBuffer」 方式: 生ピクセルを `CGDataProvider(data:)`(NSData)で包んだ使い捨て
  CGImage を表示に渡す → CG raster が発生せず、CA テクスチャは使い捨て CGImage と一緒に消える。
## malloc の大ブロック(数十MB)は free しても footprint から減らない
- **malloc の大ブロック(数十MB)は free しても footprint から減らない**。libmalloc が溜め込み、
  `malloc_zone_pressure_relief` でも返らなかった(10×56MB → 562MB のまま)。`mmap`+`munmap`
  (`NSData(bytesNoCopy:length:deallocator:)`)なら即座に戻る(562MB → 1.9MB)。
## ImageIO の CGImageSourceCreateThumbnailAtIndex 結果は purgeable zone
- **ImageIO の `CGImageSourceCreateThumbnailAtIndex` 結果は purgeable zone**(`PURGE=V`)。
  表示前は OS が回収でき footprint に載らないが、一度描くと非揮発に固定される。
  `kCGImageSourceShouldCache: false` は ImageIO 側の二重保持を止めるだけで、purgeable 自体は変わらない。
- グレースケール JPEG は ImageIO が 8bpp で返す。CA は表示時に 32bpp へ広げる。
- ハーネスで view を外して計測するときは、`window.contentView` の差し替えでは解放されない。
  モデルの画像を nil にして同じ view に表示し直す形で測る。

## 2026-09-24 の再計測(macOS 27、Release相当ビルド)
- **2026-09-24 の再計測(macOS 27、Release相当ビルド)**: `PagePixelBuffer` 方式でも表示中ページは 1枚あたり +1〜2倍残る。
  `-[_SwiftUIProxyImage prepare]` → `CA::Render::copy_image` → `create_image_by_rendering` が CoreAnimation タグの複製を作り
  (素の `CALayer.contents = CGImage` でも同じ。P3 にしても同じ)、その中の CG の `create_image_data_handle` の複製を
  QuartzCore のキャッシュ済みコンテキスト(`context_list`)が non-volatile のまま掴むことがある。**`CALayer.contents = IOSurface`
  なら複製ゼロ**(2ページ表示のハーネスで 87MB → 43MB)。ImageIO の `gImageBlockCache` はデコード済みブロックを
  volatile で残す(仮想のみ、footprint 外)。
- 割り当て元の特定は `open --env MallocStackLogging=1 -a <app>` で起動して `malloc_history <pid> <addr>`(サンドボックスでも可)。
  `leaks --traceTree=<addr>` で持ち主。lldb の `expr` をアタッチ中に大量に打つと止まるので使わない。

## 2026-12-22 残留の起きる条件(macOS 27、テストホスト+見えない窓で再現)
- **2026-12-22 残留の起きる条件(macOS 27、テストホスト+見えない窓で再現)**: ページの色空間が画面と違うと、CA が表示時に描き直す。
  その最中に別スレッドがデコードしていると、CG のプロセス共通のキャッシュ(`ripc_AcquireRIPImageData`、実測で 32 枠)に変換用の複製が
  非揮発のまま残り、本を閉じても戻らない(素の `Image` でも起きる。デコードを止めると 0)。**色空間を画面に合わせたバッファ**でも
  `IOSurface`+`CALayer` でも、残留も複製も 0。合わせる場合の時間は 1736×2536 のカラー JPEG で デコード 16.7→17.0ms・表示時の変換 10.9ms が不要、画素の差 0。
  `leaks --traceTree` で持ち主、xctestrun の環境変数に `MallocStackLogging` を足せばテストホストでも `malloc_history` が使える。

## image-rendering-measurements

2026-09-03 に描画速度・画質の見直しで、swiftc の使い捨てハーネス(scratchpad、合成した網点画像)と
実物の画面キャプチャで確定した事実。M4 / macOS 26.6 / 5K@2x。

## SwiftUI Image.interpolation → CALayer の minificationFilter
- **SwiftUI `Image.interpolation` → CALayer の `minificationFilter`**(NSHostingView のレイヤーツリーを dump して確認):
  `.high` = `"box"`(面積平均。CoreGraphics `.high` の縮小と画面上でほぼ一致)、`.medium` と `.low` = `linear`
  (**同一**。2倍以上の縮小で斜線・網点がモアレる)、`.none` = `nearest`。
  qooViewer の「補間品質」設定は既定 `.high` で正しく、「標準」と「低画質」は見分けが付かない。
## ImageIO の CGImageSourceCreateThumbnailAtIndex の縮小 = CoreGraphics .high 縮小
- **ImageIO の `CGImageSourceCreateThumbnailAtIndex` の縮小 = CoreGraphics `.high` 縮小**(4096上限で 4233×6050 を
  縮めた結果がピクセル完全一致、時間も同じ)。自前で縮小しても得は無い。ただし 240/720px の小さなサムネイルでは
  JPEG の DCT 縮小の分だけ数値が僅かに違う(平均差 2〜5/255、見た目は同じ)。寸法の端数は**切り捨て**。
## 上限以下(縮小不要)の画像に thumbnail 経路を使うとコピーが1回余計
- **上限以下(縮小不要)の画像に thumbnail 経路を使うとコピーが1回余計**。`CGImageSourceCreateImageAtIndex`
  (`ShouldCacheImmediately` を付けない遅延デコード)を `PagePixelBuffer` へ直接 draw すると、2500×3600 のカラー JPEG で
  38→29ms、カラー PNG 60→48ms、グレー JPEG 20→18ms、出力は完全一致。`ShouldCacheImmediately: true` は逆に遅い(20→37ms)。
  EXIF の向きは自分で掛ける(`ImageDecoder.orientedDrawing`、1〜8 すべて一致確認済み)。
## サムネイルは表示用のページ画像(4096)から縮小するほうが一桁速い
- **サムネイルは表示用のページ画像(4096)から縮小するほうが一桁速い**(240/720px で 2〜7ms vs 元ファイルから 20〜60ms)。
  `PagePixelBuffer.downscaled(toFit:)` / `PageLoader.thumbnailDerivedFromPageImage` として実装済み。
## highResolutionImage(8000上限)は元が 4096 以下なら表示用と同じ結果
- **`highResolutionImage`(8000上限)は元が 4096 以下なら表示用と同じ結果**(デコード時間もメモリも二重だった)。
  `PageLoader.highResolutionMatchesPageImage` で表示用を流用するよう実装済み。
- 実測の型: 合成画像は網点(period 5px)+斜線+ノイズ+軽いボケで JPEG 5MB 程度。画面上の補間は
  borderless NSWindow に NSHostingView を載せ `screencapture -R` で撮り、CG `.high/.low/.none` の縮小と平均差で比べる。

## process-resource-metrics-macos

qooViewer のリソースモニタ検討(2026-08-23)で確認した事実。

## proc_pid_rusage(getpid(), RUSAGE_INFO_V4..V6) はサンドボックス内で使える。
- **`proc_pid_rusage(getpid(), RUSAGE_INFO_V4..V6)` はサンドボックス内で使える。**
  `/System/Library/Sandbox/Profiles/appsandbox-common.sb` に `(allow process-info-rusage … (target self))` がある。
  1回の呼び出しで `ri_user_time/ri_system_time`(mach絶対時間単位。Apple Siliconは timebase 125/3 なので
  `mach_timebase_info` で ns に直す)、`ri_phys_footprint`(=アクティビティモニタの「メモリ」列)、
  `ri_lifetime_max_phys_footprint`、`ri_diskio_bytesread/byteswritten` が取れる。
## ri_diskio_bytesread は物理I/Oだけ数える。
- **`ri_diskio_bytesread` は物理I/Oだけ数える。** ページキャッシュにヒットした読み込みは 0(実測: 同じ18MBを
  2回読むと 3.8MB → 0)。アクティビティモニタ「ディスク」タブと同じ意味。ネットワークボリュームの読み込みは
  たぶん乗らない(未検証)。
## プロセス単位のネットワーク通信量を取る公開APIは無い
- **プロセス単位のネットワーク通信量を取る公開APIは無い**(DTS Quinn 明言。`getifaddrs` はインターフェース
  合計・UInt32で4GiBラップ。MetricKit `MXNetworkTransferMetric` は周期集計でリアルタイムでない)。
  qooViewer 自体はネットワークAPIを一切使っていない。
## sqlite3_memory_used() は CoreData/SwiftData のSQLiteを反映しない
- **`sqlite3_memory_used()` は CoreData/SwiftData のSQLiteを反映しない**(挿入・フェッチしても常に0)。
  DBのメモリ使用量は公開APIでは測れない。
- コンテナ `~/Library/Containers/<id>/Data/Library/Application Support/` には `AddressBook` など
## 外を指すシンボリックリンク
  **外を指すシンボリックリンク**がある。容量集計で辿ると他所を数える/サンドボックス拒否になる。

追記(リソースモニタ実装後の実測): サイドパネルを1Hzで更新すると表示中のCPUが約2%になる。
節をEquatableな子ビューに分けても、輪郭設定を0にしても変わらず、原因は毎秒のすりガラス面の
再合成。非表示/別モードなら0.0%。`proc_pid_rusage`の呼び出し自体は測定限界以下。

## video-thumbnail-real-measurement

2026-09-29、動画への記号リンク・エイリアスの絵を実測したときの事実。

- 合成動画は AVAssetWriter(H.264)で作れる(ffmpeg は入っていない)。**灰色一色 320×240・30 コマ(2,100 バイト)は QuickLook が
  エラー 102 で失敗**、模様のある 640×360・90 コマ(約 290KB)は成功。テストホスト(サンドボックス内)でも成功する。
- この Mac には QLMedia が入っていて、mp4 / mov の絵も QLMedia の thumbnailer が作る(返る絵は要求どおりの 512×512)。
- 使い捨てボリュームの動画の絵を作らせた後は、`QLMediathumbnailer` がボリュームを掴んで eject を断る。自分で作った使い捨て
  ボリュームなら `diskutil unmount force` → `hdiutil detach /dev/diskN`。dmg は取り外してから消す。
## QLMedia は要求の大きさへ引き伸ばす。QuickLook のキャッシュは長辺が同じ要求に前の絵を返す
- **QLMedia は要求の大きさへ引き伸ばす。QuickLook のキャッシュは長辺が同じ要求に前の絵を返す**(512×512 の後の 512×288 は伸びた
  512×512、511×288 なら作り直し)。同じファイルで測り直すときは写しを作る。2026-09-29 に全形式の縦横比補正を実装済み(docs/15「動画」)。
- 各形式の実物は ffmpeg で作る: scratchpad の venv に `pip install imageio-ffmpeg`(同梱の静的バイナリ。システムには入れない)。
  円と隅の印を描いた動画を元にすると、伸び(円の外接矩形の比)と回転(印の位置)を数値で測れる。
- サンドボックス内の実物の QuickLook は、サンプルを一時的に `qooViewerTests/Fixtures/` の下へ置いて一時テストから測る(終わったら消す)。
- 実物の画面は、操作なしで撮れる: Debug の設定を `lastFolder` + `lastFolderPath` + `viewMode=icons` + `launchInPrivateMode` にして
  `open -n` → ウインドウの題が合成フォルダ名か確かめて内側だけ撮る。

## network-volume-simulation-harness

2026-09-24 のネットワークボリューム検討(.claude/plans/network-volume-study.md)で使った計り方。

- `DYLD_INSERT_LIBRARIES` の共有ライブラリで open/read/pread(`$NOCANCEL` 版も)を `__DATA,__interpose` で横取りし、
  指定フォルダ下のファイルの読みごとに「RTT + バイト数÷帯域」だけ待たせ、記録する。帯域は 1 本の回線を先着順に共有するモデルにする
  (しないと裏の先読みがタダに見える)。
- アプリ本体に差し込むには bundle id を変えた Debug ビルド(`ENABLE_HARDENED_RUNTIME=NO CODE_SIGN_IDENTITY=-`、
  `-derivedDataPath` は scratchpad)。コンテナが別なので本番・Debug のデータに触れない。ログは**コンテナの tmp** へ(サンドボックス)。
  起動はバイナリを env 付きで直接、本は `open -a`。
- 落とし穴: 横取り関数の中で fopen すると自分の open へ再入してデッドロック(スレッドローカルの再入ガード)。
  `.utility` の QoS のスレッドで `usleep` すると timer coalescing で 1 回あたり約 50ms 上乗せされる(模擬だけの現象)。
  `pgrep -f <パターン>` を待ちのループに使うと、ループ自身のコマンド行に当たって永遠に待つ。
  「読みの開始時刻」で完了を測らない(大きな取り寄せで誤る)。画面に出た時刻はアプリ側に 1 行記録を入れて測る。

## file-browser-open-timing-measurement

2026-09-25、「Finder から開くと遅いがファイルブラウザからは 1.71 でも速い」を実測した手順(結果は .claude/plans/network-volume-study.md §10.5)。

- ビルド: 比べる版それぞれに「最初の見開きの時刻をコンテナの tmp に書く」1 行を足し、**通常署名の Debug**(bundle id は .debug のまま)で
  scratchpad の derivedDataPath へ。Debug の保存データには `/` のフォルダ許可があるので NAS のフォルダもファイルブラウザで開ける。
  保存データの形が同じ版どうしに限る。記録を残さないようシークレットモード(`launchInPrivateMode`)。
- 設定は `defaults export` で退避 → 試行ごとに `welcome.mode`・`fileBrowser.startupLocation=lastFolder`・`fileBrowser.lastFolderPath`・
  `fileBrowser.viewMode` を書く → 最後に import して差分ゼロを確かめる。**パスは必ず `-string` で**(かっこ入りのパスで解釈に失敗し、
  エラーに蔵書のパスが出た)。
- 「冷えているか」は `mmap` + `mincore` で数える(smbfs でも効く。ファイルを読まない)。開いた後に割合が増えたかで「目的の本が開いたか」も分かる。
- Finder の代わりは `open -a`。Finder に `open … using` で scratchpad のアプリを指定すると "(null)" のダイアログが利用者の画面に出た。
- PID は System Events の `unix id of first process whose bundle identifier is …`(`pgrep -f` は自分に当たる)。
- リスト表示の行は `AXScrollToVisible` が効かない → スクロールバーの `AXValue` を 行番号÷(行数−1)。アイコン表示の項目は名前の無い
  `AXGroup` で、`AXIndex` = リスト表示の行番号 + 1。
