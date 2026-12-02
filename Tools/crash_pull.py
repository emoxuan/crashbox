"""从 iOS 设备直接拉崩溃日志 / App 容器文件（不依赖 App 自己导出）。

为什么需要这个：
    CrashBox 自己导出会崩（ActivityView 的老问题），
    而且崩溃后 App 可能根本打不开。
    用 USB 从外面读，绕开了「App 必须能正常运行」这个前提。

底层用的是 pymobiledevice3（纯 Python，Windows/Linux/macOS 都能跑），
走 Apple 自己的 lockdown / AFC 协议，和 Xcode 的 Devices 窗口同一条路。

用法：
    python crash_pull.py                     # 列设备 + 列崩溃日志
    python crash_pull.py --pull              # 全部拉到 ./crash-out
    python crash_pull.py --pull --match CrashBox
    python crash_pull.py --latest            # 拉最新一份并打印解析结果
    python crash_pull.py --app-files         # 拉 CrashBox 的 Documents（applog/selfcrash/KSCrash）
    python crash_pull.py --watch             # 实时等新崩溃，一出就打印

前置（Windows）：
    1. 装 iTunes（apple.com 版，不是 Microsoft Store 版）
       —— 它带 Apple Mobile Device Service
    2. 手机 USB 连上，解锁，点「信任」
"""

import argparse
import json
import os
import subprocess
import sys
import time

PY = sys.executable

BUNDLE_ID = "com.emoxuan.crashbox"


def run(args, capture=True):
    """跑一条 pymobiledevice3 命令。"""
    cmd = [PY, "-m", "pymobiledevice3"] + args
    if capture:
        p = subprocess.run(cmd, capture_output=True, text=True,
                           encoding="utf-8", errors="replace")
        return p.returncode, (p.stdout or ""), (p.stderr or "")
    return subprocess.call(cmd), "", ""


def devices():
    rc, out, err = run(["usbmux", "list"])
    if rc != 0:
        print("列设备失败：", err[:400])
        return []
    try:
        return json.loads(out) if out.strip() else []
    except json.JSONDecodeError:
        return []


def main():
    ap = argparse.ArgumentParser(
        description="从 iOS 设备直接拉崩溃日志（绕开 App 自身导出）")
    ap.add_argument("--pull", action="store_true", help="下载崩溃日志到本地")
    ap.add_argument("--out", default="crash-out", help="输出目录（默认 crash-out）")
    ap.add_argument("--match", default=None,
                    help="只拉名字匹配该正则的日志，如 CrashBox")
    ap.add_argument("--latest", action="store_true", help="拉最新一份并解析")
    ap.add_argument("--app-files", action="store_true",
                    help="拉 CrashBox 自己的 Documents 目录")
    ap.add_argument("--watch", action="store_true", help="实时等新崩溃")
    ap.add_argument("--udid", default=None, help="指定设备 UDID")
    args = ap.parse_args()

    devs = devices()
    if not devs:
        print("没有检测到已连接的 iOS 设备。\n")
        print("检查清单：")
        print("  1. USB 线连上（不是只充电的线）")
        print("  2. 手机已解锁，并在弹窗里点了「信任」")
        print("  3. Windows 上装了 iTunes（apple.com 版），")
        print("     Apple Mobile Device Service 服务在运行")
        print("  4. 试试：python -m pymobiledevice3 usbmux list")
        return 1

    print("已连接设备：")
    for d in devs:
        print("  %s  %s  iOS %s" % (
            d.get("DeviceName", "?"),
            d.get("ProductType", "?"),
            d.get("ProductVersion", "?")))
    print()

    common = []
    if args.udid:
        common += ["--udid", args.udid]

    # 1. 实时监视
    if args.watch:
        print("等待新崩溃…（Ctrl+C 退出）")
        cards = ["crash", "watch"] + common
        return run(cards, capture=False)[0]

    # 2. 拉 App 自己的文件（applog / selfcrash / KSCrash 报告）
    if args.app_files:
        out = os.path.join(args.out, "app-documents")
        os.makedirs(out, exist_ok=True)
        print("拉 CrashBox 的 Documents → %s" % out)
        # 先确认 App 装着
        rc, txt, err = run(["apps", "list"] + common)
        if BUNDLE_ID not in txt:
            print("  设备上没找到 %s" % BUNDLE_ID)
            print("  （App 名可能不同，先用 apps list 确认）")
            return 1
        # 注意：不是 afc pull —— afc 只能访问 /var/mobile/Media。
        # 要进 App 容器必须用 apps pull + bundle_id + --documents
        cards = ["apps", "pull", BUNDLE_ID, "/", out, "--documents"] + common
        rc, txt, err = run(cards, capture=False)
        print("完成" if rc == 0 else "失败：%s" % err[:300])
        return rc

    # 3. 列崩溃日志
    print("设备上的崩溃日志目录：")
    rc, out, err = run(["crash", "ls"] + common)
    print(out if out.strip() else "(空)")
    if err.strip():
        print("stderr:", err[:400])

    # 4. 拉全部
    if args.pull or args.latest:
        os.makedirs(args.out, exist_ok=True)
        if args.match:
            print("\n拉取匹配「%s」的日志 → %s" % (args.match, args.out))
            cards = ["crash", "pull", args.out, "--match", args.match] + common
        else:
            print("\n拉取全部崩溃日志 → %s" % args.out)
            cards = ["crash", "pull", args.out] + common
        rc, txt, err = run(cards, capture=False)
        if rc != 0:
            print("拉取失败：", err[:400])
            return rc

    # 5. 拉最新一份并解析
    if args.latest:
        print("\n最新一份的解析结果：")
        rc, txt, err = run(["crash", "parse-latest"] + common)
        print(txt if txt.strip() else err[:600])

    print("\n提示：")
    print("  --pull        拉全部崩溃日志")
    print("  --match X     只拉名字匹配正则 X 的")
    print("  --latest      拉最新并直接解析")
    print("  --app-files   拉 CrashBox 自己的 applog/selfcrash/KSCrash")
    print("  --watch       实时等新崩溃出现")
    return 0


if __name__ == "__main__":
    sys.exit(main())
