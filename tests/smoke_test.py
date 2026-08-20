# -*- coding: utf-8 -*-
"""Offline smoke test — no Discord connection, no Claude CLI, no network.

Run it after changing bot.py, and after your first setup to confirm the pieces
fit together:

    python tests/smoke_test.py

It imports bot.py with dummy credentials (which is why bot.py guards
client.run() behind __main__) and exercises the pure-logic paths: settings
resolution, model routing, the persona loader, and the privacy rule in chat
search. Anything needing a live gateway is out of scope here — for that, start
the bot and say hello to it.
"""
import importlib
import json
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# Dummy values so the module-level config block doesn't raise. bot.py never
# contacts Discord at import time.
os.environ["BOT_DISCORD_TOKEN"] = "dummy"
os.environ["BOT_ALLOWED_USER_ID"] = "111,222"
os.environ["BOT_NAME"] = "Testbot"
# Pin the tiers the routing assertions below expect, so someone's bot.env
# cannot turn this into a spurious failure.
os.environ["BOT_MODEL_FAST"] = "test-fast"
os.environ["BOT_MODEL_MID"] = "test-mid"
os.environ["BOT_MODEL_HEAVY"] = "test-heavy"

sys.path.insert(0, ROOT)
bot = importlib.import_module("bot")

failures = []


def check(label, got, want):
    if got == want:
        print(f"PASS  {label}")
    else:
        print(f"FAIL  {label}\n        got:  {got!r}\n        want: {want!r}")
        failures.append(label)


# Never clobber a real settings.json.
if os.path.exists(bot.SETTINGS_FILE):
    sys.exit("config/settings.json exists — move it aside before running the tests.")

# --- env handling ------------------------------------------------------------
# bot.env.example ships keys with no value (BOT_COMMAND_CHANNEL_ID= and friends),
# so "present but empty" has to mean "not set". Before this, int("") raised at
# import and the supervisor turned it into a crash loop every five seconds.
os.environ["BOT_ZZ_PROBE"] = ""
check("an empty env var falls back to the default", bot.env_int("BOT_ZZ_PROBE", 7), 7)
check("an empty env var falls back for strings", bot.env_str("BOT_ZZ_PROBE", "x"), "x")
os.environ["BOT_ZZ_PROBE"] = "  42  "
check("a numeric env var is parsed and trimmed", bot.env_int("BOT_ZZ_PROBE", 7), 42)
os.environ["BOT_ZZ_PROBE"] = "not-a-number"
check("a non-numeric env var falls back instead of raising",
      bot.env_int("BOT_ZZ_PROBE", 7), 7)
del os.environ["BOT_ZZ_PROBE"]

# --- settings resolution ----------------------------------------------------
check("built-in default", bot.setting("turn_timeout_sec"), 1800)
check("bot.env beats default", bot.setting("model_mid"), "test-mid")

os.makedirs(bot.CONFIG_DIR, exist_ok=True)
bot._save_json(bot.SETTINGS_FILE, {
    "model_mid": "override-mid",
    "session_max_turns": "5",
    "recent_history_limit": "not-a-number",
})
check("settings.json beats bot.env", bot.setting("model_mid"), "override-mid")
check("string value is cast to int", bot.setting("session_max_turns"), 5)
check("invalid value falls back", bot.setting("recent_history_limit"), 10)
check("source is reported", bot._setting_source("model_mid"), "/config")
os.remove(bot.SETTINGS_FILE)
check("source after unset", bot._setting_source("model_mid"), "bot.env")

# --- model routing ----------------------------------------------------------
check("heavy keyword routes up", bot.pick_model("please refactor the parser")[0], "test-heavy")
check("greeting routes down", bot.pick_model("hello")[0], "test-fast")
check("short ack routes down", bot.pick_model("got it")[0], "test-fast")
check("plain question routes to mid",
      bot.pick_model("what did the client say about pricing")[0], "test-mid")
# A leading filler word must not drag a real instruction into the cheap tier.
check("filler + real work is not cheap",
      bot.pick_model("ok now check the deploy logs")[0] != "test-fast", True)
check("explicit tag wins and is stripped",
      bot.pick_model("[haiku] hi there"), ("test-fast", "hi there"))

# --- persona ----------------------------------------------------------------
persona = bot.load_persona()
check("persona loads", bool(persona.strip()), True)
check("bot name is substituted", "{bot_name}" in persona, False)
check("paths are substituted", "{knowledge_dir}" in persona, False)

# --- outgoing-mention safety -------------------------------------------------
# The bot echoes untrusted text back into a channel (the unauthorized-mention
# alert, a newcomer's intro), and a model reply could contain anything. Without
# this, any server member could make the bot mass-ping the server.
check("@everyone is suppressed on everything the bot sends",
      bot.client.allowed_mentions.everyone, False)
check("role pings are suppressed", bot.client.allowed_mentions.roles, False)

# --- helpers ----------------------------------------------------------------
check("mention parses", bot._parse_user_ref("<@!12345>"), 12345)
check("raw id parses", bot._parse_user_ref(" 6789 "), 6789)
check("garbage rejected", bot._parse_user_ref("not-an-id"), None)
check("long text is chunked under Discord's limit", len(bot.chunk("x" * 4000)), 3)
check("empty reply gets a placeholder", bot.chunk("   ")[0], "(empty reply)")

# --- chat search, including the privacy rule --------------------------------
check("empty log is handled", bot.chat_search_report("anything").startswith("No match"), True)

os.makedirs(bot.CHATLOG_DIR, exist_ok=True)
log = os.path.join(bot.CHATLOG_DIR, "1970-01-01.jsonl")
with open(log, "w", encoding="utf-8") as f:
    for ch in ("general", "finance"):
        f.write(json.dumps({"ts": "1970-01-01T09:00:00", "channel": ch,
                            "user": "someone", "prompt": "what is the payroll total",
                            "reply": f"the {ch} answer"}) + "\n")
bot._save_json(bot.SETTINGS_FILE, {"private_channels": "dm,finance"})
try:
    check("private room does not leak into another room",
          "finance" in bot.chat_search_report("payroll", from_channel="general"), False)
    check("public room is searchable",
          "general" in bot.chat_search_report("payroll", from_channel="general"), True)
    check("private room is searchable from inside itself",
          "finance" in bot.chat_search_report("payroll", from_channel="finance"), True)
finally:
    os.remove(log)
    os.remove(bot.SETTINGS_FILE)

print()
if failures:
    print(f"{len(failures)} FAILED: " + ", ".join(failures))
    sys.exit(1)
print("all checks passed")
