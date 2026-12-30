# Lens

Lens is Emma's business app (macOS, SwiftUI, macOS 14+): pipeline and proposals, projects,
footage cleanup, money, gear, log-ins, and Ask Lens (Claude inside the app). Skelly maintains it;
changes Emma asks for arrive as GitHub issues titled `[Emma] …`.

## Build
- The Xcode project is generated. After adding, removing or renaming a Swift file, add it to
  `FILES` in `generate_xcodeproj.py`, then run `python3 generate_xcodeproj.py`.
- Check it compiles: `xcodebuild -project Lens.xcodeproj -scheme Lens -configuration Debug build CODE_SIGNING_ALLOWED=NO`
- Never commit `Lens.xcodeproj/project.pbxproj` changes by hand; regenerate it.

## This repo is public
Anyone can read the code, commits, pull requests and issues. Never put Emma's personal or business
data in any of them: no client or people names, emails, phone numbers, addresses, prices she quoted,
proposal text or anything from her notes. Use made-up examples ("Riverbend Land Trust", "$X",
owner@example.com). Her real data lives only on her Mac (`~/Library/Application Support/Lens`) and in her
private notes repo, which Lens reads at runtime (`Services/BusinessMemory.swift`) with a token from the Keychain.
A privacy check on every pull request blocks email addresses and a private list of names.

## Rules
- Emma's data lives in JSON files in `~/Library/Application Support/Lens`. Never break loading of
  existing data: new stored fields on Codable models must be Optional (or the type needs a
  tolerant decoder). Never rename or remove a stored field.
- Don't touch signing, notarization or release: `package.sh`, `release.sh`, `.github/`, `Lens/Lens.entitlements`, `Lens/Info.plist`.
- Keep the look consistent: colours and components live in `Lens/Views/Theme.swift` (Theme, Palette,
  ColorLabel, `.panel()`, `.accentBar()`, PrimaryButtonStyle, SecondaryButtonStyle).
- Copy is plain English for a non-technical person. No jargon, no em dashes in UI text.
- If a change is something Emma would notice and like, add a short line for it to `WhatsNew.notes`
  (`Views/WhatsNewView.swift`), in a new entry for the next version. Lens shows it to her once after the update.
- Ask Lens changes go through `LensAI.confirm`: small changes to her own data that can be undone (projects, key
  dates, people, follow-ups, inquiries, deal steps, calendar events on her own calendar) go through with a Done line
  and Undo; rate changes, remembered rules and app change requests always show an approval card (`LensAI.ask`). Once a
  conversation has read other people's words in full (emails, meeting notes, web pages), every change shows a card.
  Her "Ask before changes" setting can make every change ask. Nothing is ever sent to anyone from Ask Lens.
- Secrets go in the Keychain (`Keychain` in `Services/Connections.swift`), never in JSON or code.

## Before a pull request is ready
- What to build and how it should feel: `docs/PRODUCT.md`, `docs/DESIGN.md`. What to protect: `docs/SECURITY.md`.
- Run the `verify` skill, then `/code-review`, and fix what they find. The review reads `REVIEW.md`.
- **In a cloud session** there's no Xcode. Everything else can be checked; write "Not compiled yet: needs a Mac" in the
  pull request so nobody merges it blind.
- **Merging any pull request sends the owner an update,** even one that changes only docs. Batch small upkeep into one,
  and leave merging to Skelly unless it ships on its own as described below.

## Map
- `Lens/Views/ContentView.swift`: sidebar, navigation (`Navigator`), app-wide wiring.
- Pipeline: `Models/Deal.swift`, `Services/DealStore.swift`, `Services/Estimator.swift` (pricing),
  `Views/PipelineView.swift`, `Views/DealDetailView.swift`, `Views/ProposalBuilderView.swift`,
  `Services/ProposalRenderer.swift` (HTML proposal).
- Projects: `Models/Project.swift`, `Services/ProjectStore.swift`, `Views/ProjectsView.swift`, `Views/ProjectDetailView.swift`.
- Money and Gear: `Models/Money.swift`, `Services/MoneyStore.swift`, `Views/MoneyView.swift`, `Views/GearView.swift`.
- Ask Lens: `Services/LensAI.swift` (tools, prompt), `Views/AskLensView.swift`.
- Log-ins: `Services/Connections.swift`, `Views/LoginsView.swift`. Updates: `Services/Updater.swift`.
- Zoom notes: `Services/ZoomAPI.swift` (Zoom sign-in, read-only API), `Services/ZoomNotes.swift` (sync and
  matching, Gmail fallback), `Views/MeetingNotesView.swift`. Setting up Zoom on Emma's Mac: `ZOOM-SETUP.md`.

## Roadmap page
- The plan lives in `ROADMAP.md` (Now, Up next, In the queue, Long-term vision, Needs you, Tech debt, Milestones,
  and the parts of Lens), its only home. The history of what shipped comes from `WhatsNew.notes`. When work starts,
  moves or ships, update `ROADMAP.md` in the same pull request, and file new items under a part with `@area`.
- Skelly and Emma read it all on one shared page, "Lens build log & roadmap"
  (https://claude.ai/artifact/6B1UHEnEQyAD85KRASVuKb, artifact `29e36bbd-77c7-41d1-a90c-f28b65acfa16`).
  An hourly task on Skelly's Mac rebuilds it from GitHub's main branch (`python3 scripts/journey.py --from-github`)
  and updates the page when something changed, so merged changes show up within the hour. Nothing to do by hand.
  The design is `scripts/journey.html`; the builder is `scripts/journey.py`.
- The approved redesign (Projects at a glance, the board, one project, one person, the phone) is a design canvas,
  "Lens redesign: Projects, People, phone" (https://claude.ai/artifact/BiCtX5pHK5P4DZqBMhhka7, artifact
  `56bc3523-0d33-48eb-af88-d5bb54db384c`), made-up sample data. When Emma asks about the new look or her artifacts,
  link both pages in the chat. Read them with the artifacts tools (`read_artifact`, `list_files`), never a web fetch.

## Working from Emma's Mac
Emma can change Lens herself with Claude Code. When the person at the keyboard is Emma (not Skelly):
- Work on a new branch named `emma/<short-topic>`, never on `main`. Pull `main` first.
- Check it compiles (command above; if Xcode isn't installed, skip it, GitHub checks it anyway), then commit, push the branch and open a pull request with
  `gh pr create`. Describe the change in plain words and end the description with one line
  starting "Release note:" written for Emma. Once the pull request is open it ships on its own:
  GitHub builds it, merges it and publishes the update (about 20 to 30 minutes). Tell her that.
  If GitHub comments that it doesn't build, fix the errors and push again.
- Never run `release.sh` or `package.sh`, and never try to sign or notarize. Never change
  `.github/`, `tools/`, the entitlements or Info.plist: changes to those wait for Skelly.
- She sees the change when Lens offers the update (Update ready, top right of the window).
- Explain things to her in plain English, no jargon. She knows the app, not the code.
