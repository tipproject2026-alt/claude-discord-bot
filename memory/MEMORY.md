# Memory index

One line per memory, newest anywhere. The bot reads this file at the start of a
conversation to see what it already knows, then opens only the entries it needs.

**This file is an index, never a container.** Each fact lives in its own
`memory/<slug>.md`; putting the content here makes the index too long to load
cheaply, which defeats the point.

Format: `- [Title](slug.md) — one-line hook`

---

<!-- Example — delete these two lines once you have real entries.
- [Deploys need same-message approval](deploy-approval.md) — earlier approval never carries over
- [Invoices are quarterly, not monthly](invoice-cadence.md) — corrected 2026-01-14
-->

## What belongs here

Things that outlive the conversation and are not already written down in the
code or the repo:

- **preferences** — how this team wants work done, and why
- **decisions** — what was settled, when, and by whom
- **corrections** — anything the bot got wrong and was told the right answer to
- **status that spans days** — an ongoing job, something waiting on someone

## What does not

- Anything the repo already records (structure, history, existing docs)
- Details that only matter inside one conversation
- Secrets. This directory is plain text on disk, and may end up in git.

Write dates as absolute (`2026-01-14`), never "yesterday" — memories are read
months later. Delete entries that turn out to be wrong rather than adding a
correction alongside them.
