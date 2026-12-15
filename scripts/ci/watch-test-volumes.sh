#!/bin/bash
# CI のテストの間、テスト用ボリュームのマウントを 1 秒ごとに見て記録する(2026-12-15、macOS 27 のランナーで apfs のボリュームが
# テストの途中でアンマウント・イジェクトされた。diskarbitrationd の記録では依頼元が <private> で隠れるので、ここで写す)。
#
#   watch-test-volumes.sh start   後ろで見張りを始める(Test の手順、xcodebuild の前)
#   watch-test-volumes.sh stop    見張りを止め、記録を出す(外す手順の最初)
#
# 記録すること:
# - マウントの行が変わったときの時刻と行
# - 行が減ったときの全プロセスの一覧(誰が外させているかを写す)
# - diskutil / hdiutil / イジェクトに関わるプロセスが動いていた秒の、そのプロセスの行
set -u

log=/tmp/qooViewerTestVolumes-watch.log
pidfile=/tmp/qooViewerTestVolumes-watch.pid

watch_loop() {
    local prev="" cur procs
    while :; do
        cur=$(mount | grep qooViewerTest | awk '{print $1, $3}')
        if [ "$cur" != "$prev" ]; then
            {
                echo "== $(date -u +%H:%M:%S) mounts"
                echo "${cur:-(none)}"
                if [ "$(printf '%s' "$cur" | grep -c .)" -lt "$(printf '%s' "$prev" | grep -c .)" ]; then
                    echo "-- processes (a mount went away)"
                    ps -axo pid,ppid,user,lstart,command
                fi
            } >>"$log"
            prev=$cur
        fi
        procs=$(pgrep -ilf 'diskutil|hdiutil|eject|unmount')
        if [ -n "$procs" ]; then
            { echo "== $(date -u +%H:%M:%S) disk tools"; echo "$procs"; } >>"$log"
        fi
        sleep 1
    done
}

case "${1:-}" in
    start)
        rm -f "$log"
        watch_loop >/dev/null 2>&1 &
        echo $! >"$pidfile"
        ;;
    stop)
        kill "$(cat "$pidfile" 2>/dev/null)" 2>/dev/null || true
        echo "== mount watch"
        cat "$log" 2>/dev/null || echo "(no mount watch log)"
        # システムの記録は、マウントが減った時刻の前 40 秒から後 5 秒だけを出す(30 分ぶんを頭から切ると、肝心の時刻まで届かなかった ――
        # 2026-12-15 の 3 回目。アンマウントの依頼から完了まで 11 秒かかった回がある)。
        awk '/^== .* mounts$/ { t = $2 } /^-- processes/ { print t }' "$log" 2>/dev/null | sort -u | while read -r t; do
            today=$(date -u +%Y-%m-%d)
            start=$(date -u -j -v-40S -f '%Y-%m-%d %H:%M:%S' "$today $t" '+%Y-%m-%d %H:%M:%S')
            end=$(date -u -j -v+5S -f '%Y-%m-%d %H:%M:%S' "$today $t" '+%Y-%m-%d %H:%M:%S')
            # log show の --start/--end は現地時刻で読むので、TZ を UTC に揃える
            echo "== unified log around $t UTC: diskarbitrationd (info/debug)"
            sudo env TZ=UTC /usr/bin/log show --start "$start" --end "$end" --info --debug --style compact \
                --predicate 'process == "diskarbitrationd"' 2>&1 | head -n 1500 || true
            echo "== unified log around $t UTC: unmount/eject/disk image in other processes"
            sudo env TZ=UTC /usr/bin/log show --start "$start" --end "$end" --info --style compact \
                --predicate 'process != "diskarbitrationd" AND (eventMessage CONTAINS[c] "unmount" OR eventMessage CONTAINS[c] "eject" OR eventMessage CONTAINS[c] "detach" OR process CONTAINS[c] "diskimage")' \
                2>&1 | head -n 800 || true
        done
        ;;
    *)
        echo "usage: $0 start|stop" >&2
        exit 2
        ;;
esac
