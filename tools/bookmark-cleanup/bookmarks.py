#!/usr/bin/env python3
"""
Bookmark cleanup: merge Chrome bookmark exports from several profiles, remove duplicates,
check which links still work, sort everything into folders, review it in your browser,
and write one clean bookmarks file to import into Chrome or Safari.

Usage:
  bookmarks.py load            Read every *.html export in the work folder into plan.json
                               (keeps decisions already made for bookmarks seen before)
  bookmarks.py check           Check which links still open (asks each site; ~1 min)
  bookmarks.py status          Counts by folder and decision
  bookmarks.py serve           Review page at http://127.0.0.1:8766
  bookmarks.py export          Write clean-bookmarks.html (only bookmarks marked keep)

Work folder: ~/Desktop/Bookmarks (override with BOOKMARKS_DIR). Your exports are only read.
plan.json holds titles, links, suggested folders and your decisions; no browsing history.
"""
import concurrent.futures as cf
import datetime as dt
import html
import json
import os
import re
import ssl
import sys
import urllib.parse
import urllib.request
from html.parser import HTMLParser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

WORK = Path(os.environ.get("BOOKMARKS_DIR", "~/Desktop/Bookmarks")).expanduser()
PLAN = WORK / "plan.json"
OUT = WORK / "clean-bookmarks.html"
PORT = 8766
TRACKING = re.compile(r"^(utm_|fbclid|gclid|mc_|ref_src|igshid|si$|feature$)")


# ---------------------------------------------------------------- reading exports

class _Parser(HTMLParser):
    """Netscape bookmark file → [(folder path, title, url, added)]."""

    def __init__(self):
        super().__init__()
        self.path, self.items = [], []
        self._pending_folder = None
        self._in_h3 = self._in_a = False
        self._a = None
        self._text = ""

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if tag == "h3":
            self._in_h3, self._text = True, ""
        elif tag == "a":
            self._in_a, self._text = True, ""
            self._a = (a.get("href", ""), a.get("add_date", ""))
        elif tag == "dl":
            if self._pending_folder is not None:
                self.path.append(self._pending_folder)
                self._pending_folder = None

    def handle_endtag(self, tag):
        if tag == "h3":
            self._in_h3 = False
            self._pending_folder = self._text.strip()
        elif tag == "a" and self._a:
            self._in_a = False
            href, added = self._a
            self.items.append(("/".join(self.path), self._text.strip(), href, added))
            self._a = None
        elif tag == "dl" and self.path:
            self.path.pop()

    def handle_data(self, data):
        if self._in_h3 or self._in_a:
            self._text += data


def read_export(path):
    p = _Parser()
    p.feed(path.read_text(encoding="utf-8", errors="replace"))
    out = []
    for folder, title, url, added in p.items:
        # Chrome's export wraps everything in "Bookmarks bar" / "Other bookmarks" etc.
        parts = [f for f in folder.split("/") if f and f.lower() not in ("bookmarks", "bookmarks bar", "bookmarks menu", "other bookmarks", "mobile bookmarks")]
        out.append({"folder": "/".join(parts), "title": title, "url": url, "added": added})
    return out


def norm(url):
    """Key for spotting duplicates: no scheme, no www., no tracking parameters, no trailing slash."""
    try:
        u = urllib.parse.urlsplit(url.strip())
    except ValueError:
        return url.strip()
    if u.scheme not in ("http", "https"):
        return url.strip()
    host = (u.hostname or "").lower().removeprefix("www.")
    q = [(k, v) for k, v in urllib.parse.parse_qsl(u.query, keep_blank_values=True) if not TRACKING.match(k)]
    path = u.path.rstrip("/") or ""
    port = f":{u.port}" if u.port and u.port not in (80, 443) else ""
    return host + port + path + ("?" + urllib.parse.urlencode(q) if q else "")


def _bare(title):
    """An empty title, or one that's just a link or domain (github.com)."""
    t = (title or "").strip()
    return not t or t.startswith("http") or (" " not in t and "." in t)


def host(url):
    try:
        return (urllib.parse.urlsplit(url).hostname or "").lower().removeprefix("www.")
    except ValueError:
        return ""


def load_plan():
    if PLAN.exists():
        return json.loads(PLAN.read_text())
    return {"bookmarks": [], "folders": []}


def save_plan(plan):
    tmp = PLAN.with_suffix(".tmp")
    tmp.write_text(json.dumps(plan, indent=1, ensure_ascii=False))
    tmp.replace(PLAN)


def cmd_load():
    files = sorted(p for p in WORK.glob("*.html") if p.name != OUT.name)
    if not files:
        sys.exit(f"No .html exports in {WORK}")
    plan = load_plan()
    old = {b["key"]: b for b in plan["bookmarks"]}
    merged = {}
    for f in files:
        profile = f.stem.removeprefix("chrome-").removeprefix("bookmarks_").replace("_", " ")
        rows = read_export(f)
        print(f"  {f.name}: {len(rows)} bookmarks")
        for r in rows:
            key = norm(r["url"])
            b = merged.get(key)
            if b is None:
                b = merged[key] = {"key": key, "title": r["title"], "url": r["url"], "host": host(r["url"]),
                                   "found": [], "old_folders": [], "added": r["added"]}
            b["found"].append(profile)
            if r["folder"] and r["folder"] not in b["old_folders"]:
                b["old_folders"].append(r["folder"])
            # Prefer https, and a real title over a bare URL.
            if r["url"].startswith("https://") and not b["url"].startswith("https://"):
                b["url"] = r["url"]
            if r["title"] and _bare(b["title"]) and not _bare(r["title"]):
                b["title"] = r["title"]
    out = []
    for key, b in merged.items():
        prev = old.get(key, {})
        b["found"] = sorted(set(b["found"]))
        for k in ("folder", "action", "reason", "new_title", "status", "checked", "note"):
            if k in prev:
                b[k] = prev[k]
        b.setdefault("folder", "")
        b.setdefault("action", "todo")
        out.append(b)
    total = sum(len(read_export(f)) for f in files)
    plan["bookmarks"] = sorted(out, key=lambda b: (b["host"], b["title"].lower()))
    save_plan(plan)
    print(f"{total} bookmarks in {len(files)} files → {len(out)} unique ({total - len(out)} duplicates merged)")


# ---------------------------------------------------------------- link check

CTX = ssl.create_default_context()


def probe(url):
    if not url.startswith(("http://", "https://")):
        return "skip", ""
    h = host(url)
    if re.match(r"^(\d+\.){3}\d+$", h) or h in ("localhost",) or h.endswith(".local"):
        return "local", ""
    headers = {"User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 "
                             "(KHTML, like Gecko) Version/18.0 Safari/605.1.15"}
    for method in ("HEAD", "GET"):
        try:
            req = urllib.request.Request(url, method=method, headers=headers)
            with urllib.request.urlopen(req, timeout=12, context=CTX) as r:
                final = r.geturl()
                if re.search(r"accounts\.google\.com|/log-?in|sign-?in|/auth", final, re.I):
                    return "ok", "Asks you to sign in"
                moved = host(final) != host(url)
                return ("moved" if moved else "ok"), (final if moved else "")
        except urllib.error.HTTPError as e:
            if e.code in (404, 410):
                if method == "HEAD":
                    continue
                return "dead", f"HTTP {e.code}"
            if e.code in (401, 403, 405, 429, 999) or e.code >= 500:
                if method == "HEAD" and e.code == 405:
                    continue
                return "ok", f"HTTP {e.code} (site blocks checks; probably fine)"
            return "ok", f"HTTP {e.code}"
        except Exception as e:  # DNS failure, refused, timeout, certificate
            msg = str(getattr(e, "reason", e))
            if method == "HEAD":
                continue
            if "nodename" in msg or "Name or service" in msg or "not known" in msg:
                return "dead", "Domain no longer exists"
            if "timed out" in msg:
                return "slow", "Timed out"
            if "CERTIFICATE" in msg.upper():
                return "ok", "Certificate problem"
            return "dead", msg[:80]
    return "dead", ""


def cmd_check():
    plan = load_plan()
    todo = [b for b in plan["bookmarks"] if "status" not in b]
    print(f"Checking {len(todo)} links…")
    with cf.ThreadPoolExecutor(24) as ex:
        futs = {ex.submit(probe, b["url"]): b for b in todo}
        for i, f in enumerate(cf.as_completed(futs), 1):
            b = futs[f]
            b["status"], b["checked"] = f.result()
            if i % 50 == 0:
                print(f"  {i}/{len(todo)}")
    save_plan(plan)
    counts = {}
    for b in plan["bookmarks"]:
        counts[b.get("status", "unchecked")] = counts.get(b.get("status", "unchecked"), 0) + 1
    print(counts)


# ---------------------------------------------------------------- status / export

def cmd_status():
    plan = load_plan()
    bs = plan["bookmarks"]
    by_action, by_folder = {}, {}
    for b in bs:
        by_action[b["action"]] = by_action.get(b["action"], 0) + 1
        if b["action"] != "delete":
            by_folder[b["folder"] or "(no folder)"] = by_folder.get(b["folder"] or "(no folder)", 0) + 1
    print(f"{len(bs)} bookmarks: " + ", ".join(f"{k} {v}" for k, v in sorted(by_action.items())))
    for f, n in sorted(by_folder.items()):
        print(f"  {n:4}  {f}")


def cmd_export():
    plan = load_plan()
    keep = [b for b in plan["bookmarks"] if b["action"] == "keep"]
    tree = {}
    for b in keep:
        node = tree
        for part in [p for p in (b["folder"] or "").split("/") if p]:
            node = node.setdefault(part, {})
        node.setdefault("__items__", []).append(b)
    order = plan.get("folders", [])

    def rank(name, prefix):
        full = f"{prefix}/{name}" if prefix else name
        return (order.index(full) if full in order else 10_000, name.lower())

    now = str(int(dt.datetime.now().timestamp()))
    lines = ["<!DOCTYPE NETSCAPE-Bookmark-file-1>",
             '<META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">',
             "<TITLE>Bookmarks</TITLE>", "<H1>Bookmarks</H1>", "<DL><p>"]

    def emit(node, depth, prefix):
        pad = "    " * depth
        for b in sorted(node.get("__items__", []), key=lambda b: (b.get("new_title") or b["title"]).lower()):
            title = html.escape(b.get("new_title") or b["title"] or b["url"])
            lines.append(f'{pad}<DT><A HREF="{html.escape(b["url"], quote=True)}" ADD_DATE="{b.get("added") or now}">{title}</A>')
        for name in sorted((k for k in node if k != "__items__"), key=lambda n: rank(n, prefix)):
            lines.append(f'{pad}<DT><H3 ADD_DATE="{now}">{html.escape(name)}</H3>')
            lines.append(f"{pad}<DL><p>")
            emit(node[name], depth + 1, f"{prefix}/{name}" if prefix else name)
            lines.append(f"{pad}</DL><p>")

    emit(tree, 1, "")
    lines.append("</DL><p>")
    OUT.write_text("\n".join(lines) + "\n", encoding="utf-8")
    left = sum(1 for b in plan["bookmarks"] if b["action"] == "todo")
    print(f"Wrote {OUT} with {len(keep)} bookmarks" + (f" ({left} still undecided, left out)" if left else ""))


# ---------------------------------------------------------------- review page

class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def _send(self, code, body, ctype="application/json"):
        data = body.encode() if isinstance(body, str) else body
        self.send_response(code)
        self.send_header("Content-Type", ctype + "; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path in ("/", "/index.html"):
            page = (Path(__file__).resolve().parent / "review.html")
            self._send(200, page.read_text(encoding="utf-8"), "text/html")
        elif self.path == "/api/plan":
            self._send(200, json.dumps(load_plan(), ensure_ascii=False))
        else:
            self._send(404, "{}")

    def do_POST(self):
        if self.headers.get("Origin") not in (None, f"http://127.0.0.1:{PORT}", f"http://localhost:{PORT}"):
            return self._send(403, "{}")
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
        plan = load_plan()
        if self.path == "/api/save":
            by_key = {b["key"]: b for b in plan["bookmarks"]}
            for change in body.get("changes", []):
                b = by_key.get(change.get("key"))
                if not b:
                    continue
                for k in ("folder", "action", "new_title", "note"):
                    if k in change:
                        b[k] = change[k]
            if "folders" in body:
                plan["folders"] = body["folders"]
            save_plan(plan)
            self._send(200, json.dumps({"ok": True}))
        elif self.path == "/api/export":
            cmd_export()
            self._send(200, json.dumps({"ok": True, "path": str(OUT)}))
        else:
            self._send(404, "{}")


def cmd_serve():
    srv = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
    print(f"Review at http://127.0.0.1:{PORT}  (Ctrl-C to stop)")
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    WORK.mkdir(parents=True, exist_ok=True)
    cmd = sys.argv[1] if len(sys.argv) > 1 else "status"
    {"load": cmd_load, "check": cmd_check, "status": cmd_status, "serve": cmd_serve,
     "export": cmd_export}.get(cmd, lambda: print(__doc__))()
