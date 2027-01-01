<p align="center"><img src="Resources/AppIcon.png" alt="Bot27 logo" width="128" height="128"></p>

# Bot27

[中文](README.zh-CN.md)

**A free, open-source personal bot. Use your own model and host it on your own PC.**

<p align="center"><img src="demo.gif" alt="Bot27 demo" width="360"></p>

<p align="center"><a href="demo.mp4">Watch the full video</a></p>

## Why Bot27

- **Free.** Uses your existing Claude or ChatGPT login, or your own xAI key.
- **Browser and computer use on your own machine.** Not supported by GrokBot or Muse.
- **Your data.** No account. Chats and memory stay on your computer.
- **Self-hosted.** No server needed.

## Features

- **Many bots**, each with its own name, look, instructions and model.
- **Three providers:** Claude (Claude Code CLI), GPT (Codex CLI), Grok (xAI API).
- **Editable memory** per bot: `AGENTS.md`, `SOUL.md`, `USER.md`, `MEMORY.md`, plus daily notes in `memory/YYYY-MM-DD.md`.
- **Dreaming:** nightly at 3:00 a.m., lasting facts from daily notes move into `MEMORY.md`.
- **One ongoing chat per bot.** Long chats are summarized, not cut off.
- **Tasks and routines:** one-off or scheduled, with intervals, time windows and time zones.
- **Connections** (Claude and GPT): Gmail, Google Calendar and more. Read-only, except email drafts.
- **Computer and browser use** (Claude and GPT): off by default, enabled per bot.
- **File attachments:** choose or drag in images, PDF, Word (`.doc`/`.docx`), Excel (`.xlsx`), PowerPoint (`.pptx`), and UTF-8 text files. Documents contribute extracted text (up to 60,000 characters per file, 100 MB file limit); layout and embedded images are not included. Scanned PDFs need searchable text; convert older `.xls`/`.ppt` files first.

## Requirements

- macOS 14+
- Swift 5.9 (Xcode or Command Line Tools)
- At least one of:
  - [Claude Code](https://claude.com/claude-code), signed in (`claude`)
  - Codex CLI 0.147.0+, signed in (`codex login`)
  - An xAI API key

**Optional setup**

- **Computer use:** grant Bot27 Accessibility and Screen Recording permissions.
- **GPT browser use:** install the ChatGPT desktop app and enable Computer Use there.
- **GPT data sources** — Connect Gmail or Google Calendar in ChatGPT with the same account as `codex login`, then turn it on under **Settings → Proactivity → Data sources**.
- **Claude browser use:** install [Claude in Chrome](https://code.claude.com/docs/en/chrome#prerequisites) and sign in with your Claude Code account.

## Proactive check-ins

Each bot has an independent **Settings → Proactivity → Proactive check-ins** switch. On upgrade, bots already monitoring Gmail or Google Calendar start with check-ins on. New bots and existing chat-only bots start with check-ins off. Changing a data source later leaves this switch alone.

While Bot27 is running between 08:00 and 22:00 local time, the selected GPT or Claude model can review up to 16 recent chat messages from the past week, the conversation summary, saved preferences from `USER.md`, open tasks and recent reminders. Reviews use your model allowance. They work without connections and skip private `MEMORY.md`, attachments and live service queries. A review can only suggest a next step in this bot’s chat. It cannot run tasks or edit your records.

| Level | Review interval | Maximum check-ins per day |
| --- | --- | --- |
| Low | 4 hours | 1 |
| Balanced | 2 hours | 2 |
| High | 1 hour | 4 |

Data check frequency is separate. Reviews wait at least 10 minutes after a conversation. A task or message can prompt at most one check-in in 72 hours. The bot stays quiet if nothing warrants attention. For desktop alerts, enable **Notify me about new replies** under **Settings → Notifications**.

## Automatic task tracking

**Settings → Proactivity → Automatically track tasks** is on by default for each bot. Mention “I need to submit my receipts by Friday” in a new chat message and the bot can add a to-do under **Tasks**. Later, “I submitted them” or a matching Gmail confirmation can move it to **Completed**. Partial progress updates the summary. Detection runs within existing replies and Gmail reviews, without extra model requests or a bulk scan of past chats.

Click a task to edit its title, progress, status or optional run instructions, reopen it or delete it. Tracked tasks never run automatically on a timer, and pressing ▶ lets the bot check for updates or advance any task in chat. Scheduled routines keep their existing behavior. Turning tracking off preserves existing items. Mail tracking follows the existing check schedule and requires Gmail enabled in **Data sources** for that bot.

## Google Calendar

In **Settings → Proactivity → Data sources**, enable **Google Calendar** independently of Gmail and save. Accepting a new calendar connection in chat also enables reminders. Existing chat-only connections stay chat-only until you switch them on here.

While Bot27 is running, it checks your primary calendar between 08:00 and 22:00 local time. **Automatic** checks every 5 minutes. **Low**, **Balanced** and **High** look ahead 10, 30 and 60 minutes respectively, or at least until the next scheduled check. Reminders skip all-day, cancelled and declined events. A changed start time can trigger a fresh reminder. Checks are read-only and use no model turns.

## Email

Connect Gmail in Claude or ChatGPT. In **Settings → Proactivity → Data sources**, turn on **Gmail** and save. The same connection lets the bot read mail, draft replies on request and flag important updates in the background. It cannot send mail. Accepting a new Gmail connection in chat enables the same features.

- **Data check frequency** defaults to **Automatic**. With lightweight searches, the bot checks urgent replies every minute, other watched replies every 3 minutes and the inbox every 5 minutes. Pick a fixed interval to use it for both the inbox and replies. Minute options require lightweight search.
- **Proactivity level** defaults to **Balanced** for important mail and deadlines. **Low** limits inbox alerts to urgent mail. **High** adds useful updates even when no reply is needed. Explicitly watched replies are included at every level.

Tell the bot “I’m waiting for Alex’s quote.” Use **Stop** under its reply to end that follow-up. Automatic checks respect quiet hours and daily limits while the app is running. Background checks are read-only. Model reviews use your plan allowance.

Each bot keeps its own level and check frequency. Turning Gmail off and saving disconnects it for that bot and provider and clears follow-ups and check state. Both preferences and past chat summaries are preserved. Older connections marked **Chat only** keep their existing access. Turn on Gmail under **Data sources** to include automatic updates.

## Build

```bash
./build.sh
open build/Bot27.app
```

Quit Bot27 before reopening after a rebuild. If your keychain has a "Bot27 Local Signing" certificate, permissions persist across rebuilds.

## Data

Everything is stored in `~/Library/Application Support/Bot27/`. The xAI key is kept in the macOS Keychain.
