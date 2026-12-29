"""Measure release binaries on macOS. Run make build first."""
import argparse
import math
import os
from pathlib import Path
import statistics
import subprocess as sp
import tempfile
import threading
import time

ROOT = Path(__file__).resolve().parents[1]
BIN = ROOT / ".build/release"
CLI = BIN / "winch"
SWITCH = BIN / "winch-switch"
clock = time.perf_counter


def measure(proc, start, allowed=(0,)):
    _, status, usage = os.wait4(proc.pid, 0)
    elapsed = (clock() - start) * 1000
    proc.returncode = os.waitstatus_to_exitcode(status)
    if proc.returncode not in allowed:
        raise sp.CalledProcessError(proc.returncode, proc.args)
    return dict(wall=elapsed, cpu=(usage.ru_utime + usage.ru_stime) * 1000,
                rss=usage.ru_maxrss / 1024**2)


def command(*args):
    start = clock()
    with sp.Popen([CLI, *args], stdin=sp.DEVNULL, stdout=sp.DEVNULL) as proc:
        return measure(proc, start, (0, 1) if args == ("-check-accessibility",) else (0,))


def report(name, runs, sample):
    sample(0)  # warm-up
    rows = [row for i in range(1, runs + 1) if (row := sample(i)) is not None]
    if len(rows) < runs:
        print(name, "completed:", len(rows), "of", runs, flush=True)
    if not rows:
        raise RuntimeError("No complete samples. Check switcher focus and permissions.")
    for key in rows[0]:
        values = sorted(row[key] for row in rows)
        p95 = values[math.ceil(.95 * len(values)) - 1]
        print(f"{name:20} {key:14} {statistics.median(values):8.2f} {p95:8.2f}", flush=True)


def picker(helper, cold):
    time.sleep(.3)  # let macOS restore focus before opening the next picker
    env = dict(os.environ, WINCH_SWITCH_DISCOVERY_TIMING="1", WINCH_PREVIEW_TIMING="cold" if cold else "1")
    start = clock()
    with sp.Popen([SWITCH], env=env, stdin=sp.DEVNULL, stderr=sp.PIPE, text=True) as proc:
        timeout = threading.Timer(6, proc.kill)
        timeout.start()
        events = {}
        tab = escape = None

        def cycle():
            nonlocal tab
            tab = clock()
            print(proc.pid, "tab", file=helper.stdin, flush=True)

        timer = threading.Timer(1, cycle)
        try:
            for line in proc.stderr:
                now = clock()
                if line.startswith("winch-discovery "):
                    events["discovery"] = (now - start) * 1000
                elif line.startswith("winch-panel "):
                    _, event, visible, ready = line.split()
                    if event == "ordered":
                        timer.start()
                        events["panel"] = (now - start) * 1000
                        events["visible"] = int(visible.split("=")[1])
                        events["at_open"] = int(ready.split("=")[1])
                    if "panel" in events and ready != "ready=0" and "preview" not in events:
                        events["preview"] = (now - start) * 1000
                    if event == "tab" and tab is not None:
                        events["tab"] = (now - tab) * 1000
                        escape = clock()
                        print(proc.pid, "escape", file=helper.stdin, flush=True)
                elif not line.startswith("winch-preview "):
                    print(line.rstrip())
            metrics = measure(proc, start)
            if escape is None:
                print("Closed before Tab", events, flush=True)
                return None
            if "preview" not in events:
                raise RuntimeError("No visible preview before dismissal. Check Screen Recording access.")
            events["escape_exit"] = (clock() - escape) * 1000
            return dict(events, cpu=metrics["cpu"], rss=metrics["rss"])
        finally:
            timer.cancel()
            timeout.cancel()
            if proc.returncode is None:
                proc.kill()


def desktop(count, runs, fixture):
    with sp.Popen([fixture, str(count)],
                  stdin=sp.PIPE, stdout=sp.PIPE, text=True) as helper:
        try:
            ids = helper.stdout.readline().split()
            for _ in range(20):
                time.sleep(.1)
                found = sp.run([CLI, "find", "-pid", str(helper.pid)], stdout=sp.PIPE, text=True)
                if len(ids) == count and set(ids) <= set(found.stdout.split()):
                    break
            else:
                raise RuntimeError("Could not verify temporary windows")
            print("Listed windows:", len(sp.check_output([CLI, "list"]).splitlines()))
            report("list", runs, lambda _: command("list"))
            report("find", runs, lambda _: command("find", "-pid", str(helper.pid)))
            report("focus", runs, lambda i: command("focus", "-id", ids[i % 2]))
            report("id", runs, lambda _: command("id"))
            report("inspect", runs, lambda _: command("inspect", "-id", ids[0]))
            report("move", runs, lambda i: command("move", ("left", "right")[i % 2], "-id", ids[0]))
            report("snap", runs, lambda i: command("snap", ("left", "right")[i % 2], "-id", ids[0]))

            def undo(i):
                command("move", ("right", "left")[i % 2], "-id", ids[1])
                return command("undo", "-id", ids[1])

            report("undo", runs, undo)
            report("switch cold", runs, lambda _: picker(helper, True))
            report("switch warm", runs, lambda _: picker(helper, False))
        finally:
            helper.stdin.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("-n", type=int, default=30, help="samples per case")
    parser.add_argument("--desktop", type=int, metavar="N", help="open N temporary windows, change focus and drive the switcher")
    args = parser.parse_args()
    if args.n < 1 or (args.desktop is not None and not 2 <= args.desktop <= 50):
        parser.error("Use positive sample counts and 2–50 temporary windows")
    print(sp.check_output([CLI, "-version"], text=True).strip(), "samples", args.n)
    print("Accessibility:", sp.call([CLI, "-check-accessibility"]) == 0)
    print("Times in ms, peak RSS in MiB, card counts in units. Median / p95")
    if args.desktop:
        with tempfile.TemporaryDirectory() as folder:
            fixture = Path(folder) / "BenchmarkWindows"
            sp.run(["swiftc", ROOT / "scripts/BenchmarkWindows.swift", "-o", fixture], check=True)
            desktop(args.desktop, args.n, fixture)
    else:
        for option in ("-version", "-help", "-check-accessibility"):
            report(option, args.n, lambda _: command(option))
