#!/usr/bin/env python3
"""Compare Rivet with rootless Podman on identical root filesystems.

Usage: bench/bench.py ALPINE.tar.gz DEBIAN.tar.gz STORE_DIR
STORE_DIR must be on the same filesystem as Podman's storage. Images and
containers it creates are named rivet-bench-* and removed through each engine.
Prints JSON; bench/chart.py turns it into the README chart.
"""
import json, os, platform, statistics, subprocess, sys, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RIVET = os.path.join(ROOT, "rivet")
TARS = dict(zip(("alpine", "debian"), sys.argv[1:3]))
ENV = dict(os.environ, RIVET_HOME=os.path.abspath(sys.argv[3]))
ENGINES = {"rivet": [RIVET], "podman": ["podman"]}
NAME = "rivet-bench-{}".format


def call(command, stdin=None):
    """Run a command that must succeed and return its wall time in ms."""
    start = time.perf_counter()
    subprocess.run(command, stdin=stdin, stdout=subprocess.DEVNULL,
                   stderr=subprocess.PIPE, env=ENV, check=True)
    return (time.perf_counter() - start) * 1000


def load(engine, distro):
    verb = ["load", NAME(distro)] if engine == "rivet" else ["import", "-", NAME(distro)]
    with open(TARS[distro], "rb") as tar:
        return call(ENGINES[engine] + verb, tar)


def compare(count, action, before=None, warmup=1):
    """Alternate engines so drift in system load hits both equally."""
    times = {engine: [] for engine in ENGINES}
    for i in range(count + warmup):
        for engine in ENGINES:
            if before:
                before(engine)
            elapsed = action(engine)
            if i >= warmup:
                times[engine].append(elapsed)
    return {e: {"median": round(statistics.median(t), 1), "min": round(min(t), 1),
                "max": round(max(t), 1), "runs": count} for e, t in times.items()}


def run(distro):
    return lambda e: call(ENGINES[e] + ["run", "--rm", "--network", "none", NAME(distro), "/bin/true"])


def monitor_kib():
    """Memory of the per-container processes each engine leaves running."""
    totals = {engine: [0, 0] for engine in ENGINES}  # processes, KiB
    for pid in filter(str.isdigit, os.listdir("/proc")):
        try:
            exe = os.readlink(f"/proc/{pid}/exe")
        except OSError:
            continue  # another user's process, or one that just exited
        engine = "rivet" if exe == RIVET else "podman" if exe.endswith("/conmon") else None
        if engine:
            with open(f"/proc/{pid}/smaps_rollup") as f:
                totals[engine][1] += next(int(l.split()[1]) for l in f if l.startswith("Pss:"))
            totals[engine][0] += 1
    return totals


results = {}
for distro in TARS:
    remove = lambda e: subprocess.run(ENGINES[e] + ["rmi", NAME(distro)], env=ENV, capture_output=True)
    results[f"load {distro}"] = compare(3, lambda e: load(e, distro), remove, warmup=0)
results["run alpine"] = compare(15, run("alpine"))
results["run debian"] = compare(10, run("debian"))
idle = monitor_kib()
for command in ENGINES.values():
    call(command + ["run", "-d", "--name", NAME("idle"), "--network", "none", NAME("alpine"), "/bin/sleep", "600"])
time.sleep(3)  # let startup helpers exit
busy = monitor_kib()
results["monitor"] = {e: {"processes": busy[e][0] - idle[e][0], "pss_kib": busy[e][1] - idle[e][1]}
                      for e in ENGINES}
results["exec"] = compare(20, lambda e: call(ENGINES[e] + ["exec", NAME("idle"), "/bin/true"]))
for command in ENGINES.values():
    call(command + ["rm", "-f", NAME("idle")])
    for distro in TARS:
        call(command + ["rmi", NAME(distro)])
results["binary_bytes"] = os.path.getsize(RIVET)
results["host"] = {"kernel": platform.release(), "podman": subprocess.check_output(["podman", "--version"], text=True).strip()}
print(json.dumps(results, indent=1))
