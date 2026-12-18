#!/bin/sh
# テスト用の使い捨てボリュームを付ける/外す(改善要望7 段階 2、2026-09-13)。
#
#   scripts/test/test-volumes.sh attach   # テストの前(スキームの Test の Pre-action から呼ばれる)
#   scripts/test/test-volumes.sh detach   # テストの後(Post-action)
#
# なぜテストの外で付けるのか: テストはサンドボックスに入ったアプリの中(TEST_HOST)で走り、そこから起動した
# hdiutil はサンドボックスに止められる(実測: `hdiutil: create failed - 装置が構成されていません`、カーネルの
# ログに `deny(1) mach-lookup com.apple.system.hdiejectd.xpc`)。一方、外で付けたボリュームへはテストから
# 読み書きできる(実測)。そこでスキームの前後の処理で付け外しし、テストは決まった名前で探す
# (qooViewerTests/Support/TestVolume.swift)。
#
# 付けるボリューム(どれも -nobrowse。Finder のサイドバーにもデスクトップにも出ない):
#   /Volumes/qooViewerTest-apfs   APFS 128MB  別ボリュームへの移動・実コピー
#   /Volumes/qooViewerTest-exfat  exFAT 64MB  renamex_np(RENAME_EXCL) が ENOTSUP を返す形式(実測)
#   /Volumes/qooViewerTest-fat32  FAT32 64MB  1 ファイル 4GB 弱の上限
#   /Volumes/qooViewerTest-tiny   APFS 20MB   空き容量の事前検査
#   /Volumes/qooViewerTest-unmount APFS 20MB  アンマウント専用(テストが窓口から外す。ほかのテストは使わない。2026-12-18)
#
# 前の実行が落ちて残ったものは attach の最初に外す。イメージは $TMPDIR の下に置き、detach で消す。
#
#   scripts/test/test-volumes.sh status   # 今の様子を出す(CI のログで、ボリュームがどこで消えるかを見る。2026-12-15)
#
# attach は呼ばれるたびに(CI の手順からも、スキームの Pre-action からも)、終わった時点の様子を $status_log へ足す
# (Pre-action の出力は CI のログに出ないため。CI の Detach の手順が読んで出す)。
set -u

base="${TMPDIR:-/tmp}/qooViewerTestVolumes"
names="apfs exfat fat32 tiny unmount"
status_log="/tmp/qooViewerTestVolumes-status.log"

status() {
    echo "== test-volumes status $(date -u +%H:%M:%S) (caller: ${1:-status}, TMPDIR=${TMPDIR:-unset})"
    sw_vers 2>&1
    echo "-- mount"
    mount | grep qooViewerTest || echo "(none)"
    echo "-- /Volumes"
    ls -la /Volumes
    echo "-- images under $base"
    ls -la "$base" 2>&1
    echo "-- diskutil image info / hdiutil info"
    hdiutil info 2>&1
    echo "-- diskutil list"
    diskutil list 2>&1
}

detach_all() {
    for name in $names; do
        mount_point="/Volumes/qooViewerTest-$name"
        device=$(mount | awk -v mp="$mount_point" '$3 == mp { print $1 }')
        if [ -n "$device" ]; then
            diskutil eject "$mount_point" >/dev/null 2>&1 \
                || { diskutil unmount force "$mount_point" >/dev/null 2>&1; diskutil eject "$device" >/dev/null 2>&1; }
        fi
    done
    # テストがアンマウントしたボリューム(unmount)は、マウント表から消えてもディスクイメージは付いたまま残る。イメージの場所で探して外す。
    hdiutil info 2>/dev/null | awk '
        /^image-path/ { keep = index($0, "/qooViewerTestVolumes/") > 0; next }
        keep && /^\/dev\/disk[0-9]+[ \t]/ { print $1; keep = 0 }
    ' | while IFS= read -r device; do
        diskutil eject "$device" >/dev/null 2>&1 || hdiutil detach -force "$device" >/dev/null 2>&1
    done
    rm -rf "$base"
}

# attach_one <名前> <diskutil image create の --fs の形式> <MB>
#
# 2026-12-15 に hdiutil から diskutil image へ替えた: macOS 27(CI の xcode-27 のランナー)で、hdiutil が作って付けたはずの
# apfs のボリュームがテストの中で見つからなくなり(エラーの出力は無し)、hdiutil は macOS 27 で非推奨と案内されている。
# diskutil image は macOS 26 にもある。FAT32 は diskutil image の MS-DOS では 64MB が FAT16 になる(実測)ので、空のイメージを
# newfs_msdos -F 32 で作ってから付ける。
#
# macOS 15 の diskutil image create には --fs が無い(`Unknown option '--fs'`。2026-12-16 の CI、macos-15 のランナー)。作れなかったときは
# main と同じ hdiutil create で作る(macOS 15 ではこれで作って付けていた。FAT32 は hdiutil の "MS-DOS FAT32")。
attach_one() {
    image="$base/$1.dmg"
    mount_point="/Volumes/qooViewerTest-$1"
    if [ "$2" = "FAT32" ]; then
        if diskutil image create blank --fs None --size "$3m" "$image" >/dev/null 2>&1; then
            device=$(diskutil image attach --noMount "$image" | awk 'NR == 1 { print $1 }')
            newfs_msdos -F 32 -v "QVT$1" "$device" >/dev/null 2>&1 || echo "test-volumes: could not format $1 ($2)" >&2
            diskutil eject "$device" >/dev/null
        elif ! hdiutil create -quiet -size "$3m" -fs "MS-DOS FAT32" -volname "QVT$1" "$image"; then
            echo "test-volumes: could not create $1 ($2)" >&2
            return
        fi
    elif ! diskutil image create blank --fs "$2" --size "$3m" --volumeName "QVT$1" "$image" >/dev/null 2>&1 \
        && ! hdiutil create -quiet -size "$3m" -fs "$2" -volname "QVT$1" "$image"; then
        echo "test-volumes: could not create $1 ($2)" >&2
        return
    fi
    # macOS 26 の diskutil image attach は、--mountPoint の場所が無いと「doesn't exist」で断る(/Volumes の下はユーザーには作れない。
    # 2026-12-15 の CI、macOS 26.7.3。macOS 27 は自分で作る)。そのときは hdiutil で付ける(macOS 26 ではこれで付いていた)。
    if ! diskutil image attach --nobrowse --mountPoint "$mount_point" "$image" >/dev/null 2>&1; then
        hdiutil attach -quiet -nobrowse -mountpoint "$mount_point" "$image" || echo "test-volumes: could not attach $1" >&2
    fi
}

attach_all() {
    detach_all
    mkdir -p "$base"
    attach_one apfs "APFS" 128
    attach_one exfat "ExFAT" 64
    attach_one fat32 "FAT32" 64
    attach_one tiny "APFS" 20
    attach_one unmount "APFS" 20
    status attach >>"$status_log" 2>&1
}

case "${1:-}" in
    attach) attach_all ;;
    detach) detach_all ;;
    status) status ;;
    *) echo "usage: $0 attach|detach|status" >&2; exit 2 ;;
esac
