"""Faux services locaux pour les essais : python3 faux_services.py PORT. Le chemin commence par le vrai nom d'hôte. Mode par /mode/NOM."""
import base64, hashlib, json, sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qsl, urlencode, urlsplit
mode, got, seen, count = "ok", [], {}, 0
class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def out(self, code, body="", head=()):
        self.send_response(code)
        for h in head: self.send_header(*h)
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body.encode())
    def any(self):
        global mode, count
        raw = self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode()
        u = urlsplit(self.path); p = u.path; q = dict(parse_qsl(u.query)); f = dict(parse_qsl(raw)) if "form" in (self.headers.get("Content-Type") or "") else {}
        if p.startswith("/mode/"): mode = p[6:]; got.clear(); count = 0; return self.out(200)
        if p == "/got": return self.out(200, json.dumps(got))
        if "authorize" in p or p.endswith("/auth"):
            seen.clear(); seen.update(q); back = {"state": q["state"]}
            back.update({"error": "access_denied"} if mode == "denied" else {"code": "C/1", "scope": "read" if mode == "unticked" else q["scope"]})
            return self.out(302, head=[("Location", q["redirect_uri"] + "?" + urlencode(back))])
        if p.endswith("/token"):
            ok = f.get("client_id") == "id" and f.get("client_secret") == "s&="
            if f.get("grant_type") == "authorization_code":
                ok = ok and f.get("code") == "C/1" and f.get("redirect_uri") == seen["redirect_uri"]
                if "code_challenge" in seen: ok = ok and base64.urlsafe_b64encode(hashlib.sha256(f["code_verifier"].encode()).digest()).decode().rstrip("=") == seen["code_challenge"]
                return self.out(200, json.dumps({"access_token": "A1", "refresh_token": "R1", "expires_in": 0})) if ok else self.out(400)
            got.append("renew " + f.get("refresh_token", "")); n = "2" if f.get("refresh_token") == "R1" else "3"
            return self.out(400) if mode == "revoked" or not ok else self.out(200, json.dumps({"access_token": "A" + n, "refresh_token": "R" + n, "expires_in": 21600}))
        auth = self.headers.get("Authorization") or self.headers.get("token") or ""
        if auth not in ("Basic " + base64.b64encode(b"API_KEY:good").decode(), "good", "Bearer A2", "Bearer A3") or mode == "401": return self.out(401)
        if self.command == "GET": return self.out(200, "{}")
        count += 1
        if mode == "500" or (mode == "second" and count == 2): return self.out(500)
        if mode == "403": return self.out(403)
        got.append([self.command, p, f or json.loads(raw)]); self.out(200, "{}")
    do_GET = do_POST = do_PUT = any
ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
