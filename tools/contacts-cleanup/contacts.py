#!/usr/bin/env python3
"""
Contacts cleanup: read an iPhone/iCloud contacts export (.vcf), tidy every phone number,
find duplicates and contacts that need a look, review them in your browser, and write one
clean .vcf to import.

Usage:
  contacts.py load      Read the *.vcf export in the work folder into plan.json
                        (keeps decisions already made for contacts seen before)
  contacts.py status    Counts by problem and decision
  contacts.py serve     Review page on 127.0.0.1 (the address printed has a private key in it)
  contacts.py export    Write clean-contacts.vcf

What happens automatically on export (shown on the review page first):
  - Indian numbers get one format, +91 98765 43210 (10-digit, 0-prefixed and 0091 forms).
  - A number saved twice on the same contact (+91… and 98…) is kept once.
  - Contacts you mark "Merge" are folded into the other card: numbers, emails, photo,
    company and job title it lacks are added to it.
Everything not marked Delete or Merge is written out, including contacts you never looked at.
Photos, notes, birthdays and other fields are carried over unchanged.

Work folder: ~/Desktop/Contacts (override with CONTACTS_DIR). Your export is only read.
plan.json holds names, numbers and emails (not photos) plus your decisions.
"""
import hashlib
import json
import os
import re
import secrets
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

WORK = Path(os.environ.get("CONTACTS_DIR", "~/Desktop/Contacts")).expanduser()
PLAN = WORK / "plan.json"
OUT = WORK / "clean-contacts.vcf"
PORT = 8767


# ---------------------------------------------------------------- vCard reading

LINE = re.compile(r"^(?:(?P<group>[A-Za-z0-9-]+)\.)?(?P<name>[A-Za-z0-9-]+)(?P<params>(?:;[^:]*)?):(?P<value>.*)$", re.S)


def read_cards(text):
    """vCard text → list of cards; each card is a list of logical (unfolded) lines."""
    text = text.replace("\r\n", "\n").replace("\r", "\n")
    text = re.sub(r"\n[ \t]", "", text)
    cards, cur = [], None
    for line in text.split("\n"):
        if not line.strip():
            continue
        up = line.upper()
        if up == "BEGIN:VCARD":
            cur = []
        elif up == "END:VCARD":
            if cur is not None:
                cards.append(cur)
            cur = None
        elif cur is not None:
            cur.append(line)
    return cards


def parse(line):
    m = LINE.match(line)
    if not m:
        return None
    return m.group("group") or "", m.group("name").upper(), m.group("params"), m.group("value")


def unescape(v):
    return re.sub(r"\\(.)", lambda m: "\n" if m.group(1) in "nN" else m.group(1), v)


def escape(v):
    return v.replace("\\", "\\\\").replace(",", "\\,").replace(";", "\\;").replace("\n", "\\n")


def card_key(lines):
    """Stable id for a card (exports have no UID): its text without the photo."""
    body = "\n".join(l for l in lines if not l.upper().startswith(("PHOTO", "REV")))
    return hashlib.sha1(body.encode()).hexdigest()[:12]


# ---------------------------------------------------------------- phone numbers

def _india(n):
    return f"+91 {n[:5]} {n[5:]}"


def clean_phone(raw):
    """Returns (number to write, key for spotting the same number)."""
    s = raw.strip()
    d = re.sub(r"\D", "", s)
    if s.startswith("00") or (not s.startswith("+") and d.startswith("00")):
        s, d = "+" + d[2:], d[2:]
    if s.startswith("+"):
        if len(d) == 12 and d.startswith("91") and d[2] in "6789":
            return _india(d[2:]), d
        if d.startswith("91") and len(d) in (11, 12):  # landline with area code
            return "+91 " + d[2:], d
        return s, d
    if len(d) == 10 and d[0] in "6789":
        return _india(d), "91" + d
    if len(d) == 11 and d[0] == "0" and d[1] in "6789":
        return _india(d[1:]), "91" + d[1:]
    if len(d) == 12 and d.startswith("91") and d[2] in "6789":
        return _india(d[2:]), d
    if len(d) == 11 and d[0] == "0":  # landline: 0 + area code + number
        return "+91 " + d[1:], "91" + d[1:]
    return s, d  # short codes (121, 1912…) and anything unusual stay as they are


def phone_label(params, group, lines):
    if group:
        for l in lines:
            p = parse(l)
            if p and p[0] == group and p[1] == "X-ABLABEL":
                return re.sub(r"^_\$!<|>!\$_$", "", p[3]).lower()
    types = [t.lower() for t in re.findall(r"type=([^;:]+)", params, re.I)]
    for t in ("cell", "iphone", "home", "work", "main", "fax"):
        if t in types:
            return {"cell": "mobile"}.get(t, t)
    return ""


# ---------------------------------------------------------------- reading a card

def summarise(lines):
    c = {"name": "", "org": "", "title": "", "phones": [], "emails": [], "photo": False, "note": "", "family": ""}
    for line in lines:
        p = parse(line)
        if not p:
            continue
        group, name, params, value = p
        if name == "FN":
            c["name"] = unescape(value).strip()
        elif name == "N":
            parts = value.split(";")
            c["family"] = unescape(parts[0]).strip()
            if not c["name"]:
                c["name"] = " ".join(unescape(x).strip() for x in (parts[1:2] + parts[:1]) if x.strip())
        elif name == "ORG":
            c["org"] = " · ".join(x for x in (unescape(v).strip() for v in value.split(";")) if x)
        elif name == "TITLE":
            c["title"] = unescape(value).strip()
        elif name == "TEL":
            out, key = clean_phone(unescape(value))
            c["phones"].append({"raw": unescape(value).strip(), "clean": out, "key": key,
                                "label": phone_label(params, group, lines)})
        elif name == "EMAIL":
            c["emails"].append(unescape(value).strip())
        elif name == "PHOTO":
            c["photo"] = True
        elif name == "NOTE":
            c["note"] = unescape(value).strip()
    return c


def flags(c):
    f = []
    name = c["name"]
    if not name:
        f.append("noname")
    if not c["phones"] and not c["emails"]:
        f.append("nocontact")
    elif c["phones"] and not c["emails"] and all(len(p["key"]) < 8 for p in c["phones"]):
        f.append("service")
    if name and (re.search(r"\d", name) or (name == name.lower() and name.upper() != name)
                 or (name == name.upper() and name.lower() != name and len(name) > 3)):
        f.append("oddname")
    keys = [p["key"] for p in c["phones"]]
    if len(keys) != len(set(keys)) or any(p["clean"] != p["raw"] for p in c["phones"]):
        f.append("fixed")
    return f


def suggest_name(name):
    """Title-case a name typed all in lower or upper case; keep short tags like LDRP, IEEE."""
    if not name or not (name == name.lower() or name == name.upper()):
        return ""
    out = []
    for w in name.split():
        if name == name.upper() and len(w) <= 4 and w.isalpha():
            out.append(w)
        else:
            out.append(w[:1].upper() + w[1:].lower())
    s = " ".join(out)
    return s if s != name else ""


# ---------------------------------------------------------------- plan

def load_plan():
    if PLAN.exists():
        return json.loads(PLAN.read_text())
    return {"contacts": []}


def save_plan(plan):
    tmp = PLAN.with_suffix(".tmp")
    tmp.write_text(json.dumps(plan, indent=1, ensure_ascii=False))
    tmp.replace(PLAN)


def exports():
    return sorted(p for p in WORK.glob("*.vcf") if p.name != OUT.name)


def all_cards():
    out = []
    for f in exports():
        for lines in read_cards(f.read_text(encoding="utf-8", errors="replace")):
            out.append((f.name, lines))
    return out


def find_duplicates(contacts):
    """Contacts sharing a full phone number, an email or the exact same name."""
    parent = {c["key"]: c["key"] for c in contacts}

    def root(k):
        while parent[k] != k:
            parent[k] = parent[parent[k]]
            k = parent[k]
        return k

    seen = {}
    for c in contacts:
        marks = [("p", p["key"]) for p in c["phones"] if len(p["key"]) >= 8]
        marks += [("e", e.lower()) for e in c["emails"]]
        if c["name"]:
            marks.append(("n", re.sub(r"\s+", " ", c["name"].lower())))
        for m in marks:
            if m in seen:
                parent[root(c["key"])] = root(seen[m])
            else:
                seen[m] = c["key"]
    groups = {}
    for c in contacts:
        groups.setdefault(root(c["key"]), []).append(c)
    for members in groups.values():
        if len(members) < 2:
            continue
        # The card with a photo and the most details is the one others merge into.
        members.sort(key=lambda c: (not c["photo"], -(len(c["phones"]) + len(c["emails"]) + bool(c["org"]) + bool(c["note"]))))
        gid = members[0]["key"]
        for c in members:
            c["dupe"] = gid
            c["flags"].append("dupe")


def cmd_load():
    files = exports()
    if not files:
        sys.exit(f"No .vcf export in {WORK}. Copy your contacts export there first.")
    plan = load_plan()
    old = {c["key"]: c for c in plan["contacts"]}
    contacts, seen, identical = [], set(), 0
    for src, lines in all_cards():
        key = card_key(lines)
        if key in seen:  # the very same card twice
            identical += 1
            continue
        seen.add(key)
        c = summarise(lines)
        c.pop("family")
        c.update(key=key, source=src)
        c["flags"] = flags(c)
        c["suggest"] = suggest_name(c["name"])
        prev = old.get(key, {})
        for k in ("action", "new_name", "merge_into", "note_to_self"):
            if k in prev:
                c[k] = prev[k]
        c.setdefault("action", "todo")
        contacts.append(c)
    find_duplicates(contacts)
    plan["contacts"] = sorted(contacts, key=lambda c: (not c["name"], c["name"].lower()))
    save_plan(plan)
    print(f"{len(contacts)} contacts from {', '.join(f.name for f in files)}"
          + (f" ({identical} exact copies dropped)" if identical else ""))
    cmd_status()


# ---------------------------------------------------------------- status / export

FLAG_NAMES = {"dupe": "possible duplicates", "noname": "no name", "nocontact": "no number or email",
              "service": "service/short numbers only", "oddname": "name looks off", "fixed": "numbers tidied"}


def cmd_status():
    cs = load_plan()["contacts"]
    acts = {}
    for c in cs:
        acts[c["action"]] = acts.get(c["action"], 0) + 1
    print(f"{len(cs)} contacts: " + ", ".join(f"{k} {v}" for k, v in sorted(acts.items())))
    for f, label in FLAG_NAMES.items():
        n = sum(1 for c in cs if f in c["flags"])
        if n:
            print(f"  {n:4}  {label}")


def _fold(line):
    b = line.encode("utf-8")
    if len(b) <= 75:
        return line
    parts, cur = [], b""
    for ch in line:
        e = ch.encode("utf-8")
        if len(cur) + len(e) > (75 if not parts else 74):
            parts.append(cur.decode("utf-8"))
            cur = b""
        cur += e
    parts.append(cur.decode("utf-8"))
    return "\r\n ".join(parts)


def rebuild(lines, c, extra):
    """Write one card: cleaned numbers, new name, and fields merged in from duplicates."""
    new_name = (c.get("new_name") or "").strip()
    out, dropped_groups, phone_keys, emails = [], set(), set(), set()
    tel_at = None
    has = {"PHOTO": False, "ORG": False, "TITLE": False}
    for line in lines:
        p = parse(line)
        if not p:
            out.append(line)
            continue
        group, name, params, value = p
        if name in ("VERSION", "PRODID"):
            continue
        if group and group in dropped_groups:
            continue
        if name in has:
            has[name] = True
        prefix = (group + "." if group else "") + name + params
        if name == "TEL":
            clean, key = clean_phone(unescape(value))
            if tel_at is None:
                tel_at = len(out)
            if key in phone_keys:
                if group:
                    dropped_groups.add(group)
                continue
            phone_keys.add(key)
            out.append(f"{prefix}:{escape(clean)}")
        elif name == "EMAIL":
            emails.add(unescape(value).strip().lower())
            out.append(line)
        elif name == "FN" and new_name:
            out.append(f"FN:{escape(new_name)}")
        elif name == "N" and new_name:
            words = new_name.split()
            family = words[-1] if len(words) > 1 and c.get("_family") else ""
            given = " ".join(words[:-1]) if family else new_name
            out.append(f"N:{escape(family)};{escape(given)};;;")
        else:
            out.append(line)
    if new_name and not any((parse(l) or ("", ""))[1] == "FN" for l in out):
        out.insert(0, f"FN:{escape(new_name)}")
        if not any((parse(l) or ("", ""))[1] == "N" for l in out):
            out.insert(1, f"N:;{escape(new_name)};;;")
    # Fields from contacts merged into this one.
    add = []
    for other in extra:
        for line in other:
            p = parse(line)
            if not p:
                continue
            group, name, params, value = p
            if name == "TEL":
                clean, key = clean_phone(unescape(value))
                if key not in phone_keys:
                    phone_keys.add(key)
                    add.append(f"TEL{params}:{escape(clean)}")
            elif name == "EMAIL" and unescape(value).strip().lower() not in emails:
                emails.add(unescape(value).strip().lower())
                add.append(f"EMAIL{params}:{value}")
            elif name in has and not has[name]:
                has[name] = True
                add.append(f"{name}{params}:{value}")
    at = tel_at if tel_at is not None else len(out)
    out[at:at] = add
    return ["BEGIN:VCARD", "VERSION:3.0", "PRODID:-//Asterism//Contacts cleanup//EN"] + out + ["END:VCARD"]


def cmd_export():
    plan = load_plan()
    by_key = {c["key"]: c for c in plan["contacts"]}
    lines_by_key = {}
    for _, lines in all_cards():
        lines_by_key.setdefault(card_key(lines), lines)
    merged_in = {}
    for c in plan["contacts"]:
        if c["action"] == "merge" and c.get("merge_into") in by_key:
            target = c["merge_into"]
            while by_key[target]["action"] == "merge" and by_key[target].get("merge_into") in by_key and by_key[target]["merge_into"] != c["key"]:
                target = by_key[target]["merge_into"]
            merged_in.setdefault(target, []).append(c["key"])
    out, written = [], 0
    for c in plan["contacts"]:
        if c["action"] == "delete" or (c["action"] == "merge" and c.get("merge_into") in by_key):
            continue
        lines = lines_by_key.get(c["key"])
        if lines is None:
            continue
        c["_family"] = summarise(lines)["family"]
        extra = [lines_by_key[k] for k in merged_in.get(c["key"], []) if k in lines_by_key]
        out += [_fold(l) for l in rebuild(lines, c, extra)]
        c.pop("_family")
        written += 1
    OUT.write_text("\r\n".join(out) + "\r\n", encoding="utf-8")
    acts = {a: sum(1 for c in plan["contacts"] if c["action"] == a) for a in ("delete", "merge")}
    print(f"Wrote {OUT} with {written} contacts ({acts['delete']} deleted, {acts['merge']} merged into others)")
    return written


# ---------------------------------------------------------------- review page

TOKEN = secrets.token_urlsafe(18)


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def _send(self, code, body, ctype="application/json"):
        data = body.encode() if isinstance(body, str) else body
        self.send_response(code)
        self.send_header("Content-Type", ctype + "; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Referrer-Policy", "no-referrer")
        self.end_headers()
        self.wfile.write(data)

    def _route(self):
        base = f"/{TOKEN}"
        if not self.path.startswith(base):
            return None
        return self.path[len(base):] or "/"

    def do_GET(self):
        path = self._route()
        if path in ("/", "/index.html"):
            page = Path(__file__).resolve().parent / "review.html"
            self._send(200, page.read_text(encoding="utf-8"), "text/html")
        elif path == "/api/plan":
            self._send(200, json.dumps(load_plan(), ensure_ascii=False))
        else:
            self._send(404, "{}")

    def do_POST(self):
        path = self._route()
        if path is None or self.headers.get("Origin") not in (None, f"http://127.0.0.1:{PORT}"):
            return self._send(403, "{}")
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
        plan = load_plan()
        if path == "/api/save":
            by_key = {c["key"]: c for c in plan["contacts"]}
            for change in body.get("changes", []):
                c = by_key.get(change.get("key"))
                if not c:
                    continue
                for k in ("action", "new_name", "merge_into", "note_to_self"):
                    if k in change:
                        c[k] = change[k]
            save_plan(plan)
            self._send(200, json.dumps({"ok": True}))
        elif path == "/api/export":
            n = cmd_export()
            self._send(200, json.dumps({"ok": True, "path": str(OUT), "count": n}))
        else:
            self._send(404, "{}")


def cmd_serve():
    srv = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
    print(f"Review at http://127.0.0.1:{PORT}/{TOKEN}/  (Ctrl-C to stop)", flush=True)
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    WORK.mkdir(parents=True, exist_ok=True)
    cmd = sys.argv[1] if len(sys.argv) > 1 else "status"
    {"load": cmd_load, "status": cmd_status, "serve": cmd_serve, "export": cmd_export}.get(cmd, lambda: print(__doc__))()
