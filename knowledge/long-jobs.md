# Long jobs — surviving a turn that dies halfway

Read this when the work takes **more than about three steps**, or **cannot finish
in a single reply**: a migration, a multi-stage document, anything waiting on
someone else.

**Why it exists:** a small but real share of turns die mid-flight — a timeout, a
stalled subagent, a restart. Without a written trail the next turn starts from
zero and redoes work that was already finished, which costs both time and tokens.
The fix is boring and it works: write down what the job consists of, and where
you got to.

---

## Where it lives

```
state/jobs/<slug>/features.json    what the job consists of + per-item status
state/jobs/<slug>/progress.json    what the last turn did, and where to resume
```

`<slug>` is a short kebab-case name for the job, e.g. `invoice-import-q3`.
They all live in one place because work requested over chat usually has no
project folder of its own.

## Schema

Keep it to this. A richer schema is one more thing to maintain and it will drift.

```jsonc
// features.json — the checklist
{
  "job": "invoice-import-q3",
  "goal": "import Q3 invoices into the billing DB and reconcile totals",
  "items": [
    {"id": 1, "what": "export CSVs from the portal", "status": "done"},
    {"id": 2, "what": "normalise currency columns",  "status": "done"},
    {"id": 3, "what": "load into staging",           "status": "in_progress"},
    {"id": 4, "what": "reconcile against the ledger","status": "todo"}
  ]
}
```

```jsonc
// progress.json — the bookmark
{
  "updated": "2026-01-14T15:20:00",
  "last_done": "loaded 812 of 1,340 rows into staging",
  "next": "resume the load from row 813",
  "blockers": "none",
  "notes": "rows 400-412 have a null tax code; skipped, listed in state/jobs/invoice-import-q3/skipped.txt"
}
```

## The rules

1. **Create both files before starting the work**, not after. A job that dies
   during step one is exactly the case this protects against.
2. **Every later turn reads them first.** Never restart a job from scratch
   without checking whether it is already partly done.
3. **Update `progress.json` as you go**, not only at the end. A turn that dies
   never reaches the end.
4. **Never report a job as finished while any item is not `done`.** Say which
   items remain.
5. **Record blockers explicitly.** "Waiting on someone" is a state worth writing
   down; silence is indistinguishable from a crash.
