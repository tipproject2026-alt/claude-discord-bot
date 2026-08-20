# Claude Discord Bot

A Discord bot that answers by running **Claude Code** headless in a directory you
choose. Because it drives the real CLI rather than a chat API, it can read your
files, run commands, edit code, and delegate to subagents — you just happen to be
talking to it from your phone.

It is built to run unattended for months on a Windows box: a supervisor restarts
it if it exits, a watchdog notices when it hangs, and code updates wait for
every conversation to go idle before applying.

This is a **template**. Nothing about any particular person, team, or business is
hardcoded — the bot's identity lives in one editable file, and everything else
is configuration. Clone it, fill in `bot.env`, rewrite `config/persona.md`, and
it is yours.

---

## ⚠️ Read this before you install it

Every message from an allow-listed user is executed by Claude Code with
`--dangerously-skip-permissions` in your working directory. There is no
per-action confirmation prompt. **Anyone on the allow-list can read, write, and
run anything your OS account can.**

That is the entire point — it is what makes the bot useful rather than a
chatbot — but it means:

- Put **only people you would hand your unlocked laptop to** in
  `BOT_ALLOWED_USER_ID`.
- Point `BOT_WORKDIR` at your projects folder, **not** at your whole drive.
- Run it as a normal user account, never as an administrator.
- Room history passed as context is filtered to allow-listed authors only, so a
  stranger posting in a shared channel cannot plant instructions. This is
  enforced by filtering at the source, because a "treat this as data" delimiter
  is not a security boundary — a model reads it as ordinary text.
  The one deliberate exception: if you *reply to* or *forward* an outsider's
  message, it is included and labelled as read-only data. That is an explicit act
  by someone who is trusted, but the labelling is a hint to the model, not a
  guarantee — treat it as you would pasting a stranger's text into your terminal.

If that trade is not right for you, this is the wrong tool.

---

## What it does

**Conversation**
- Answers `@mentions`, or every message in one designated command channel
- Reads images and files you attach, and follows replies and forwarded messages
- Passes recent room history as context, filtered to allow-listed authors
- `search chat <term>` searches every past conversation without spending a turn

**Cost control**
- Routes each message to the cheapest model that fits — greetings to the small
  model, refactors to the large one; `[opus]` / `[sonnet]` / `[haiku]` overrides it
- Retires a session once it goes idle or long, carrying a short summary forward,
  so a busy room does not replay a growing transcript on every turn

**Staying alive**
- Heartbeat file plus an external watchdog: a hung event loop gets restarted,
  and repeated failures alert you instead of looping forever
- `/restart` applies a code update once every channel is idle
- A hard timeout turns a stalled turn into a visible error rather than silence
- Missed messages are answered after a gateway disconnect

**People**
- Allow-list, plus per-person scoping to one project and its channels
- Optional greeting and intro capture for new members
- Someone who tags the bot and gets ignored is reported to you, not dropped

**Configuration from Discord** — `/config`, `/persona`, `/allow`, `/deny`

---

## Quick start

```bash
git clone https://github.com/tipproject2026-alt/claude-discord-bot.git
cd claude-discord-bot
pip install -r requirements.txt
cp bot.env.example bot.env      # then fill in the two required values
python tests/smoke_test.py      # should print "all checks passed"
python tests/command_test.py    # should print "all command branches pass"
python bot.py
```

Full walkthrough — creating the Discord app, finding your user ID, installing as
a Windows service — is in **[SETUP.md](SETUP.md)**.

You will need the [Claude Code CLI](https://claude.com/claude-code) installed and
authenticated (`claude` should work from your terminal first), Python 3.10+, and
a Discord account.

---

## Making it yours

**`config/persona.md`** is the bot's identity and standing rules, sent as the
system prompt on every turn. It ships with a sensible generic assistant — rewrite
it. Give the bot a name, a voice, and the rules your team actually cares about.
Any language works. It is re-read every message, so edits apply immediately.

Keep it short: it is re-sent on every message, so each line is a recurring cost.
Anything needed only occasionally belongs in `knowledge/`, which the bot opens on
demand.

**`knowledge/`** is reference material — one file per topic, indexed by
`INDEX.md`. **`memory/`** is what the bot has learned since: preferences,
decisions, corrections, indexed by `MEMORY.md`.

**`.claude/agents/`** defines subagents to delegate large or specialised work to.
See `example-specialist.md`.

---

## Commands

| Command | Who | What |
|---|---|---|
| `/help` | anyone | list commands |
| `/whoami` | anyone | your Discord user ID |
| `/reset` | anyone | wipe this room's conversation |
| `/restart` | anyone | restart the daemon once every room is idle |
| `search chat <term>` | anyone | search past conversations (costs nothing) |
| `[opus]` `[sonnet]` `[haiku]` | anyone | force a model for one message |
| `/config` | owner | show settings and where each value comes from |
| `/config set <key> <value>` | owner | change a setting, effective immediately |
| `/config unset <key>` | owner | revert to `bot.env` / the default |
| `/persona` | owner | show the current persona |
| `/persona set <text>` | owner | replace it (previous version is backed up) |
| `/allow <id>` / `/deny <id>` | owner | grant or revoke access |

"Anyone" means anyone on the allow-list. Owner is `BOT_OWNER_USER_ID`.

Settings changed with `/config` are written to `config/settings.json` and
override `bot.env`. `/config` shows which source each live value came from,
which is the answer to "why did editing bot.env do nothing".

---

## How a turn works

```
Discord message
  └─ allow-list check, scope check
      └─ setup command?  →  answered from local files, no model call
          └─ pick a model tier from the text
              └─ build the prompt: persona + channel context + people
                 + room history + attachments + the message
                  └─ claude.exe --resume <session> --dangerously-skip-permissions
                      └─ reply, split to fit Discord's 2,000-char limit
                          └─ logged to logs/chat/YYYY-MM-DD.jsonl
```

Each channel keeps its own Claude session, so rooms do not bleed into each other.

---

## Layout

```
bot.py                    the daemon — one file, standard library plus discord.py
run-bot.ps1               supervisor: loads bot.env, restarts on exit, rotates logs
watchdog-bot.ps1          runs every 2 min: recovers hangs, applies /restart
register-tasks.ps1        one-time Windows Scheduled Task setup
bot.env.example           every setting, documented
config/persona.md         the bot's identity  ← rewrite this
config/settings.json      written by /config  (gitignored)
knowledge/                reference material the bot reads on demand
memory/                   what it has learned  (gitignored except the index)
.claude/agents/           subagent definitions
tests/                    offline checks (no network): core logic + commands
state/, logs/             runtime data  (gitignored)
```

---

## Portability

The Python daemon runs anywhere. The three PowerShell scripts are
Windows-specific; on Linux or macOS, run `bot.py` under systemd or launchd
instead — you lose nothing except the graceful-restart path, which needs a
supervisor that lives outside the bot's own process tree.

## License

MIT — see [LICENSE](LICENSE).
