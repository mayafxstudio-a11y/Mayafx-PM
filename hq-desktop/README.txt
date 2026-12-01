MAYAFX HQ - DESKTOP (no AI)
===========================
Sends your HQ briefs and to-do reminders to Telegram. No AI, no Ollama:
it reads your Google Sheet (the same one HQ uses) and works it out with plain rules.

  - 9 AM  : today's plan (overdue, due today, print queue, money to collect, what to do first)
  - 2 PM  : check-in
  - 8 PM  : wrap-up (done today, due tomorrow, tomorrow's reminders)
  - any time: a to-do's "Remind me at" -> Telegram within 5 minutes

SETUP (once)
  1. Unzip this folder somewhere it can stay, e.g. C:\Mayafx-HQ-Desktop
  2. Double-click SETUP.bat and click Yes when Windows asks.
     It installs what's missing (WSL + Docker Desktop). If the PC needs a restart,
     the setup opens again by itself after you sign in.
  3. Answer 4 questions:
       - Sheet /exec link and KEY (HQ -> PM tab -> Settings)
       - Telegram bot token (Telegram -> @BotFather -> /newbot)
       - then send "hi" to your bot; the setup finds your chat by itself
  4. You get a "connected" message in Telegram. Done.

Run SETUP.bat again any time to change the Sheet, KEY or bot. It keeps your answers.
Keep the PC on (and Docker Desktop running) for the messages to go out.

FILES
  SETUP.bat            install / update / change settings
  .env                 your settings (made by SETUP - keep private)
  workflows\           the two n8n workflows (Briefs, Reminders)
  src\hq-logic.js      the rules inside them; after editing run: node src\build-workflows.js
  docker-compose.yml   runs n8n (http://localhost:5678, this PC only)
