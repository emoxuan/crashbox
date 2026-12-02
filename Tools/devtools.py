"""调试辅助：把 pymobiledevice3 里对 iOS 调试最有用的几条串起来。

设计原则：
    能用「不需要 Developer Mode / 不需要 DDI」的能力就只用这些。
    TrollStore 设备上开 Developer Mode 很麻烦，能避开就避开。

已验证可用的（iOS 16.4.1 + TrollStore，无越狱，无 Developer Mode）：
    processes ps / pgrep      列进程、查 App 是否在跑
    syslog live               实时系统日志（可按进程过滤）
    crash ls / pull / parse   崩溃报告
    afc                       设备共享媒体区
    lockdown info             设备信息
    notification              发 Darwin 通知
    pcap                      抓设备网络包

需要 Developer Mode + DDI 的（本机未开，会失败）：
    developer screenshot      截图
    developer debugserver     LLDB 附加
    developer accessibility   无障碍元素树
    developer wda             WebDriverAgent
"""

import argparse
import os
import subprocess
import sys
import time

# Windows 控制台默认是 cp936(GBK)，设备日志里有大量非 GBK 字符
# （emoji、其他语言的 App 名、私有区字符）。
# 不换掉 stdout 就会在打印时抛 UnicodeEncodeError 直接中断。
if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
if hasattr(sys.stderr, "reconfigure"):
    sys.stderr.reconfigure(encoding="utf-8", errors="replace")

PY = sys.executable


def cmd(args):
    return [PY, "-m", "pymobiledevice3"] + args


def run(args, show=True):
    p = subprocess.run(cmd(args), capture_output=True, text=True,
                       encoding="utf-8", errors="replace")
    if show:
        out = (p.stdout or "").strip()
        if out:
            print(out)
        if p.returncode != 0 and p.stderr.strip():
            print("stderr:", p.stderr.strip()[:500])
    return p.returncode, p.stdout or ""


def main():
    ap = argparse.ArgumentParser(
        description="设备调试辅助（不需要 Developer Mode 的那些能力）")
    sub = ap.add_subparsers(dest="what")

    sub.add_parser("info", help="设备 / 进程概况")
    p1 = sub.add_parser("log", help="实时日志")
    p1.add_argument("-p", "--process", default=None, help="只看某个进程，如 CrashBox")
    p1.add_argument("-m", "--match", action="append", default=[], help="只保留含该文本的行（可多次）")
    p1.add_argument("-o", "--out", default=None, help="同时写文件")
    p1.add_argument("-t", "--seconds", type=int, default=0,
                    help="跑多少秒后自动停（0 = 一直跑，Ctrl+C）")

    p2 = sub.add_parser("crash", help="崩溃报告")
    p2.add_argument("--pull", action="store_true")
    p2.add_argument("--latest", action="store_true")
    p2.add_argument("--out", default="crash-out")

    p3 = sub.add_parser("run", help="跟着 App 跑，退出时自动收集崩溃")
    p3.add_argument("--process", default="CrashBox")
    p3.add_argument("--seconds", type=int, default=60)

    args = ap.parse_args()
    if not args.what:
        ap.print_help()
        return 0

    if args.what == "info":
        print("=== 设备 ===")
        run(["lockdown", "info"])
        print("\n=== 进程数 ===")
        rc, out = run(["processes", "ps"], show=False)
        print("  共 %d 个" % len(out.splitlines()))
        return 0

    if args.what == "log":
        a = ["syslog", "live"]
        if args.process:
            a += ["--process-name", args.process]
        for m in args.match:
            a += ["--match", m]
        if args.out:
            a += ["--out", args.out]

        if args.seconds <= 0:
            print("实时日志（Ctrl+C 退出）…")
            return subprocess.call(cmd(a))

        print("采集 %d 秒…" % args.seconds)
        pr = subprocess.Popen(cmd(a), stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, text=True,
                              encoding="utf-8", errors="replace")
        t0 = time.time()
        lines = []
        try:
            for line in pr.stdout:
                lines.append(line.rstrip())
                if time.time() - t0 >= args.seconds:
                    break
        finally:
            pr.terminate()
            try:
                pr.wait(timeout=5)
            except Exception:
                pr.kill()
        print("共 %d 行\n" % len(lines))
        for l in lines[:60]:
            print("  " + l[:180])
        if args.out:
            with open(args.out, "w", encoding="utf-8") as f:
                f.write("\n".join(lines))
            print("\n已写入 %s" % args.out)
        return 0

    if args.what == "crash":
        if args.pull or args.latest:
            os.makedirs(args.out, exist_ok=True)
            run(["crash", "pull", args.out, "--match", "CrashBox"], show=False)
            print("已拉到 %s" % args.out)
        if args.latest:
            print()
            # 必须带 --match，否则 parse-latest 会解析「全局最新」的那份，
            # 很可能是别的 App 的崩溃（实测拿到过 diagnosticd 的）
            run(["crash", "parse-latest", "--match", "CrashBox"])
        else:
            run(["crash", "ls"])
        return 0

    if args.what == "run":
        # 边看日志边等崩溃；退出后自动拉最新崩溃
        print("跟着 %s 采集 %d 秒日志…" % (args.process, args.seconds))
        a = ["syslog", "live", "--process-name", args.process]
        pr = subprocess.Popen(cmd(a), stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, text=True,
                              encoding="utf-8", errors="replace")
        t0 = time.time()
        n = 0
        log_path = "%s-run-%s.log" % (
            args.process, time.strftime("%Y%m%d-%H%M%S"))
        with open(log_path, "w", encoding="utf-8") as f:
            try:
                for line in pr.stdout:
                    f.write(line)
                    n += 1
                    if n % 200 == 0:
                        print("  %d 行…" % n, end="\r", flush=True)
                    if time.time() - t0 >= args.seconds:
                        break
            finally:
                pr.terminate()
                try:
                    pr.wait(timeout=5)
                except Exception:
                    pr.kill()
        print("\n日志 %d 行 → %s" % (n, log_path))

        print("\n检查是否产生新崩溃…")
        os.makedirs("crash-out", exist_ok=True)
        run(["crash", "pull", "crash-out", "--match", args.process], show=False)
        # 同上：parse-latest 必须带 --match
        run(["crash", "parse-latest", "--match", args.process])
        return 0

    return 0


if __name__ == "__main__":
    sys.exit(main())
