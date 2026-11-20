#!/usr/bin/env python3
"""
Password cleanup: merge password exports (Chrome profiles, Apple Passwords / iCloud,
Firefox, Google Password Manager), then go through every account one at a time:
keep it, change it, mark it as already in Asterism, or drop it.

Safety:
  * Never prints a password. Passwords are only copied to the clipboard when you ask,
    and the clipboard is cleared after 30 seconds.
  * The tracker it keeps (tracker.csv) holds NO passwords: only site, user name,
    where it was found, your decision and dates. It is safe to keep after cleanup.
  * Passwords are read from your export files each time; nothing else stores them,
    except `export`, which writes to-vault.csv for Asterism's importer.

Usage:
  cleanup.py serve              Review in your browser (local only, http://127.0.0.1)
  cleanup.py add FILE.csv ...   Register export files (name them e.g. chrome-personal.csv)
  cleanup.py review             Go through accounts one by one (resume any time)
  cleanup.py review --all       Also revisit accounts you already decided
  cleanup.py review SEARCH      Only accounts whose site or user name contains SEARCH
  cleanup.py status             Progress summary
  cleanup.py list [DECISION]    List accounts (no passwords), optionally by decision
  cleanup.py export             Write to-vault.csv with the accounts you chose to keep
  cleanup.py trash-exports      Move the export files and to-vault.csv to the Trash

Work folder: the folder this script is in (override with CLEANUP_DIR). Every .csv
export placed there is picked up automatically.
"""
import csv
import datetime as dt
import hashlib
import json
import os
import shutil
import subprocess
import sys
import urllib.parse
from pathlib import Path

WORK = Path(os.environ.get("CLEANUP_DIR", str(Path(__file__).resolve().parent))).expanduser()
OLD_WORK = Path.home() / "Password Cleanup"
TRACKER = WORK / "tracker.csv"
META = WORK / "exports.json"
TO_VAULT = WORK / "to-vault.csv"

FIELDS = ["key", "site", "title", "url", "username", "importance", "found_in", "differs",
          "reused", "strength", "decision", "use_from", "changed_on", "browsers_cleaned",
          "note", "decided_on", "service", "category"]

DECISIONS = {
    "todo": "Not looked at yet",
    "later": "Come back later",
    "keep": "Keep: add to Asterism as is",
    "exported": "Keep: written to to-vault.csv",
    "invault": "Already in Asterism",
    "changed": "Changed and saved in Asterism",
    "drop": "Don't need: remove from browsers / close account",
}

IMPORTANCE = ["Email & Apple/Google", "Bank", "Money & shopping", "Other"]

# ---------------------------------------------------------------- terminal helpers

TTY = sys.stdout.isatty()
def c(code, s): return f"\033[{code}m{s}\033[0m" if TTY else s
bold = lambda s: c("1", s)
dim = lambda s: c("2", s)
red = lambda s: c("31", s)
green = lambda s: c("32", s)
yellow = lambda s: c("33", s)
blue = lambda s: c("34", s)

def clear():
    if TTY:
        print("\033[2J\033[H", end="")

def ask(prompt):
    try:
        return input(prompt).strip()
    except EOFError:
        return "q"

def copy(value, what):
    """Copy to the clipboard and clear it 30 s later if it still holds the same value."""
    if not value:
        print(yellow(f"  No {what} to copy."))
        return
    subprocess.run(["pbcopy"], input=value.encode(), check=False)
    digest = hashlib.sha256(value.encode()).hexdigest()
    script = ('sleep 30; [ "$(pbpaste | shasum -a 256 | cut -d" " -f1)" = "$H" ] '
              '&& printf "" | pbcopy')
    subprocess.Popen(["/bin/sh", "-c", script], env={"H": digest, "PATH": "/usr/bin:/bin"},
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
    print(green(f"  Copied {what}. Clipboard clears in 30 s."))

def open_url(url):
    subprocess.run(["open", url], check=False)

def today():
    return dt.date.today().isoformat()

# ---------------------------------------------------------------- sites

SECOND_LEVEL = {"co", "com", "net", "org", "gov", "ac", "edu", "nic", "res", "gen", "firm",
                "ind", "bank", "fin", "ltd", "plc", "me", "sch"}

def host_of(url):
    url = (url or "").strip()
    if not url:
        return ""
    if url.startswith("android://"):
        # android://<hash>@com.example.app/
        pkg = url.split("@")[-1].strip("/")
        return "app:" + pkg
    if "://" not in url:
        url = "https://" + url
    try:
        host = urllib.parse.urlsplit(url).hostname or ""
    except ValueError:
        return ""
    return host.lower().removeprefix("www.")

def site_of(url, title):
    host = host_of(url)
    if host.startswith("app:"):
        parts = host[4:].split(".")
        return ".".join(reversed(parts[:2])) if len(parts) >= 2 else host[4:]
    if host:
        if host.replace(".", "").isdigit() or host == "localhost":
            return host
        labels = host.split(".")
        if len(labels) >= 3 and len(labels[-1]) == 2 and labels[-2] in SECOND_LEVEL:
            return ".".join(labels[-3:])
        return ".".join(labels[-2:])
    return (title or "").strip().lower() or "(no site)"

def change_url(url, site):
    host = host_of(url)
    if host.startswith("app:") or not host:
        host = site if "." in site else ""
    return f"https://{host}/.well-known/change-password" if host else ""

def importance(site, title):
    text = f"{site} {title}".lower()
    if any(k in text for k in ["gmail", "google", "apple", "icloud", "outlook", "hotmail",
                               "live.com", "microsoft", "yahoo", "proton", "zoho"]):
        return 0
    if "bank" in text or any(k in text for k in ["hdfc", "icici", "sbi", "axis", "kotak",
                                                 "idfc", "yesbank", "indusind", "federal"]):
        return 1
    if any(k in text for k in ["pay", "upi", "wallet", "amazon", "flipkart", "zerodha", "groww",
                               "upstox", "kite", "mutual", "invest", "broker", "incometax",
                               "tax", "insurance", "policy", "lic", "card", "credit", "loan",
                               "paypal", "stripe", "crypto", "coin"]):
        return 2
    return 3

def strength(pw):
    classes = sum([any(ch.islower() for ch in pw), any(ch.isupper() for ch in pw),
                   any(ch.isdigit() for ch in pw), any(not ch.isalnum() for ch in pw)])
    if len(pw) < 10 or classes <= 1:
        return "weak"
    if len(pw) < 14 or classes <= 2:
        return "fair"
    return "strong"

# ---------------------------------------------------------------- categories

CATEGORIES = ["Email & identity", "Banking & insurance", "Shopping & food", "Government & IDs",
              "Education & exams", "Research & publishing", "Jobs & work", "Developer & cloud",
              "Local, routers & self-hosted", "Social & messaging", "Games & entertainment",
              "Apps & devices", "Other"]

# site -> (service name, category index). Same company on several domains shares a name.
SERVICES = {
    "google.com": ("Google", 0), "icloud.com": ("Apple", 0), "apple.com": ("Apple", 0),
    "live.com": ("Microsoft", 0), "yahoo.com": ("Yahoo", 0), "zoho.in": ("Zoho", 0),
    "hdfc.bank.in": ("HDFC Bank", 1), "hdfcbank.com": ("HDFC Bank", 1),
    "bankofbaroda.bank.in": ("Bank of Baroda", 1), "bankofbaroda.com": ("Bank of Baroda", 1),
    "kalupur.bank.in": ("Kalupur Bank", 1), "kalupurbank.com": ("Kalupur Bank", 1),
    "kotak.bank.in": ("Kotak Bank", 1), "licindia.in": ("LIC", 1),
    "healthindiatpa.com": ("Health India TPA", 1), "wibmo.com": ("Wibmo (card OTP)", 1),
    "amazon.com": ("Amazon", 2), "amazon.in": ("Amazon", 2), "flipkart.com": ("Flipkart", 2),
    "nike.com": ("Nike", 2), "starbucks.com": ("Starbucks", 2), "mcdonaldsapps.com": ("McDonald's", 2),
    "ubercab.com": ("Uber", 2), "coverscart.com": ("CoversCart", 2), "stickerdise.com": ("Stickerdise", 2),
    "aaramkhor.com": ("Aaramkhor", 2),
    "admissions.nic.in": ("NIC Admissions", 3), "org.nic": ("NIC", 3), "digitalgujarat.gov.in": ("Digital Gujarat", 3),
    "digitallocker.gov.in": ("DigiLocker", 3), "meripehchaan.gov.in": ("DigiLocker", 3),
    "gujarat.gov.in": ("Gujarat Govt", 3), "mca.gov.in": ("MCA", 3), "parivahan.gov.in": ("Parivahan", 3),
    "sih.gov.in": ("Smart India Hackathon", 3), "gseb.org": ("GSEB", 3), "org.cris": ("CRIS (Railways)", 3),
    "bsnl.in": ("BSNL", 3),
    "ahduni.edu.in": ("Ahmedabad University", 4), "daiict.ac.in": ("DA-IICT", 4), "dau.ac.in": ("DA-IICT", 4),
    "iiit.ac.in": ("IIIT", 4), "ksv.ac.in": ("KSV", 4), "ldrp.ac.in": ("LDRP", 4),
    "nirmauni.ac.in": ("Nirma University", 4), "nptel.ac.in": ("NPTEL", 4), "digialm.com": ("TCS iON exams", 4),
    "tcsapps.com": ("TCS iON exams", 4), "barcocesexam.in": ("BARC OCES exam", 4),
    "meritnation.com": ("Meritnation", 4), "sarthaks.com": ("Sarthaks", 4), "theextraclass.com": ("The Extra Class", 4),
    "udemy.com": ("Udemy", 4), "qniverse.in": ("Qniverse", 4), "targetx.in": ("TargetX", 4),
    "arihant.com": ("Arihant", 4), "exercism.org": ("Exercism", 4), "codeforces.com": ("Codeforces", 4),
    "leetcode.com": ("LeetCode", 4), "hackthebox.com": ("Hack The Box", 4), "tryhackme.com": ("TryHackMe", 4),
    "mmpsrpc.in": ("MMPSRPC", 4), "14.139.122.109": ("University portal (IP)", 4),
    "editorialmanager.com": ("Editorial Manager", 5), "elsevier.com": ("Elsevier", 5), "ieee.org": ("IEEE", 5),
    "indersciencesubmissions.com": ("Inderscience", 5), "ioppublishing.org": ("IOP Publishing", 5),
    "manuscriptcentral.com": ("ScholarOne", 5), "openreview.net": ("OpenReview", 5), "orcid.org": ("ORCID", 5),
    "overleaf.com": ("Overleaf", 5), "researchgate.net": ("ResearchGate", 5), "sci-cult.net": ("Sci-Cult", 5),
    "wikimedia.org": ("Wikimedia", 5),
    "myworkdayjobs.com": ("Workday jobs", 6), "sapsf.com": ("SAP SuccessFactors", 6), "harman.com": ("Harman", 6),
    "ipragmatech.com": ("iPragmatech", 6), "apni.com": ("Apni", 6),
    "auth0.com": ("Auth0", 7), "docker.com": ("Docker", 7), "expo.dev": ("Expo", 7), "github.com": ("GitHub", 7),
    "hetzner.com": ("Hetzner", 7), "huggingface.co": ("Hugging Face", 7), "ionicframework.com": ("Ionic", 7),
    "lightning.ai": ("Lightning AI", 7), "n8n.cloud": ("n8n", 7), "openai.com": ("OpenAI", 7),
    "oracle.com": ("Oracle", 7), "oraclecloud.com": ("Oracle", 7), "paperspace.com": ("Paperspace", 7),
    "sentry.io": ("Sentry", 7), "serper.dev": ("Serper", 7), "signin.aws": ("AWS", 7), "supabase.com": ("Supabase", 7),
    "vultr.com": ("Vultr", 7), "b2clogin.com": ("Azure AD B2C logins", 7), "afraid.org": ("FreeDNS", 7),
    "get.tech": (".tech domains", 7), "name.com": ("Name.com", 7), "namecheap.com": ("Namecheap", 7),
    "ryne.ai": ("Ryne AI", 7), "cricketdata.org": ("CricketData API", 7), "kaggle.com": ("Kaggle", 7),
    "jiobase.com": ("JioBase", 7),
    "vercel.app": ("Vercel apps", 8), "netlify.app": ("Netlify apps", 8), "firebaseapp.com": ("Firebase apps", 8),
    "trycloudflare.com": ("Cloudflare tunnels", 8), "ngrok-free.dev": ("ngrok tunnels", 8),
    "replit.dev": ("Replit apps", 8), "reflectify.live": ("Reflectify", 8), "slantie": ("Own projects", 8),
    "quantumpaper.future": ("Own projects", 8), "glyph.today": ("Glyph", 8),
    "tplink.com": ("TP-Link", 8), "tplinkcloud.com": ("TP-Link", 8), "tikona.in": ("Tikona", 8),
    "discord.com": ("Discord", 9), "facebook.com": ("Facebook", 9), "instagram.com": ("Instagram", 9),
    "linkedin.com": ("LinkedIn", 9), "reddit.com": ("Reddit", 9), "snapchat.com": ("Snapchat", 9),
    "twitter.com": ("X (Twitter)", 9), "beeper.com": ("Beeper", 9), "webex.com": ("Webex", 9), "zoom.us": ("Zoom", 9),
    "activision.com": ("Activision", 10), "callofduty.com": ("Activision", 10), "epicgames.com": ("Epic Games", 10),
    "riotgames.com": ("Riot Games", 10), "steampowered.com": ("Steam", 10), "twitch.tv": ("Twitch", 10),
    "venge.io": ("Venge.io", 10), "spotify.com": ("Spotify", 10), "movy.sx": ("Movy", 10), "zoro.to": ("Zoro", 10),
    "amd.com": ("AMD", 11), "avast.com": ("Avast", 11), "cisco.com": ("Cisco", 11), "foxit.com": ("Foxit", 11),
    "lenovo.com": ("Lenovo", 11), "msiindia.com": ("MSI", 11), "nvidia.com": ("NVIDIA", 11), "opera.com": ("Opera", 11),
    "xiaomi.com": ("Xiaomi", 11), "notion.com": ("Notion", 11), "notion.so": ("Notion", 11), "mega.nz": ("MEGA", 11),
    "teamviewer.com": ("TeamViewer", 11), "raspberrypi.com": ("Raspberry Pi", 11),
    "digital.com": ("Digital.com", 12), "reeplee.com": ("Reeplee", 12),
}

def classify(site):
    if site in SERVICES:
        name, i = SERVICES[site]
        return name, CATEGORIES[i]
    if site in ("localhost", "127.0.0.1") or site.replace(".", "").isdigit():
        return ("This Mac" if site in ("localhost", "127.0.0.1") else f"Device {site}"), CATEGORIES[8]
    for words, i in [(("bank",), 1), (("gov.in", "nic.in"), 3), ((".ac.in", ".edu"), 4),
                     ((".app", ".dev"), 8)]:
        if any(w in site for w in words):
            return site, CATEGORIES[i]
    return site, CATEGORIES[-1]

# ---------------------------------------------------------------- exports

def pick(row, keys):
    for k in keys:
        if k in row and row[k] is not None:
            return row[k].strip()
    return ""

def read_export(path, label):
    with open(path, newline="", encoding="utf-8-sig") as f:
        reader = csv.DictReader(f)
        if reader.fieldnames is None:
            return []
        out = []
        for raw in reader:
            row = {(k or "").strip().lower(): (v or "") for k, v in raw.items()}
            pw = pick(row, ["password", "login_password"])
            if not pw:
                continue
            url = pick(row, ["url", "login_uri", "website", "origin"])
            title = pick(row, ["title", "name"])
            changed = ""
            ms = pick(row, ["timepasswordchanged"])  # Firefox only
            if ms.isdigit():
                changed = dt.datetime.fromtimestamp(int(ms) / 1000).date().isoformat()
            out.append({
                "title": title, "url": url,
                "username": pick(row, ["username", "login_username", "user name", "email", "login"]),
                "password": pw, "notes": pick(row, ["notes", "note", "comments"]),
                "totp": pick(row, ["otpauth", "login_totp", "totp"]),
                "changed": changed, "source": label,
            })
        return out

def load_meta():
    if META.exists():
        return json.loads(META.read_text())
    return []

def save_meta(meta):
    META.write_text(json.dumps(meta, indent=2))
    os.chmod(META, 0o600)

def load_accounts():
    """key -> account with all entries (passwords stay in memory only)."""
    accounts = {}
    missing = []
    for e in load_meta():
        p = Path(e["path"])
        if not p.exists():
            missing.append(e["label"])
            continue
        for r in read_export(p, e["label"]):
            site = site_of(r["url"], r["title"])
            key = f"{site}|{r['username'].lower()}"
            acc = accounts.setdefault(key, {"key": key, "site": site, "title": r["title"] or site,
                                            "url": r["url"], "username": r["username"],
                                            "entries": []})
            if not acc["url"].startswith("http") and r["url"].startswith("http"):
                acc["url"] = r["url"]
            acc["entries"].append(r)
    return accounts, missing

def derived(accounts):
    """Flags that need passwords to compute; the results hold no passwords."""
    by_pw = {}
    for acc in accounts.values():
        for pw in {e["password"] for e in acc["entries"]}:
            by_pw.setdefault(pw, set()).add(acc["site"])
    out = {}
    for key, acc in accounts.items():
        pws = {e["password"] for e in acc["entries"]}
        sources = []
        for e in acc["entries"]:
            if e["source"] not in sources:
                sources.append(e["source"])
        reused = max((len(by_pw[p]) - 1 for p in pws), default=0)
        out[key] = {
            "site": acc["site"], "title": acc["title"], "url": acc["url"],
            "username": acc["username"],
            "importance": str(importance(acc["site"], acc["title"])),
            "found_in": " + ".join(sources),
            "differs": str(len(pws)) if len(pws) > 1 else "",
            "reused": str(reused) if reused else "",
            "strength": min((strength(p) for p in pws),
                            key=["weak", "fair", "strong"].index),
            "firefox_changed": max((e["changed"] for e in acc["entries"]), default=""),
        }
    return out

# ---------------------------------------------------------------- tracker

def read_tracker():
    if not TRACKER.exists():
        return {}
    with open(TRACKER, newline="", encoding="utf-8") as f:
        return {r["key"]: {k: r.get(k, "") for k in FIELDS} for r in csv.DictReader(f)}

def write_tracker(rows):
    tmp = TRACKER.with_suffix(".tmp")
    rank = lambda r: CATEGORIES.index(r["category"]) if r.get("category") in CATEGORIES else 99
    order = sorted(rows.values(), key=lambda r: (rank(r), (r.get("service") or r["site"]).lower(),
                                                  r["site"], r["username"]))
    with open(tmp, "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=FIELDS)
        w.writeheader()
        w.writerows(order)
    os.chmod(tmp, 0o600)
    tmp.replace(TRACKER)

def refresh(rows, flags):
    """Merge freshly computed flags into the tracker, keeping your decisions."""
    for key, f in flags.items():
        r = rows.setdefault(key, {k: "" for k in FIELDS} | {"key": key, "decision": "todo"})
        for k in ["site", "title", "url", "username", "importance", "found_in", "differs",
                  "reused", "strength"]:
            r[k] = f[k]
        if f["firefox_changed"] and not r["changed_on"]:
            r["changed_on"] = f["firefox_changed"]
    for r in rows.values():
        service, category = classify(r["site"])
        r["service"] = r.get("service") or service
        r["category"] = r.get("category") or category
    return rows

def setup():
    WORK.mkdir(parents=True, exist_ok=True)
    os.chmod(WORK, 0o700)
    old = OLD_WORK / "tracker.csv"
    if not TRACKER.exists() and old.exists() and OLD_WORK.resolve() != WORK.resolve():
        shutil.copy2(old, TRACKER)   # keep decisions made before the folder moved
    sync_folder()

def sync_folder():
    """Register every password export in the work folder; forget ones that were moved away
    from their recorded path but now sit in the folder."""
    meta = [e for e in load_meta() if Path(e["path"]).exists()]
    known = {Path(e["path"]).resolve() for e in meta}
    skipped = []
    for p in sorted(WORK.glob("*.csv")):
        if p.name in (TRACKER.name, TO_VAULT.name) or p.resolve() in known:
            continue
        try:
            ok = len(read_export(p, p.stem)) > 0
        except (UnicodeDecodeError, csv.Error):
            ok = False
        if ok:
            meta.append({"path": str(p.resolve()), "label": p.stem})
        else:
            skipped.append(p.name)
    save_meta(meta)
    return skipped

# ---------------------------------------------------------------- commands

def cmd_add(files):
    if not files:
        sys.exit("Give one or more export .csv files.")
    setup()
    meta = load_meta()
    known = {e["path"] for e in meta}
    for name in files:
        p = Path(name).expanduser().resolve()
        if not p.exists():
            print(red(f"Not found: {name}"))
            continue
        try:
            n = len(read_export(p, p.stem))
        except (UnicodeDecodeError, csv.Error) as err:
            print(red(f"Couldn't read {p.name}: {err}"))
            continue
        if n == 0:
            print(red(f"{p.name}: no password column or no rows. Is it a password export?"))
            continue
        if str(p) not in known:
            meta.append({"path": str(p), "label": p.stem})
        print(green(f"Added {p.name}: {n} passwords, labelled '{p.stem}'"))
    save_meta(meta)
    accounts, _ = load_accounts()
    rows = refresh(read_tracker(), derived(accounts))
    write_tracker(rows)
    print(f"\n{len(rows)} accounts in the tracker. Next: {bold('cleanup.py review')}")

def cmd_status():
    if WORK.exists():
        setup()
        accounts, _ = load_accounts()
        if accounts:
            write_tracker(refresh(read_tracker(), derived(accounts)))
    rows = read_tracker()
    if not rows:
        sys.exit("Nothing yet. Start with: cleanup.py add chrome-personal.csv icloud.csv ...")
    counts = {}
    for r in rows.values():
        counts[r["decision"]] = counts.get(r["decision"], 0) + 1
    done = len(rows) - counts.get("todo", 0) - counts.get("later", 0)
    print(bold(f"{done} of {len(rows)} accounts decided\n"))
    for d, label in DECISIONS.items():
        if counts.get(d):
            print(f"  {counts[d]:>4}  {label}")
    pending = [r for r in rows.values()
               if r["decision"] in ("changed", "drop", "invault")
               and r["browsers_cleaned"] not in ("yes", "kept")]
    if pending:
        print(yellow(f"\n  {len(pending)} still need the old copy updated or deleted in the browser"))
    todo = [r for r in rows.values() if r["decision"] in ("todo", "later")]
    for i, name in enumerate(IMPORTANCE):
        n = sum(1 for r in todo if r["importance"] == str(i))
        if n:
            print(dim(f"  {n} left in {name}"))
    for e in load_meta():
        if not Path(e["path"]).exists():
            print(dim(f"  Export '{e['label']}' is gone (copying passwords needs it)."))

def cmd_list(decision=None):
    rows = read_tracker()
    for r in sorted(rows.values(), key=lambda r: (int(r["importance"]), r["site"])):
        if decision and r["decision"] != decision:
            continue
        flags = " ".join(x for x in [r["strength"] if r["strength"] != "strong" else "",
                                     f"reused×{r['reused']}" if r["reused"] else "",
                                     "differs" if r["differs"] else ""] if x)
        print(f"{r['decision']:<9} {r['site']:<28} {r['username'][:34]:<34} "
              f"{r['changed_on'] or '-':<10} {r['found_in']:<30} {flags}")

def describe(r, acc):
    imp = int(r["importance"])
    print(bold(f"{r['site']}") + dim(f"   {IMPORTANCE[imp]}"))
    if r["title"] and r["title"].lower() != r["site"]:
        print(dim(f"  {r['title']}"))
    print(f"  User name     {r['username'] or dim('(none)')}")
    print(f"  Found in      {r['found_in']}")
    issues = []
    if r["differs"]:
        issues.append(yellow(f"{r['differs']} different passwords between sources"))
    if r["reused"]:
        issues.append(red(f"same password used on {r['reused']} other site(s)"))
    if r["strength"] == "weak":
        issues.append(red("weak"))
    elif r["strength"] == "fair":
        issues.append(yellow("could be stronger"))
    print(f"  Password      {', '.join(issues) if issues else green('looks fine')}")
    print(f"  Last changed  {r['changed_on'] or dim('unknown (exports do not include it)')}")
    print(f"  Decision      {DECISIONS[r['decision']]}")
    if r["note"]:
        print(f"  Note          {r['note']}")
    if acc is None:
        print(dim("  (Export file not found: copying is unavailable.)"))

def choose_password(r, acc, why):
    """Pick one of several passwords for this account. Returns source label or ''."""
    if acc is None:
        return ""
    options = []
    for e in acc["entries"]:
        if e["password"] not in [o[1] for o in options]:
            options.append((e["source"], e["password"]))
    if len(options) == 1:
        return options[0][0]
    print(f"\n  The sources have different passwords. Which one {why}?")
    for i, (src, _) in enumerate(options, 1):
        print(f"   [{i}] the one in {src}")
    print("   [c<n>] copy option n to try it, e.g. c1")
    while True:
        a = ask("  > ").lower()
        if a.startswith("c") and a[1:].isdigit() and 1 <= int(a[1:]) <= len(options):
            copy(options[int(a[1:]) - 1][1], f"password from {options[int(a[1:]) - 1][0]}")
        elif a.isdigit() and 1 <= int(a) <= len(options):
            return options[int(a) - 1][0]
        elif a in ("", "q", "b"):
            return ""

def password_for(acc, source):
    if acc is None:
        return ""
    for e in acc["entries"]:
        if e["source"] == source or not source:
            return e["password"]
    return acc["entries"][0]["password"]

def browser_cleanup(r):
    print(f"\n  Old copies live in: {bold(r['found_in'])}")
    if r["decision"] == "drop":
        print("  Delete it there so it stops autofilling. If the account itself is no longer")
        print("  needed, close it on the site first (account settings → delete account).")
    else:
        print("  Update it there to the new password, or delete it there if you only want")
        print("  Asterism to hold it.")
    print(dim("  Chrome: chrome://password-manager/passwords   iCloud: Passwords app"))
    a = ask("  Done in all of them? [y] yes  [n] not yet  > ").lower()
    r["browsers_cleaned"] = "yes" if a == "y" else ""

def change_flow(r, acc):
    url = change_url(r["url"], r["site"])
    print(bold("\n  Change this password"))
    print("  1. In Asterism, open (or add) this account and use Change Password:")
    print("     it generates the new one and keeps the old one in history.")
    print("  2. On the site, sign in and set the new password (paste it from Asterism).")
    print("  3. Sign out and back in with the new password to be sure it took.")
    print(dim("  [o] open the site's change-password page  [u] copy user name  "
              "[p] copy current password"))
    while True:
        a = ask("  [d] done, changed   [b] back without changing  > ").lower()
        if a == "o":
            if url:
                open_url(url)
                print(dim(f"  Opened {url} (sites that don't support this land on their home page)."))
            else:
                print(yellow("  No website for this one."))
        elif a == "u":
            copy(r["username"], "user name")
        elif a == "p":
            src = r["use_from"] or choose_password(r, acc, "is current")
            copy(password_for(acc, src), "current password")
        elif a == "d":
            r["decision"], r["changed_on"], r["decided_on"] = "changed", today(), today()
            r["browsers_cleaned"] = ""
            browser_cleanup(r)
            return True
        elif a in ("b", "q", ""):
            return False

def cmd_review(args):
    setup()
    if not load_meta() and not TRACKER.exists():
        sys.exit("Nothing yet. Start with: cleanup.py add chrome-personal.csv icloud.csv ...")
    show_all = "--all" in args
    search = " ".join(a for a in args if a != "--all").lower()
    accounts, missing = load_accounts()
    rows = refresh(read_tracker(), derived(accounts)) if accounts else read_tracker()
    write_tracker(rows)

    def wanted(r):
        if search:
            return search in r["site"].lower() or search in r["username"].lower() \
                or search in r["title"].lower()
        return show_all or r["decision"] in ("todo", "later")

    def risk(r):
        return (int(r["importance"]), r["decision"] == "later",
                -(r["strength"] == "weak") - bool(r["reused"]), r["site"], r["username"])

    queue = sorted((r for r in rows.values() if wanted(r)), key=risk)
    if not queue:
        print(green("Nothing left to review.") + " See: cleanup.py status")
        return
    i = 0
    while 0 <= i < len(queue):
        r = queue[i]
        acc = accounts.get(r["key"])
        clear()
        decided = len(rows) - sum(1 for x in rows.values() if x["decision"] in ("todo", "later"))
        print(dim(f"[{i + 1}/{len(queue)}]   {decided} of {len(rows)} decided overall"
                  + (f"   missing exports: {', '.join(missing)}" if missing else "")) + "\n")
        describe(r, acc)
        print()
        print(f"  {bold('[k]')} keep → add to Asterism as is     {bold('[c]')} change it now")
        print(f"  {bold('[v]')} already in Asterism              {bold('[x]')} don't need it")
        print(f"  {bold('[l]')} later   {bold('[n]')} note   {bold('[o]')} open site   "
              f"{bold('[u]')} copy user   {bold('[p]')} copy password")
        print(f"  {bold('[enter]')} next   {bold('[-]')} previous   {bold('[q]')} save & quit")
        a = ask("\n> ").lower()
        if a == "q":
            break
        elif a == "-":
            i = max(0, i - 1)
            continue
        elif a == "":
            i += 1
            continue
        elif a == "k":
            src = choose_password(r, acc, "should go into Asterism")
            if r["differs"] and not src:
                continue
            r["decision"], r["use_from"], r["decided_on"] = "keep", src, today()
        elif a == "c":
            if not change_flow(r, acc):
                continue
        elif a == "v":
            r["decision"], r["decided_on"] = "invault", today()
            if ask("  Is the browser copy still around and not needed? [y/n] > ").lower() == "y":
                browser_cleanup(r)
            else:
                r["browsers_cleaned"] = "yes"
        elif a == "x":
            r["decision"], r["decided_on"] = "drop", today()
            browser_cleanup(r)
        elif a == "l":
            r["decision"] = "later"
        elif a == "n":
            r["note"] = ask("  Note (no passwords): ")
            write_tracker(rows)
            continue
        elif a == "o":
            if r["url"].startswith("http"):
                open_url(r["url"])
            continue
        elif a == "u":
            copy(r["username"], "user name")
            ask(dim("  [enter] "))
            continue
        elif a == "p":
            src = r["use_from"] or choose_password(r, acc, "do you want")
            copy(password_for(acc, src), "password")
            ask(dim("  [enter] "))
            continue
        else:
            continue
        write_tracker(rows)
        i += 1
    write_tracker(rows)
    print()
    cmd_status()

def do_export():
    rows = read_tracker()
    keep = [r for r in rows.values() if r["decision"] == "keep"]
    if not keep:
        return 0, "No accounts marked keep. (Changed ones are already in Asterism.)"
    accounts, _ = load_accounts()
    written = 0
    with open(TO_VAULT, "w", newline="", encoding="utf-8") as f:
        os.chmod(TO_VAULT, 0o600)
        w = csv.writer(f)
        w.writerow(["name", "url", "username", "password", "note", "otpauth"])
        for r in keep:
            acc = accounts.get(r["key"])
            if acc is None:
                continue
            entry = next((e for e in acc["entries"] if e["source"] == r["use_from"]),
                         acc["entries"][0])
            notes = next((e["notes"] for e in acc["entries"] if e["notes"]), "")
            totp = next((e["totp"] for e in acc["entries"] if e["totp"]), "")
            w.writerow([r["title"], r["url"], r["username"], entry["password"], notes, totp])
            r["decision"] = "exported"
            written += 1
    write_tracker(rows)
    return written, (f"Wrote {written} account(s) to {TO_VAULT.name}. In Asterism: Other Items → + → "
                     "Import Passwords → choose to-vault.csv. Then move the export files to the Trash.")

def cmd_export():
    setup()
    print(do_export()[1])

def do_trash():
    trash = Path.home() / ".Trash"
    moved = []
    for p in [Path(e["path"]) for e in load_meta()] + [TO_VAULT]:
        if p.exists():
            dest = trash / p.name
            n = 1
            while dest.exists():
                dest = trash / f"{p.stem} {n}{p.suffix}"
                n += 1
            shutil.move(str(p), dest)
            moved.append(p.name)
    if not moved:
        return "Nothing to move."
    return (f"Moved to Trash: {', '.join(moved)}. Empty the Trash, and check Downloads and "
            "iCloud Drive for other copies. The tracker (no passwords) stays.")

def cmd_trash():
    print(do_trash())

# ---------------------------------------------------------------- browser review

def option_groups(acc):
    """Distinct passwords as lists of source labels (no passwords)."""
    groups = {}
    for e in (acc or {}).get("entries", []):
        labels = groups.setdefault(e["password"], [])
        if e["source"] not in labels:
            labels.append(e["source"])
    return list(groups.values())

def cmd_serve():
    import http.server
    import secrets

    setup()
    st = {}

    def reload():
        st["skipped"] = sync_folder()
        accounts, missing = load_accounts()
        rows = refresh(read_tracker(), derived(accounts)) if accounts else read_tracker()
        write_tracker(rows)
        st.update(accounts=accounts, missing=missing, rows=rows)

    def snapshot():
        rows = []
        for r in st["rows"].values():
            acc = st["accounts"].get(r["key"])
            url = r["url"] if r["url"].startswith(("http://", "https://")) else ""
            rows.append(dict(r, options=option_groups(acc), hasExport=acc is not None,
                             siteUrl=url, changeUrl=change_url(r["url"], r["site"])))
        return {"rows": rows, "categories": CATEGORIES, "missing": st["missing"], "skipped": st["skipped"],
                "folder": str(WORK), "today": today()}

    def update(body):
        r = st["rows"].get(body.get("key", ""))
        if r is None:
            raise ValueError("Unknown account.")
        d = body.get("decision")
        if d:
            if d not in DECISIONS:
                raise ValueError("Unknown decision.")
            if d == "keep":
                groups = option_groups(st["accounts"].get(r["key"]))
                src = body.get("use_from", r["use_from"])
                if len(groups) > 1 and not any(src in g for g in groups):
                    raise ValueError("Pick which password to keep first.")
                if len(groups) == 1:
                    src = groups[0][0]
                r["use_from"] = src or ""
            r["decision"] = d
            r["decided_on"] = "" if d in ("todo", "later") else today()
            if d == "changed":
                r["changed_on"] = today()
            if d in ("changed", "drop", "invault"):
                r["browsers_cleaned"] = ""
        if "category" in body and body["category"] not in CATEGORIES:
            raise ValueError("Unknown category.")
        for f in ("use_from", "note", "browsers_cleaned", "category", "service"):
            if f in body and not (f == "use_from" and d == "keep"):
                r[f] = str(body[f]).replace("\n", " ")[:500]
        write_tracker(st["rows"])

    def do_copy(body):
        r = st["rows"].get(body.get("key", ""))
        if r is None:
            raise ValueError("Unknown account.")
        if body.get("what") == "username":
            copy(r["username"], "user name")
            return "User name copied"
        acc = st["accounts"].get(r["key"])
        if acc is None:
            raise ValueError("Its export file is gone, so the password can't be copied.")
        src = body.get("source") or r["use_from"]
        copy(password_for(acc, src), "password")
        return "Password copied · clipboard clears in 30 s"

    reload()
    token = secrets.token_urlsafe(24)
    base = f"/{token}/"
    page = REVIEW_HTML.encode()

    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, *a):
            pass

        def allowed(self):
            port = self.server.server_address[1]
            return self.headers.get("Host") in (f"127.0.0.1:{port}", f"localhost:{port}")

        def reply(self, code, body, ctype="application/json"):
            data = body if isinstance(body, bytes) else json.dumps(body).encode()
            self.send_response(code)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("Referrer-Policy", "no-referrer")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header("X-Frame-Options", "DENY")
            self.send_header("Content-Security-Policy",
                             "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; "
                             "connect-src 'self'; img-src data:; frame-ancestors 'none'; base-uri 'none'")
            self.end_headers()
            self.wfile.write(data)

        def do_GET(self):
            path = self.path.split("?")[0]
            if not self.allowed():
                return self.reply(403, {"error": "Forbidden"})
            if path == base:
                return self.reply(200, page, "text/html; charset=utf-8")
            if path == base + "api/state":
                return self.reply(200, snapshot())
            self.reply(404, {"error": "Not found"})

        def do_POST(self):
            path = self.path.split("?")[0]
            port = self.server.server_address[1]
            origin = self.headers.get("Origin")
            if not self.allowed() or not path.startswith(base + "api/") or \
                    (origin and origin not in (f"http://127.0.0.1:{port}", f"http://localhost:{port}")):
                return self.reply(403, {"error": "Forbidden"})
            try:
                n = int(self.headers.get("Content-Length") or 0)
                body = json.loads(self.rfile.read(min(n, 65536)) or b"{}")
                action = path[len(base + "api/"):]
                if action == "update":
                    update(body)
                    return self.reply(200, snapshot())
                if action == "copy":
                    return self.reply(200, {"message": do_copy(body)})
                if action == "reload":
                    reload()
                    return self.reply(200, snapshot())
                if action == "export":
                    _, msg = do_export()
                    reload()
                    return self.reply(200, dict(snapshot(), message=msg))
                if action == "trash":
                    msg = do_trash()
                    reload()
                    return self.reply(200, dict(snapshot(), message=msg))
                self.reply(404, {"error": "Not found"})
            except (ValueError, json.JSONDecodeError) as err:
                self.reply(400, {"error": str(err)})

    server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
    url = f"http://127.0.0.1:{server.server_address[1]}{base}"
    print(bold("Password review is running") + f" · {len(st['rows'])} accounts")
    print(f"  {url}")
    print(dim("  Only this Mac can reach it, and only with this link. Ctrl-C to stop."))
    if os.environ.get("CLEANUP_NO_OPEN") != "1":
        open_url(url)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nStopped. Progress is saved.")


def main():
    args = sys.argv[1:]
    cmd = args[0] if args else "review"
    rest = args[1:]
    if cmd == "add":
        cmd_add(rest)
    elif cmd == "review":
        cmd_review(rest)
    elif cmd == "serve":
        cmd_serve()
    elif cmd == "status":
        cmd_status()
    elif cmd == "list":
        cmd_list(rest[0] if rest else None)
    elif cmd == "export":
        cmd_export()
    elif cmd == "trash-exports":
        cmd_trash()
    else:
        print(__doc__)

REVIEW_HTML = r'''<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Password Review</title>
<style>
:root{--bg:#f5f5f7;--panel:#fff;--side:#fbfbfd;--text:#1d1d1f;--muted:#6e6e73;--line:#e5e5ea;--accent:#0a66ff;--accentText:#fff;--sel:#e8f0ff;--red:#d70015;--orange:#c45500;--yellow:#a05a00;--green:#1a7f37;--chip:#f0f0f3}
@media (prefers-color-scheme:dark){:root{--bg:#141416;--panel:#1c1c1f;--side:#18181a;--text:#f2f2f7;--muted:#98989f;--line:#2c2c30;--accent:#3b8bff;--sel:#1f2a3d;--red:#ff6961;--orange:#ff9f43;--yellow:#ffd60a;--green:#4cd964;--chip:#2a2a2e}}
*{box-sizing:border-box}html,body{margin:0;height:100%}
body{background:var(--bg);color:var(--text);font:14px/1.45 -apple-system,BlinkMacSystemFont,"SF Pro Text",system-ui,sans-serif;display:grid;grid-template-rows:auto 1fr;overflow:hidden}
button{font:inherit;cursor:pointer;border:1px solid var(--line);background:var(--panel);color:var(--text);border-radius:8px;padding:6px 12px}
button:hover{filter:brightness(.97)}button.primary{background:var(--accent);color:var(--accentText);border-color:transparent}
button.small{padding:3px 9px;font-size:12px}button:disabled{opacity:.45;cursor:default}
kbd{font:11px ui-monospace,monospace;color:var(--muted);border:1px solid var(--line);border-radius:4px;padding:0 4px;margin-left:6px}
header{display:flex;align-items:center;gap:14px;padding:10px 16px;border-bottom:1px solid var(--line);background:var(--panel)}
header h1{font-size:15px;margin:0;white-space:nowrap}
.progress{flex:1;max-width:340px;height:6px;background:var(--chip);border-radius:3px;overflow:hidden}.progress div{height:100%;background:var(--green)}
#ptext{color:var(--muted);font-size:12px;white-space:nowrap}.spacer{flex:1}
main{display:grid;grid-template-columns:340px 1fr;min-height:0}
aside{background:var(--side);border-right:1px solid var(--line);display:flex;flex-direction:column;min-height:0}
.tools{padding:10px;display:grid;gap:8px;border-bottom:1px solid var(--line)}
input[type=search],textarea{font:inherit;color:var(--text);background:var(--panel);border:1px solid var(--line);border-radius:8px;padding:6px 10px;width:100%}
.seg{display:flex;flex-wrap:wrap;gap:4px}.seg button{padding:3px 9px;font-size:12px;border-radius:12px}.seg button.on{background:var(--text);color:var(--bg);border-color:transparent}
#list{overflow:auto;flex:1}
.svc{font-size:12px;font-weight:600;color:var(--muted);padding:6px 12px 2px 14px}
select{font:inherit;color:var(--text);background:var(--panel);border:1px solid var(--line);border-radius:8px;padding:5px 8px;width:100%}
.group{position:sticky;top:0;z-index:1;background:var(--side);font-size:11px;font-weight:600;text-transform:uppercase;letter-spacing:.04em;color:var(--muted);padding:10px 12px 4px}
.row{display:flex;align-items:center;gap:10px;padding:7px 12px;cursor:pointer;border-left:3px solid transparent}
.row:hover{background:var(--chip)}.row.sel{background:var(--sel);border-left-color:var(--accent)}
.row .t{flex:1;min-width:0}.row .s{font-weight:500;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.row .u{color:var(--muted);font-size:12px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.badge{flex:none;width:30px;height:30px;border-radius:8px;display:grid;place-items:center;color:#fff;font-weight:600;font-size:13px}
.badge.big{width:52px;height:52px;border-radius:13px;font-size:22px}
.dots{display:flex;gap:3px}.dot{width:7px;height:7px;border-radius:50%}
.chip{display:inline-block;font-size:11px;padding:1px 7px;border-radius:9px;background:var(--chip);color:var(--muted);margin:1px 2px 1px 0}
.chip.red{color:var(--red)}.chip.orange{color:var(--orange)}.chip.yellow{color:var(--yellow)}.chip.green{color:var(--green)}
section#detail{overflow:auto;padding:24px 32px 60px}
.wrap{max-width:760px;margin:0 auto;display:grid;gap:16px}
.card{background:var(--panel);border:1px solid var(--line);border-radius:12px;padding:16px 18px}
.head{display:flex;gap:14px;align-items:center}.head h2{margin:0;font-size:22px}.head .sub{color:var(--muted)}
.facts{display:grid;grid-template-columns:120px 1fr;gap:8px 12px;align-items:center}.facts .k{color:var(--muted)}
.actions{display:flex;flex-wrap:wrap;gap:8px}
.card h3{margin:0 0 8px;font-size:14px}.card p{margin:4px 0;color:var(--muted)}
.opt{display:flex;align-items:center;gap:8px;padding:8px 0;border-top:1px solid var(--line)}.opt:first-of-type{border-top:0}.opt .l{flex:1}
.callout{border-color:var(--accent);box-shadow:0 0 0 1px var(--accent) inset}
.warn{border-color:var(--orange)}
ol.steps{margin:6px 0 12px;padding-left:20px}ol.steps li{margin:6px 0}
.banner{display:flex;align-items:center;gap:10px}
.empty{color:var(--muted);text-align:center;margin-top:20vh}
#toast{position:fixed;bottom:20px;left:50%;transform:translateX(-50%);background:var(--text);color:var(--bg);padding:8px 16px;border-radius:10px;opacity:0;transition:opacity .2s;pointer-events:none;max-width:80vw}
#toast.show{opacity:1}
a{color:var(--accent)}
#modal{position:fixed;inset:0;background:#0006;display:none;place-items:center}#modal.show{display:grid}
#modal .card{max-width:440px}
@media (max-width:760px){main{grid-template-columns:1fr}aside{max-height:40vh}section#detail{padding:16px}}
</style></head>
<body>
<header>
  <h1>Password Review</h1>
  <div class="progress"><div id="pbar" style="width:0"></div></div>
  <span id="ptext"></span><span class="spacer"></span>
  <button id="bExport" class="small">Export keepers</button>
  <button id="bTrash" class="small">Trash export files</button>
  <button id="bReload" class="small" title="Re-read the CSV files in the folder">Reload</button>
</header>
<main>
  <aside>
    <div class="tools">
      <input type="search" id="q" placeholder="Search site or user name  ( / )">
      <div class="seg" id="filters"></div>
      <select id="cat"><option value="">All categories</option></select>
    </div>
    <div id="list"></div>
  </aside>
  <section id="detail"></section>
</main>
<div id="toast"></div>
<div id="modal"><div class="card"><h3>Move the export files to the Trash?</h3>
<p>They hold your passwords unencrypted. Your decisions stay; copying passwords stops working until you export again.</p>
<div class="actions" style="margin-top:12px"><button id="mNo">Cancel</button><button id="mYes" class="primary">Move to Trash</button></div></div></div>
<script>
const $=s=>document.querySelector(s);
const esc=s=>String(s??"").replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
const GROUPS=["Email & Apple/Google","Bank","Money & shopping","Other"];
const LABEL={todo:"Not decided",later:"Later",keep:"Keep → Asterism",exported:"Exported to Asterism",invault:"Already in Asterism",changed:"Changed",drop:"Don't need"};
const FILTERS=[["todo","To do"],["later","Later"],["cleanup","Browser cleanup"],["decided","Decided"],["all","All"]];
let S={rows:[],categories:[]},sel=null,filter="todo",q="",mode=null,catF="";
const catRank=r=>{const i=S.categories.indexOf(r.category);return i<0?99:i};
const svc=r=>r.service||r.site;

async function api(p,body){
  const r=await fetch("api/"+p,body?{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify(body)}:{});
  const j=await r.json(); if(!r.ok) throw new Error(j.error||"Something went wrong"); return j;
}
function toast(m){const t=$("#toast");t.textContent=m;t.classList.add("show");clearTimeout(t._h);t._h=setTimeout(()=>t.classList.remove("show"),3200)}
const needsCleanup=r=>["changed","drop","invault"].includes(r.decision)&&!["yes","kept"].includes(r.browsers_cleaned);
function hue(s){let h=0;for(const c of s)h=(h*31+c.charCodeAt(0))%360;return h}
const badge=(r,big)=>`<div class="badge${big?" big":""}" style="background:hsl(${hue(r.site)} 55% 45%)">${esc((r.site[0]||"?").toUpperCase())}</div>`;
function issues(r){const o=[];
  if(r.strength==="weak")o.push(["red","Weak"]);else if(r.strength==="fair")o.push(["yellow","Could be stronger"]);
  if(r.reused)o.push(["orange",`Reused on ${r.reused} other site${r.reused==1?"":"s"}`]);
  if(r.differs)o.push(["yellow",`${r.differs} different passwords`]);return o}
function visible(){
  const qq=q.toLowerCase();
  return S.rows.filter(r=>{
    if(catF&&r.category!==catF)return false;
    if(qq) return (r.site+" "+r.username+" "+r.title+" "+svc(r)).toLowerCase().includes(qq);
    if(filter==="todo")return r.decision==="todo";
    if(filter==="later")return r.decision==="later";
    if(filter==="cleanup")return needsCleanup(r);
    if(filter==="decided")return !["todo","later"].includes(r.decision);
    return true;
  }).sort((a,b)=>catRank(a)-catRank(b)||svc(a).localeCompare(svc(b),undefined,{sensitivity:"base"})||a.site.localeCompare(b.site)||a.username.localeCompare(b.username));
}
const cur=()=>S.rows.find(r=>r.key===sel);

function renderTop(){
  const n=S.rows.length,d=S.rows.filter(r=>!["todo","later"].includes(r.decision)).length;
  $("#pbar").style.width=(n?d/n*100:0)+"%";
  $("#ptext").textContent=`${d} of ${n} decided`;
  const keep=S.rows.filter(r=>r.decision==="keep").length;
  $("#bExport").textContent=`Export keepers (${keep})`;$("#bExport").disabled=!keep;
  const count={todo:0,later:0,cleanup:0,decided:0,all:n};
  for(const r of S.rows){if(r.decision==="todo")count.todo++;else if(r.decision==="later")count.later++;else count.decided++;if(needsCleanup(r))count.cleanup++}
  $("#filters").innerHTML=FILTERS.map(([k,l])=>`<button data-f="${k}" class="${filter===k&&!q?"on":""}">${l} ${count[k]}</button>`).join("");
}
function renderList(){
  const v=visible();let h="",g=null,sv=null;
  const per={};for(const r of v)per[r.category+"|"+svc(r)]=(per[r.category+"|"+svc(r)]||0)+1;
  for(const r of v){
    if(r.category!==g){g=r.category;sv=null;h+=`<div class="group">${esc(g||"Other")}</div>`}
    const n=per[r.category+"|"+svc(r)];
    if(svc(r)!==sv){sv=svc(r);if(n>1)h+=`<div class="svc">${esc(sv)} · ${n}</div>`}
    const dots=issues(r).map(([c])=>`<span class="dot" style="background:var(--${c})"></span>`).join("");
    h+=`<div class="row${r.key===sel?" sel":""}" data-k="${esc(r.key)}">${badge(r)}<div class="t"><div class="s">${esc(r.site)}</div><div class="u">${esc(r.username||"(no user name)")}</div></div>${r.decision!=="todo"?`<span class="chip">${esc(LABEL[r.decision])}</span>`:`<div class="dots">${dots}</div>`}</div>`;
  }
  $("#list").innerHTML=h||`<p class="empty" style="margin-top:40px">Nothing here.</p>`;
  $("#list .row.sel")?.scrollIntoView({block:"nearest"});
}
function renderDetail(){
  const r=cur(),el=$("#detail");
  if(!r){el.innerHTML=`<div class="empty"><h2>All done here 🎉</h2><p>Pick another filter on the left.</p>${S.skipped?.length?`<p>Not password exports (skipped): ${esc(S.skipped.join(", "))}</p>`:""}</div>`;return}
  const iss=issues(r),groups=r.options||[];
  let h=`<div class="card"><div class="head">${badge(r,1)}<div style="flex:1"><h2>${esc(r.site)}</h2><div class="sub">${esc(svc(r)!==r.site?svc(r)+" · ":"")}${esc(r.title&&r.title.toLowerCase()!==r.site&&r.title!==svc(r)?r.title+" · ":"")}${GROUPS[r.importance]}</div></div>${r.siteUrl?`<a href="${esc(r.siteUrl)}" target="_blank" rel="noreferrer noopener">Open site ↗</a>`:""}</div></div>`;
  if(r.decision!=="todo")h+=`<div class="card banner"><span style="flex:1"><b>${esc(LABEL[r.decision])}</b>${r.decided_on?` <span class="sub" style="color:var(--muted)">· ${esc(r.decided_on)}</span>`:""}</span><button class="small" data-a="undo">Undo</button></div>`;
  h+=`<div class="card facts">
    <span class="k">User name</span><span>${esc(r.username||"(none)")} ${r.username?`<button class="small" data-a="cuser">Copy<kbd>U</kbd></button>`:""}</span>
    <span class="k">Found in</span><span>${r.found_in.split(" + ").map(s=>`<span class="chip">${esc(s)}</span>`).join("")}</span>
    <span class="k">Password</span><span>${iss.length?iss.map(([c,t])=>`<span class="chip ${c}">${t}</span>`).join(""):`<span class="chip green">Looks fine</span>`} ${r.hasExport&&groups.length===1?`<button class="small" data-a="cpass">Copy<kbd>P</kbd></button>`:""}</span>
    <span class="k">Last changed</span><span>${esc(r.changed_on||"Unknown")}${r.changed_on?"":` <span style="color:var(--muted)">· exports don't include it</span>`}</span>
    <span class="k">Category</span><select id="rcat">${S.categories.map(c=>`<option ${c===r.category?"selected":""}>${esc(c)}</option>`).join("")}</select>
    <span class="k">Note</span><textarea id="note" rows="1" placeholder="Anything to remember (no passwords)">${esc(r.note)}</textarea>
  </div>`;
  if(groups.length>1)h+=`<div class="card ${mode==="pick"?"callout":""}"><h3>The sources have different passwords</h3><p>Copy each and try it on the site to see which one works, then choose it.</p>${groups.map((g,i)=>`<div class="opt"><span class="l"><b>Password ${"ABCDEFG"[i]}</b> ${g.map(s=>`<span class="chip">${esc(s)}</span>`).join("")}</span>${r.hasExport?`<button class="small" data-a="copyopt" data-i="${i}">Copy</button>`:""}<button class="small ${r.use_from&&g.includes(r.use_from)?"primary":""}" data-a="useopt" data-i="${i}">${r.use_from&&g.includes(r.use_from)?"✓ This one works":"This one works"}</button></div>`).join("")}</div>`;
  if(mode==="change")h+=`<div class="card callout"><h3>Change this password</h3><ol class="steps">
    <li>In Asterism, open (or add) this account and use <b>Change Password</b>. It makes the new one and keeps the old one in history.</li>
    <li>On the site, sign in and set the new password. ${r.changeUrl?`<a href="${esc(r.changeUrl)}" target="_blank" rel="noreferrer noopener">Open change-password page ↗</a>`:""}</li>
    <li>Sign out and back in with the new password to be sure it took.</li></ol>
    <div class="actions"><button class="primary" data-a="changed">Done, it's changed</button><button data-a="cancel">Cancel<kbd>Esc</kbd></button></div></div>`;
  else if(needsCleanup(r)){
    const msg=r.decision==="drop"?"Delete it there so it stops autofilling. If you don't need the account at all, close it on the site first (account settings → delete account).":r.decision==="changed"?"They still have the old password. Update it there, or delete it if Asterism should be the only copy.":"If it's the same password there, it's fine to keep for autofill. Otherwise update or delete it.";
    h+=`<div class="card warn"><h3>Old copies: ${r.found_in.split(" + ").map(s=>`<span class="chip">${esc(s)}</span>`).join("")}</h3><p>${msg}</p><p>Chrome: <code>chrome://password-manager/passwords</code> (in that profile) · iCloud: Passwords app</p>
    <div class="actions" style="margin-top:10px"><button class="primary" data-a="bdone">Done in all of them</button>${r.decision==="invault"?`<button data-a="bkept">Browser copy is fine</button>`:""}<button data-a="next">Not yet, next</button></div></div>`;
  }
  else h+=`<div class="card"><div class="actions">
    <button class="primary" data-a="keep">Keep → Asterism<kbd>K</kbd></button>
    <button data-a="change">Change it now<kbd>C</kbd></button>
    <button data-a="invault">Already in Asterism<kbd>V</kbd></button>
    <button data-a="drop">Don't need it<kbd>X</kbd></button>
    <button data-a="later">Later<kbd>L</kbd></button>
    <button data-a="next">Skip<kbd>↓</kbd></button></div></div>`;
  el.innerHTML=`<div class="wrap">${h}</div>`;
}
function renderCats(){const c=$("#cat");if(c.options.length>1)return;
  const n={};for(const r of S.rows)n[r.category]=(n[r.category]||0)+1;
  c.innerHTML=`<option value="">All categories</option>`+S.categories.filter(x=>n[x]).map(x=>`<option value="${esc(x)}">${esc(x)} (${n[x]})</option>`).join("")}
function render(){renderCats();if(!cur()&&!mode){sel=visible()[0]?.key??null}renderTop();renderList();renderDetail()}
function move(d){const v=visible();if(!v.length)return;let i=v.findIndex(r=>r.key===sel);i=Math.min(v.length-1,Math.max(0,i+d));sel=v[i].key;mode=null;render()}
function nextAfter(key){const v=visible(),i=v.findIndex(r=>r.key===key);return (v[i+1]||v[i-1]||{}).key??null}

async function update(body,{advance=false}={}){
  const key=sel,nxt=nextAfter(key);
  try{S=await api("update",Object.assign({key},body))}catch(e){toast(e.message);if(/Pick which/.test(e.message)){mode="pick";render()}return}
  mode=null;
  const r=cur();
  if(advance||(r&&!visible().some(x=>x.key===key)&&!needsCleanup(r)))sel=nxt;
  if(r&&needsCleanup(r)&&!advance)sel=key;
  render();
}
async function copy(body){try{toast((await api("copy",Object.assign({key:sel},body))).message)}catch(e){toast(e.message)}}
async function act(a,i){
  const r=cur();if(!r)return;
  switch(a){
    case"keep":return update({decision:"keep"},{advance:true});
    case"later":return update({decision:"later"},{advance:true});
    case"invault":return update({decision:"invault"});
    case"drop":return update({decision:"drop"});
    case"change":mode="change";return render();
    case"cancel":mode=null;return render();
    case"changed":return update({decision:"changed"});
    case"undo":return update({decision:"todo",browsers_cleaned:""});
    case"bdone":return update({browsers_cleaned:"yes"},{advance:true});
    case"bkept":return update({browsers_cleaned:"kept"},{advance:true});
    case"next":mode=null;return move(1);
    case"cuser":return copy({what:"username"});
    case"cpass":return r.options.length>1&&!r.use_from?(mode="pick",render(),toast("They differ, so copy one below")):copy({what:"password"});
    case"copyopt":return copy({what:"password",source:r.options[i][0]});
    case"useopt":return update({use_from:r.options[i][0]});
  }
}
document.addEventListener("click",e=>{
  const b=e.target.closest("[data-a]");if(b)return act(b.dataset.a,+b.dataset.i);
  const row=e.target.closest(".row");if(row){sel=row.dataset.k;mode=null;return render()}
  const f=e.target.closest("[data-f]");if(f){filter=f.dataset.f;q="";$("#q").value="";sel=null;mode=null;return render()}
});
document.addEventListener("change",e=>{
  if(e.target.id==="rcat"){const k=sel;api("update",{key:k,category:e.target.value}).then(j=>{S=j;render();toast("Category changed")}).catch(x=>toast(x.message));return}
  if(e.target.id==="cat"){catF=e.target.value;sel=null;mode=null;render();return}
  if(e.target.id==="note"){const r=cur();if(r&&e.target.value!==r.note)update({note:e.target.value})}});
$("#q").addEventListener("input",e=>{q=e.target.value;sel=null;render()});
document.addEventListener("keydown",e=>{
  if(e.metaKey||e.ctrlKey||e.altKey)return;
  const typing=["INPUT","TEXTAREA"].includes(document.activeElement.tagName);
  if(e.key==="Escape"){if(typing)document.activeElement.blur();else if($("#modal").classList.contains("show"))$("#modal").classList.remove("show");else{mode=null;render()}return}
  if(typing)return;
  const map={k:"keep",c:"change",v:"invault",x:"drop",l:"later",u:"cuser",p:"cpass"};
  if(e.key==="ArrowDown"||e.key==="j"){e.preventDefault();move(1)}
  else if(e.key==="ArrowUp"){e.preventDefault();move(-1)}
  else if(e.key==="/"){e.preventDefault();$("#q").focus()}
  else if(map[e.key]&&cur()&&!needsCleanup(cur())&&mode!=="change"||(e.key==="u"||e.key==="p")&&cur()){act(map[e.key])}
});
$("#bReload").onclick=async()=>{S=await api("reload",{});render();toast("Reloaded the CSV files")};
$("#bExport").onclick=async()=>{const j=await api("export",{});S=j;render();toast(j.message)};
$("#bTrash").onclick=()=>$("#modal").classList.add("show");
$("#mNo").onclick=()=>$("#modal").classList.remove("show");
$("#mYes").onclick=async()=>{$("#modal").classList.remove("show");const j=await api("trash",{});S=j;render();toast(j.message)};
api("state").then(j=>{S=j;render()}).catch(e=>{$("#detail").innerHTML=`<p class="empty">${esc(e.message)}</p>`});
</script>
</body></html>
'''

if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        print("\nStopped. Progress is saved.")
