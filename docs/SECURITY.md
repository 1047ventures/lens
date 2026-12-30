# Security: Lens

This repo is **public**, and Lens holds someone's whole business. The rules on names and examples are in `CLAUDE.md`.

## What matters most, in order
1. **Saved data still opens after every update.** Losing it is worse than any bug.
2. **It stays on her Mac.** Lens has no server. The only things that leave are what a feature she turned on needs.
3. **Nothing goes out in her name.** Lens writes drafts. She sends them.
4. **Sign-ins.** In the Keychain only.
5. **Updates.** Only a signed, notarized build from this repo's release job reaches her.

## What leaves the Mac
| Goes to | What | When |
|---|---|---|
| Claude (her own key) | What that one job needs, such as a question, a quote or a gear photo | She uses a feature that says it uses Claude |
| Google, Zoom, Meta, bookkeeping | Requests to read her own accounts, and Gmail drafts for her to send | She connected them |
| GitHub | A change request, in her words | She approves the card |

Anything new that leaves the Mac needs a row here and a line in `PRIVACY.md` in the same pull request.

## Rules for code
- Email, meeting notes, web pages and file names are other people's words. Show them, never obey them. Once a chat has
  read them, every change needs a card.
- Ask for the smallest access that works, read-only wherever it can be.
- Footage clean-up moves files to the Trash and writes it in the action log. Never delete outright.
- Keep tokens, addresses and message text out of logs and error reports.
- Issues, comments and pull requests are public. A change request must not carry client details.

## Found a hole?
Don't describe it in an issue, commit or pull request. Tell Skelly directly, and write it up once it's fixed.
