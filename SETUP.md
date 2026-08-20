# Setup

From nothing to a bot that survives a reboot. Budget about 20 minutes.

Read the security warning in [README.md](README.md#️-read-this-before-you-install-it)
first — it is not boilerplate.

---

## 1. Prerequisites

| Need | Check |
|---|---|
| Python 3.10+ | `python --version` |
| Claude Code CLI, authenticated | `claude --version`, then `claude -p "say hi"` |
| A Discord account | you can create a server |

If `claude -p "say hi"` does not answer, fix that first. The bot is a wrapper
around exactly that command, so nothing here works until it does.

```bash
pip install -r requirements.txt
```

---

## 2. Create the Discord application

1. Go to the [Discord Developer Portal](https://discord.com/developers/applications)
   → **New Application**. Name it whatever you want the bot called.
2. **Bot** in the sidebar → **Reset Token** → copy it.
   This is a password. It goes in `bot.env`, which is gitignored — never paste it
   anywhere else. If it leaks, come back here and reset it.
3. Still on **Bot**, scroll to **Privileged Gateway Intents** and enable
   **Message Content Intent**. Without it every message arrives empty and the
   bot appears to ignore you.
   Leave **Server Members Intent** off for now (see step 7).
4. **OAuth2 → URL Generator**:
   - Scopes: `bot`
   - Bot permissions: **Send Messages**, **Read Message History**,
     **Add Reactions**, **View Channels**
5. Open the generated URL and invite the bot to your server.

---

## 3. Find your user ID

In Discord: **Settings → Advanced → Developer Mode** on. Then right-click your
own name → **Copy User ID**. It is a long number.

Do the same on the channel you want as your command channel (right-click the
channel → Copy Channel ID).

---

## 4. Fill in bot.env

```bash
cp bot.env.example bot.env
```

Open it. Two values are required:

```ini
BOT_DISCORD_TOKEN=the token from step 2
BOT_ALLOWED_USER_ID=your user ID from step 3
```

Then the ones you will want immediately:

```ini
BOT_NAME=whatever you want it called
BOT_OWNER_USER_ID=your user ID again
BOT_WORKDIR=C:\Users\you\projects        ← the only directory it can see
BOT_COMMAND_CHANNEL_ID=the channel ID from step 3
```

`BOT_WORKDIR` is a real boundary, not a convenience. Point it at your projects
folder, never at `C:\` or your home directory.

Every other setting has a working default and is documented inline in the file.

---

## 5. First run

```bash
python tests/smoke_test.py     # "all checks passed"
python tests/command_test.py   # "all command branches pass"
python bot.py
```

You should see `<name> online as <bot>#1234`. In Discord, `@mention` the bot and
say hello. It reacts with ❤️ to acknowledge the message, then replies.

Nothing happens?

| Symptom | Cause |
|---|---|
| No reaction, no reply | Your user ID is not in `BOT_ALLOWED_USER_ID` |
| Reacts, then nothing | The Claude CLI failed — check the console output |
| `Improper token has been passed` | Bad or stale `BOT_DISCORD_TOKEN` |
| Replies to mentions but sees no text | Message Content Intent is off (step 2.3) |
| `claude MISSING` at startup | Set `BOT_CLAUDE_BIN` to the full path |

---

## 6. Make it yours

Rewrite **`config/persona.md`**. This is what turns a generic assistant into
your assistant — its name, how it talks, and the rules it must not break. Any
language works.

Then, as you need them:

```bash
cp knowledge/permissions.json.example knowledge/permissions.json
cp knowledge/people.json.example       knowledge/people.json
```

`channels.json` you can skip — the bot creates it and registers each room the
first time it is spoken to there. Come back afterwards and fill in the `context`
line for each room; that is what makes replies channel-aware.

You can do most of this from Discord instead:

```
/persona set You are Robin, our team's assistant. Reply briefly...
/config set model_mid claude-opus-5
/allow @teammate
```

---

## 7. Optional: greet new members

Requires a privileged intent, so it is off by default.

1. Developer Portal → **Bot** → enable **Server Members Intent**
2. In `bot.env`: `BOT_MEMBERS_INTENT=1` and `BOT_WELCOME_CHANNEL_ID=...`

Order matters. Setting the env var while the portal switch is off makes the bot
fail to connect, which the supervisor turns into a restart loop.

New members are greeted, asked to introduce themselves, and filed at **guest**
level with their intro forwarded to you. Guest is not access — promote them with
`/allow` if you actually want them commanding the bot.

---

## 8. Run it unattended (Windows)

**Run this one as Administrator** — right-click PowerShell → Run as
administrator. Windows refuses to create a logon-triggered Scheduled Task from a
normal prompt and only says "Access is denied". The tasks themselves then run at
your normal privilege level; elevation is needed only to create them.

```powershell
powershell -ExecutionPolicy Bypass -File .\register-tasks.ps1
Start-ScheduledTask -TaskName ClaudeDiscordBot
```

That registers two Scheduled Tasks:

- **ClaudeDiscordBot** — starts `run-bot.ps1` at logon, which loads `bot.env`,
  runs the daemon, and relaunches it if it exits
- **ClaudeDiscordBotWatchdog** — every 2 minutes, checks the heartbeat and
  restarts a hung bot; also applies a pending `/restart`

Check `logs/bot.out.log` for the "online as" line, and `logs/watchdog.log` for
the watchdog's view.

Both tasks run at logon, not at boot, so the machine must be logged in. That is
deliberate: the Claude CLI uses your user credentials.

### Other platforms

`bot.py` itself is portable. Run it under systemd or launchd with the same
environment variables. The graceful-restart path (`/restart`) needs a supervisor
outside the bot's own process tree; without one, restart the service manually.

---

## 9. Day-to-day

**Updating code:** edit, then type `/restart` in Discord. The watchdog applies it
once every room is idle, so nobody's work gets cut off. Restarting by hand from
inside a conversation kills the very process running that conversation.

**Adding someone:** `/allow <id>`, immediately. To scope them to one project,
add a `restricted_users` entry in `knowledge/permissions.json` — no restart
needed there either.

**Costs:** each turn's model and token usage is recorded in
`logs/chat/YYYY-MM-DD.jsonl`. Session recycling (`session_idle_h`,
`session_max_turns`) is the main lever — lower means cheaper and more forgetful.

**Backups:** `config/`, `knowledge/`, and `memory/` are the parts that are yours.
`state/` and `logs/` are disposable.
