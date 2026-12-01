"""
Mayafx Printer Bridge
Runs on your studio PC and sends your printers' live status + print history to HQ.

  - Bambu A1 / A1 mini : Bambu cloud (login once from this PC, then live MQTT)
  - Creality SPARKX i7 : local Wi-Fi (WebSocket on port 9999, no login)

Everything goes to your HQ Google Sheet, so HQ on PC and phone both see it.
Config lives in bridge_config.json next to this file.
"""
import json, os, ssl, sys, threading, time, uuid
from datetime import datetime, timezone

import requests

try:
    import paho.mqtt.client as mqtt
except ImportError:
    mqtt = None
try:
    import websocket  # websocket-client
except ImportError:
    websocket = None

HERE = os.path.dirname(os.path.abspath(__file__))
CFG_PATH = os.path.join(HERE, "bridge_config.json")
DEFAULT_CFG = {
    "hq_url": "",            # your Apps Script /exec link (same one HQ uses)
    "hq_key": "",            # your HQ key
    "bambu": {"email": "", "token": "", "uid": "", "region": "global"},
    "creality": [{"name": "SPARKX i7", "ip": ""}],
    "live_every_sec": 30,
    "history_every_min": 15,
}

BAMBU_API = {"global": "https://api.bambulab.com", "china": "https://api.bambulab.cn"}
BAMBU_MQTT = {"global": "us.mqtt.bambulab.com", "china": "cn.mqtt.bambulab.com"}
BAMBU_HEADERS = {"User-Agent": "bambu_network_agent/01.09.05.01", "X-BBL-Client-Name": "OrcaSlicer",
                 "X-BBL-Client-Type": "slicer", "X-BBL-Client-Version": "01.09.05.01",
                 "Content-Type": "application/json"}
BAMBU_TASK_STATUS = {1: "Printing", 2: "Done", 3: "Failed", 4: "Cancelled", 5: "Done"}


def log(*a):
    print(datetime.now().strftime("%H:%M:%S"), *a, flush=True)


def now_iso():
    return datetime.now(timezone.utc).isoformat()


# ------------------------------------------------------------------ config
def load_cfg():
    if not os.path.exists(CFG_PATH):
        save_cfg(DEFAULT_CFG)
    with open(CFG_PATH, encoding="utf-8") as f:
        c = json.load(f)
    for k, v in DEFAULT_CFG.items():
        c.setdefault(k, v)
    return c


def save_cfg(c):
    with open(CFG_PATH, "w", encoding="utf-8") as f:
        json.dump(c, f, indent=2)


# ------------------------------------------------------------------ HQ (Apps Script)
def hq(cfg, payload):
    body = dict(payload, key=cfg["hq_key"])
    r = requests.post(cfg["hq_url"], data=json.dumps(body), timeout=60,
                      headers={"Content-Type": "text/plain;charset=utf-8"})
    try:
        js = r.json()
    except ValueError:
        raise RuntimeError("HQ replied with non-JSON (check hq_url)")
    if js.get("ok") is False:
        raise RuntimeError(js.get("error") or js.get("msg") or "HQ error")
    return js


# ------------------------------------------------------------------ Bambu cloud
class Bambu:
    def __init__(self, cfg):
        self.cfg = cfg
        b = cfg["bambu"]
        self.api = BAMBU_API.get(b.get("region", "global"), BAMBU_API["global"])
        self.host = BAMBU_MQTT.get(b.get("region", "global"), BAMBU_MQTT["global"])
        self.devices = []          # [{serial, name, model, online}]
        self.state = {}            # serial -> merged print dict
        self.client = None
        self.error = ""

    # ---- HTTP
    def req(self, method, path, body=None, auth=True):
        h = dict(BAMBU_HEADERS)
        if auth:
            h["Authorization"] = "Bearer " + self.cfg["bambu"]["token"]
        url = path if path.startswith("http") else self.api + path
        r = requests.request(method, url, headers=h, json=body, timeout=30)
        try:
            js = r.json()
        except ValueError:
            js = {}
        return r.status_code, js

    def login_interactive(self):
        b = self.cfg["bambu"]
        print("\n--- Bambu Lab login (one time) ---")
        email = input(f"Bambu email [{b.get('email','')}]: ").strip() or b.get("email", "")
        import getpass
        pw = getpass.getpass("Bambu password (hidden): ")
        st, js = self.req("post", "/v1/user-service/user/login", {"account": email, "password": pw, "apiError": ""}, auth=False)
        token = js.get("accessToken")
        if not token and js.get("loginType") == "verifyCode":
            self.req("post", "/v1/user-service/user/sendemail/code", {"email": email, "type": "codeLogin"}, auth=False)
            code = input("Bambu emailed you a 6-digit code. Enter it: ").strip()
            st, js = self.req("post", "/v1/user-service/user/login", {"account": email, "code": code}, auth=False)
            token = js.get("accessToken")
        elif not token and js.get("loginType") == "tfa":
            code = input("Enter your 2-factor code: ").strip()
            r = requests.post("https://bambulab.com/api/sign-in/tfa", json={"tfaKey": js.get("tfaKey"), "tfaCode": code},
                              headers=BAMBU_HEADERS, timeout=30)
            token = r.cookies.get("token") or (r.json() if r.content else {}).get("accessToken")
        if not token:
            raise RuntimeError(f"Bambu login failed (HTTP {st}): {js.get('message') or js.get('error') or js}")
        b.update(email=email, token=token, uid="")
        save_cfg(self.cfg)
        log("Bambu login OK ✔ (token saved, lasts ~3 months)")

    def ensure_login(self):
        b = self.cfg["bambu"]
        if not b.get("token"):
            self.login_interactive()
        st, js = self.req("get", "/v1/user-service/my/profile")
        if st == 401:
            log("Bambu token expired, logging in again")
            b["token"] = ""
            self.login_interactive()
            st, js = self.req("get", "/v1/user-service/my/profile")
        if st != 200:
            raise RuntimeError(f"Bambu profile failed (HTTP {st})")
        b["uid"] = str(js.get("uid") or js.get("uidStr") or "")
        save_cfg(self.cfg)

    def load_devices(self):
        st, js = self.req("get", "/v1/iot-service/api/user/bind")
        if st != 200:
            raise RuntimeError(f"Bambu device list failed (HTTP {st})")
        self.devices = [{"serial": d["dev_id"], "name": d.get("name") or d.get("dev_product_name"),
                         "model": d.get("dev_product_name") or d.get("dev_model_name", ""), "online": bool(d.get("online"))}
                        for d in js.get("devices", [])]
        log("Bambu printers:", ", ".join(f"{d['name']} ({d['model']})" for d in self.devices) or "none")

    # ---- live MQTT
    def start_mqtt(self):
        if mqtt is None:
            self.error = "paho-mqtt not installed"
            return
        b = self.cfg["bambu"]
        try:
            c = mqtt.Client(mqtt.CallbackAPIVersion.VERSION1, client_id="mayafx-" + uuid.uuid4().hex[:8])
        except AttributeError:
            c = mqtt.Client(client_id="mayafx-" + uuid.uuid4().hex[:8])
        c.username_pw_set("u_" + b["uid"], b["token"])
        c.tls_set(cert_reqs=ssl.CERT_REQUIRED)
        c.on_connect = self._on_connect
        c.on_message = self._on_message
        c.on_disconnect = lambda *a: log("Bambu live: disconnected, will retry")
        c.reconnect_delay_set(5, 120)
        c.connect_async(self.host, 8883, keepalive=60)
        c.loop_start()
        self.client = c

    def _on_connect(self, c, userdata, flags, rc, *a):
        if rc != 0:
            self.error = f"Bambu live connect refused (code {rc}) — token may be expired"
            log(self.error)
            return
        self.error = ""
        log("Bambu live: connected ✔")
        for d in self.devices:
            c.subscribe(f"device/{d['serial']}/report")
        self.pushall()

    def pushall(self):
        if not self.client:
            return
        for d in self.devices:
            self.client.publish(f"device/{d['serial']}/request",
                                json.dumps({"pushing": {"sequence_id": "0", "command": "pushall"}}))

    def _on_message(self, c, userdata, msg):
        try:
            js = json.loads(msg.payload)
        except ValueError:
            return
        p = js.get("print")
        if not isinstance(p, dict):
            return
        serial = msg.topic.split("/")[1]
        self.state.setdefault(serial, {}).update(p)
        self.state[serial]["_seen"] = time.time()

    def live(self):
        out = []
        for d in self.devices:
            p = self.state.get(d["serial"], {})
            fresh = p and time.time() - p.get("_seen", 0) < 600
            gs = str(p.get("gcode_state", "")).upper()
            status = {"RUNNING": "Printing", "PREPARE": "Preparing", "SLICING": "Preparing", "PAUSE": "Paused",
                      "FINISH": "Done", "FAILED": "Failed", "IDLE": "Idle"}.get(gs, "Idle" if fresh else "Offline")
            out.append({
                "id": d["serial"], "name": d["name"], "model": d["model"], "brand": "Bambu",
                "online": bool(fresh), "status": status,
                "job": p.get("subtask_name") or p.get("gcode_file") or "",
                "progress": num(p.get("mc_percent")), "left_min": num(p.get("mc_remaining_time")),
                "layer": f"{p.get('layer_num','')}/{p.get('total_layer_num','')}" if p.get("total_layer_num") else "",
                "nozzle": num(p.get("nozzle_temper")), "nozzle_target": num(p.get("nozzle_target_temper")),
                "bed": num(p.get("bed_temper")), "bed_target": num(p.get("bed_target_temper")),
                "error": str(p.get("print_error") or "") if p.get("print_error") not in (0, None, "0") else "",
            })
        return out

    # ---- history
    def history(self, pages=2):
        out, after = {}, None
        for _ in range(pages):
            st, js = self.req("get", "/v1/user-service/my/tasks?limit=100" + (f"&after={after}" if after else ""))
            if st != 200:
                raise RuntimeError(f"Bambu history failed (HTTP {st})")
            items = js.get("hits") or js.get("tasks") or []
            for t in items:
                ams = t.get("amsDetailMapping") or []
                ft = next((a.get("filamentType") for a in ams if a.get("filamentType")), "PLA")
                colors = ["#" + str(a.get("sourceColor") or a.get("targetColor"))[:6] for a in ams
                          if a.get("sourceColor") or a.get("targetColor")]
                status = BAMBU_TASK_STATUS.get(t.get("status"), str(t.get("status")))
                out[str(t["id"])] = {"id": str(t["id"]), "title": t.get("title") or t.get("designTitle") or "Untitled",
                                     "printer": t.get("deviceName") or t.get("deviceModel") or "",
                                     "start": t.get("startTime") or "", "end": t.get("endTime") or "",
                                     "seconds": num(t.get("costTime")), "grams": num(t.get("weight")),
                                     "filament": ft, "colors": " ".join(colors), "status": status, "cover": t.get("cover") or ""}
            if len(items) < 100:
                break
            after = items[-1]["id"]
        return list(out.values())


# ------------------------------------------------------------------ Creality (local WebSocket :9999)
CREALITY_STATE = {0: "Idle", 1: "Printing", 2: "Done", 3: "Failed", 4: "Cancelled", 5: "Paused"}


class Creality(threading.Thread):
    def __init__(self, name, ip):
        super().__init__(daemon=True)
        self.name_, self.ip = name, ip
        self.s = {}
        self.history = []
        self.seen = 0

    def run(self):
        if websocket is None:
            return
        while True:
            try:
                ws = websocket.create_connection(f"ws://{self.ip}:9999", timeout=20)
                log(f"{self.name_}: connected ✔ ({self.ip})")
                ws.send(json.dumps({"method": "get", "params": {"reqPrinterPara": 1}}))
                ws.send(json.dumps({"method": "get", "params": {"reqHistory": 1}}))
                last_hb = last_hist = time.time()
                while True:
                    try:
                        raw = ws.recv()
                    except websocket.WebSocketTimeoutException:
                        raw = None
                    if raw:
                        self._on_raw(raw)
                    if time.time() - last_hb > 10:
                        ws.send(json.dumps({"ModeCode": "heart_beat", "msg": now_iso()}))
                        last_hb = time.time()
                    if time.time() - last_hist > 600:
                        ws.send(json.dumps({"method": "get", "params": {"reqHistory": 1}}))
                        last_hist = time.time()
            except Exception as e:
                log(f"{self.name_}: not reachable at {self.ip} ({e.__class__.__name__}), retry in 30 s")
                time.sleep(30)

    def _on_raw(self, raw):
        if raw == "ok":
            return
        try:
            js = json.loads(raw)
        except ValueError:
            return
        if not isinstance(js, dict):
            return
        if isinstance(js.get("historyList"), list):
            self.history = js["historyList"]
        self.s.update({k: v for k, v in js.items() if k != "historyList"})
        self.seen = time.time()

    def live(self):
        s, fresh = self.s, time.time() - self.seen < 120
        st = CREALITY_STATE.get(int(num(s.get("state"))), "Idle") if fresh else "Offline"
        if fresh and st == "Idle" and num(s.get("printProgress")) > 0 and num(s.get("printLeftTime")) > 0:
            st = "Printing"
        return {"id": "creality-" + self.ip, "name": self.name_, "model": s.get("model") or "SPARKX i7",
                "brand": "Creality", "online": fresh, "status": st,
                "job": os.path.basename(str(s.get("printFileName") or "")).replace(".gcode", ""),
                "progress": num(s.get("printProgress")), "left_min": round(num(s.get("printLeftTime")) / 60),
                "layer": f"{s.get('layer','')}/{s.get('TotalLayer','')}" if s.get("TotalLayer") else "",
                "nozzle": num(s.get("nozzleTemp")), "nozzle_target": num(s.get("targetNozzleTemp")),
                "bed": num(s.get("bedTemp0")), "bed_target": num(s.get("targetBedTemp0")),
                "error": ""}

    def history_records(self):
        out = []
        for h in self.history:
            fn = os.path.basename(str(h.get("filename") or h.get("fileName") or "print"))
            start = num(h.get("starttime") or h.get("startTime"))
            secs = num(h.get("usagetime") or h.get("usageTime"))
            mat = num(h.get("usagematerial") or h.get("usageMaterial"))
            grams = mat * 0.002982 if mat > 2000 else mat     # mm of 1.75 PLA → g, else already g
            ok = h.get("printfinish", h.get("printFinish"))
            status = "Done" if ok in (1, True, "1") else "Failed" if ok in (0, False, "0") else "Done"
            iso = datetime.fromtimestamp(start, timezone.utc).isoformat() if start else ""
            end = datetime.fromtimestamp(start + secs, timezone.utc).isoformat() if start and secs else ""
            out.append({"id": f"cx-{h.get('id') or int(start)}", "title": fn.rsplit(".", 1)[0].replace(".gcode", ""),
                        "printer": self.name_, "start": iso, "end": end, "seconds": secs, "grams": round(grams, 1),
                        "filament": "PLA", "colors": "", "status": status, "cover": ""})
        return out


def num(x):
    try:
        return float(x)
    except (TypeError, ValueError):
        return 0


# ------------------------------------------------------------------ main loop
def main():
    cfg = load_cfg()
    if not cfg["hq_url"] or not cfg["hq_key"]:
        print("\nFirst-time setup. Copy these from HQ → ⚙ Settings (the Sheet link and key).")
        cfg["hq_url"] = input("HQ Apps Script link (…/exec): ").strip()
        cfg["hq_key"] = input("HQ key: ").strip()
        save_cfg(cfg)
    for p in cfg["creality"]:
        if not p.get("ip"):
            p["ip"] = input(f"{p['name']} IP address (printer screen → Settings → Network), or Enter to skip: ").strip()
    save_cfg(cfg)

    try:
        hq(cfg, {"action": "pushLive", "printers": [], "bridge": {"started": now_iso()}})
        log("HQ Sheet reachable ✔")
    except Exception as e:
        log("Cannot reach HQ:", e)
        input("Fix hq_url / hq_key in bridge_config.json, then press Enter to exit.")
        return

    bambu = None
    if cfg["bambu"].get("email") is not None:
        try:
            bambu = Bambu(cfg)
            bambu.ensure_login()
            bambu.load_devices()
            bambu.start_mqtt()
        except Exception as e:
            log("Bambu:", e)
            if bambu:
                bambu.error = str(e)

    cx = [Creality(p["name"], p["ip"]) for p in cfg["creality"] if p.get("ip")]
    for t in cx:
        t.start()

    last_hist = 0
    last_pushall = time.time()
    log("Bridge running. Keep this window open (minimise it). Ctrl+C to stop.")
    while True:
        time.sleep(5)
        printers = (bambu.live() if bambu else []) + [t.live() for t in cx]
        busy = any(p["status"] in ("Printing", "Preparing", "Paused") for p in printers)
        if bambu and time.time() - last_pushall > 300:
            bambu.pushall(); last_pushall = time.time()
        errors = [bambu.error] if bambu and bambu.error else []
        try:
            hq(cfg, {"action": "pushLive", "printers": printers,
                     "bridge": {"at": now_iso(), "errors": errors, "every": cfg["live_every_sec"] if busy else 120}})
        except Exception as e:
            log("HQ push failed:", e)
        if time.time() - last_hist > cfg["history_every_min"] * 60:
            recs = []
            if bambu and not bambu.error:
                try:
                    recs += bambu.history(2 if last_hist else 10)
                except Exception as e:
                    log("Bambu history:", e)
            for t in cx:
                recs += t.history_records()
            if recs:
                try:
                    r = hq(cfg, {"action": "bulkPrints", "records": recs})
                    log(f"History synced ✔ {len(recs)} checked, {r.get('count')} saved in Sheet")
                except Exception as e:
                    log("History push failed:", e)
            last_hist = time.time()
        time.sleep(max(0, (cfg["live_every_sec"] if busy else 120) - 5))


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        print("\nStopped.")
