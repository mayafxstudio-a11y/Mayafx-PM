// Mayafx HQ (desktop) — the logic inside the two n8n workflows. No AI: plain rules on your Sheet data.
// build-workflows.js pastes this file into each workflow's Code node, so edit it here and rebuild.
// Shared helpers below; the "BRIEF" and "REMINDERS" entry points are at the bottom.

const pad = n => String(n).padStart(2, "0");
const ymd = d => d.getFullYear() + "-" + pad(d.getMonth() + 1) + "-" + pad(d.getDate());
const hm = d => pad(d.getHours()) + ":" + pad(d.getMinutes());
const addDays = (s, n) => { const d = new Date(s + "T12:00:00"); d.setDate(d.getDate() + n); return ymd(d); };
const num = v => { const n = parseFloat(String(v ?? "").replace(/[,₹\s]/g, "")); return isNaN(n) ? 0 : n; };
const money = v => "₹" + Math.round(v || 0).toLocaleString("en-IN");
const truthy = x => x === true || String(x).toUpperCase() === "TRUE";
const live = a => (a || []).filter(x => x && !truthy(x.deleted));
const plural = (n, w) => n + " " + w + (n === 1 ? "" : "s");
const MON = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
const DAY = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];

function dayWord(s, today) {
  s = String(s || "").slice(0, 10); if (!s) return "";
  if (s === today) return "today"; if (s === addDays(today, 1)) return "tomorrow"; if (s === addDays(today, -1)) return "yesterday";
  const d = new Date(s + "T12:00:00"); if (isNaN(d)) return s;
  if (s > today && s <= addDays(today, 6)) return DAY[d.getDay()];
  return d.getDate() + " " + MON[d.getMonth()] + (d.getFullYear() !== new Date().getFullYear() ? " " + d.getFullYear() : "");
}

async function sheet(ctx, action, extra) {
  const url = ctx.env.HQ_SHEET_URL, key = ctx.env.HQ_KEY;
  if (!url || !key) throw new Error("HQ_SHEET_URL / HQ_KEY are empty in the .env file. Run SETUP.bat again.");
  const raw = await ctx.helpers.httpRequest({
    method: "POST", url, body: JSON.stringify(Object.assign({}, extra || {}, { action, key })),
    headers: { "Content-Type": "text/plain;charset=utf-8" }, json: false, timeout: 120000,
  });
  const d = typeof raw === "string" ? JSON.parse(raw) : raw;
  if (d && d.ok === false) throw new Error("Sheet said: " + (d.error || "error"));
  return d;
}

const quoteTotal = q => (q.items && q.items.length) ? Math.max(0, q.items.reduce((a, i) => a + num(i.qty) * num(i.rate), 0) - num(q.discount)) : num(q.total);
const paidFor = q => (q.payments || []).reduce((a, p) => a + num(p.amount), 0);

// Everything going on, worked out from the Sheet (same rules as the HQ AI tab)
function facts(all, hq, now) {
  const today = ymd(now), stamp = today + "T" + hm(now);
  const projects = live(all.projects), tasks = live(all.tasks);
  const pname = Object.fromEntries(projects.map(p => [p.id, p.name]));
  const due = x => String(x.dueDate || "").slice(0, 10);
  const open = tasks.filter(x => x.status !== "Done");
  const overdue = open.filter(x => due(x) && due(x) < today);
  const dueToday = open.filter(x => due(x) === today);
  const doing = open.filter(x => x.status === "Doing" && !overdue.includes(x) && !dueToday.includes(x));
  const upcoming = open.filter(x => x.remindAt && String(x.remindAt) > stamp).sort((a, b) => String(a.remindAt).localeCompare(String(b.remindAt)));
  const doneToday = tasks.filter(x => x.status === "Done" && String(x.doneAt || "").startsWith(today));
  const active = projects.filter(p => p.status !== "Done");
  const jobs = ((all.calc || {}).jobs) || [];
  const toPrint = jobs.filter(j => (j.jobStatus || "Not started") !== "Done");
  const toCollect = jobs.filter(j => j.jobStatus === "Done" && (j.payment || "Unpaid") !== "Paid");
  const quotes = (hq.quotes || []).filter(q => !q.deleted);
  const invoices = quotes.filter(q => q.type === "invoice").map(q => ({ q, bal: quoteTotal(q) - paidFor(q), late: !!q.due_date && q.due_date < today }))
    .filter(x => x.bal > 0.5).sort((a, b) => String(a.q.due_date || "").localeCompare(String(b.q.due_date || "")));
  const pays = quotes.flatMap(q => (q.payments || []).map(p => Object.assign({}, p, { client: q.client })));
  const prints = hq.prints || [];
  return { today, stamp, projects, tasks, pname, open, overdue, dueToday, doing, upcoming, doneToday, active, jobs, toPrint, toCollect, invoices, pays, prints };
}

function taskLine(x, f) {
  const p = f.pname[x.projectId];
  return "• " + (x.priority === "High" ? "🔥 " : "") + x.title + (p ? " · " + p : "") + (x.dueDate ? " · due " + dayWord(x.dueDate, f.today) : "");
}
function sec(title, rows, max) {
  if (!rows.length) return "";
  max = max || 6;
  return title + "\n" + rows.slice(0, max).join("\n") + (rows.length > max ? "\n…and " + (rows.length - max) + " more" : "");
}
function nextStep(f) {
  const hi = a => a.find(x => x.priority === "High");
  const t = hi(f.overdue) || hi(f.dueToday) || f.overdue[0] || f.dueToday[0] || hi(f.doing) || f.doing[0];
  if (t) return "👉 First: " + t.title + (f.pname[t.projectId] ? " (" + f.pname[t.projectId] + ")" : "");
  const inv = f.invoices.find(x => x.late) || f.invoices[0];
  if (inv) return "👉 Chase " + money(inv.bal) + " from " + (inv.q.client || "a client") + " (" + inv.q.number + ")";
  if (f.toCollect[0]) return "👉 Collect " + money(num(f.toCollect[0].sellingPrice)) + " for print job #" + f.toCollect[0].srNo + " (" + (f.toCollect[0].client || "client") + ")";
  if (f.toPrint[0]) return "👉 Start the next print: #" + f.toPrint[0].srNo + " " + (f.toPrint[0].project || "");
  return "👉 Nothing urgent. Client work first, then one small shipped thing.";
}

// slot: "morning" (plan the day), "afternoon" (check-in), "evening" (wrap up + tomorrow)
function briefText(f, slot, now) {
  const head = { morning: "☀️ Good morning — today's plan", afternoon: "🕑 Afternoon check-in", evening: "🌙 Evening wrap-up" }[slot] || "📋 HQ brief";
  const out = [head + " · " + DAY[now.getDay()] + " " + now.getDate() + " " + MON[now.getMonth()]];
  const collect = f.invoices.reduce((a, x) => a + x.bal, 0) + f.toCollect.reduce((a, j) => a + num(j.sellingPrice), 0);
  if (slot === "evening") {
    out.push(f.doneToday.length ? sec("✅ Done today (" + f.doneToday.length + ")", f.doneToday.map(x => "• " + x.title), 8) : "Nothing marked done today.");
    const tom = addDays(f.today, 1), tomorrow = f.open.filter(x => String(x.dueDate || "").slice(0, 10) === tom);
    out.push(sec("📅 Due tomorrow", tomorrow.map(x => taskLine(x, f))));
    out.push(sec("🔴 Still overdue (" + f.overdue.length + ")", f.overdue.map(x => taskLine(x, f)), 4));
    const nextAm = f.upcoming.filter(x => String(x.remindAt).slice(0, 10) === tom);
    out.push(sec("⏰ Tomorrow's reminders", nextAm.map(x => "• " + String(x.remindAt).slice(11, 16) + " " + x.title)));
    const got = f.pays.filter(p => String(p.date || "").slice(0, 10) === f.today).reduce((a, p) => a + num(p.amount), 0);
    if (got) out.push("💰 Received today: " + money(got));
    const first = f.overdue.find(x => x.priority === "High") || tomorrow.find(x => x.priority === "High") || f.overdue[0] || tomorrow[0] || f.doing[0];
    out.push(first ? "👉 Tomorrow, start with: " + first.title : "👉 Tomorrow is open. Client work first.");
  } else {
    out.push(sec("🔴 Overdue (" + f.overdue.length + ")", f.overdue.map(x => taskLine(x, f)), 5));
    out.push(sec("📅 Due today (" + f.dueToday.length + ")", f.dueToday.map(x => taskLine(x, f))));
    out.push(sec("🛠 In progress", f.doing.map(x => taskLine(x, f)), 4));
    const todayRem = f.upcoming.filter(x => String(x.remindAt).slice(0, 10) === f.today);
    out.push(sec("⏰ Reminders later today", todayRem.map(x => "• " + String(x.remindAt).slice(11, 16) + " " + x.title)));
    out.push(sec("🖨 Print queue (" + f.toPrint.length + ")", f.toPrint.map(j => "• #" + j.srNo + " " + (j.project || "") + " · " + (j.client || "") + " · " + (j.jobStatus || "Not started")), 4));
    if (collect > 0.5) {
      out.push(sec("💰 To collect: " + money(collect), f.invoices.map(x => "• " + (x.q.client || "?") + " " + money(x.bal) + " · " + x.q.number + (x.late ? " · OVERDUE" : ""))
        .concat(f.toCollect.map(j => "• " + (j.client || "?") + " " + money(num(j.sellingPrice)) + " · print #" + j.srNo)), 5));
    }
    if (slot === "afternoon" && f.doneToday.length) out.push("✅ Done so far: " + f.doneToday.map(x => x.title).join(", "));
    if (!f.overdue.length && !f.dueToday.length && !f.doing.length) out.push("Nothing due today. 🎉");
    out.push(nextStep(f));
  }
  return out.filter(Boolean).join("\n\n");
}

function slotFor(now) { const h = now.getHours(); return h < 12 ? "morning" : h < 17 ? "afternoon" : "evening"; }

// ---------------------------------------------------------------- entry points (called from the Code nodes)
async function runBrief(ctx) {
  const now = new Date();
  const [all, hq] = await Promise.all([sheet(ctx, "getAll"), sheet(ctx, "getHQ")]);
  return [{ json: { text: briefText(facts(all, hq, now), slotFor(now), now) } }];
}

async function runReminders(ctx) {
  const now = new Date(), stamp = ymd(now) + "T" + hm(now), today = ymd(now);
  const all = await sheet(ctx, "getAll");
  const projects = Object.fromEntries(live(all.projects).map(p => [p.id, p.name]));
  const due = live(all.tasks).filter(t => t.status !== "Done" && t.remindAt && String(t.remindAt).slice(0, 16) <= stamp && !truthy(t.reminded));
  const out = [];
  for (const t of due) {
    // mark it first so it is never sent twice (the Sheet's hourly email then skips it too)
    await sheet(ctx, "upsertTask", { record: Object.assign({}, t, { reminded: true, updatedAt: now.toISOString() }) });
    const late = String(t.remindAt).slice(0, 10) < today;
    out.push({ json: { text: "⏰ Reminder: " + t.title + (projects[t.projectId] ? "\n📁 " + projects[t.projectId] : "")
      + (t.dueDate ? "\n📅 due " + dayWord(t.dueDate, today) : "") + (t.notes && t.notes !== "Added by HQ AI" ? "\n📝 " + t.notes : "")
      + (late ? "\n(this was set for " + dayWord(t.remindAt, today) + " " + String(t.remindAt).slice(11, 16) + ")" : "") } });
  }
  return out;
}

if (typeof module !== "undefined") module.exports = { facts, briefText, slotFor, runBrief, runReminders, dayWord };
