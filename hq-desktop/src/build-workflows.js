// Builds workflows/*.json from hq-logic.js.  Run:  node src/build-workflows.js
const fs = require("fs"), path = require("path");
const root = path.join(__dirname, "..");
const logic = fs.readFileSync(path.join(__dirname, "hq-logic.js"), "utf8").replace(/\r\n/g, "\n").replace(/\nif \(typeof module[^\n]*\n?/, "\n");

const id = (n) => "6d1a0b2c-0000-4000-8000-" + String(n).padStart(12, "0");
const note = (n, text) => ({ id: id(n), name: "About", type: "n8n-nodes-base.stickyNote", typeVersion: 1, position: [-60, 60],
  parameters: { content: text, width: 420, height: 220 } });
const code = (n, name, call, x) => ({ id: id(n), name, type: "n8n-nodes-base.code", typeVersion: 2, position: [x, 340],
  parameters: { jsCode: logic + "\n\n// ---- run\nreturn await " + call + "({ helpers: this.helpers, env: $env });\n" } });
const telegram = (n, x) => ({ id: id(n), name: "Send to Telegram", type: "n8n-nodes-base.httpRequest", typeVersion: 4.2, position: [x, 340],
  parameters: { method: "POST", url: "=https://api.telegram.org/bot{{ $env.TELEGRAM_BOT_TOKEN }}/sendMessage",
    sendBody: true, specifyBody: "json", jsonBody: "={{ JSON.stringify({ chat_id: $env.TELEGRAM_CHAT_ID, text: $json.text, disable_web_page_preview: true }) }}",
    options: { timeout: 60000 } } });
const link = (a, b) => ({ [a]: { main: [[{ node: b, type: "main", index: 0 }]] } });
const wf = (name, nodes, connections) => ({ name, nodes, connections, active: true, settings: { executionOrder: "v1", timezone: "Asia/Kolkata" }, tags: [], pinData: {} });

const brief = wf("HQ · Briefs (9 AM · 2 PM · 8 PM)", [
  note(1, "## HQ Briefs (no AI)\nAt 9 AM, 2 PM and 8 PM it reads your Google Sheet and sends a plan / check-in / wrap-up to Telegram: overdue, due today, print queue, money to collect and what to do first.\n\nChange the times in **Schedule**. The rules are in **Make the brief**."),
  { id: id(2), name: "Schedule", type: "n8n-nodes-base.scheduleTrigger", typeVersion: 1.2, position: [0, 340],
    parameters: { rule: { interval: ["0 9 * * *", "0 14 * * *", "0 20 * * *"].map(e => ({ field: "cronExpression", expression: e })) } } },
  code(3, "Make the brief", "runBrief", 240),
  telegram(4, 480),
], Object.assign(link("Schedule", "Make the brief"), link("Make the brief", "Send to Telegram")));

const rem = wf("HQ · To-do Reminders (every 5 min)", [
  note(11, "## To-do reminders (no AI)\nEvery 5 minutes: any to-do whose **Remind me at** time has come is sent to Telegram once and marked reminded in your Sheet (so the hourly email skips it).\n\nSet reminders in PM, or in the HQ 🤖 AI tab: “remind me tomorrow 10am to …”."),
  { id: id(12), name: "Every 5 min", type: "n8n-nodes-base.scheduleTrigger", typeVersion: 1.2, position: [0, 340],
    parameters: { rule: { interval: [{ field: "minutes", minutesInterval: 5 }] } } },
  code(13, "Find due reminders", "runReminders", 240),
  telegram(14, 480),
], Object.assign(link("Every 5 min", "Find due reminders"), link("Find due reminders", "Send to Telegram")));
brief.id = "hqBriefsNoAi01"; rem.id = "hqRemindNoAi01";

const out = path.join(root, "workflows");
fs.mkdirSync(out, { recursive: true });
fs.writeFileSync(path.join(out, "01-HQ-Briefs.json"), JSON.stringify(brief, null, 2));
fs.writeFileSync(path.join(out, "02-HQ-Reminders.json"), JSON.stringify(rem, null, 2));
console.log("Built", fs.readdirSync(out).join(", "));
