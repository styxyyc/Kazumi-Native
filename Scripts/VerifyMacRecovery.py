"""Test real HLS starvation on loopback using only the bundled silent sample."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess
import threading

root = Path(__file__).resolve().parent.parent
work = root / ".builds/mac-background"
check = work / "VerifyMacPlayback"
if not check.is_file():
    raise SystemExit("请先运行 bash Scripts/CheckMac.sh。")

with TemporaryDirectory(prefix="mac-recovery-", dir=work) as temp:
    directory = Path(temp)
    subprocess.run(
        ["nice", "-n", "15", "xcrun", "swift", "Scripts/SegmentFixture.swift", "Kazumi/Resources/Dusk.mp4", temp],
        check=True, timeout=60, cwd=root,
    )
    files = {"/" + path.name: path.read_bytes() for path in directory.iterdir()
             if path.name in {"Dusk.m3u8", "init.mp4"} or path.suffix == ".m4s"}

cases = ("stall", "resume", "provider", "pause", "scrub", "unavailable", "wrongCut", "disable")
files["/short.m3u8"] = files["/Dusk.m3u8"].split(b"\n4.m4s")[0] + b"\n4.m4s\n#EXT-X-ENDLIST\n"
for name in cases:
    files[f"/{name}.m3u8"] = files["/Dusk.m3u8"].replace(b"\n2.m4s", f"\n{name}.m4s".encode(), 1)
    files[f"/{name}.m4s"] = files["/2.m4s"]
files["/release"] = b"ok"
unblock = threading.Event()
done = threading.Event()


class Stream(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_GET(self):
        if self.path not in files:
            return self.send_error(404)
        if self.path == "/release":
            unblock.set()
        data = files[self.path]
        kind = ("application/vnd.apple.mpegurl" if self.path.endswith("m3u8")
                else "text/plain" if self.path == "/release" else "video/mp4")
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        try:
            # Leave the third four-second segment partially delivered.
            if self.path in {f"/{case}.m4s" for case in cases}:
                self.wfile.write(data[:2048])
                data = data[2048:]
                gate = unblock if self.path == "/resume.m4s" else done
                if not gate.wait(42) or done.is_set():
                    return
            self.wfile.write(data)
        except (BrokenPipeError, ConnectionResetError):
            pass


with ThreadingHTTPServer(("127.0.0.1", 0), Stream) as fixture:
    server = threading.Thread(target=fixture.serve_forever, daemon=True)
    server.start()
    try:
        subprocess.run(
            ["nice", "-n", "15", str(check), "--verify-mac-playback", "--loopback", str(fixture.server_port)],
            cwd=root, timeout=300, check=True,
        )
    finally:
        done.set()
        unblock.set()
        fixture.shutdown()
        server.join()
print("本机回环流已停止。")
