#!/usr/bin/env python3
"""Build the shared "Lens journey" page: the roadmap (ROADMAP.md) and everything that shipped
(the What's New notes, dated by release tag). Writes build/journey/index.html.

Run from the repo root after a release or a roadmap change, then republish the page
(see "Roadmap page" in CLAUDE.md). Uses `gh` for issue and pull request status when it can.

  python3 scripts/journey.py                build from the files in this checkout
  python3 scripts/journey.py --from-github  fetch and build from GitHub's main branch (the hourly refresh);
                                            prints CHANGED or UNCHANGED as its last line
"""
import datetime, hashlib, json, re, subprocess, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REPO = "1047ventures/lens"
OUT = ROOT / "build" / "journey" / "index.html"
STAMP = OUT.with_name("last-content.sha")
FROM_GITHUB = "--from-github" in sys.argv


def read(path):
    """A repo file: from GitHub's main branch with --from-github (falling back to this checkout), else local."""
    if FROM_GITHUB:
        text = sh("git", "show", f"origin/main:{path}")
        if text:
            return text
    return (ROOT / path).read_text()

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
    src = read("Lens/Views/WhatsNewView.swift")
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
    """Each `## Section` of ROADMAP.md, as a list of items (see the format at the top of that file)."""
    lanes, lane = {}, None
    for line in read("ROADMAP.md").split("\n"):
        if line.startswith("## "):
            lane = line[3:].strip()
            lanes[lane] = []
        elif lane and line.startswith("- "):
            text, item = line[2:].strip(), {"refs": []}
            m = re.search(r"\s+@([a-z]+)\s*$", text)
            if m:
                item["area"], text = m.group(1), text[:m.start()]
            m = re.search(r"\s*\(((?:#\d+(?:,\s*)?)+)\)\s*$", text)
            if m:
                item["refs"] = [int(n) for n in re.findall(r"\d+", m.group(1))]
                text = text[:m.start()]
            m = re.search(r"\s*\{([^}]*)\}\s*$", text)
            if m:
                item["words"] = [w.strip().lower() for w in m.group(1).split(",") if w.strip()]
                text = text[:m.start()]
            m = re.match(r"\[([^\]]+)\]\s*", text)
            if m:
                item["who"], text = m.group(1), text[m.end():]
            m = re.match(r"(\d{4}-\d{2}-\d{2})\s+", text)
            if m:
                item["date"], text = m.group(1), text[m.end():]
            item["title"], _, item["detail"] = text.partition(": ")
            lanes[lane].append(item)
    return lanes


def github():
    """Issue and pull request status, open requests from Emma, and the ones already done."""
    status, requests, done = {}, [], []
    issues = sh("gh", "issue", "list", "-R", REPO, "--state", "all", "--limit", "300", "--json",
                "number,title,state,createdAt,closedAt")
    for i in json.loads(issues or "[]"):
        status[i["number"]] = "open" if i["state"] == "OPEN" else "done"
        if i["title"].startswith("[Emma]"):
            r = {"n": i["number"], "title": i["title"][6:].strip(), "asked": (i["createdAt"] or "")[:10]}
            if i["state"] == "OPEN":
                requests.append(r)
            else:
                done.append(dict(r, done=(i["closedAt"] or "")[:10]))
    prs = sh("gh", "pr", "list", "-R", REPO, "--state", "all", "--limit", "300", "--json", "number,state,isDraft")
    for p in json.loads(prs or "[]"):
        status[p["number"]] = ("draft" if p["isDraft"] else "ready") if p["state"] == "OPEN" else (
            "done" if p["state"] == "MERGED" else "closed")
    return status, requests, done


def main():
    if FROM_GITHUB:
        sh("git", "fetch", "-q", "--tags", "origin", "main")
    dates = tag_dates()
    history = shipped()
    for h in history:
        h["date"] = date_for(h["version"], dates)
    n = sum(len(h["items"]) for h in history)
    for h in history:  # number every improvement, oldest = 1
        for it in h["items"]:
            it["n"], n = n, n - 1
    lanes = roadmap()
    status, requests, done = github()
    planned = {n for items in lanes.values() for it in items for n in it["refs"]}
    data = {
        "updated": datetime.date.today().isoformat(),
        "latest": max(dates, key=vkey) if dates else history[0]["version"],
        "releases": len(dates),
        "started": min(dates.values()) if dates else "",
        "lanes": lanes,
        "status": {str(k): v for k, v in status.items()},
        "requests": [dict(r, planned=r["n"] in planned) for r in requests],
        "done": done,
        "history": history,
        "repo": REPO,
    }
    template = read("scripts/journey.html")
    # Only a real change counts: the date stamp alone doesn't make the page worth republishing.
    digest = hashlib.sha256((template + json.dumps({k: v for k, v in data.items() if k != "updated"},
                                                   sort_keys=True)).encode()).hexdigest()
    changed = not STAMP.exists() or STAMP.read_text().strip() != digest or not OUT.exists()
    if changed:
        payload = json.dumps(data, ensure_ascii=False).replace("</", "<\\/")
        OUT.parent.mkdir(parents=True, exist_ok=True)
        OUT.write_text(template.replace("/*DATA*/null", payload))
        STAMP.write_text(digest)
    count = sum(len(h["items"]) for h in history)
    print(f"{OUT}  ({count} improvements in {len(history)} updates, {sum(map(len, lanes.values()))} roadmap items)")
    print("CHANGED" if changed else "UNCHANGED")


if __name__ == "__main__":
    sys.exit(main())
