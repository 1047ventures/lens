#!/usr/bin/env python3
"""Every Lens check that needs no Mac. Compares this branch with origin/main. Exit 1 if anything fails."""
import re, subprocess, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
bad = 0


def sh(*args, **kw):
    return subprocess.run(args, cwd=ROOT, capture_output=True, text=True, **kw)


def say(good, text, details=()):
    global bad
    bad |= not good
    print(("ok    " if good else "FAIL  ") + text)
    for d in details:
        print("      " + d)


base = sh("git", "merge-base", "origin/main", "HEAD").stdout.strip()
if not base:
    sys.exit("Can't compare with origin/main. Run: git fetch origin main")
diff = sh("git", "diff", "-U0", base).stdout          # commits on this branch plus unsaved work
new = sh("git", "ls-files", "--others", "--exclude-standard").stdout.split()
for f in new:
    try:
        diff += f"\n+++ b/{f}\n" + "\n".join("+" + line for line in (ROOT / f).read_text().splitlines()) + "\n"
    except (UnicodeDecodeError, IsADirectoryError):
        pass
changed = set(sh("git", "diff", "--name-only", base).stdout.split()) | set(new)

added, removed, path = [], [], ""                     # (file, line) pairs
for line in diff.splitlines():
    if line.startswith("+++ "):
        path = line[6:]
    elif line.startswith("--- "):
        path = line[6:]
    elif line.startswith("+"):
        added.append((path, line[1:]))
    elif line.startswith("-"):
        removed.append((path, line[1:]))

# 1. The Xcode project knows every Swift file. (Only reads the list: running the generator rewrites the project.)
gen = (ROOT / "generate_xcodeproj.py").read_text()
app = re.search(r'^APP_NAME\s*=\s*"([^"]+)"', gen, re.M)[1]
listed = {p.replace("{APP_NAME}", app) for p in re.findall(r'\(f?"([^"]+\.swift)"', gen)}
disk = {str(p.relative_to(ROOT)) for p in (ROOT / "Lens").rglob("*.swift")}
project = (ROOT / "Lens.xcodeproj" / "project.pbxproj").read_text()
say(listed == disk, f"file list matches the {len(disk)} Swift files",
    [f"not in generate_xcodeproj.py: {f}" for f in sorted(disk - listed)] + [f"listed but gone: {f}" for f in sorted(listed - disk)])
stale = sorted(f for f in disk if Path(f).name not in project)
say(not stale, "Xcode project is up to date", [f"run python3 generate_xcodeproj.py, it's missing {f}" for f in stale])

# 2. Nothing private, using the same script GitHub runs. (GitHub also checks a hidden list of names.)
privacy = sh("bash", ".github/privacy-check.sh", input=diff)
say(privacy.returncode == 0, "no email addresses added", privacy.stdout.strip().splitlines() if privacy.returncode else [])
keys = [f"{p}: {l.strip()[:60]}" for p, l in added if re.search(r"sk-ant-|ghp_|github_pat_|AKIA[0-9A-Z]{12}|BEGIN [A-Z ]*PRIVATE KEY", l) and "check.py" not in p]
say(not keys, "no keys added", keys)

# 3. Files only Skelly changes.
locked = sorted(f for f in changed if re.match(r"\.github/|tools/|release\.sh$|package\.sh$|Lens/Lens\.entitlements$|Lens/Info\.plist$", f))
say(not locked, "signing and release files untouched", locked)

# 4. The roadmap page still builds.
page = sh(sys.executable, "scripts/journey.py")
say(page.returncode == 0, "roadmap page builds", page.stderr.strip().splitlines()[-1:])

# 5. Worth a look: things a person has to judge.
look = []
field = re.compile(r"^\s*(?:public )?var (\w+)\s*:\s*([^={]+?)\s*(=.*)?$")
for p, l in added:
    m = field.match(l)
    if p.startswith("Lens/Models/") and m and not m[2].rstrip().endswith("?"):
        look.append(f"{p}: new stored field '{m[1]}' isn't Optional. Old saved data must still load.")
now = {(p, m[1]) for p, l in added if (m := field.match(l))}
for p, l in removed:
    m = field.match(l)
    if p.startswith("Lens/Models/") and m and (p, m[1]) not in now:
        look.append(f"{p}: stored field '{m[1]}' was removed or renamed. That can lose saved data.")
for p, l in added:
    if p.endswith(".swift") and "—" in l and '"' in l and not l.strip().startswith("//"):
        look.append(f"{p}: em dash in app text: {l.strip()[:70]}")
    if p.startswith("Lens/Views/") and p != "Lens/Views/Theme.swift" and re.search(r"Color\((hex:|red:)", l):
        look.append(f"{p}: a colour set outside Theme.swift: {l.strip()[:70]}")
if any(f.startswith("Lens/Views/") for f in changed) and "Lens/Views/WhatsNewView.swift" not in changed:
    look.append("Screens changed but WhatsNew.notes didn't. Add a line if it's something she'd notice.")
for item in look:
    print("look  " + item)

print("\nNot checked here: that it compiles, and how it looks. Both need a Mac.")
sys.exit(bad)
