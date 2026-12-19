import SwiftUI

/// "What's new" card shown once after an update, so Emma hears about improvements without hunting.
/// To announce something, add a line to the newest entry in `WhatsNew.notes` (or a new entry for a
/// new version). Each line is a short title and one plain sentence.
enum WhatsNew {
    struct Item: Identifiable {
        let icon: String
        let title: String
        let detail: String
        var id: String { title }
    }

    /// The shared page with the Lens build log and what's coming next (Help menu and the card below).
    static let roadmapURL = URL(string: "https://claude.ai/artifact/6B1UHEnEQyAD85KRASVuKb")!

    /// Newest first. `since` is the first version the lines apply to.
    static let notes: [(since: String, items: [Item])] = [
        ("2.0.39", [
            Item(icon: "tag", title: "Proposals start from your own offers",
                 detail: "Add option now lists your own packages, each with its price, hours and what's included, or a size of job: an hour, two hours, a half day, a full day, a finished film, or edited images and B-roll only. Lens never fills in a price: each option says No price yet until you pick one, with one click for your package price. Your offers live under Add option, Your offers and prices."),
            Item(icon: "clock.arrow.circlepath", title: "Your similar past quotes, with yes or no",
                 detail: "On every quote and in the proposal's Packages step, Lens shows your past quotes most like this job, what each one cost and whether the client said yes, as a guide."),
            Item(icon: "bubble.left.and.text.bubble.right", title: "A pricing calculator you can talk to",
                 detail: "Click Work out a price with Lens on any option, or tell Ask Lens about a job in your own words. It asks what it still needs one question at a time, looks up what skilled photographers and videographers nearby publish for similar work and shows those sites, then gives low, fair and high with a reason each and what you'd keep per hour against your goal. Pick a number and it goes on the option you choose."),
        ]),
        ("2.0.38", [
            Item(icon: "person.2", title: "Relationships, not quotes",
                 detail: "Not every lead is a job. On a project at Quoting, click Relationship on the Money card (or Edit, then Mark as a relationship). The price goes, it isn't counted in your quotes or Open deals, and Lens suggests a friendly check-in now and then instead of quote follow-ups. Its emails and history all stay."),
            Item(icon: "dollarsign.circle", title: "Change or clear any price",
                 detail: "Click Price on a project's Money card, or Change next to the price on its Money tab, to set a new price or clear it. A cleared price stays empty, and Ask Lens can set or clear a price for you too. You can also delete any proposal option, even the first one."),
            Item(icon: "mic", title: "The mic keeps listening",
                 detail: "Start the microphone in Ask Lens and move to any page: it keeps listening until you tap stop. The Ask Lens button says Listening so you always know."),
            Item(icon: "sun.max", title: "A brighter, calmer Today",
                 detail: "Today now goes from your highlights to Money in and Where your jobs are, then what needs you, your time, the week ahead and a small snapshot of the month. Each section has its own colour and more room to breathe."),
        ]),
        ("2.0.37", [
            Item(icon: "text.book.closed", title: "How it went, next to Money",
                 detail: "Each project has a How it went tab right after Money. Write what you quoted, what it really took and what you'd do differently. It saves as you type, and Ask Lens reads it when you price similar work."),
        ]),
        ("2.0.35", [
            Item(icon: "video", title: "Zoom stays connected",
                 detail: "After you connect Zoom, Lens now reads your past meeting summaries instead of saying your sign-in has run out. If Zoom does refuse something, the Zoom card says what Zoom said (a missing permission, a code that didn't work) and Get help sends those exact words. Connected and \"run out\" never show together: if the sign-in really is gone, the card shows Connect Zoom again."),
            Item(icon: "dollarsign.circle", title: "Each project's money adds up",
                 detail: "On a project, Invoiced and Paid now count only that project's invoices and payments, not everything for the client. Click Fix on the Money card to link or unlink an invoice, mark it paid or not paid, add a payment, remove one that's wrong or there twice, or move it to another project. Each fix has Undo and shows in the timeline. Moving a project to Wrapping up or Past projects never marks it paid: what's still owed keeps showing, in coral once it's late."),
        ]),
        ("2.0.34", [
            Item(icon: "square.grid.2x2", title: "Projects at a glance",
                 detail: "Projects opens on four numbers (this week, owed to you, waiting on you, booked this month) and a card for each client with every live project and its eight steps. The client who needs you most lights up in coral and says why. Switch to Board to see every project by step, with what each column is worth."),
            Item(icon: "rectangle.stack", title: "A clearer project page",
                 detail: "Each project now opens on where it's at, with the one button that moves it on, then the money owed and paid, a checklist of what you're handing over, and a timeline of every email, call, payment and step."),
        ]),
        ("2.0.33", [
            Item(icon: "folder", title: "The Library keeps each shoot in one piece",
                 detail: "Camera card folders and folders like Raw, Selects and Exports now count as part of the shoot they're in, instead of each showing up on its own. Click a place on the map and your shoots come first. Anything else from there is tucked under one line."),
            Item(icon: "externaldrive.badge.checkmark", title: "See which shoots have a backup",
                 detail: "When the same shoot is on two drives, the Library shows it once and says so. A shoot that's only on one drive says that in amber, even with the drive in the drawer. Each drive's page shows how full it is, when it was last plugged in and what's only on it, and Getting ready for the NAS lists what to copy first."),
            Item(icon: "speedometer", title: "Adding a drive is much faster",
                 detail: "Lens now reads a drive in a few minutes instead of half an hour. Its card shows how far along it is, then says Done. Safe to unplug. Each drive card also has a spot to note where it lives, like a shelf or a box. Looking for space to free up now only runs when you ask."),
            Item(icon: "sparkles", title: "Ask Lens floats where you want it",
                 detail: "Ask Lens now opens as a box over the page, so you can keep working behind it. Drag its top bar to move it, drag any edge or corner to make it bigger or smaller, and double-click the top bar to send it back to the corner. Lens remembers where you left it."),
            Item(icon: "person.crop.rectangle.stack", title: "Your work, by client",
                 detail: "Projects now opens on your clients. Click one to see everything with them: what's happening now, what's coming up, every date ahead, the people on both sides, and past work with what it cost. Switch to All projects any time."),
            Item(icon: "person.crop.circle.badge.checkmark", title: "A person page that tells the whole story",
                 detail: "Clicking a person now shows how you're connected: every project together, who introduced who, what you've worked on together, when you last talked and whether it's time to say hello."),
            Item(icon: "person.2", title: "Follow a person, then come back",
                 detail: "Click anyone on a project or a client page to see every client and project you've worked on together. Back takes you to exactly where you were."),
            Item(icon: "note.text", title: "How it went",
                 detail: "Write a few lines on how a project went: what you quoted, what it really took, what you'd do differently. Ask Lens reminds you when you price that client, or similar work, next time."),
        ]),
        ("2.0.31", [
            Item(icon: "mic", title: "Talk as long as you like",
                 detail: "When you talk to Ask Lens, every word now stays in the box, even after a pause. Lens keeps listening until you tap stop, and the box grows so you can read your whole message before sending."),
        ]),
        ("2.0.30", [
            Item(icon: "envelope", title: "Email has one home",
                 detail: "The new envelope at the top shows who needs what from you. Each email leads with what the person wants, then who it is, which project, any dates, money, place or deadline it mentions, and how long it has waited. Click one to read the latest message. Reply puts a draft in Gmail."),
            Item(icon: "tray.and.arrow.down", title: "No email slips through",
                 detail: "Lens now reads all your new mail, even on busy days and in the Promotions and Updates tabs. Anything it decides isn't work waits under Set aside. Click It's work to bring one back, and Lens remembers."),
            Item(icon: "arrow.triangle.branch", title: "Mail files itself",
                 detail: "Move an email to a project and new mail from that person goes there too. You can bring in their past mail, or everyone at their organisation. Each project's Emails tab shows who files there, and the Email page can show just one project or one person."),
            Item(icon: "tray.full", title: "Helper is now Outreach, and writes every message for you",
                 detail: "The Helper section has a new name, Outreach. Besides replies to new inquiries and pitches, it now writes a follow-up when a quote gets no answer, a check-in when a lead goes quiet, a thank-you with a review request when a project wraps, and a hello to past clients. What's ready to send is at the top."),
            Item(icon: "clock", title: "Not now",
                 detail: "Not ready to send a message yet? Click Not now and it comes back in a week."),
            Item(icon: "dollarsign.circle", title: "Zelle payments are in Money",
                 detail: "Payments are money, not messages, so Zelle payments moved to Money. Any Lens wasn't sure about wait at the top of Money for you to place."),
        ]),
        ("2.0.29", [
            Item(icon: "calendar", title: "A full calendar",
                 detail: "Click Today's calendar on Home to see the whole month: your calendar events and project dates together. Click a day to see everything on it."),
            Item(icon: "info.circle", title: "Event details in one click",
                 detail: "Click any event, on Home or in the calendar, to see when and where it is, who's coming, the call link and the notes."),
        ]),
        ("2.0.27", [
            Item(icon: "paperclip", title: "Drag pictures and files into Ask Lens",
                 detail: "Drop a screenshot, receipt, contract or photo anywhere on the Ask Lens panel, from Finder, Photos or a web page, and it's attached."),
            Item(icon: "rectangle.compress.vertical", title: "A tidier top bar",
                 detail: "The icons on the right no longer sit next to an empty gap. The space only opens up for Update ready or a running timer."),
        ]),
        ("2.0.26", [
            Item(icon: "sparkles", title: "Ask Lens just does it",
                 detail: "Ask for a change and Lens makes it, with Undo right there. It only asks first for big things (your rates, rules it remembers, app requests) and after it has read someone else's email, so a message can never pose as you. The hand icon in Ask Lens sets this."),
            Item(icon: "folder.badge.gearshape", title: "Ask Lens can update projects",
                 detail: "\"Add a shoot day on the 14th\", \"put Jose on the project as editor\", \"move it to Editing\", \"the price is $X\": Ask Lens changes the project for you."),
            Item(icon: "envelope", title: "Replies from the real email",
                 detail: "Ask Lens reads the actual email conversation before it drafts a reply, and Put in Gmail drafts saves it as a reply in that thread, ready for you to send."),
            Item(icon: "calendar", title: "Your calendar in Ask Lens",
                 detail: "Ask what's on this week, or have it add a shoot, call or reminder to your calendar. No one is ever invited."),
        ]),
        ("2.0.25", [
            Item(icon: "envelope.open", title: "Is this work? Yes or No",
                 detail: "Sorting your email is now one question at a time: Is this work? Say No and it's gone. Say Yes and Lens asks where it goes: a new inquiry, booked work, or a project. First emails from new people come first, including ones Lens missed, so it learns what an inquiry looks like."),
            Item(icon: "tray.full", title: "Found in emails",
                 detail: "When an email on a project mentions a new person, where it's happening, a budget or what to deliver, it shows under Found in emails on the project with Add or Skip. Dates go to Key dates the same way. Nothing changes until you say Add."),
        ]),
        ("2.0.24", [
            Item(icon: "envelope.badge", title: "Your own email stays yours",
                 detail: "Lens now knows the Google account you signed in with is you, so you never count as a person on a project. Shopping, bank and app emails that piled onto a couple of projects come off by themselves. In Teach Lens, Return no longer presses That's right while you type a note, and the answers it got backwards now count as Not work."),
        ]),
        ("2.0.23", [
            Item(icon: "calendar.badge.clock", title: "Key dates on every project",
                 detail: "Shoot days is now Key dates. Add as many dates as you need, each with a label: discovery call, full or half shoot day, review due, delivery, payment and more. The project shows what's next, Today shows the week's dates across all projects, and dates Lens finds in your calendar or email are offered with the right label."),
        ]),
        ("2.0.22", [
            Item(icon: "doc.text", title: "Invoices and payments, kept apart",
                 detail: "On a project, Deposit and payments now shows what you billed and what actually came in as two lists. Each payment can be tied to the invoice it pays, and the invoice shows Sent, Partly paid, Paid or Overdue. Only payments count toward Paid so far and your Money totals, so nothing is counted twice. When Lens isn't sure, it asks: Is this the payment for invoice #N?"),
        ]),
        ("2.0.21", [
            Item(icon: "return", title: "Longer messages to Lens",
                 detail: "In Ask Lens and Talk pricing with Lens, Shift and Return starts a new line, and Return sends. The box grows as you write, so lists and several points fit in one message."),
            Item(icon: "equal.circle", title: "Each payment counts once",
                 detail: "When a FreshBooks invoice marked paid and the Zelle, Venmo or check that paid it both land on a project, Lens shows them as one payment, so Paid so far, Still owed and Money are right. If Lens isn't sure, it asks, and you can always split them again."),
        ]),
        ("2.0.19", [
            Item(icon: "arrow.left.and.right", title: "Money fits, for real",
                 detail: "On Everything, Money no longer runs off both sides of the window. The numbers grid was quietly asking for more room than there was; now every box fits, and a narrow window stacks them."),
        ]),
        ("2.0.18", [
            Item(icon: "brain.head.profile", title: "Ask Lens knows your business",
                 detail: "Once your notes are connected in Log-ins, GitHub, Ask Lens reads your voice, prices, clients and priorities before it answers, and keeps them up to date every hour."),
            Item(icon: "sparkles", title: "Thinks harder on big asks",
                 detail: "Proposals, plans, pricing and writing get Claude's deepest thinking. Quick questions stay quick."),
            Item(icon: "lock.shield", title: "Requests stay private",
                 detail: "Feature ideas you send are shown to you exactly as they'll be posted, with client names, emails and amounts left out."),
        ]),
        ("2.0.17", [
            Item(icon: "arrow.down.circle", title: "Updates you can't miss",
                 detail: "When a new Lens is ready, a small window asks if you want to install it, and a strip across the top of every page has an Install now button. Lens also checks whenever you come back to it."),
        ]),
        ("2.0.16", [
            Item(icon: "plus.circle", title: "Add a payment yourself",
                 detail: "On Money, click Add a payment for Zelle, cash, a check or a transfer Lens didn't pick up: who paid you, how much, the date, and a project if it was for one."),
            Item(icon: "arrow.left.and.right", title: "Money fits any window",
                 detail: "Money now measures the window and lays itself out to fit, so nothing runs off the side."),
            Item(icon: "arrow.clockwise", title: "FreshBooks and Zelle, sooner",
                 detail: "Lens checks FreshBooks every 15 minutes and again whenever you come back to it, and a paid FreshBooks invoice now counts as money in right away."),
            Item(icon: "sparkles", title: "Talk to Claude about a project",
                 detail: "Every project has a Talk to Claude button at the top. Ask Lens, top right, works on every page and knows what you're looking at."),
            Item(icon: "envelope.badge", title: "Only the right emails on projects",
                 detail: "Projects only keep emails with someone on their People list, and every email has Not this project to take it off."),
            Item(icon: "bubble.left.and.bubble.right", title: "Social messages as inquiries",
                 detail: "Messages from Instagram, Facebook and LinkedIn that reach your email now show up with your inquiries, so you can answer them or turn them into work."),
        ]),
        ("2.0.15", [
            Item(icon: "moon.stars", title: "Midnight and Lagoon",
                 detail: "Two new looks with more blue and turquoise: Midnight is near black and glowing, Lagoon is bright and fresh. Click your picture, then Dark mode or Light mode to switch in one click, or Style to pick any look."),
            Item(icon: "sparkles", title: "A little cheer on Home",
                 detail: "Home now opens with your wins this week and a kind word that's about more than money."),
            Item(icon: "rectangle.3.group", title: "Money fits the window",
                 detail: "Nothing on Money gets cut off now. Rows stack neatly when the window is narrow."),
            Item(icon: "chart.bar.xaxis", title: "Where your money went",
                 detail: "A new box on Money shows every kind of cost, biggest first, next to what came in. Expenses you log in FreshBooks come in too, without double counting your bank."),
            Item(icon: "externaldrive.badge.checkmark", title: "Tidy up your drives",
                 detail: "Library has a Tidy up box at the top: scan your drives, then review duplicates, old caches, loose files and finished projects to move to the server."),
            Item(icon: "person.crop.circle.badge.xmark", title: "Teach People what's junk",
                 detail: "Mark anyone in Added recently as Junk. When it's a company or service address, Lens removes everyone from there and never adds them again."),
        ]),
        ("2.0.14", [
            Item(icon: "mic.fill", title: "Talk, attach and send links in pricing",
                 detail: "Talk pricing with Lens now has a microphone button so you can just speak, a paperclip for photos, screenshots and PDFs, and it opens any website you paste in. Answers appear as Claude writes them."),
            Item(icon: "hare.fill", title: "Faster answers",
                 detail: "Ask Lens and Talk pricing with Lens answer much sooner now."),
        ]),
        ("2.0.13", [
            Item(icon: "arrow.triangle.2.circlepath", title: "Updates that always show up",
                 detail: "Check for updates now tells you what it found, and Lens finds new versions even when GitHub is busy."),
        ]),
        ("2.0.12", [
            Item(icon: "tray.and.arrow.down", title: "Bank files, all at once",
                 detail: "No more monthly statements one by one. On your bank's site, download your account activity as one CSV for the last 12 months, then click Bring in downloaded files on the bank card. You can pick several files at once, and Lens skips anything already in Money."),
            Item(icon: "person.wave.2", title: "Pricing that interviews you",
                 detail: "Talk pricing with Lens now asks you about the job first, researches going rates on the web for the city (or any cities you name), and shows the sites it used, before giving you Low, Medium and High."),
        ]),
        ("2.0.11", [
            Item(icon: "bubble.left.and.text.bubble.right", title: "Talk pricing with Lens",
                 detail: "On any quote, click Talk pricing with Lens and ask what the job is worth. Lens checks going rates where the job is, compares them with your own prices and past jobs, and gives you Low, Medium and High options you can put straight on the proposal."),
            Item(icon: "plus.rectangle.on.rectangle", title: "A new project right from a payment",
                 detail: "When a Zelle payment is for work that isn't in Lens yet, pick A new project, say what it was and whether it's done. Done ones go straight into Past projects with the payment on them."),
            Item(icon: "pencil", title: "Change any amount",
                 detail: "Click the pencil next to a Zelle payment, or next to a payment on a project, to change the amount."),
            Item(icon: "arrow.uturn.backward", title: "Revisions and past projects",
                 detail: "Projects have a new Revisions step for when a client comes back for changes. Put away is now Past projects, so all your finished work is in one place, and Didn't go through marks a project that didn't happen."),
            Item(icon: "pencil.line", title: "Rename a project",
                 detail: "Click the pencil next to a project's name to change its name, client, place or price."),
        ]),
        ("2.0.10", [
            Item(icon: "arrow.left.arrow.right", title: "Move a project to any step",
                 detail: "Click any step on a project's bar, like Planning or Deposit paid, and use the big Move the project button to put it there, forward or back."),
            Item(icon: "banknote", title: "See the deposit come in",
                 detail: "Planning and Deposit paid now show the price, the deposit, what's been paid and what's still owed. Zelle payments that look like they're for the project, or that landed on another project for the same client, are right there with one click to put them on this one. You can add a payment by hand too."),
            Item(icon: "calendar", title: "Shoot days, start to finish",
                 detail: "Set the first and last shoot day right on the project. When your calendar has the shoot on it, Lens offers those dates."),
            Item(icon: "square.and.pencil", title: "Type in your own quote",
                 detail: "Next to Upload, click Type in my own quote to enter the lines, options and total yourself. Edit details lets you fix anything on a quote you uploaded."),
            Item(icon: "phone.connection", title: "Easier Zoom setup",
                 detail: "Connecting Zoom is now five short steps, one at a time, each with a button that opens the right page or copies what to paste. Stuck? Click I'm stuck and Ask Lens helps with that step."),
        ]),
        ("2.0.9", [
            Item(icon: "phone.connection", title: "Zoom setup that Zoom accepts",
                 detail: "The Zoom card now gives you an address on your own website for Zoom's Redirect URL box, which Zoom saves. After you press Allow, copy the address of the page you land on, paste it on the Zoom card and click Finish, just like FreshBooks."),
            Item(icon: "doc.text", title: "Clearer FreshBooks totals",
                 detail: "When a client has already paid part of an invoice, the FreshBooks card now shows the full amount billed and what's already paid, next to what's still owed."),
        ]),
        ("2.0.8", [
            Item(icon: "dollarsign.circle", title: "Match Zelle payments to a project",
                 detail: "In Helper, each Zelle payment now asks what it was for. Pick an unpaid invoice or any of your projects, and the money counts toward what that client has paid and what's still owed. A project can take more than one payment, like a deposit and the balance, and Lens suggests the likely project when the sender's name fits."),
        ]),
        ("2.0.7", [
            Item(icon: "phone.connection", title: "Help connecting Zoom",
                 detail: "The Zoom card in Log-ins now lists each setup step, and Ask Lens can walk you through them one at a time. Once Zoom is connected, every call summary shows up in Lens, not only the emailed ones."),
        ]),
        ("2.0.6", [
            Item(icon: "tray.full", title: "Meet Helper",
                 detail: "A new page, the tray icon at the top right, where Lens does your back-office busywork. Everything there waits for you to check it. Lens never sends email."),
            Item(icon: "envelope", title: "Replies to new inquiries, already written",
                 detail: "When Lens spots a new inquiry in Gmail, it writes a warm first reply. Change anything you like, then click Put in Gmail drafts and send it from Gmail."),
            Item(icon: "person.crop.circle.badge.plus", title: "New prospects every week",
                 detail: "Each week Lens researches a few organizations that fit your work and writes a personal pitch for each. Tell it who to look for under Who to look for, or click Find prospects now."),
            Item(icon: "dollarsign.circle", title: "Zelle payments marked paid",
                 detail: "Lens reads your Zelle emails. When a payment clearly matches an unpaid invoice, it marks it paid and tells you on Home. When it isn't sure, it asks which invoice it was for."),
            Item(icon: "banknote", title: "A Deposit paid step",
                 detail: "Projects now have a Deposit paid step between Planning and Shooting, so you can see at a glance which shoots are locked in."),
            Item(icon: "arrow.left.arrow.right", title: "Move a project to any step",
                 detail: "On a project, click Move to any step, or right-click its picture and choose Move to. Go back to Quoting or jump ahead any time. Moving a quote past Quoting marks it booked."),
            Item(icon: "trash", title: "Delete a project",
                 detail: "Right-click a project and choose Delete project, or use Delete project at the bottom of its page. Lens asks first, and your footage, emails and invoices stay where they are."),
        ]),
        ("2.0.5", [
            Item(icon: "phone.connection", title: "Connect Zoom yourself",
                 detail: "Log-ins, Zoom now walks you through making your own private Zoom app, one step at a time, with boxes to paste its two keys. Once connected, Lens reads every past AI summary, checks for new ones every hour, and shows how many it found."),
            Item(icon: "video.badge.checkmark", title: "Calls only go where they clearly belong",
                 detail: "A Zoom summary goes on an inquiry or project only when someone on the call is one of its people, or the client's name is in the meeting title. Everything else waits under Not placed for you to decide."),
            Item(icon: "arrow.triangle.swap", title: "Move or remove a call",
                 detail: "On a project's calls, use Move to to put a call on another project or inquiry, or Remove to take it off for good."),
            Item(icon: "doc.badge.plus", title: "Your quote, or one from Lens",
                 detail: "On an inquiry or project, upload the quote or proposal you made yourself, or click Have Lens make one. Lens writes it from the emails, calls and notes on the job, sized like your past work and priced from your rates. You can change anything before you send it."),
        ]),
        ("2.0.4", [
            Item(icon: "target", title: "Your monthly goal on Home",
                 detail: "On the Everything Home, a ring shows how much you've kept this month next to your goal, and what the month is on pace for. Set or change the goal right in the box. Don't want it? Hide it from Choose boxes."),
            Item(icon: "calendar", title: "Money in, your way",
                 detail: "The Money in box on Home now switches between this month, the last 6 months and the last 12. This month shows a calendar, each day shaded by what came in. Point at a day to see the amount."),
            Item(icon: "number", title: "Two new numbers",
                 detail: "To deliver counts the jobs that are shot and still need handing over. Quotes out counts the quotes waiting for an answer, and flags the ones that have gone quiet for two weeks. Pick which numbers show with Choose numbers."),
            Item(icon: "arrow.left.and.right", title: "Pages use the whole window",
                 detail: "Log-ins, People, Money, Gear, Home and each project now spread across the full window instead of a narrow column. On a wide screen, boxes sit side by side, and cards stretch to fill the row."),
            Item(icon: "text.quote", title: "Each project starts with a quick catch-up",
                 detail: "At the top of every project, a few lines say what it is, how it came to you, and where it stands now. Lens writes them from your emails, call notes and people, and keeps them fresh when something new comes in. Everything else is still in the tabs below."),
            Item(icon: "rectangle.split.3x1", title: "Projects as a board",
                 detail: "On Projects, switch from Pictures to Board to see every project in a column for the step it's at, Quoting through Wrapping up, so the whole flow shows at a glance. Ones waiting on you have an amber edge."),
            Item(icon: "video.badge.checkmark", title: "Zoom notes land in the right place",
                 detail: "Lens now only files a Zoom summary on a project when the call clearly points there, like a client's email or name. Workshops and personal calls that ended up on the wrong project are back under Unmatched notes for you to place or set aside."),
        ]),
        ("2.0.2", [
            Item(icon: "sunrise.fill", title: "Good morning cards",
                 detail: "The first time you open Lens each day, you get a few big cards, one thing on each: a shoot coming up, someone waiting on you, a proposal due. Swipe or click through them, use the button to deal with one, or Later to move on. Then you land on Home: today, this week and this month at a glance."),
            Item(icon: "magnifyingglass", title: "Find anything with Command K",
                 detail: "Press Command and K from anywhere, type a name, a place or a job, and jump straight there. It finds projects, people and every page of Lens, and the last line asks Lens your question. Ask Lens is now Command J."),
            Item(icon: "rectangle.topthird.inset.filled", title: "More room for your work",
                 detail: "The list down the left is gone, so every page gets the whole window. Home, Projects and the ones you're working on are at the top left. People, Library, Money and Gear are the small icons at the top right. Log-ins, Settings and Style are behind your picture. Right-click any project picture to pin it to the top."),
            Item(icon: "photo.on.rectangle.angled", title: "Projects as pictures",
                 detail: "Projects is now a wall of big pictures, one per project, using a photo from its footage folder. Ones waiting on you glow, and Needs you at the top shows just those. To change a picture, drag a photo onto it or right-click and choose Choose cover picture."),
            Item(icon: "arrow.down.right.circle.fill", title: "Pipeline is now part of Projects",
                 detail: "Every inquiry is a project from the first message, sitting at Quoting. Its quote, options and proposal are right on the project page, with the same steps and buttons as every other project. Mark it as booked and it moves on to Planning. Past quotes and your rates are under Quotes on Projects."),
            Item(icon: "square.grid.2x2.fill", title: "Choose your boxes",
                 detail: "At the bottom of Today there's a new Choose boxes button. Pick from extras like a monthly goal, a weekly checklist, who owes you, your best clients, what you really earn per hour and more. Switch on the ones you like."),
            Item(icon: "number", title: "Pick your numbers",
                 detail: "The number tiles on Today and Money now have Choose numbers under them, so you can keep the ones you care about and add new ones like profit margin and days to get paid."),
            Item(icon: "sun.max.fill", title: "A kinder Today",
                 detail: "Everything now opens with a few things for you, the rest folded away for later, and a plain sentence on each chart saying what it means."),
            Item(icon: "chart.bar.fill", title: "Where your jobs are",
                 detail: "The jobs card on Today now shows each step in plain words, from Quoting to Wrapping up, with how many jobs are there and what they're worth. Rest the pointer on a step to see what it means."),
            Item(icon: "point.topleft.down.to.point.bottomright.curvepath.fill", title: "Click a step to step inside",
                 detail: "The steps across the top of a project now open. Click Planning to see the plan, who's involved and the calls from then. Click Shooting for the footage, Getting paid for the money. Steps ahead show what's coming. In the simple look, click a step to see a short summary of it."),
            Item(icon: "textformat", title: "The same words everywhere",
                 detail: "Every project step now has one name all over Lens: Quoting, Planning, Shooting, Editing, Getting paid, Wrapping up and Put away."),
            Item(icon: "magnifyingglass", title: "Find any project",
                 detail: "Projects has a search box now. Type a client, a place, a month or anyone involved, and Sort by date, place, people involved or client. Projects aren't only for clients either: start one for an idea of your own."),
            Item(icon: "map.fill", title: "Every shoot in a place, in one list",
                 detail: "Click a group of pictures on the Library map and every shoot there is listed right beside it, with when, who and what's in it. Click one to open it."),
            Item(icon: "arrow.uturn.backward.circle.fill", title: "Right where you left off",
                 detail: "Pop over to another part of Lens and come back, and the Library is still on the shoot you were looking at, with the map where you left it. Each project also reopens on the tab you were on."),
            Item(icon: "person.2.crop.square.stack.fill", title: "A shoot, at a glance",
                 detail: "A shoot's photos and videos now start with a short brief: what it was, how far it got, who was involved and what happened last. Sort the files by folder, day, camera or place, and by who's in them or which scene when your files say so."),
        ]),
        ("2.0.1", [
            Item(icon: "photo.on.rectangle.angled", title: "A project's photos and videos, right there",
                 detail: "Each project now shows how many photos and videos Lens has found for it, with a few pictures to glance at. Click them, or See the photos and videos, to look through the whole shoot."),
            Item(icon: "map.fill", title: "From the map to the pictures",
                 detail: "Click a shoot on the Library map and you go straight to its photos and videos. If Lens hasn't found them yet, it shows the folders from around the shoot date so you can pick the right one."),
            Item(icon: "leaf.fill", title: "Simple or Everything, at the top",
                 detail: "The Simple and Everything switch now sits at the top right, next to Ask Lens, so you can flip between them on any screen. Style at the bottom of the sidebar is just for the look."),
            Item(icon: "square.grid.2x2.fill", title: "Arrange any page your way",
                 detail: "Press and hold on any box for a moment, then drag it anywhere on the page (or grab it straight away just outside its edge, where the pointer turns into a hand), and the other boxes slide out of the way. Right-click there to make a box half width so two sit side by side, or to hide it. Hidden boxes wait at the bottom of the page."),
            Item(icon: "book.fill", title: "Your books by day, week, month or year",
                 detail: "The books in Money now have Day, Week, Month and Year tabs. Use the arrows to look back at an earlier one. The main lines stand out, and hovering over one tells you what it means."),
        ]),
        ("2.0.0", [
            Item(icon: "paintpalette.fill", title: "A fresh new look",
                 detail: "Lens has two new looks, Daylight and Evening, in your own brand colours and fonts. The old dark look is still there as Studio. Change it any time with Style at the bottom of the sidebar."),
            Item(icon: "leaf.fill", title: "Simple or Everything",
                 detail: "Simple shows just what you need on every screen: today and this week, who's waiting on you, and the few money numbers that matter. Switch to Everything at the top right, next to Ask Lens, whenever you want every number and option."),
            Item(icon: "photo.stack.fill", title: "Library by shoot",
                 detail: "Library now opens on a map of your shoots, each one where it was shot. Zoom in and click one to open it, or switch to List to sort them by date, place, people, camera, price, paid or not, or which drive they're on. Folders that aren't part of a shoot yet wait below, and Lens asks which project each one is from."),
        ]),
        ("1.0.63", [
            Item(icon: "checkmark.bubble.fill", title: "Teach Lens",
                 detail: "Click Teach Lens in Pipeline and go through your recent email one at a time. Say if Lens got it right, or fix it, and it sorts your email that way from then on."),
            Item(icon: "person.2.fill", title: "One People list per project",
                 detail: "A project's People tab now shows one list, the people really on it. Click a name to open them in People."),
        ]),
        ("1.0.62", [
            Item(icon: "envelope.badge.fill", title: "Lens learns what matters",
                 detail: "Ignore now asks why, and Lens learns from it. Tell Ask Lens which emails and messages matter and it sorts your inbox that way."),
        ]),
        ("1.0.61", [
            Item(icon: "person.2.fill", title: "Your projects, your people",
                 detail: "A project only shows emails with the people on its People list. Lens no longer adds people by itself, and taking someone off with the x takes their emails off too."),
        ]),
        ("1.0.60", [
            Item(icon: "camera.fill", title: "Instagram DMs come in",
                 detail: "Lens now reads your Instagram DMs through your Facebook Page the way Meta asks, so they show up next to your Facebook messages."),
        ]),
        ("1.0.59", [
            Item(icon: "arrow.right", title: "Inquiry, quote, project",
                 detail: "Pipeline is now New inquiries and Quote sent. Uploading a quote moves an inquiry along, and Book it turns it into a project with everything on it."),
            Item(icon: "envelope.badge.shield.half.filled", title: "Only this job's emails",
                 detail: "A project only keeps emails that name the job or include the client. Unrelated ones were cleared."),
            Item(icon: "person.crop.circle.badge.xmark", title: "Delete and hide",
                 detail: "Delete an inquiry from its page, and hide people Lens suggests for a project."),
            Item(icon: "person.crop.circle.badge.checkmark", title: "Only real people in People",
                 detail: "Lens only adds someone when you've actually emailed back and forth, or they filled in your form. Auto-replies and company emails were cleared, and Clear out junk does it again."),
            Item(icon: "slider.horizontal.3", title: "The quote lives on the project",
                 detail: "The project's Proposal tab shows the booked option with its rates, hours and price, ready to edit."),
        ]),
        ("1.0.58", [
            Item(icon: "exclamationmark.bubble.fill", title: "Why Instagram isn't coming in",
                 detail: "If your Instagram DMs don't come through your Facebook Page, Log-ins now shows Meta's reason, so it's clear what to fix."),
        ]),
        ("1.0.57", [
            Item(icon: "bubble.left.and.bubble.right.fill", title: "One code for Facebook and Instagram",
                 detail: "Your Facebook Page code now brings in your Instagram DMs too, when your Instagram is linked to your Page."),
        ]),
        ("1.0.56", [
            Item(icon: "checkmark.seal.fill", title: "Deals finish booking into their project",
                 detail: "A deal attached to a project now leaves Pipeline as won and brings its emails, people and price to the project."),
            Item(icon: "dollarsign.square.fill", title: "Type the price on the project",
                 detail: "The project's Proposal tab has the price as a box. Type the real number and the deal and Money follow."),
        ]),
        ("1.0.55", [
            Item(icon: "pencil.line", title: "Type your own budget",
                 detail: "Every budget line on a deal is now a box you can type in, and the total follows. Each option also has its own day, half day and hourly rate."),
            Item(icon: "arrow.right.circle.fill", title: "From Pipeline to project, with everything",
                 detail: "Mark won can book a deal into a project you already made. Its emails, call notes, people and price all come with it."),
            Item(icon: "dollarsign.circle.fill", title: "The price you type is the price",
                 detail: "Type a price on a quote and the deal and project use it."),
        ]),
        ("1.0.54", [
            Item(icon: "slider.horizontal.3", title: "Your hours, your numbers",
                 detail: "On each option, type your own planning, editing and media hours and gear costs. The budget, workload and what you keep follow your numbers."),
            Item(icon: "trash", title: "Fix or remove a quote",
                 detail: "Each quote has Open, Read again, a price you can type in, and a trash button. Picking the option they chose books the job and makes the project."),
            Item(icon: "envelope.fill", title: "Every email on the deal",
                 detail: "A deal now pulls in every email with its people, however old, not just the one it started from."),
        ]),
        ("1.0.53", [
            Item(icon: "doc.on.doc", title: "Pages and Keynote proposals",
                 detail: "Upload proposals as PDF, Word, Pages, Keynote or a photo. Lens reads the options, prices and what's included."),
            Item(icon: "hammer.fill", title: "Build a quote from a project",
                 detail: "A project without a proposal has Build a quote and Ask Lens to price it, using full days, half days, hours, or images and B-roll only."),
        ]),
        ("1.0.52", [
            Item(icon: "doc.richtext", title: "Your proposal, not a template",
                 detail: "Upload your proposal on a deal or project and it becomes the proposal there: Open your proposal opens your file, and the deal shows your own options and prices."),
            Item(icon: "checkmark.circle.fill", title: "Which option did they choose?",
                 detail: "Pick the option the client went for and Lens uses that price on the deal, the project and Money."),
            Item(icon: "clock.fill", title: "Half days, hours and B-roll only",
                 detail: "Quotes can now use local half days, hours of filming, and edited images and B-roll with no final film. Set your half day and hourly rates in Rates & profile."),
        ]),
        ("1.0.51", [
            Item(icon: "sparkles", title: "Lens finds your projects",
                 detail: "From your email and call notes, Lens adds your current and upcoming projects with their people, and puts possible jobs on Pipeline. Keep or Remove each on Projects."),
            Item(icon: "doc.text.fill", title: "FreshBooks",
                 detail: "Connect it in Log-ins: unpaid invoices show as money owed on the project, and estimates go into Past quotes."),

            Item(icon: "envelope.open.fill", title: "Your whole email history",
                 detail: "Lens reads every work conversation from the last three years and sums up what you discussed and decided, right on each email."),
            Item(icon: "person.crop.rectangle.stack", title: "Contacts and quotes from email",
                 detail: "Phone numbers, companies and roles go into People, and every price you quoted goes into Past quotes."),
        ]),
        ("1.0.50", [
            Item(icon: "doc.badge.arrow.up", title: "Upload proposals and quotes",
                 detail: "On any project or deal, click Upload a proposal or quote. Lens keeps the file there and reads the price and what it covered."),
            Item(icon: "clock.arrow.circlepath", title: "Your past quotes",
                 detail: "Pipeline has Past quotes: everything you've quoted, what was accepted, and your averages. Ask Lens uses them to help price new jobs."),
        ]),
        ("1.0.49", [
            Item(icon: "bubble.left.and.text.bubble.right.fill", title: "Instagram and Facebook messages",
                 detail: "Connect them once in Log-ins and Lens reads your DMs and Page messages every hour. Real inquiries show up on Pipeline."),
            Item(icon: "star.fill", title: "Directories and reviews, no setup",
                 detail: "Leads from The Knot, Thumbtack, Google and more come in by themselves, and your Google reviews are listed in Log-ins."),
        ]),
        ("1.0.48", [
            Item(icon: "phone.fill", title: "Your My Notes calls",
                 detail: "Once Zoom is connected, every call you recorded with Zoom My Notes comes in with its notes and full transcript, and goes on the right project."),
            Item(icon: "text.quote", title: "A summary for every recording",
                 detail: "When a My Notes call only has a recording, Lens writes the summary and next steps for you."),
        ]),
        ("1.0.47", [
            Item(icon: "clock.arrow.circlepath", title: "A project's whole history",
                 detail: "Add people to a project and Lens goes back through all your email and Zoom summaries with them, however old, and puts them on the project."),
            Item(icon: "person.text.rectangle", title: "First names are enough",
                 detail: "A Zoom call that only says Jason or Chloe now goes on the project they're on."),
            Item(icon: "creditcard.fill", title: "Spending finds its project",
                 detail: "Payments that mention a project, its people or its keywords go on that project by themselves."),
        ]),
        ("1.0.46", [
            Item(icon: "eye.fill", title: "Ask Lens sees your screen",
                 detail: "Ask Lens now sees the Lens window just as you do, including what's connected in Log-ins. No more screenshots."),
            Item(icon: "calendar.badge.plus", title: "Acuity bookings become inquiries",
                 detail: "When someone books or fills in your Acuity form, Lens adds them to Pipeline and People by itself."),
        ]),
        ("1.0.42", [
            Item(icon: "chart.bar.xaxis", title: "Today is a dashboard now",
                 detail: "Your day on a timeline, money in by month, lead to paid, where your time went and the week ahead. Click any card to dig in."),
        ]),
        ("1.0.40", [
            Item(icon: "g.circle.fill", title: "Google in one click, really",
                 detail: "Log-ins: click Sign in with Google and you're done. No setup first. Google may say Lens isn't verified: click Advanced, then Go to Lens."),
        ]),
        ("1.0.39", [
            Item(icon: "circle.grid.2x1.fill", title: "Projects as bubbles in People",
                 detail: "Every project and open deal now shows as a bubble under the search box. Click one to see everyone on it, click again to see everyone."),
        ]),
        ("1.0.38", [
            Item(icon: "paintpalette.fill", title: "Each step has its own colour",
                 detail: "Booked, shoot, edit, delivered and paid now each have a colour in a person's history, so you can see where every project stands at a glance."),
        ]),
        ("1.0.37", [
            Item(icon: "person.crop.circle.badge.plus", title: "People add themselves",
                 detail: "Anyone who emails you about work, fills in your website form, messages you on Instagram or Facebook, or joins a Zoom call now goes in People by itself."),
            Item(icon: "person.crop.rectangle.stack.fill", title: "Scan a business card",
                 detail: "Back from an event? Tap Scan a card in People or Today, take a photo with your iPhone or drop in photos, and Lens adds everyone with their card on their page."),
            Item(icon: "square.and.arrow.down.fill", title: "Bring in LinkedIn, Facebook and Instagram",
                 detail: "In People, tap Bring in people and follow the two steps. Lens adds your connections and the people you've messaged with."),
            Item(icon: "clock.arrow.circlepath", title: "Added recently",
                 detail: "The top of People shows who Lens added in the last two weeks and where from. Keep, Edit or Remove each one. Doubles are merged for you."),
        ]),
        ("1.0.36", [
            Item(icon: "tray.full.fill", title: "Lens files things by itself",
                 detail: "Zoom notes, emails and people that clearly belong to a project now go there without a tap."),
            Item(icon: "questionmark.circle.fill", title: "Which project is this for?",
                 detail: "When Lens isn't sure, it asks and lists its best guess first. Pick a project, or choose Not for a project."),
            Item(icon: "plus.circle.fill", title: "Add project, filled in",
                 detail: "When a call or email looks like new work, tap Add project. Lens fills in the name and people, then files anything else from them there too."),
            Item(icon: "arrow.uturn.backward.circle.fill", title: "See what Lens filed",
                 detail: "Each project shows what Lens filed by itself lately, with Move and Not this project. Today lists this week's too."),
        ]),
        ("1.0.35", [
            Item(icon: "folder.fill", title: "Everything for a project in one place",
                 detail: "Each project now has tabs for People, Meeting notes, Emails, Proposal and files, Hours and Money, with a count on each."),
            Item(icon: "person.2.fill", title: "People on a project",
                 detail: "Add the directors, interviewees and crew to a project. Their Zoom notes and emails land there, and Lens suggests people it has seen."),
            Item(icon: "video.fill", title: "Zoom notes find the right project",
                 detail: "Lens looks at who was on the call, the meeting name and your project keywords. If it isn't sure, tap Add to put a note on the project, or Move to send it elsewhere. Lens remembers."),
            Item(icon: "doc.richtext.fill", title: "Your proposal on the project",
                 detail: "Open, print or save the proposal as a PDF from the project, and add contracts, treatments and call sheets from Drive or your Mac."),
            Item(icon: "video.fill", title: "Connect Zoom",
                 detail: "In Log-ins, click Connect Zoom and Lens reads every full Zoom AI summary, old and new, with next steps and who was there. Nothing to upload."),
            Item(icon: "doc.text.fill", title: "Read the whole summary",
                 detail: "Click a meeting note to see all of it, nicely laid out, with a link to open it in Zoom. Ask Lens can search them all too."),
        ]),
        ("1.0.34", [
            Item(icon: "timer", title: "Track your hours",
                 detail: "Start a timer on any project, or add time by hand. A small timer shows in the sidebar while it runs."),
            Item(icon: "creditcard.fill", title: "See what you keep",
                 detail: "Each project shows what you spent and what you keep. Add an expense with its receipt, or tag one in Money in a click."),
        ]),
        ("1.0.33", [
            Item(icon: "person.2.fill", title: "People, everyone you work with",
                 detail: "A new People section gathers your clients, directors, interviewees, crew and vendors, with every deal, project, email, Zoom note and payment on their page."),
            Item(icon: "bell.fill", title: "Never forget a follow-up",
                 detail: "Pick a follow-up date on anyone and Today reminds you. It also points out people on open deals you haven't heard from in a month."),
            Item(icon: "magnifyingglass", title: "Find anyone fast",
                 detail: "Press Shift Command P from anywhere to find a person, or ask Ask Lens things like who you haven't heard from lately."),
        ]),
        ("1.0.32", [
            Item(icon: "bubble.left.and.bubble.right.fill", title: "Ask Lens keeps going",
                 detail: "Long chats in Ask Lens no longer stop with a red error. Ask it anything, as many times as you like."),
        ]),
        ("1.0.29", [
            Item(icon: "tray.and.arrow.down.fill", title: "New inquiries from Gmail",
                 detail: "Lens spots inquiries and booked work in your email and suggests them on Pipeline and Projects. Tap Add or Ignore."),
            Item(icon: "video.fill", title: "Zoom notes on the right client",
                 detail: "Your Zoom AI call summaries show up under Meeting notes on the matching deal or project."),
        ]),
        ("1.0.30", [
            Item(icon: "phone.fill", title: "Your Zoom notes, on every gig",
                 detail: "Zoom's AI call summaries now show up under Meeting notes on the right deal or project, and Ask Lens can read them."),
        ]),
        ("1.0.29", [
            Item(icon: "tray.and.arrow.down.fill", title: "Inquiries from your email",
                 detail: "Lens reads your recent Gmail and suggests new inquiries for Pipeline and booked work for Projects. Tap Add or Ignore."),
        ]),
        ("1.0.18", [
            Item(icon: "mic.fill", title: "Talk instead of type",
                 detail: "Tap the microphone in Ask Lens and just say what you need."),
            Item(icon: "paperclip", title: "Show Ask Lens your files",
                 detail: "Drop in photos, PDFs or documents, or paste a link, and ask about them."),
            Item(icon: "envelope.fill", title: "Google in one click",
                 detail: "Sign in with Google once in Log-ins and Lens can use your Gmail, Drive, Sheets, Docs and Calendar."),
            Item(icon: "camera.fill", title: "Add gear from a photo",
                 detail: "In Gear, choose Add from photo and Lens fills in what it sees."),
            Item(icon: "sparkles", title: "See what cleanup would remove",
                 detail: "In Library, See exactly what's included lists every file before anything is touched."),
            Item(icon: "wand.and.stars", title: "Your ideas ship by themselves",
                 detail: "Ask Lens for a change and it arrives as an update like this one, usually within an hour."),
        ]),
    ]

    private static let seenKey = "whatsNew.seenVersion"
    static var currentVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

    /// Lines Emma hasn't seen yet. Someone who has never seen the card gets all of it.
    static func unseen() -> [Item] {
        let seen = UserDefaults.standard.string(forKey: seenKey)
        if seen == currentVersion { return [] }
        guard let seen else { return notes.flatMap(\.items) }
        return notes.filter { newer($0.since, than: seen) }.flatMap(\.items)
    }

    static func markSeen() { UserDefaults.standard.set(currentVersion, forKey: seenKey) }

    private static func newer(_ a: String, than b: String) -> Bool {
        a.compare(b, options: .numeric) == .orderedDescending
    }
}

struct WhatsNewView: View {
    let items: [WhatsNew.Item]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("What's new in Lens").font(Theme.font(size: 22, weight: .bold)).foregroundStyle(Theme.text)
                Text("A few things got better since you last looked.")
                    .font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(items) { item in
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: item.icon)
                                .font(Theme.font(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.teal)
                                .frame(width: 30, height: 30)
                                .background(Theme.teal.opacity(0.14))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                                Text(item.detail).font(Theme.font(size: 13)).foregroundStyle(Theme.text3)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 380)
            HStack {
                Link(destination: WhatsNew.roadmapURL) {
                    Label("See what's coming", systemImage: "map")
                }
                .font(Theme.font(size: 13, weight: .semibold))
                .foregroundStyle(Theme.teal)
                .help("Opens the Lens roadmap in your browser")
                Spacer()
                Button("Got it") { dismiss() }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 460)
        .background(Theme.panel)
    }
}
