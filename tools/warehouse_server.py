"""Loopback warehouse web host. Only the Oyudent admin API authenticates users."""
import hashlib
import socket
import ssl
import sys
import webbrowser
import threading
import box_inbox
import json
import math
import os
import sqlite3
import urllib.error
import urllib.request
from contextlib import closing
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, unquote, urlsplit

ROOT = Path(__file__).resolve().parents[1]
DB = (Path(os.environ.get("LOCALAPPDATA") or Path.home()) /
      "Oyudent" / "WarehouseDemo" / "server-v45" / "counts.sqlite3")
ADMIN = "https://api.oyudent.com/admin/api/v1"
PREFIX = "/warehouse-api/"


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def upstream(route, auth, method="GET", data=None, content_type="application/json"):
    headers = {"Accept": "application/json", "Content-Type": content_type}
    if auth:
        headers["Authorization"] = auth
    target = ADMIN + route
    if route == "/company/check-info" and method == "POST":
        target = "https://admin.oyudent.com/api/company/check-info"
        headers.pop("Authorization", None)
    request = urllib.request.Request(target, headers=headers, data=data, method=method)
    try:
        with urllib.request.build_opener(NoRedirect).open(request, timeout=40) as reply:
            return reply.status, reply.read()
    except urllib.error.HTTPError as exc:
        with exc:
            if 300 <= exc.code < 400:
                raise OSError("Unexpected redirect") from exc
            return exc.code, exc.read()


def verified_data(route, auth):
    status, raw = upstream(route, auth)
    if status in (401, 403):
        raise PermissionError()
    if status != 200:
        raise OSError()
    body = json.loads(raw)
    if not isinstance(body, dict) or body.get("status", "success") != "success":
        raise PermissionError()
    return body.get("data", body.get("items"))


def identity(auth):
    if not auth.startswith("Bearer ") or not auth[7:].strip():
        raise PermissionError()
    user = verified_data("/admin-user/info", auth)
    if not isinstance(user, dict):
        raise PermissionError()
    uid = user.get("id") or user.get("username") or user.get("email")
    if not uid:
        raise PermissionError()
    refs = verified_data("/branch/ref", auth)
    if isinstance(refs, dict):
        refs = refs.get("items", refs.get("rows", []))
    if not isinstance(refs, list):
        raise PermissionError()
    branches = {str(r.get("id") or r.get("branch_id")) for r in refs
                if isinstance(r, dict) and (r.get("id") or r.get("branch_id"))}
    return user, str(uid), branches


def account(auth, branch):
    _, uid, branches = identity(auth)
    if branch not in branches:
        raise PermissionError()
    return uid


def valid_rows(rows):
    if not isinstance(rows, list) or not 1 <= len(rows) <= 50000:
        return False
    for row in rows:
        if not isinstance(row, dict) or set(row) != {"product", "detail", "expected", "counted", "at", "key"}:
            return False
        if not all(isinstance(row[k], str) and len(row[k]) <= 4096 for k in ("product", "detail", "at", "key")):
            return False
        if type(row["counted"]) is not int or row["counted"] < 0 or row["counted"] > 2**53-1:
            return False
        if type(row["expected"]) not in (float, int) or not math.isfinite(row["expected"]):
            return False
    return True


def reports(uid, branch, rows=None, report_id=None):
    DB.parent.mkdir(exist_ok=True, mode=0o700)
    with closing(sqlite3.connect(DB)) as db, db:
        db.execute("""CREATE TABLE IF NOT EXISTS counts (
            id INTEGER PRIMARY KEY, uid TEXT NOT NULL, branch TEXT NOT NULL,
            saved TEXT DEFAULT CURRENT_TIMESTAMP, digest TEXT NOT NULL,
            lines TEXT NOT NULL, n INTEGER NOT NULL, UNIQUE(uid,branch,digest))""")
        if rows is not None:
            if not valid_rows(rows):
                raise ValueError()
            payload = json.dumps(rows, ensure_ascii=False, sort_keys=True)
            digest = hashlib.sha256(payload.encode()).hexdigest()
            db.execute("INSERT OR IGNORE INTO counts(uid,branch,digest,lines,n) VALUES (?,?,?,?,?)",
                       (uid, branch, digest, payload, len(rows)))
            report_id = db.execute("SELECT id FROM counts WHERE uid=? AND branch=? AND digest=?",
                                   (uid, branch, digest)).fetchone()[0]
            return {"id": report_id}
        if report_id:
            found = db.execute("SELECT lines FROM counts WHERE uid=? AND branch=? AND id=?",
                               (uid, branch, report_id)).fetchone()
            if not found:
                raise PermissionError()
            return json.loads(found[0])
        return [{"id": i, "saved": ts.replace(" ", "T")+"Z", "n": n}
                for i, ts, n in db.execute("SELECT id,saved,n FROM counts WHERE uid=? AND branch=? ORDER BY id DESC",
                                           (uid, branch))]


class Warehouse(SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=str(ROOT / "build" / "web"), **kwargs)

    def log_message(self, *args):
        pass

    def end_headers(self):
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("X-Frame-Options", "DENY")
        super().end_headers()

    def respond(self, status, data, diagnostic=None):
        if not isinstance(data, bytes):
            data = json.dumps(data).encode()
        self.send_response(status)
        if diagnostic:
            self.send_header("X-Oyudent-Error", diagnostic)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def serve(self):
        host = self.headers.get("Host")
        port = self.server.server_port
        public = os.environ.get("WAREHOUSE_ORIGIN", "").rstrip("/")
        if host in {f"127.0.0.1:{port}", f"localhost:{port}"}:
            origin = "http://"+host
        elif public.startswith("https://") and host and public == "https://"+host:
            origin = public
        else:
            return self.send_error(403)
        url = urlsplit(self.path)
        if not url.path.startswith(PREFIX):
            if self.command == "GET":
                return super().do_GET()
            return self.send_error(405)
        if self.headers.get("Origin", origin) != origin or self.headers.get("Sec-Fetch-Site","same-origin") not in ("same-origin", "none"):
            return self.send_error(403)
        try:
            path = url.path[len(PREFIX):]
            if any(part in (".","..") for part in unquote(path).split("/")) or "\\" in unquote(path):
                raise ValueError()
            auth = self.headers.get("Authorization","")
            size = int(self.headers.get("Content-Length",0))
            limit = {"counts":16, "box-requests":28}.get(path,100)
            if size < 0 or size > limit*1024*1024:
                return self.send_error(413)
            if path == "box-requests":
                if self.command not in ("GET","POST"):
                    return self.send_error(405)
                user, uid, branches = identity(auth)
                payload = json.loads(self.rfile.read(size)) if size else None
                result = box_inbox.handle(DB,user,uid,branches,self.command,parse_qs(url.query),payload)
                return self.respond(200,{"status":"success","data":result})
            data = self.rfile.read(size) if size else None
            if path == "counts":
                if self.command not in ("GET","POST"):
                    return self.send_error(405)
                query = parse_qs(url.query)
                branch = query.get("branch_id",[""])[0]
                uid = account(auth,branch)
                rows = None
                if self.command == "POST":
                    rows = json.loads(data or b"[]")
                    if not isinstance(rows, list):
                        raise ValueError()
                result = reports(uid,branch,rows,query.get("id",[None])[0])
                return self.respond(200,{"status":"success","data":result})
            # The comparison uses the same billing customer reference as POS.
            # Only forward this read, with the usual authenticated session.
            if path == "company/check-info" and self.command == "POST":
                if self.headers.get("Origin") != origin or self.headers.get_content_type() != "application/json":
                    return self.send_error(403)
                reg = json.loads(data or b"{}").get("regNo")
                if not isinstance(reg, str) or not reg.strip() or len(reg) > 64:
                    raise ValueError()
                code, reply = upstream("/company/check-info", "", "POST",
                                       json.dumps({"regNo":reg}).encode())
                return self.respond(code,reply)
            buyer_reference = path == "company/ref" and self.command == "GET"
            if not buyer_reference and path.split("/")[0] not in {"admin-user","branch","in-invoice","order","partner","product","ref-data","warehouse"}:
                return self.send_error(404)
            if path.startswith("admin-user/") and path not in {"admin-user/login","admin-user/info"}:
                return self.send_error(404)
            if path == "admin-user/login":
                if self.command != "POST":
                    return self.send_error(405)
                auth = ""
            elif path == "admin-user/info" and self.command == "GET":
                pass  # The connection probe must reach Oyudent without requiring a session.
            elif not auth.startswith("Bearer "):
                raise PermissionError()
            route = "/" + path + ("?"+url.query if url.query else "")
            code, reply = upstream(route,auth,self.command,data,self.headers.get("Content-Type","application/json"))
            return self.respond(code,reply)
        except box_inbox.Conflict:
            return self.respond(409,{"message":"Хүсэлтийн төлөв өөрчлөгдсөн байна. Жагсаалтыг шинэчилнэ үү."})
        except PermissionError as exc:
            if exc.errno is not None:
                return self.respond(502, {"message":"Access blocked"}, "blocked")
            return self.respond(403,{"message":"Нэвтрэх эрх эсвэл салбараа шалгана уу."})
        except (ValueError,OverflowError,AttributeError,TypeError):
            return self.respond(400,{"message":"Мэдээллээ шалгана уу."})
        except (OSError,sqlite3.Error) as exc:
            reason = getattr(exc, "reason", exc)
            detail = next((name for kind,name in (
                (socket.gaierror,"dns"), (ssl.SSLError,"tls"),
                (PermissionError,"blocked"), (ConnectionRefusedError,"refused"),
                (TimeoutError,"timeout")) if isinstance(reason,kind)), None)
            return self.respond(504 if detail == "timeout" else 502,
                                {"message":"Сервертэй холбогдож чадсангүй."}, detail)

    do_GET = do_POST = do_DELETE = serve


if __name__ == "__main__":
    os.umask(0o077)
    DB.parent.mkdir(parents=True, exist_ok=True)
    port = int(os.environ.get("WAREHOUSE_PORT",8798))
    try:
        app = ThreadingHTTPServer(("127.0.0.1",port),Warehouse)
    except OSError as exc:
        if "--open" not in sys.argv or (exc.errno not in (48, 98, 10048) and
                                          getattr(exc, "winerror", 0) not in (10013, 10048)):
            raise
        app = ThreadingHTTPServer(("127.0.0.1",0),Warehouse)
    with app as server:
        url = f"http://127.0.0.1:{server.server_port}/"
        print("Warehouse listening at " + url, flush=True)
        threading.Thread(target=box_inbox.run,args=(DB,),daemon=True).start()
        if "--open" in sys.argv:
            webbrowser.open(url)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass

