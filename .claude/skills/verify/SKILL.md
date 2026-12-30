---
name: verify
description: Test a Lens change before calling it done. Runs every check that works without a Mac, then the Xcode build where there is one. Use after any change to Lens/, generate_xcodeproj.py, ROADMAP.md or scripts/, and before opening or updating a pull request.
---

# Verify a change

1. Run `python3 .claude/skills/verify/check.py`. It works on any computer, takes a few seconds and compares your branch
   with `origin/main`. Fix every FAIL. Read every "look" line and either fix it or say why it's fine.
2. Build it. Where Xcode is installed, use the build command in CLAUDE.md.
   A cloud session has no Xcode, so say in the pull request: "Not compiled yet: needs a Mac."
3. On a Mac, open the changed screen in the built app with made-up data and use it. Check it in one light and one dark
   look, and in both Simple and Everything.
4. Read your own change once against `docs/DESIGN.md` and `docs/SECURITY.md`.
5. Say what you checked and what you could not.

## A cloud session can't check these
- That it compiles, how it looks, or anything with Photos, Keychain, drives, the calendar or a real sign-in.
- Skelly can get a build without a Mac by commenting on the pull request: `@claude check that this builds, change
  nothing`. That runs on GitHub's Mac and doesn't release. Don't post that comment yourself unless he asks.

## Never, while verifying
- Start "Ship Emma's change" or "Release to Emma", merge a pull request, or run `release.sh` or `package.sh`. Each one
  sends a real update.
- Test against the real data folder. Copy it or use made-up data.
