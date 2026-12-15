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
        echo "== unified log: diskarbitrationd (info/debug)"
        sudo /usr/bin/log show --last 30m --info --debug --style compact \
            --predicate 'process == "diskarbitrationd"' 2>&1 | head -n 3000 || true
        echo "== unified log: unmount/eject in any process"
        sudo /usr/bin/log show --last 30m --info --style compact \
            --predicate 'process != "diskarbitrationd" AND (eventMessage CONTAINS[c] "unmount" OR eventMessage CONTAINS[c] "eject")' \
            2>&1 | head -n 1500 || true
        ;;
    *)
        echo "usage: $0 start|stop" >&2
        exit 2
        ;;
esac
