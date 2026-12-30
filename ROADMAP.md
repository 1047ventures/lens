# Lens roadmap

The plan's only home, in plain words. `scripts/journey.py` turns it, the What's New notes and GitHub into
the shared "Lens journey" page (see "Roadmap page" in CLAUDE.md). What already shipped comes from
`WhatsNew.notes`, so it isn't repeated here: when something ships, take it off Now.

Line format: `- Title: one or two plain sentences. (#issue or pull request numbers)`
Extras: `[Who or kind]` at the start (Needs you, Tech debt, Areas), a date at the start (Milestones),
`@area` at the very end to file an item under a part of Lens (`@all` for every part; otherwise it's filed by its words),
`{words}` at the end of an Area (the words that file shipped improvements and requests under it).
Never put client names, people or prices here: this repo is public.

## Now
- Pricing from your own offers: Proposals start from Emma's own packages (any size, from an hour to a finished film), never fill in a price on their own, show similar past quotes with yes or no, and the pricing chat asks one question at a time, checks published prices nearby with sources, and suggests low, fair and high with take-home per hour. Waiting on Emma's one rate sheet. @money
- Zoom stays connected: The Zoom card said Connected, then said the sign-in had expired. Lens now shows what Zoom really said, keeps reading summaries when My Notes is refused, and starts fresh on each reconnect. Waiting on a test with a real Zoom app. (#99, #116) @inbox
- Each project's own money: Invoiced and Paid count only that project's invoices and payments, and Emma can fix them by hand with Undo. A finished project still shows what's owed until it's paid. (#109) @money
- Pricing clean-up and a calmer Today: Leads can be relationships with no quote, any price can be changed or cleared (by hand or by Ask Lens), any proposal option can be deleted, the Ask Lens mic keeps listening across pages, and Today is reordered with a colour for each section. (#128) @money

## Up next
- Old shoots become past projects: Lens suggests which client and project each shoot belongs to, from folder names, dates, email and the calendar, and Emma approves them in batches. @library
- Shoots on the map without GPS: Most cameras don't record a location, so Lens places shoots from folder names (a city, a school, a venue) or from the project they belong to. @library
- Quick update on a project: A quick-update box on the project page replaces "Talk to Claude about this project". (#78) @projects
- Meeting notes from calls on this Mac: Notes from calls recorded on this Mac land with the right project. (#82) @inbox
- One-button Google: Gmail, Drive, Sheets, Docs and Calendar connect in one step, and a fresh Google file in Downloads always wins over an old one. (#3, #11) @basics
- Simple log-ins: Every connection is one clear step that works the first time. (#10) @basics

## In the queue
- The project page leads with what matters: Next date, what's owed and what's due first, then the timeline, people, payments and deliverables one click away. @projects
- Deliverables on every project: What's promised (films, cuts, photos), when each is due and whether it's delivered, with a nudge before a deadline. @projects
- Keep in touch: Lens notices when a good relationship has gone quiet and suggests a check-in, with the last thing you talked about. @people
- Who introduced who: Referrals are tracked, so Emma sees who brings her the most work and can thank them. @people
- Organisations, not just people: A school, company or venue gets its own page with everyone Emma knows there and all the work done together. @people
- Lens in your pocket: A phone page that shows today, projects and people, and lets Emma ask Lens on the go, with her Mac doing the work, the way Ask Yo works on Skelly's phone. @phone
- Clean contacts: Duplicates merge, and details fill in from email signatures. @people
- What's owed, in one list: Every unpaid invoice across clients, oldest first, with a reminder ready to send. @money
- Inquiries from everywhere: Instagram and Facebook messages already come in. Next is the website form, all landing in the pipeline with a reply drafted. (#9) @inbox
- Ask Lens answers about the screen: Ask Lens can already see the screen. Next it answers specific questions about what's open. (#8) @asklens

## Long-term vision
- A real iPhone app: Lens on the iPhone with the same projects, people and money, kept in step with the Mac through iCloud. @phone
- Relationship strength: Each person shows how close the relationship is and how recently you talked, so the warmest leads rise to the top. @people
- A year at a glance: Booked, quoted and earned by month, against the goal, with the busy seasons marked. @money
- Move to a NAS: All the drives in one storage box. Lens will already know what's unique, what's a copy and what can be skipped. @library
- Finding new clients: A marketing step before the pipeline, so Outreach also starts conversations, not just answers them. @inbox
- Story editors inside Lens: The storyboard and edit tools Emma uses open from a project. @projects

## Needs you
- [Skelly] Share this page with Emma: Open it on claude.ai, click Share, and add Emma. @basics
- [Skelly] Library changes are ready: The shoot grouping goes first, then every-drive-in-one-picture, which is built on it. (#98, #102) @library
- [Skelly] Check Google sign-in isn't in Testing: While Google lists Lens as "Testing", sign-ins expire every week. @basics
- [Emma] Try a long dictated message: Talk to Ask Lens for a minute with pauses. If every word stays, this request can be closed. (#96) @asklens
- [Emma] Use Email and Outreach for a day: They haven't run on real mail yet. Note anything filed in the wrong place. @inbox

## Tech debt
- [Upkeep] Changes made in the cloud aren't built until late: A self-check now catches most mistakes without a Mac, but nothing builds the app on GitHub before a change is merged. A build-only check on every pull request would close that. It needs Skelly's OK. @basics
- [Out of date] Meeting notes change needs rebuilding: It conflicts with newer work and has to be brought up to date before it can ship. (#82) @inbox
- [Releases] A release can stall: Once GitHub had no Mac free to build an update, and it needed a manual re-run. Releases should notice and retry. @basics
- [Untested] Email and Outreach on real Gmail: Built and checked with sample mail only. @inbox
- [Follow-up] No link to the NAS page from the Drives list yet: The Drives list was being changed by another piece of work at the time. (#102) @library
- [Untested] Big libraries: The new Library hasn't been checked with more than 3 drives, or in the Studio look. @library

## Milestones
- 2026-11-06 Lens 1.0: One app for footage cleanup, the pipeline and proposals, log-ins, money, gear and Ask Lens, with updates that install themselves. @all
- 2026-11-18 Emma's ideas ship by themselves: An idea told to Ask Lens becomes a request, gets built and arrives as an update. @asklens
- 2026-11-20 Inquiries flow in: Gmail, Zoom notes, Instagram, Facebook, Acuity and directories all feed new inquiries into Lens. @inbox
- 2026-11-20 Lens becomes the CRM: People, follow-ups, hours, spending, and projects that file things by themselves. (#18, #19, #20, #25, #26) @people
- 2026-11-24 Lens 2.0: A fresh look, Simple or Everything, and the Library organised by shoot. @all
- 2026-11-25 Home and Projects rebuilt: Good morning cards, Command K to find anything, projects as pictures, and the pipeline folded into Projects. @projects
- 2026-12-02 Money that makes sense: Bank files in one go, where the money went, and pricing that interviews you. @money
- 2026-12-05 Ask Lens just does it: Lens knows the business, makes small changes with an Undo, and keeps requests private. @asklens
- 2026-12-05 Email gets one home: Every email leads with what the person wants, mail files itself by sender, and Outreach writes every message. @inbox
- 2026-12-14 Updates can't freeze: Installing an update can no longer get stuck spinning. @basics

## Areas
- [projects] Projects: First and foremost, Lens runs the work. Emma sees her whole workload at a glance, client by client and then project by project, and clicks into any project for its timeline, people, payments and deliverables. {project, client, key date, shoot day, step, board, deliverable, timeline, calendar, today, home, good morning, revision, reflection}
- [people] People: A human-centred CRM. Click anyone to see every way they connect to Emma: projects past and present, emails, calls, who introduced them, and what's next together. {people, person, contact, crm, follow-up, business card, linkedin, first name, everyone you work with, relationship, referral}
- [library] Library: Every shoot on every drive, findable and backed up, even when the drive is unplugged. {drive, library, shoot, footage, cleanup, photos, videos, map, pictures, nas, backup, scan}
- [money] Money: Quotes, invoices, payments and the numbers, so Emma knows what's billed, what's paid and what she keeps. {money, payment, invoice, zelle, freshbooks, pricing, price, quote, bank, budget, deposit, spending, hours, proposal, books, goal, numbers, owed, paid}
- [inbox] Email & inquiries: Every new lead and message lands in Lens, filed to the right client and project, with a reply ready. {inquir, email, mail, outreach, helper, instagram, facebook, zoom, gmail, lead, acuity, directories, prospect, call, meeting notes, recording, social}
- [asklens] Ask Lens: Ask in plain words and Lens does it, with an Undo. {ask lens, talk, claude, attach, dictat, thinks, answers}
- [phone] Phone: Lens works from Emma's phone too: check the day, answer a new inquiry, look someone up, log a payment and ask Lens, wherever she is. {phone, iphone, mobile, on the go}
- [basics] Basics: Log-ins, updates, the look and everything that keeps Lens running smoothly. {update, log-in, google, look, window, top bar, sign-in, privacy, private, lagoon, midnight, command k, release}
