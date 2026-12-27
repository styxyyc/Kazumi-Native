"""Loopback-only UPnP media renderer for the project's explicit simulator tests.

No media is retrieved or forwarded. This validates the controller, not a particular TV.
"""
import html
import threading
import time
import xml.etree.ElementTree as ET

namespace = "urn:schemas-upnp-org:service:AVTransport:1"
envelope = "http://schemas.xmlsoap.org/soap/envelope/"
location = "/renderer/device.xml"
control = "/renderer/control"
video = "https://fixture-video.example.org/dusk.mp4?part=1&lang=zh"
description = f"""<?xml version="1.0" encoding="utf-8"?>
<root xmlns="urn:schemas-upnp-org:device-1-0">
 <specVersion><major>1</major><minor>0</minor></specVersion>
 <device>
  <deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType>
  <friendlyName>客厅电视 · 本机测试</friendlyName>
  <manufacturer>Local test network</manufacturer>
  <modelName>Renderer</modelName>
  <serviceList><service>
    <serviceType>{namespace}</serviceType>
    <serviceId>urn:upnp-org:serviceId:AVTransport</serviceId>
    <controlURL>{control}</controlURL>
  </service></serviceList>
 </device>
</root>""".encode("utf-8")


class Renderer:
    guard = threading.Lock()
    uri = ""
    state = "NO_MEDIA_PRESENT"
    position = 0.0
    begin = time.monotonic()

    def progress(self):
        if self.state == "PLAYING":
            seconds = self.position + time.monotonic() - self.begin
            if seconds >= 40:
                self.state = "STOPPED"
                self.position = 40
            return min(seconds,40)
        return self.position

    def execute(self, name, args):
        if name == "SetAVTransportURI":
            if args.get("CurrentURI") != video or args.get("CurrentURIMetaData") != "":
                return 716
            self.uri = video
            self.state = "STOPPED"
            self.position = 0
        elif name == "Play":
            if args.get("Speed") != "1" or self.uri != video:
                return 701
            if self.state != "PLAYING":
                self.begin = time.monotonic()
                self.state = "PLAYING"
        elif name == "Pause":
            self.position = self.progress()
            self.state = "PAUSED_PLAYBACK"
        elif name == "Seek":
            if args.get("Unit") != "REL_TIME":
                return 710
            h, m, s = map(int,args["Target"].split(":"))
            t = h*3600 + m*60 + s
            if t < 0 or t >= 40:
                return 711
            self.position = t
            self.begin = time.monotonic()
        elif name == "Stop":
            self.position = 0
            self.state = "STOPPED"
        elif name == "GetPositionInfo":
            return (f"<Track>1</Track><TrackDuration>00:00:40</TrackDuration>"
                    f"<TrackURI>{html.escape(self.uri)}</TrackURI><RelTime>00:00:{int(self.progress()):02d}</RelTime>")
        elif name == "GetTransportInfo":
            self.progress()
            return f"<CurrentTransportState>{self.state}</CurrentTransportState>"
        else:
            return 401
        return ""

    def post(self, request):
        if request.path != control or request.headers.get("Authorization") or request.headers.get("Cookie"):
            return request.send_error(403)
        try:
            length = int(request.headers.get("Content-Length","0"))
            if not 1 <= length <= 4096:
                return request.send_error(413)
            payload = request.rfile.read(length)
            if b"<!" in payload or b"\0" in payload:
                return request.send_error(400)
            body = ET.fromstring(payload).find("{" + envelope + "}Body")
            if body is None or len(body) != 1:
                return request.send_error(400)
            element = body[0]
            name = element.tag.rsplit("}",1)[-1]
            if element.tag != "{" + namespace + "}" + name:
                return request.send_error(400)
            if request.headers.get("SOAPACTION") != f'"{namespace}#{name}"':
                return request.send_error(400)
            args = {arg.tag: arg.text or "" for arg in element}
            if args.get("InstanceID") != "0":
                return request.send_error(400)
            with self.guard:
                response = self.execute(name,args)
        except (ET.ParseError,ValueError,KeyError):
            return request.send_error(400)
        print("Local renderer request",name,flush=True)
        fault = isinstance(response,int)
        if fault:
            content = ("<s:Fault><detail><UPnPError xmlns=\"urn:schemas-upnp-org:control-1-0\">"
                       f"<errorCode>{response}</errorCode></UPnPError></detail></s:Fault>")
        else:
            content = f'<u:{name}Response xmlns:u="{namespace}">{response}</u:{name}Response>'
        data = f'<s:Envelope xmlns:s="{envelope}"><s:Body>{content}</s:Body></s:Envelope>'.encode("utf-8")
        request.send_response(500 if fault else 200)
        request.send_header("Content-Type","text/xml; charset=utf-8")
        request.send_header("Content-Length", str(len(data)))
        request.end_headers()
        try:
            request.wfile.write(data)
        except (BrokenPipeError,ConnectionResetError):
            pass
