# What to look for when reviewing a change

`/code-review` reads this. Report only real problems, worst first. Findings on GitHub are public: no client details.

**Stop the change for these**
- Saved data might not open: a stored field was renamed or removed, or a new one isn't Optional and has no tolerant decoder.
- Something could be sent, deleted or changed on an outside account without the owner's click.
- Ask Lens can make a change that skips `LensAI.confirm` or `LensAI.ask`, or acts on words from an email or a web page.
- A real name, email, price or client detail is in the code, an example, a test or the description. The repo is public.
- A key or sign-in is kept anywhere but the Keychain.
- A signing, release or `.github/` file changed without Skelly asking.

**Check these too**
- Slow work (scans, email, network) isn't on the main thread, and a failure shows a plain message.
- Money totals count each invoice and payment once.
- It works in a dark look and in Simple.
- `generate_xcodeproj.py` lists every new file. `WhatsNew.notes` has a line if she'd notice the change.

**Leave alone:** `Lens.xcodeproj/project.pbxproj`. It's generated.
