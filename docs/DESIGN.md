# Design: Lens

**The feel.** Bright, calm and tidy, like a well-kept studio. It should lower her shoulders, not raise them.

## Look
- Colours, panels and buttons come from `Lens/Views/Theme.swift`. Never set a colour anywhere else.
- Each accent has one job. Teal: something you can act on. Amber: needs attention. Coral: overdue or at risk.
- Five looks share every screen: Daylight, Lagoon, Midnight, Evening, Studio. Check one light and one dark.
- Two levels: Simple shows only what today needs, Everything shows every number. A new number starts in Everything.
- One primary button in view. The rest are secondary.
- Status is colour plus a word, never colour alone.

## Words
- Plain English for a non-technical person. Short, kind, no jargon, no em dashes.
- Name buttons by what happens: "Add to this project", not "Submit".
- When something fails, say what happened, that her data is safe, and the one thing to try.
- What's New lines are written to her: what's different, where to find it, why it helps.

## Before calling a screen done
Build it, open it with made-up data, and try: nothing in it yet, one item, a hundred items, and a very long name.

## Open questions
- Which of the five looks stay. Each one has to be checked for every change.
