#!/usr/bin/env python3
"""同定の共通の部品(docs/plans/file-identity-plan-2026-12-06.md)の段 2 の実機確認。合成名の本・使い捨てのディスクイメージ・
Debug のアプリを隠して起動。2026-12-06 に使った道具(scratchpad から移した)。

  [QOO_DEVCHECK_WORK=<作業フォルダ>] scripts/dev/file-identity-devcheck.py <段>

1 回の呼び出しで 1 つの段だけ: prep / launch / create / moves / detach / big / finish(BIG_NAME で big のコレクション名を替える)。
各段は期待と違えば理由を出して終了コード 1 で止まる(後の段は手で走らせない限り走らない)。

- prep: Debug のコンテナ(Application Support・Caches・設定)を作業フォルダへ複製(APFS の clone)し、APFS(QvIdA)と exFAT(QvIdX)の
  ディスクイメージを -nobrowse で付けて、合成名の本を 5 冊置く。
- launch: Debug のアプリを open -g -j で隠して起動し、制御口(App/DebugControlPort.swift)の ping を待つ。
- create / moves / detach / big: 制御口の createCollection・collectionState・refreshCollections で確かめる。
- finish: 制御口の quit → コンテナを複製から戻す → イメージを外して消す(複製は残すので、一致を確かめてから消す)。

**走らせる前に**: 画面のスリープ・ロックを防ぐ(caffeinate -d -i と、caffeinate -u を 20 秒ごと。メモリの
real-device-verification-prepare-and-keep-awake)。出うるダイアログ(取り外し可能ボリュームへのアクセス → 「許可しない」)を
利用者に先に伝える。exFAT の上では削除・rmdir・リンク・拡張属性の書き込みをしない(計画 §0 の 7。exFAT へは copyfile で中身だけ)。
"""
import json
import os
import shutil
import subprocess
import sys
import time

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
# 作業フォルダ(コンテナの複製とディスクイメージを置く)。既定は $TMPDIR の下。
HERE = os.environ.get("QOO_DEVCHECK_WORK") or os.path.join(os.environ.get("TMPDIR", "/tmp"), "qooviewer-identity-devcheck")
os.makedirs(HERE, exist_ok=True)
CONTROL = os.path.join(REPO, "scripts/dev/qoo-debug-control.py")
BUNDLE = "com.qooProject.qooViewer.debug"
CONTAINER = os.path.expanduser(f"~/Library/Containers/{BUNDLE}/Data/Library")
SNAP = os.path.join(HERE, "snapshot")
A, X = "/Volumes/QvIdA", "/Volumes/QvIdX"
def built_app():
    out = subprocess.run(["xcodebuild", "-project", os.path.join(REPO, "qooViewer.xcodeproj"), "-scheme", "qooViewer",
                          "-configuration", "Debug", "-showBuildSettings"], capture_output=True, text=True).stdout
    for line in out.splitlines():
        if line.strip().startswith("BUILT_PRODUCTS_DIR = "):
            return os.path.join(line.split(" = ", 1)[1].strip(), "qooViewer.app")
    raise SystemExit("could not find the Debug build")


APP = None


def run(*args, check=True, timeout=120):
    result = subprocess.run(args, capture_output=True, text=True, timeout=timeout)
    if check and result.returncode != 0:
        fail(f"{' '.join(args[:3])}… failed: {result.stderr.strip()[-300:]}")
    return result.stdout


def fail(message):
    print("FAIL:", message)
    sys.exit(1)


def send(command, arguments=None, timeout=60):
    args = ["python3", CONTROL, "--timeout", str(timeout), "send", command]
    if arguments is not None:
        args.append(json.dumps(arguments))
    out = run(*args, timeout=timeout + 10, check=False)
    try:
        reply = json.loads(out)
    except ValueError:
        fail(f"{command}: no reply ({out[-200:]})")
    return reply


def app_pids():
    out = subprocess.run(["pgrep", "-f", "qooViewer.app/Contents/MacOS/qooViewer"], capture_output=True, text=True).stdout
    return [int(x) for x in out.split()]


def locked():
    out = run("ioreg", "-n", "Root", "-d1", "-a")
    return "<key>CGSSessionScreenIsLocked</key>\n\t\t\t<true/>" in out or "CGSSessionScreenIsLocked</key><true/>" in out


def short(path):
    for prefix, label in [(A, "A"), (X, "X")]:
        if path.startswith(prefix):
            return label + path[len(prefix):]
    return "<elsewhere>" if path else ""


def state(name):
    reply = send("collectionState", {"name": name})
    if not reply.get("ok"):
        fail(f"collectionState: {reply}")
    rows = reply["result"]
    for row in rows:
        print(f"  {row['title']:<14} {row['location']:<18} bookID={short(row['bookID'])} found={short(row['foundPath'])} record={row['hasRecord']}")
    # 付け替えで題名も変わる(b1 → b1-renamed)ので、並び(足した順)で引く。
    order = ["b1", "b2", "b3", "b4", "x1"] if name == "QvIdC1" else [row["title"] for row in rows]
    return dict(zip(order, rows))


def refresh(timeout=120):
    reply = send("refreshCollections", {}, timeout=timeout)
    if not reply.get("ok"):
        fail(f"refreshCollections: {reply}")
    print(f"  refresh: {reply['result']['elapsedMs']:.1f} ms")
    return reply["result"]["elapsedMs"]


def expect(rows, title, location, bookID=None):
    row = rows.get(title)
    if row is None:
        fail(f"{title}: not in the collection")
    if row["location"] != location:
        fail(f"{title}: location {row['location']} != {location}")
    if bookID is not None and row["bookID"] != bookID:
        fail(f"{title}: bookID {short(row['bookID'])} != {short(bookID)}")


def attach(image):
    out = run("hdiutil", "attach", "-nobrowse", image)
    return out


def phase_prep():
    if app_pids():
        fail("a qooViewer is already running (stop: ask the user)")
    if locked():
        fail("the screen is locked")
    if os.path.exists(SNAP):
        fail("a snapshot already exists (a previous run did not finish)")
    os.makedirs(SNAP)
    for name in ["Application Support", "Caches"]:
        run("cp", "-cR", os.path.join(CONTAINER, name), os.path.join(SNAP, name), timeout=600)
    shutil.copy2(os.path.join(CONTAINER, "Preferences", f"{BUNDLE}.plist"), os.path.join(SNAP, "prefs.plist"))
    run("defaults", "export", BUNDLE, os.path.join(SNAP, "defaults.plist"))
    for volume, fs, size in [("QvIdA", "APFS", "300m"), ("QvIdX", "ExFAT", "64m")]:
        image = os.path.join(HERE, f"{volume}.dmg")
        if not os.path.exists(image):
            run("hdiutil", "create", "-size", size, "-fs", fs, "-volname", volume, "-quiet", image)
        attach(image)
    if not (os.path.isdir(A) and os.path.isdir(X)):
        fail("volumes did not mount")
    os.makedirs(f"{A}/books")
    os.makedirs(f"{X}/books")
    for name in ["b1", "b2", "b3", "b4"]:
        with open(f"{A}/books/{name}.cbz", "wb") as handle:
            handle.write(b"x")
    with open(f"{X}/books/x1.cbz", "wb") as handle:
        handle.write(b"x")
    print("prep ok: snapshot taken, volumes A (APFS) and X (exFAT) with 5 books")


def phase_launch():
    global APP
    APP = built_app()
    if app_pids():
        fail("a qooViewer is already running")
    run("codesign", "-dv", APP, check=False)
    team = subprocess.run(["codesign", "-dv", APP], capture_output=True, text=True).stderr
    if "TeamIdentifier=not set" in team or "TeamIdentifier=" not in team:
        fail("the Debug app is not signed with a team")
    run("open", "-g", "-j", "-a", APP)
    out = run("python3", CONTROL, "wait-ready", "--timeout", "60", check=False, timeout=80)
    for _ in range(10):
        reply = subprocess.run(["python3", CONTROL, "--timeout", "10", "send", "ping"], capture_output=True, text=True).stdout
        try:
            reply = json.loads(reply)
            break
        except ValueError:
            time.sleep(1)
    else:
        fail(f"no control port: {out[-200:]}")
    print("launch ok, pid", reply["result"]["pid"])


def phase_create():
    paths = [f"{A}/books/{n}.cbz" for n in ["b1", "b2", "b3", "b4"]] + [f"{X}/books/x1.cbz"]
    reply = send("createCollection", {"library": "QvIdTest", "name": "QvIdC1", "paths": paths})
    if not reply.get("ok") or reply["result"]["items"] != 5:
        fail(f"createCollection: {reply}")
    refresh()
    rows = state("QvIdC1")
    for title in ["b1", "b2", "b3", "b4", "x1"]:
        expect(rows, title, "found")
    print("create ok")


def phase_moves():
    os.rename(f"{A}/books/b1.cbz", f"{A}/books/b1-renamed.cbz")      # 同じフォルダで名前を変える(APFS)
    os.makedirs(f"{A}/sub")
    os.rename(f"{A}/books/b2.cbz", f"{A}/sub/b2.cbz")                # 同じボリュームの中で移す(APFS)
    # 別のボリュームへ移す。exFAT へは中身だけ写す(拡張属性を書かない ―― `._` を作らない。計画 §0 の 7)。
    shutil.copyfile(f"{A}/books/b3.cbz", f"{X}/books/b3.cbz")
    os.remove(f"{A}/books/b3.cbz")
    os.rename(f"{X}/books/x1.cbz", f"{X}/books/x1-renamed.cbz")      # 名前を変える(exFAT: 追えない)
    refresh()
    rows = state("QvIdC1")
    expect(rows, "b1", "found", f"{A}/books/b1-renamed.cbz")
    expect(rows, "b2", "found", f"{A}/sub/b2.cbz")
    expect(rows, "b3", "missing")
    expect(rows, "b4", "found")
    expect(rows, "x1", "missing")
    print("moves ok")


def phase_detach():
    run("hdiutil", "detach", A)
    if os.path.isdir(A):
        fail("A is still mounted")
    refresh()
    rows = state("QvIdC1")
    for title in ["b1", "b2", "b4"]:
        expect(rows, title, "volumeUnavailable")
    attach(os.path.join(HERE, "QvIdA.dmg"))
    refresh()
    rows = state("QvIdC1")
    expect(rows, "b1", "found", f"{A}/books/b1-renamed.cbz")
    expect(rows, "b4", "found")
    print("detach ok")


def phase_big():
    os.makedirs(f"{A}/big", exist_ok=True)
    paths = []
    for index in range(10000):
        path = f"{A}/big/m{index:05d}.cbz"
        with open(path, "wb") as handle:
            handle.write(b"x")
        paths.append(path)
    started = time.monotonic()
    reply = send("createCollection", {"library": "QvIdTest", "name": os.environ.get("BIG_NAME", "QvIdBig"), "paths": paths}, timeout=900)
    if not reply.get("ok") or reply["result"]["items"] != 10000:
        fail(f"createCollection big: {reply}")
    print(f"  createCollection 10,000: {time.monotonic() - started:.1f} s")
    times = [refresh(timeout=600) for _ in range(3)]
    print("big ok:", ", ".join(f"{t:.0f} ms" for t in times))


def phase_finish():
    pids = app_pids()
    if pids:
        send("quit")
        for _ in range(60):
            if not app_pids():
                break
            time.sleep(0.5)
        if app_pids():
            fail("the app did not quit")
    if os.path.exists(SNAP):
        for name in ["Application Support", "Caches"]:
            target = os.path.join(CONTAINER, name)
            shutil.rmtree(target)
            run("cp", "-cR", os.path.join(SNAP, name), target, timeout=600)
        run("defaults", "import", BUNDLE, os.path.join(SNAP, "defaults.plist"))
    for volume in [A, X]:
        if os.path.isdir(volume):
            run("hdiutil", "detach", volume, check=False)
    mounted = run("mount")
    if "QvIdA" in mounted or "QvIdX" in mounted:
        fail("a volume is still mounted")
    for image in ["QvIdA.dmg", "QvIdX.dmg"]:
        path = os.path.join(HERE, image)
        if os.path.exists(path):
            os.remove(path)
    print("finish ok: app quit, container restored (snapshot kept until checked), volumes detached")


if __name__ == "__main__":
    {"prep": phase_prep, "launch": phase_launch, "create": phase_create, "moves": phase_moves,
     "detach": phase_detach, "big": phase_big, "finish": phase_finish}[sys.argv[1]]()
