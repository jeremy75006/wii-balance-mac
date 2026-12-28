"""Faux Garmin Connect local pour les essais : python3 faux_garmin.py PORT. Le mode se règle par /mode/NOM."""
import json, struct, sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
mode, got = "ok", []
PAGE = """<!DOCTYPE html><nav><button>Import historique</button></nav><div id=a></div><script>setTimeout(()=>{a.innerHTML='<input type=file id=f style="display:none"><button id=b disabled>Import Data</button>';
f.onchange=()=>{b.disabled=false};b.onclick=()=>{const d=new FormData();d.append('file',f.files[0]);const x=new XMLHttpRequest();x.open('POST','/gc-api/upload-service/upload/.fit');x.send(d)}},300)</script>"""
def weights(b):
    i = b.index(b".FIT") - 8; n = struct.unpack_from("<I", b, i + 4)[0]; d = b[i + 14:i + 14 + n]; p = 0; defs = {}; out = []
    while p < len(d):
        h = d[p]; p += 1
        if h & 0x40:
            g, k = struct.unpack_from("<HB", d, p + 2); defs[h & 15] = g, [tuple(d[p + 5 + 3 * j:p + 8 + 3 * j]) for j in range(k)]; p += 5 + 3 * k
        else:
            g, fs = defs[h & 15]; v = {}
            for num, size, _ in fs: v[num] = int.from_bytes(d[p:p + size], "little"); p += size
            if g == 30: out.append([v[253] + 631065600, v[0] / 100])
    return out
class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def out(self, code, body, kind="text/html", head=()):
        self.send_response(code); self.send_header("Content-Type", kind)
        for h in head: self.send_header(*h)
        self.end_headers(); self.wfile.write(body.encode())
    def do_GET(self):
        global mode
        if self.path.startswith("/mode/"): mode = self.path[6:]; got.clear(); return self.out(200, mode)
        if self.path == "/got": return self.out(200, json.dumps(got), "application/json")
        if self.path.startswith("/signin"): return self.out(200, "connexion" + ("<script>setTimeout(()=>location='/app/home',700)</script>" if mode == "home" else ""))
        if self.path == "/app/home": 
            mode = "ok"; return self.out(200, "accueil")
        if mode in ("login", "home"): return self.out(302, "", head=[("Location", "/signin/")])
        self.out(200, "<p>nouvelle page" if mode == "changed" else PAGE.replace("Import Data", "Autre") .replace("<button>Import historique</button>", "") if mode == "nobutton" else PAGE)
    def do_POST(self):
        b = self.rfile.read(int(self.headers["Content-Length"])); got.append(weights(b))
        bad = {"dup": "Duplicate Activity.", "refused": "Bad file"}.get(mode)
        self.out({"dup": 409, "error": 500}.get(mode, 201), json.dumps({"detailedImportResult": {"failures": [{"messages": [{"content": bad}]}] if bad else []}}), "application/json")
ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
