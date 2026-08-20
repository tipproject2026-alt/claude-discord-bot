# -*- coding: utf-8 -*-
"""Offline tests for the Discord-facing setup commands.

    python tests/command_test.py

Drives _handle_setup_command through every branch with mock Discord objects —
no gateway, no network. Worth running after touching anything in that function,
because these are the paths that write to disk and change who can command the
bot, and a mistake there is either a lockout or a permission hole.

It refuses to run if you have real config/settings.json or
knowledge/permissions.json files, and restores config/persona.md afterwards.
"""
import asyncio
import importlib
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

os.environ.update({
    "BOT_DISCORD_TOKEN": "dummy",
    "BOT_ALLOWED_USER_ID": "111,222",
    "BOT_NAME": "Testbot",
    "BOT_OWNER_USER_ID": "111",
    "BOT_MODEL_FAST": "test-fast",
    "BOT_MODEL_MID": "test-mid",
    "BOT_MODEL_HEAVY": "test-heavy",
})
sys.path.insert(0, ROOT)
bot = importlib.import_module("bot")

OWNER, OTHER = 111, 222
sent = []
failures = []


class FakeChannel:
    id = 999
    name = "general"

    async def send(self, text):
        sent.append(text)


class FakeAuthor:
    def __init__(self, uid):
        self.id = uid
        self.display_name = "Tester"

    def __str__(self):
        return "tester#0001"


class FakeMessage:
    def __init__(self, uid):
        self.author = FakeAuthor(uid)
        self.channel = FakeChannel()
        self.id = 1


def run(prompt, uid=OWNER):
    """Returns (handled, reply_text)."""
    sent.clear()
    handled = asyncio.run(bot._handle_setup_command(FakeMessage(uid), prompt))
    return handled, "\n".join(sent)


def check(label, cond, detail=""):
    if cond:
        print(f"PASS  {label}")
    else:
        print(f"FAIL  {label}\n        {detail}")
        failures.append(label)


for path, what in ((bot.SETTINGS_FILE, "config/settings.json"),
                   (bot.PERMISSIONS_FILE, "knowledge/permissions.json")):
    if os.path.exists(path):
        sys.exit(f"{what} exists — move it aside before running these tests.")

# Read and restore in binary: /persona set rewrites this file, and restoring it
# through text mode would rewrite CRLF as LF and leave the working tree dirty
# after every test run on Windows.
persona_backup = None
if os.path.exists(bot.PERSONA_FILE):
    with open(bot.PERSONA_FILE, "rb") as fh:
        persona_backup = fh.read()

try:
    # --- dispatch ------------------------------------------------------------
    h, out = run("/help")
    check("/help lists both public and owner commands",
          h and "/whoami" in out and "/config set" in out, out[:200])
    h, out = run("/help", OTHER)
    check("/help works for a non-owner", h and "/config" in out, out[:200])
    h, out = run("/whoami", OTHER)
    check("/whoami reports caller and channel", h and "222" in out and "999" in out, out)

    # These must NOT be swallowed here — they are handled further down in
    # _handle_command, and returning True would silently disable them.
    h, _ = run("/reset")
    check("/reset falls through to its own handler", h is False, f"handled={h}")
    h, _ = run("/restart")
    check("/restart falls through to its own handler", h is False, f"handled={h}")
    h, _ = run("/etc/hosts is the file I mean")
    check("an ordinary message starting with / falls through", h is False, f"handled={h}")

    # --- authorisation -------------------------------------------------------
    h, out = run("/config", OTHER)
    check("non-owner refused /config", h and "owner" in out.lower(), out)
    h, out = run("/persona set malicious", OTHER)
    check("non-owner refused /persona set", h and "owner" in out.lower(), out)
    h, out = run("/allow <@333>", OTHER)
    check("non-owner refused /allow", h and "owner" in out.lower(), out)
    check("refused non-owner wrote nothing to disk",
          not os.path.exists(bot.PERMISSIONS_FILE), "permissions.json was created")

    # --- /config -------------------------------------------------------------
    h, out = run("/config")
    check("/config lists every settable key", all(k in out for k in bot._SETTABLE), out[:400])

    run("/config set model_mid claude-opus-5")
    check("/config set takes effect immediately",
          bot.pick_model("what did they say about pricing")[0] == "claude-opus-5",
          bot.pick_model("what did they say about pricing")[0])

    h, out = run("/config set session_max_turns notanumber")
    check("/config set rejects an uncastable value",
          "not a valid int" in out and bot.setting("session_max_turns") == 12, out)
    h, out = run("/config set nonsense 5")
    check("/config set rejects an unknown key", "Unknown setting" in out, out)
    h, out = run("/config set model_mid")
    check("/config set with no value is rejected", "Give a value" in out, out)
    h, out = run("/config wat")
    check("/config with an unknown subcommand shows usage", "Usage" in out, out)

    run("/config set MODEL_MID Claude-Opus-5")
    check("key is case-insensitive but the value's case is preserved",
          bot.setting("model_mid") == "Claude-Opus-5", bot.setting("model_mid"))

    run("/config unset model_mid")
    check("/config unset falls back to bot.env",
          bot.setting("model_mid") == "test-mid", bot.setting("model_mid"))

    # --- /persona ------------------------------------------------------------
    h, out = run("/persona")
    check("/persona shows the current text", h and "config/persona.md" in out, out[:150])

    run("/persona set You are Robin.\nBe brief.\nAlways cite sources.")
    check("/persona set writes multi-line text",
          "Always cite sources." in bot.load_persona(), bot.load_persona()[:120])
    check("/persona set keeps a backup", os.path.exists(bot.PERSONA_FILE + ".bak"),
          "no persona.md.bak was written")
    h, out = run("/persona set")
    check("/persona set with no text is rejected", "Usage" in out, out)

    # --- /allow and /deny ----------------------------------------------------
    run("/allow <@!333>")
    check("/allow accepts a mention", bot.is_user_allowed(333))
    run("/allow 444")
    check("/allow accepts a raw id", bot.is_user_allowed(444))
    h, out = run("/allow 444")
    check("/allow twice is a no-op", "already" in out, out)
    run("/deny 444")
    check("/deny revokes access", not bot.is_user_allowed(444))
    h, out = run("/deny 444")
    check("/deny on an unknown id says so", "not on the list" in out, out)

    # The bot.env core list is the recovery path if permissions.json is lost, so
    # Discord must not be able to edit it.
    h, out = run("/deny 111")
    check("/deny cannot remove someone from BOT_ALLOWED_USER_ID",
          "bot.env" in out and bot.is_user_allowed(111), out)

    h, out = run("/allow")
    check("/allow with no argument shows usage", "Usage" in out, out)
    h, out = run("/allow notanid")
    check("/allow rejects a non-id", "Usage" in out, out)

finally:
    for f in (bot.SETTINGS_FILE, bot.PERMISSIONS_FILE, bot.PERSONA_FILE + ".bak"):
        if os.path.exists(f):
            os.remove(f)
    if persona_backup is not None:
        with open(bot.PERSONA_FILE, "wb") as fh:
            fh.write(persona_backup)

print()
if failures:
    print(f"{len(failures)} FAILED: " + ", ".join(failures))
    sys.exit(1)
print("all command branches pass")
