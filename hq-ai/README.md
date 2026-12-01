# Mayafx HQ — 3 parts: AI · HQ · n8n

> The `shared/` folder (AI personality + studio knowledge) is private and not in this public repo. Copy it from your mayafx-hq-v3.zip into `hq-ai/shared/` before running the installers.

```
                ┌──────────── HQ app (GitHub Pages) ────────────┐
                │ 🤖 AI tab (summary + chat) · PM · Print Cost   │
                │ Quotes & Invoices · Prints · any app you add   │
                └───────────────┬───────────────────────────────┘
                                │ reads/writes through your Google Sheet (Apps Script)
   Telegram ◄──►  🤖 HQ AI  (desktop :8787)  ◄── laptop AI first, desktop AI backup
                                │
                                ▼
                    ⚙ n8n — briefs 9/2/8/11, to-do reminders, + any "HQ Tool" you add
```

- **HQ:** your existing app. Data flow stays the same, through the Sheet. It gets a new 🤖 AI home tab.
- **AI:** knows all HQ data: projects, to-dos, Print Cost jobs, invoices and payments, prints and apps. It can add to-dos and reminders, mark them done, and run n8n tools.
- **n8n:** sends briefs and reminders, and does any automation you add.

## Grow it (no coding)
| Want to… | Do this |
|---|---|
| Add an app | HQ → ⚙ Settings → Apps → + Add app. Fill in **"For the AI: what this app does"**. If the app has its own Apps Script, paste its `/exec` link in **data URL** and the AI reads its data too. |
| Add an n8n workflow the AI can use | In n8n, duplicate **HQ Tool · TEMPLATE**. Rename it "HQ Tool · …", write in the yellow note when to use it, tag it `hq` and turn it on. The AI picks it up within 2 minutes. Check with `/tools`. |
| Set a reminder | Any to-do with **Remind me at** (in PM, the AI chat or Telegram) is sent to Telegram on time. |

## Setup (once) - double-click, answer the questions
Everything talks over **Tailscale** (free, no domain needed). Use the **same Tailscale account** on the laptop, desktop and phone.

1. **Laptop:** double-click `SETUP-LAPTOP.bat`. It installs/starts Docker and Tailscale, downloads the AI and shows the laptop's address (`100.x.y.z`). The address is also saved in `LAPTOP-ADDRESS.txt`.
2. **Make the desktop package (on the laptop):** double-click `MAKE-DESKTOP-PACKAGE.bat`. It makes `Mayafx-HQ-Desktop-Setup.zip`, which includes the private `shared/` folder and never your `.env`.
3. **Desktop:** copy the zip over (USB or Google Drive), unzip it and double-click `hq-ai\SETUP-DESKTOP.bat`. It asks for:
   - the Sheet `/exec` link and KEY (the same ones as in HQ Settings)
   - the laptop address from step 1 (leave it empty to use only the desktop)
   - the Telegram bot token (in Telegram: @BotFather -> `/newbot`); leave it empty to skip
   - your chat id: message the bot and it replies with the id
   - the n8n API key: n8n opens in the browser; create an account, then Settings -> n8n API -> create a key. Also turn on Briefs, To-do Reminders and Send Telegram.
   At the end it shows your **HQ AI link** (`https://<desktop>.<tailnet>.ts.net`) and saves it in `MY-HQ-LINKS.txt`.
4. **Phone:** install Tailscale from the Play Store and sign in.
5. **Connect HQ:** in HQ, go to Settings -> HQ AI, paste the HQ AI link and tap **Save & test**.

You can run either setup again at any time: it keeps your answers. After you edit `.env` by hand, run `desktop\restart.bat`.
If the setup asks you to turn on HTTPS for Tailscale, open the link it shows and click **Enable**.
Check it's working: http://localhost:8787/api/health (on the desktop)

## Telegram / chat commands
```
/today                         everything due, late, to collect
/todo call Shankar tomorrow at 10am
/remind in 2h send invoice to bar
/done painting guitar          (loose words are fine)
/tools                         n8n workflows the AI can run
```
You can also just talk normally, for example "who owes me money?" or "remind me Monday 9am to order PLA".

## Good to know
- The commands work even when both AI machines are off. Only free chat needs the AI.
- Your Apps Script still emails hourly reminders and 9/2/8 summaries. To get only Telegram, set `DIGEST_HOURS = []` in Code.gs.
- Keep `.env` private. It has your keys.
- The HQ link must be https. Tailscale gives you one for free (`tailscale serve`). The old Cloudflare tunnel option is still in `desktop/docker-compose.yml` (profile `tunnel`) if you buy a domain later.
