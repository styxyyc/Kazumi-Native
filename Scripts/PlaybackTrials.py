"""Run playback probes against an ephemeral loopback fixture, never a Mac GUI host."""
import argparse
from collections import Counter, defaultdict
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import os
from pathlib import Path
import platform
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import uuid

ROOT = Path(__file__).resolve().parents[1]
SAMPLE = ROOT / "Kazumi/Resources/Dusk.mp4"
SUPPORT = ["PlaybackLab", "PlaybackFootprint", "PlaybackRaces", "PlaybackDeadlines", "PlaybackStreamTrials"]
OUTPUT = ROOT / ".builds/PlaybackTrials"


def run(*args, timeout=800, **kwargs):
    subprocess.run([str(arg) for arg in args], check=True, timeout=timeout, cwd=ROOT, **kwargs)


@contextmanager
def local_hls(mode, expected):
    if mode == "quick":
        yield 0
        return

    with tempfile.TemporaryDirectory(prefix="hls-", dir=OUTPUT) as folder:
        run("nice", "-n", "15", "xcrun", "swift", "Scripts/SegmentFixture.swift", SAMPLE, folder)
        files = {p.name: p.read_bytes() for p in Path(folder).iterdir()
                 if p.name in {"Dusk.m3u8", "init.mp4"} or p.suffix == ".m4s"}
    assert len(files) == 12
    records = defaultdict(Counter)
    lock = threading.Lock()
    stop = threading.Event()

    class Stream(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            path = re.fullmatch(r"/([0-9A-Fa-f-]{36})/(primary|good|broken)/([a-zA-Z0-9.]+)", self.path)
            if not path or path[3] not in files:
                return self.send_error(404)
            key, route, name = path.groups()
            with lock:
                records[key][route, name] += 1
                if route == "primary" and name == "2.m4s" and records[key][route, name] == 1:
                    print("KAZUMI_FAULT trial=" + str(len(records)), flush=True)
            if route == "broken":
                return self.send_error(410)
            data = files[name]
            mime = "application/vnd.apple.mpegurl" if name.endswith("m3u8") else "video/mp4"
            self.send_response(200)
            self.send_header("Content-Type", mime)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            try:
                if route == "primary" and name == "2.m4s":
                    self.wfile.write(data[:2048])
                    # Stall only this trial. Later trials have different media URLs.
                    stop.wait(55)
                else:
                    self.wfile.write(data)
            except (ConnectionResetError, BrokenPipeError):
                pass

    with ThreadingHTTPServer(("127.0.0.1", 0), Stream) as server:
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            yield server.server_port
        finally:
            stop.set()
            server.shutdown()
            worker.join(timeout=3)
            with lock:
                for route in ("primary", "good", "broken"):
                    manifest = sum(bool(v[route, "Dusk.m3u8"]) for v in records.values())
                    fragments = sum(bool(v[route, "0.m4s"]) for v in records.values())
                    print(f"KAZUMI_HTTP source={route} manifest={manifest} first={fragments}")
    with lock:
        held = sum(bool(v["primary", "2.m4s"]) for v in records.values())
        rejected = sum(bool(v["broken", "Dusk.m3u8"]) for v in records.values())
        decoded = sum(any(r == "good" and n.endswith(".m4s") for r, n in v) for v in records.values())
        print(f"KAZUMI_FIXTURE trials={len(records)} stalls={held} missing={rejected} served={decoded}")
        if not (len(records) == held == expected * 2 and rejected == decoded == expected):
            raise SystemExit("各轮未实际请求预期清单或分片，本轮不可计为通过。")


def mac_command(reuse):
    if not reuse:
        run("bash", "Scripts/CheckMac.sh")
    build = ROOT / ".builds/mac-background/DerivedData/Build"
    products = build / "Products/Debug"
    library = products / "KazumiMac.app/Contents/MacOS"
    module_map = build / "Intermediates.noindex/GeneratedModuleMaps/CXPath.modulemap"
    destination = OUTPUT / "PlaybackTrials"
    run("nice", "-n", "15", "xcrun", "--sdk", "macosx", "swiftc", "-parse-as-library", "-j", "2",
        "-D", "DEBUG", "-D", "PLAYBACK_COMMAND_LINE", "-swift-version", "6", "-target", platform.machine() + "-apple-macosx26.0",
        "-I", products, "-I", products / "include", "-Xcc", "-fmodule-map-file=" + str(module_map),
        "-Xlinker", "-rpath", "-Xlinker", library, library / "KazumiMac.debug.dylib",
        "Scripts/PlaybackTrials.swift", "KazumiMacTests/PlaybackCancellationTests.swift",
        *[f"KazumiTests/{p}.swift" for p in SUPPORT], "-o", destination)
    return ["nice", "-n", "15", str(destination), "--verify-mac-playback", str(SAMPLE)]


@contextmanager
def device(family):
    # Request a new device even if the user has an emulator of the same type.
    ident = subprocess.check_output(
        [sys.executable, "Scripts/CI/simulator.py", family, "--temporary"], cwd=ROOT, text=True).strip()
    uuid.UUID(ident)
    try:
        run("xcrun", "simctl", "bootstatus", ident, "-b", timeout=300, stdout=subprocess.DEVNULL)
        yield "platform=iOS Simulator,id=" + ident
    finally:
        subprocess.run(["xcrun", "simctl", "shutdown", ident], check=False, stderr=subprocess.DEVNULL)
        run("xcrun", "simctl", "delete", ident)


def products_for(args, destination):
    derived = ROOT / f".builds/ci-{args.platform}/DerivedData"
    if not args.reuse:
        run("xcodebuild", "-quiet", "-project", "Kazumi.xcodeproj", "-scheme", "Kazumi",
            "-configuration", "Debug", "-derivedDataPath", derived, "-disableAutomaticPackageResolution",
            "-jobs", "2", "COMPILER_INDEX_STORE_ENABLE=NO", "-destination", destination, "build-for-testing")
    plans = list((derived / "Build/Products").glob("Kazumi_iphonesimulator*.xctestrun"))
    if len(plans) != 1:
        raise SystemExit("无法确定唯一的模拟器测试产物。请在指定设备构建后重试。")
    return plans[0]


@contextmanager
def plan_for(original, port, count):
    data = plistlib.loads(original.read_bytes())
    # __TESTROOT__ in the plan is relative to its file, not the working directory.
    env = {"KAZUMI_TRIAL_PORT": str(port), "KAZUMI_TRIAL_COUNT": str(count)}
    targets = [data["KazumiTests"]] if "KazumiTests" in data else [
        t for c in data["TestConfigurations"] for t in c["TestTargets"] if t["BlueprintName"] == "KazumiTests"]
    if len(targets) != 1:
        raise SystemExit("缺少唯一的应用单元测试目标。")
    targets[0].setdefault("EnvironmentVariables", {}).update(env)
    with tempfile.NamedTemporaryFile(dir=original.parent, suffix=".xctestrun") as plan:
        plistlib.dump(data, plan)
        plan.flush()
        yield plan.name


def capture(command, report, args):
    # Do not persist xcodebuild output, device identifiers, addresses or raw AV errors in the metrics.
    lines = []
    with tempfile.TemporaryFile(mode="w+", encoding="utf-8") as log:
        with subprocess.Popen(command, cwd=ROOT, stdout=log, stderr=subprocess.STDOUT) as proc:
            limit = time.monotonic() + 180 + 100 * args.count
            while proc.poll() is None:
                if time.monotonic() > limit or shutil.disk_usage(OUTPUT).free < 2 * 1024**3:
                    proc.terminate()
                    try:
                        proc.wait(timeout=15)
                    except subprocess.TimeoutExpired:
                        proc.kill()
                    break
                time.sleep(0.5)
        log.seek(0)
        for line in log:
            match = re.search(r"KAZUMI_(?:SWITCHES|GROUP|MEMORY|RACE|TRIAL|PROBE|ASSERT)\b.*", line)
            if match:
                lines.append(match[0].strip())
                print(lines[-1], flush=True)
        report.write_text("\n".join(lines) + "\n", encoding="utf-8")
        if proc.returncode:
            raise SystemExit("用例失败或执行中断。请核对本轮的汇总和本机结果包。")
    if args.suite != "stream":
        races = ["drag=passed", "switch=passed lateFailure=false", "switch=passed lateFailure=true",
                 "sheet=passed", "warmMs=699", "warmMs=701", "deadlineSeconds=8", "deadlineSeconds=12"]
        races.append("cancelledDrag=passed" if args.platform == "mac" else "foreground=passed")
        missing = [case for case in races if not any(s.startswith("KAZUMI_RACE " + case) for s in lines)]
        if missing:
            raise SystemExit("缺少竞态用例结果 " + ", ".join(missing))
        if not any(re.match(r"KAZUMI_SWITCHES count=30 reopens=2 released=[1-9][0-9]* alive=0 ", s)
                   for s in lines):
            raise SystemExit("未执行切集释放验证。")
    if args.suite != "quick":
        if not any(s.startswith("KAZUMI_MEMORY footprintKiB=") for s in lines):
            raise SystemExit("缺少回环内存趋势。")
        for group, outcome in [("primary", "recovered"), ("backup", "rejected")]:
            trials = [s for s in lines if s.startswith(f"KAZUMI_TRIAL group={group} ")]
            if len(trials) != args.count or any(f"outcome={outcome} " not in s for s in trials):
                raise SystemExit("回环样本数量或结果不符。")


def mobile(args, report):
    with device(args.platform) as destination:
        original = products_for(args, destination)
        if args.settle:
            until = time.monotonic() + args.settle
            while time.monotonic() < until and os.getloadavg()[0] > 16:
                if shutil.disk_usage(OUTPUT).free < 3 * 1024**3:
                    raise SystemExit("可用空间不足，未执行设备测试。")
                time.sleep(5)
        tests = []
        if args.suite != "stream":
            tests.append("-only-testing:KazumiTests/PlaybackSafetyTests")
        if args.suite != "quick":
            tests.append("-only-testing:KazumiTests/PlaybackLoopbackTests")
        with local_hls(args.suite, args.count) as port, plan_for(original, port, args.count) as plan:
            capture(["xcodebuild", "test-without-building", "-xctestrun", plan, "-destination", destination,
                     "-parallel-testing-enabled", "NO", "-resultBundlePath", str(report.with_suffix(".xcresult")),
                     *tests], report, args)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("platform", choices=["mac", "phone", "pad"])
    parser.add_argument("--suite", choices=["quick", "stream", "all"], default="all")
    parser.add_argument("--count", type=int, default=10, choices=range(1, 11), help="每组次数，验收必须为 10")
    parser.add_argument("--reuse", action="store_true", help="复用刚刚为同一设备和源码构建的 Debug 产物")
    parser.add_argument("--settle", type=int, default=180, help="模拟器启动后等待主机负载回落的秒数上限")
    args = parser.parse_args()
    OUTPUT.mkdir(exist_ok=True, parents=True)
    report = OUTPUT / f"{args.platform}-{uuid.uuid4().hex[:12]}.txt"
    print("Playback report", report.name, flush=True)
    if args.platform == "mac":
        command = mac_command(args.reuse)
        with local_hls(args.suite, args.count) as port:
            capture(command + [str(port), str(args.count), args.suite], report, args)
    else:
        mobile(args, report)


if __name__ == "__main__":
    main()
