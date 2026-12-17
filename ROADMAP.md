# Lens roadmap

What's being built, what's next and what's later, one line each in plain words. This file is the
roadmap's only home. The history of what already shipped comes from the What's New notes in the app
(`Lens/Views/WhatsNewView.swift`), so it isn't repeated here. When something ships, take it off this list.

Format: `- Title: one or two plain sentences. (#issue or pull request numbers, if any)`
Never put client names, people or prices here: this repo is public.

## Now
- The Library keeps each shoot in one piece: Camera, card and day folders fold into the shoot they belong to, so a place or a drive shows shoots, not dozens of stray folders. Ready to ship. (#98)
- Read a drive in seconds: Lens uses the Mac's own index instead of opening every file, shows how far it has got, and says when the drive is safe to unplug.
- Every drive in one picture: A shoot that sits on two drives shows once, with a warning when a shoot has no backup. A Drives page shows what's on each drive, and a checklist gets everything ready for the move to one shared storage box (a NAS).
- Organise Lens by client: Each client gets a home, with their people and project notes linked. (#100)
- Zoom stays connected: The Zoom card said Connected, then said the sign-in had expired. (#99)
- Dictation keeps every word: Shipped in 2.0.31. Close this once Emma has tried a long message. (#96)

## Next
- Old shoots become past projects: Lens suggests which client and project each shoot belongs to, from folder names, dates, email and the calendar, and Emma approves them in batches.
- Shoots on the map without GPS: Most cameras don't record a location, so Lens places shoots from folder names (a city, a school, a venue) or from the project they belong to.
- Quick update on a project: A quick-update box on the project page replaces "Talk to Claude about this project". (#78)
- Meeting notes from calls on this Mac: Notes from calls recorded on this Mac land with the right project. Needs bringing up to date before it ships. (#82)
- One-button Google: Gmail, Drive, Sheets, Docs and Calendar connect in one step, and a fresh Google file in Downloads always wins over an old one. (#3, #11)
- Simple log-ins: Every connection is one clear step that works the first time. (#10)

## Later
- Inquiries from everywhere: Messages from Instagram, Facebook and the website land in the pipeline with a reply drafted. (#9)
- Ask Lens sees the screen: Ask Lens knows what's open and answers questions about it. (#8)
- Move to a NAS: All the drives in one storage box. Lens will already know what's unique, what's a copy and what can be skipped.
- Finding new clients: A marketing step before the pipeline, so Outreach also starts conversations, not just answers them.
- Story editors inside Lens: Connect the storyboard and edit tools Emma uses so they open from a project.
