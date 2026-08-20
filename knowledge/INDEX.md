# Knowledge index

The table of contents the bot reads before taking on unfamiliar work. Everything
in `knowledge/` is background it looks up on demand — as opposed to `memory/`,
which is what it has learned along the way.

Keep THIS file a pointer list, not a document. It exists so the bot can find the
right file without reading all of them, and that only works while it stays short.

Replace everything below with your own projects.

---

## Projects

| Topic | Read | Owner |
|---|---|---|
| _Example: the billing service_ | `billing.md` | _who to ask_ |
| _Example: customer onboarding_ | `onboarding.md` | _who to ask_ |

## Standing references

| Topic | Read |
|---|---|
| Long-running / multi-turn work | `long-jobs.md` |
| Channel purposes | `channels.json` |
| Who's who | `people.json` |
| Who may command the bot | `permissions.json` |

## How to add to this

One file per topic, named after the topic, with a one-line pointer here. Write
for a reader who has no other context: state what a thing IS before stating what
changed about it. If a file grows past a few hundred lines, split it and give
each part its own row.
