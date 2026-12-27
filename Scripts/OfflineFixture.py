"""Offer only test responses on loopback. Never forward requests to another host."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import sys
import threading
import time
import re

sys.dont_write_bytecode = True
from SyncplayFixture import syncplay
import RendererFixture

root = Path(".builds/hls")
movie = Path("Kazumi/Resources/Dusk.mp4")
master = b"""#EXTM3U
#EXT-X-VERSION:7
#EXT-X-INDEPENDENT-SEGMENTS
#EXT-X-STREAM-INF:BANDWIDTH=1250000,RESOLUTION=1280x720,CODECS="avc1.64001f"
Dusk.m3u8
"""
files = {"/" + path.name: path.read_bytes() for path in root.iterdir()
         if path.is_file() and path.suffix in {".m3u8", ".mp4", ".m4s", ".vtt"} and not path.is_symlink()}
files.update({"/Master.m3u8": master, "/Dusk.mp4": movie.read_bytes(),
              "/Slow.mp4": movie.read_bytes(), "/ready": b"kazumi-local-v1"})
assert "/Dusk.m3u8" in files and "/init.mp4" in files
# Play the opening eight seconds normally, then hold the third media segment.
# Only this playlist sees the delay, including when download tests run next.
files["/Wait.m3u8"] = files["/Dusk.m3u8"].replace(b"\n2.m4s", b"\nwaiting.m4s", 1)
files["/waiting.m4s"] = files["/2.m4s"]
receiver = RendererFixture.Renderer()
files[RendererFixture.location] = RendererFixture.description

class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_HEAD(self):
        self.send_data(True)

    def do_GET(self):
        self.send_data(False)

    def do_POST(self):
        receiver.post(self)

    def do_CONNECT(self):
        # Confirm the app used the configured connection endpoint, without opening a tunnel.
        proof = re.fullmatch(r"([a-f0-9-]{36})\.proxy-test\.invalid:443", self.path)
        if proof and not self.headers.get("Proxy-Authorization") and not self.headers.get("Authorization"):
            files["/proxy-result-" + proof[1]] = b"connect-received"
            print("CONNECT test received, deliberately rejected",flush=True)
        self.send_error(403)

    def send_data(self, head):
        print(self.command, self.path if self.path in files else "missing", flush=True)
        if self.path not in files:
            self.send_error(404)
            return
        data = files[self.path]
        size = len(data)
        kind = "application/vnd.apple.mpegurl" if self.path.endswith(".m3u8") else "video/mp4"
        if self.path.endswith(".vtt"):
            kind = "text/vtt; charset=utf-8"
        if self.path.endswith(".xml"):
            kind = "text/xml; charset=utf-8"
        if self.path.startswith(("/silence", "/audio")):
            kind = "audio/mp4"
        byte_range = self.headers.get("Range", "")
        if byte_range.startswith("bytes=") and "," not in byte_range:
            first, last = byte_range[6:].split("-")
            start = int(first or "0")
            end = min(size - 1, int(last or size - 1))
            if start > end:
                self.send_error(416)
                return
            self.send_response(206)
            self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
            data = data[start:end+1]
        else:
            self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        if not head:
            try:
                if self.path == "/waiting.m4s":
                    lead = min(len(data), 1024)
                    for i in range(0, lead, 128):
                        self.wfile.write(data[i:min(i+128, lead)])
                        self.wfile.flush()
                        time.sleep(3)
                    self.wfile.write(data[lead:])
                elif self.path == "/Slow.mp4":
                    chunk = max(256, len(data) // 64)
                    for i in range(0, len(data), chunk):
                        self.wfile.write(data[i:i+chunk])
                        self.wfile.flush()
                        time.sleep(0.45)
                else:
                    self.wfile.write(data)
            except (BrokenPipeError, ConnectionResetError):
                pass

seconds = int(sys.argv[1]) if len(sys.argv) > 1 else 240
run = sys.argv[2] if len(sys.argv) > 2 else ""
if run and not run.isalnum():
    raise ValueError("Expected the alphanumeric name of an Xcode test log")

def stop_when_complete(server):
    """Only read the tail of the current local test log, so normal runs close the port early."""
    log = Path(".builds") / (run + ".log")
    while True:
        time.sleep(2)
        if not log.is_file() or log.is_symlink():
            continue
        with log.open("rb") as reader:
            reader.seek(max(0, log.stat().st_size - 4096))
            tail = reader.read(4096)
        if b"** TEST SUCCEEDED **" in tail or b"** TEST FAILED **" in tail:
            server.shutdown()
            return

with ThreadingHTTPServer(("127.0.0.1",18374), Handler) as fixture, syncplay(files):
    stop = threading.Timer(seconds, fixture.shutdown)
    stop.daemon = True
    stop.start()
    if run:
        threading.Thread(target=stop_when_complete, args=(fixture,), daemon=True).start()
    print("Serving original test clips on 127.0.0.1 for", seconds,"seconds",flush=True)
    fixture.serve_forever()
