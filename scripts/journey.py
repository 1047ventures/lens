#!/usr/bin/env python3
"""Build the shared "Lens journey" page: the roadmap (ROADMAP.md) and everything that shipped
(the What's New notes, dated by release tag). Writes build/journey/index.html.

Run from the repo root after a release or a roadmap change, then republish the page
(see "Roadmap page" in CLAUDE.md). Uses `gh` for issue and pull request status when it can.
"""
import datetime, json, re, subprocess, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REPO = "1047ventures/lens"
OUT = ROOT / "build" / "journey" / "index.html"

# Lens before the What's New card existed (first release, Nov 2026).
ORIGIN = {"version": "1.0.0", "items": [
    {"title": "Lens is born", "detail": "One app for the business: footage cleanup, pipeline and proposals, log-ins, and Ask Lens."},
    {"title": "Money and Gear", "detail": "Books, what's coming in, transactions, bank file import that learns how to sort, and the gear list."},
    {"title": "Updates install themselves", "detail": "Lens checks for a new version and installs it in one click."},
]}


def sh(*args):
    try:
        return subprocess.run(args, cwd=ROOT, capture_output=True, text=True, check=True).stdout
    except Exception:
        return ""


def unescape(s):
    return s.replace('\\"', '"').replace("\\\\", "\\")


def shipped():
    src = (ROOT / "Lens/Views/WhatsNewView.swift").read_text()
    src = src[src.index("static let notes"):]
    pat = re.compile(r'\("(?P<v>\d+\.\d+\.\d+)",\s*\[|Item\(icon:\s*"[^"]*",\s*title:\s*"(?P<t>(?:[^"\\]|\\.)*)",'
                     r'\s*detail:\s*"(?P<d>(?:[^"\\]|\\.)*)"')
    out = []
    for m in pat.finditer(src):
        if m["v"]:
            out.append({"version": m["v"], "items": []})
        elif out:
            out[-1]["items"].append({"title": unescape(m["t"]), "detail": unescape(m["d"])})
    return out + [ORIGIN]


def tag_dates():
    dates = {}
    for line in sh("git", "for-each-ref", "--format=%(refname:short) %(creatordate:short)", "refs/tags").split("\n"):
        if line.startswith("v") and " " in line:
            tag, day = line.split(" ", 1)
            dates[tag[1:]] = day
    return dates


def vkey(v):
    return tuple(int(x) for x in v.split("."))


def date_for(version, dates):
    """The release date of a version, or of the first release after it if that tag doesn't exist."""
    if version in dates:
        return dates[version]
    later = sorted((vkey(v), d) for v, d in dates.items() if vkey(v) >= vkey(version))
    return later[0][1] if later else ""


def roadmap():
    lanes, lane = {}, None
    for line in (ROOT / "ROADMAP.md").read_text().split("\n"):
        if line.startswith("## "):
            lane = line[3:].strip()
            lanes[lane] = []
        elif lane and line.startswith("- "):
            text = line[2:].strip()
            refs = []
            m = re.search(r"\s*\(((?:#\d+(?:,\s*)?)+)\)\s*$", text)
            if m:
                refs = [int(n) for n in re.findall(r"\d+", m.group(1))]
                text = text[:m.start()]
            title, _, detail = text.partition(": ")
            lanes[lane].append({"title": title, "detail": detail, "refs": refs})
    return lanes


def github():
    """Open issues and pull requests, so the page can show status and nothing asked for is lost."""
    status, requests = {}, []
    issues = sh("gh", "issue", "list", "-R", REPO, "--state", "all", "--limit", "300", "--json", "number,title,state")
    for i in json.loads(issues or "[]"):
        status[i["number"]] = "open" if i["state"] == "OPEN" else "done"
        if i["state"] == "OPEN" and i["title"].startswith("[Emma]"):
            requests.append({"n": i["number"], "title": i["title"][6:].strip()})
    prs = sh("gh", "pr", "list", "-R", REPO, "--state", "all", "--limit", "300", "--json", "number,state,isDraft")
    for p in json.loads(prs or "[]"):
        status[p["number"]] = ("draft" if p["isDraft"] else "ready") if p["state"] == "OPEN" else (
            "done" if p["state"] == "MERGED" else "closed")
    return status, requests


def main():
    dates = tag_dates()
    history = shipped()
    for h in history:
        h["date"] = date_for(h["version"], dates)
    lanes = roadmap()
    status, requests = github()
    planned = {n for items in lanes.values() for it in items for n in it["refs"]}
    data = {
        "updated": datetime.date.today().isoformat(),
        "latest": max(dates, key=vkey) if dates else history[0]["version"],
        "releases": len(dates),
        "started": min(dates.values()) if dates else "",
        "lanes": lanes,
        "status": {str(k): v for k, v in status.items()},
        "unplanned": [r for r in requests if r["n"] not in planned],
        "history": history,
        "repo": REPO,
    }
    template = (ROOT / "scripts" / "journey.html").read_text()
    payload = json.dumps(data, ensure_ascii=False).replace("</", "<\\/")
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(template.replace("/*DATA*/null", payload))
    count = sum(len(h["items"]) for h in history)
    print(f"{OUT}  ({count} improvements in {len(history)} updates, {sum(map(len, lanes.values()))} roadmap items)")


if __name__ == "__main__":
    sys.exit(main())
