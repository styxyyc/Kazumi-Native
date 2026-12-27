"""Two-endpoint STARTTLS fixture. All state is temporary and all sockets stay on loopback."""
from contextlib import contextmanager
import json
from pathlib import Path
import socketserver
import ssl
import subprocess
import tempfile
import threading
import time

_CERTIFICATE_CONFIG = """[req]
distinguished_name = dn
[dn]
[ca]
basicConstraints = critical,CA:true,pathlen:0
keyUsage = critical,keyCertSign,cRLSign
subjectKeyIdentifier = hash
[leaf]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature,keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName = IP:127.0.0.1,DNS:localhost
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid,issuer
"""


def make_context():
    """No certificate or private key gets installed on the host, in a simulator or in the app."""
    with tempfile.TemporaryDirectory(prefix="kazumi-fixture-") as folder:
        def openssl(*args):
            subprocess.run(["/usr/bin/openssl", *args], cwd=folder, check=True,
                           stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, timeout=15)
        work = Path(folder)
        (work / "server.cnf").write_text(_CERTIFICATE_CONFIG)
        openssl("req","-new","-newkey","rsa:2048","-nodes","-sha256","-x509","-days","1",
                "-subj","/CN=Kazumi Local Test CA","-config","server.cnf","-extensions","ca",
                "-keyout","ca.key","-out","ca.pem")
        openssl("req","-new","-newkey","rsa:2048","-nodes","-sha256","-config","server.cnf",
                "-subj","/CN=localhost","-keyout","server.key","-out","request.csr")
        openssl("x509","-req","-in","request.csr","-CA","ca.pem","-CAkey","ca.key","-CAcreateserial",
                "-days","1","-sha256","-out","server.pem","-extfile","server.cnf","-extensions","leaf")
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.minimum_version = ssl.TLSVersion.TLSv1_2
        context.load_cert_chain(str(work / "server.pem"), str(work / "server.key"))
        return context, ssl.PEM_cert_to_DER_cert((work / "ca.pem").read_text())


class Loopback(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


def encode(value):
    return json.dumps(value, separators=(",", ":")).encode("utf-8") + b"\r\n"


class Room:
    def __init__(self):
        self.watchers = set()
        self.position = 0.0
        self.paused = True
        self.actor = None
        self.start = time.monotonic()

    def send_state(self, peer, ack=None, seek=False):
        now = time.monotonic()
        size = self.position + (0 if self.paused else now - self.start)
        body = {"playstate":{"paused":self.paused, "position":size, "doSeek":seek, "setBy":self.actor},
                "ping":{"latencyCalculation":now}}
        if peer.ping is not None:
            stamp, then = peer.ping
            body["ping"]["clientLatencyCalculation"] = stamp + now - then
            peer.ping = None
        if ack:
            body["ignoringOnTheFly"] = {"client":ack}
        peer.send({"State":body})

    def list(self):
        for peer in self.watchers:
            peer.send({"List":{peer.name:{p.nick:{} for p in self.watchers}}})


class Handler(socketserver.BaseRequestHandler):
    def send(self, message):
        try:
            self.secure.sendall(encode(message))
        except OSError:
            pass

    def handle(self):
        self.request.settimeout(15.0)
        self.name, self.ping = "", None
        try:
            with self.request.makefile("rb", buffering=0) as initial:
                if json.loads(initial.readline(1024)) != {"TLS":{"startTLS":"send"}}:
                    return
            if self.server.server_address[1] == 18377:
                self.request.sendall(encode({"TLS":{"startTLS":"false"}}))
                return
            # Force segmentation of the upgrade record.
            answer = encode({"TLS":{"startTLS":"true"}})
            self.request.sendall(answer[:7])
            time.sleep(0.05)
            self.request.sendall(answer[7:])
            with self.server.context.wrap_socket(self.request,server_side=True) as secure, \
                    secure.makefile("rb") as input_stream:
                self.secure = secure
                hello = json.loads(input_stream.readline(4096))["Hello"]
                self.nick, self.name = hello["username"], hello["room"]["name"]
                if set(hello) != {"version","room","features","username"} or not self.name:
                    return
                with self.server.guard:
                    room = self.server.rooms.setdefault(self.name, Room())
                    self.send({"Set":{"playlist":{"files":["ignored"]}}})
                    self.send({"Hello":{"username":self.nick,"room":{"name":self.name},"version":"1.7.0"}})
                    room.watchers.add(self)
                    room.list()
                    print("Local Syncplay test participant connected over TLS",flush=True)
                while True:
                    line = input_stream.readline(65538)
                    if not line:
                        break
                    message = json.loads(line)
                    with self.server.guard:
                        if "Set" in message:
                            info = message["Set"]["file"]
                            if set(info) != {"duration","name","size"} or info["size"] != 0 or info["name"] != "video":
                                raise ValueError("unexpected media descriptor")
                        elif "List" in message:
                            room.list()
                            room.send_state(self)
                        elif "State" in message:
                            state = message["State"]
                            self.ping = state["ping"]["clientLatencyCalculation"], time.monotonic()
                            ack = state.get("ignoringOnTheFly",{}).get("client")
                            if ack and "playstate" in state:
                                update = state["playstate"]
                                room.actor = self.nick
                                room.paused = update["paused"]
                                room.position = update["position"]
                                room.start = time.monotonic()
                                for peer in room.watchers:
                                    room.send_state(peer, ack if peer is self else None, update["doSeek"])
                        else:
                            return
        except (OSError, ValueError, KeyError, TypeError):
            pass
        finally:
            with self.server.guard:
                room = self.server.rooms.get(self.name)
                if room is not None:
                    room.watchers.discard(self)
                    if room.watchers:
                        room.list()
                    else:
                        self.server.rooms.pop(self.name)


@contextmanager
def syncplay(files):
    context, root = make_context()
    with Loopback(("127.0.0.1",18376),Handler) as valid, Loopback(("127.0.0.1",18377),Handler) as reject:
        def send_ticks():
            while not done.wait(1.0):
                with valid.guard:
                    for room in valid.rooms.values():
                        for peer in room.watchers:
                            room.send_state(peer)
        done = threading.Event()
        for server in (valid,reject):
            server.context = context
            server.rooms = {}
            server.guard = threading.Lock()
            threading.Thread(target=server.serve_forever,daemon=True).start()
        threading.Thread(target=send_ticks,daemon=True).start()
        files["/local-ca.der"] = root
        try:
            yield
        finally:
            done.set()
            valid.shutdown()
            reject.shutdown()
