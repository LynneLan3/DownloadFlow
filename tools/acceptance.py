#!/usr/bin/env python3
"""DownloadFlow end-to-end acceptance run on a real Chrome in native macOS fullscreen.

Drives real mouse input (via tools/axdrive, requires Accessibility permission) and
Chrome DevTools Protocol (via tools/cdp) against the local upload acceptance page.

Outputs under artifacts/acceptance/:
  events.jsonl            DownloadFlow event log
  report.json             machine readable checks + evidence
  screenshots/*.png       full-screen captures for each stage
  downloadflow-acceptance.mov   screen recording of the full run
  recycled_downloads/     fixture files moved out of ~/Downloads before/after the run
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import time
import urllib.parse
import urllib.request
import zipfile
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ART = ROOT / "artifacts" / "acceptance"
SHOTS = ART / "screenshots"
EVENTS = ART / "events.jsonl"
RECYCLED = ART / "recycled_downloads"
FIXTURES = ROOT / "fixtures"
AXDRIVE = str(ROOT / "tools" / "axdrive")
CDP = str(ROOT / "tools" / "cdp")
SERVER = "http://127.0.0.1:8765"
CHROME_PROFILE = ROOT / ".chrome-profile"
LAUNCHER_ENV = ROOT / "artifacts" / "launcher.env"
BATCH = "accept"
PANEL_W = 380
PANEL_H_OFFSET = 14

ZIP_FILE_ORDER = ["q4_summary.csv", "region_breakdown.csv", "methodology.pdf",
                  "sales_by_region.png", "README.txt"]

FIXTURE_NAMES = ["analytics-q4.zip", "invoice.pdf", "metrics.csv", "snapshot.png"]


# --------------------------------------------------------------------------- helpers

def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def run(cmd, check=True, timeout=60, capture=True):
    p = subprocess.run(cmd, stdout=subprocess.PIPE if capture else None,
                       stderr=subprocess.PIPE if capture else None,
                       text=True, timeout=timeout)
    if check and p.returncode != 0:
        raise RuntimeError(f"command failed ({p.returncode}): {' '.join(cmd)}\nstdout: {p.stdout}\nstderr: {p.stderr}")
    return p


def shell(cmd, check=False, timeout=30):
    return subprocess.run(cmd, shell=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
                          timeout=timeout, check=check)


def wait_until(fn, timeout=20.0, interval=0.2, desc=""):
    deadline = time.time() + timeout
    last = None
    while time.time() < deadline:
        try:
            last = fn()
            if last:
                return last
        except Exception as exc:  # noqa: BLE001
            last = exc
        time.sleep(interval)
    raise TimeoutError(f"timed out waiting for {desc}; last={last!r}")


def http_get_json(url, timeout=5):
    with urllib.request.urlopen(url, timeout=timeout) as r:
        return json.loads(r.read().decode("utf-8"))


# --------------------------------------------------------------------------- references

def build_references():
    refs = {}
    for name in FIXTURE_NAMES:
        refs[name] = {"sha256": sha256_file(FIXTURES / name), "size": (FIXTURES / name).stat().st_size}
    with zipfile.ZipFile(FIXTURES / "analytics-q4.zip") as z:
        for info in z.infolist():
            if info.is_dir():
                continue
            data = z.read(info)
            refs[Path(info.filename).name] = {"sha256": sha256_bytes(data), "size": len(data),
                                              "zip_path": info.filename}
    return refs


# --------------------------------------------------------------------------- driver

class Acceptance:
    def __init__(self, video_seconds: int | None, drag_mode: str):
        self.refs = build_references()
        self.events: list[dict] = []
        self.event_cursor = 0
        self.checks: list[dict] = []
        self.stages: list[dict] = []
        self.chrome_pid: int | None = None
        self.df_pid: int | None = None
        self.recorder: subprocess.Popen | None = None
        self.video_seconds = video_seconds
        self.drag_mode = drag_mode
        self.items: list[dict] = []  # newest first, mirrors DownloadFlow panel sections
        self.uploaded_before: set[str] = set()
        self.origin_front: tuple[str, int] | None = None

    # ---- logging / checks

    def section(self, name):
        print(f"\n=== {name} ===", flush=True)

    def check(self, cid, title, passed, evidence):
        self.checks.append({"id": cid, "title": title, "passed": bool(passed), "evidence": evidence})
        print(f"[{'PASS' if passed else 'FAIL'}] {cid} {title} :: {json.dumps(evidence, ensure_ascii=False)[:240]}", flush=True)

    # ---- events

    def refresh_events(self):
        if not EVENTS.exists():
            return
        with open(EVENTS, "r", encoding="utf-8") as f:
            lines = f.read().splitlines()
        parsed = []
        for line in lines:
            try:
                parsed.append(json.loads(line))
            except Exception:  # noqa: BLE001
                pass
        self.events = parsed

    def wait_event(self, name, pred=None, timeout=15.0, start=None):
        start = self.event_cursor if start is None else start

        def probe():
            self.refresh_events()
            for i in range(start, len(self.events)):
                ev = self.events[i]
                if ev.get("event") == name and (pred is None or pred(ev)):
                    return i, ev
            return None

        idx, ev = wait_until(probe, timeout=timeout, interval=0.15, desc=f"event {name}")
        self.event_cursor = max(self.event_cursor, idx + 1)
        return ev

    def events_since(self, start):
        self.refresh_events()
        return self.events[start:]

    # ---- tools

    def ax(self, *args, timeout=30):
        p = run([AXDRIVE, *[str(a) for a in args]], check=False, timeout=timeout)
        return p.stdout.strip()

    def cdp(self, *args, timeout=40):
        p = run([CDP, *[str(a) for a in args]], check=True, timeout=timeout)
        return p.stdout.strip()

    def cdp_eval(self, js, match=None):
        args = ["eval", js]
        if match:
            args += ["--match", match]
        out = self.cdp(*args)
        try:
            return json.loads(out)
        except Exception:  # noqa: BLE001
            return out

    def frontmost(self):
        out = self.ax("frontmost")
        m = re.match(r"^(.*) pid=(\d+)$", out)
        if not m:
            return ("?", -1)
        return (m.group(1), int(m.group(2)))

    def windows(self):
        out = self.ax("windows")
        result = []
        for line in out.splitlines():
            parts = line.split("\t")
            if len(parts) < 5:
                continue
            owner, number, layer, alpha, bounds = parts[0], parts[1], parts[2], parts[3], parts[4]
            title = parts[5] if len(parts) > 5 else ""
            try:
                x, y, w, h = [int(float(v)) for v in bounds.split(",")]
            except Exception:  # noqa: BLE001
                continue
            result.append({
                "owner": owner, "number": int(number), "layer": int(layer.split("=")[1]),
                "alpha": float(alpha.split("=")[1]), "x": x, "y": y, "w": w, "h": h, "title": title,
            })
        return result

    def panel_windows(self):
        # Ignore the tiny menu-bar status item window; the floating panel is ~380pt wide.
        return [w for w in self.windows() if w["owner"] == "DownloadFlow" and w["w"] >= 300]

    def shot(self, name):
        path = SHOTS / f"{name}.png"
        run(["screencapture", "-x", str(path)])
        run(["sips", "-Z", "1440", str(path), "--out", str(path)], check=False)
        return str(path.relative_to(ROOT))

    def page_state(self, match="upload-target"):
        js = ("JSON.stringify({batch:window.__batch,href:location.href,uploaded:window.__uploaded,"
              "errors:window.__uploadErrors,status:document.getElementById('status-text').textContent,"
              "screenX:window.screenX,screenY:window.screenY,iw:innerWidth,ih:innerHeight,"
              "visible:document.visibilityState})")
        return self.cdp_eval(js, match=match)

    def server_state(self):
        st = http_get_json(f"{SERVER}/api/state?batch={BATCH}")
        return st

    def window_state(self):
        return json.loads(self.cdp("window-state"))

    def tabs(self):
        out = self.cdp("tabs")
        tabs = []
        for line in out.splitlines():
            parts = line.split("\t")
            if len(parts) >= 2:
                tabs.append({"id": parts[0], "url": parts[1], "title": parts[2] if len(parts) > 2 else ""})
        return tabs

    # ---- environment lifecycle

    def recycle_fixture_downloads(self):
        """Move only files whose bytes match our synthetic fixtures out of ~/Downloads."""
        dl = Path.home() / "Downloads"
        moved = []
        if not dl.is_dir():
            return moved
        fixture_hashes = {}
        for name in FIXTURE_NAMES:
            fixture_hashes[sha256_file(FIXTURES / name)] = name
        for f in sorted(dl.iterdir()):
            try:
                if not f.is_file() or f.is_symlink():
                    continue
                if f.name.startswith("."):
                    continue
                if f.suffix.lower() in (".crdownload", ".download", ".part"):
                    continue
                if f.stat().st_size > 10 * 1024 * 1024:
                    continue
                h = sha256_file(f)
            except Exception:  # noqa: BLE001
                continue
            if h in fixture_hashes:
                dest = RECYCLED / f.name
                k = 1
                while dest.exists():
                    dest = RECYCLED / f"{f.name}.{k}"
                    k += 1
                shutil.move(str(f), str(dest))
                moved.append(f"{f.name} -> {dest.name}")
        return moved

    def cleanup_processes(self):
        shell('pkill -f "DownloadFlow.app/Contents/MacOS/DownloadFlow" 2>/dev/null')
        shell('pkill -f "DownloadFlow/.chrome-profile" 2>/dev/null')
        time.sleep(0.6)
        for s in CHROME_PROFILE.glob("Singleton*"):
            try:
                s.unlink()
            except Exception:  # noqa: BLE001
                pass

    def launch_chrome(self):
        run(["open", "-n", str(ROOT / "tools" / "launchers" / "TestChrome.app")])
        wait_until(lambda: any("upload-target" in t["url"] for t in self.tabs()), timeout=25,
                   desc="test Chrome tab")
        # The launcher passes extra flags (e.g. --lang=en-US) before --user-data-dir,
        # so match the profile flag anywhere on the Chrome command line.
        pid_out = shell(f'pgrep -f "Google Chrome.*--user-data-dir={ROOT}/.chrome-profile"').stdout.strip()
        if not pid_out:
            pid_out = shell('pgrep -f "Google Chrome.*--user-data-dir=.*DownloadFlow/.chrome-profile"').stdout.strip()
        self.chrome_pid = int(pid_out.splitlines()[0])
        tab = [t for t in self.tabs() if "upload-target" in t["url"]][0]
        self.upload_tab_id = tab["id"]
        # Fresh page in a fresh batch, then native macOS fullscreen via the window server.
        self.cdp("navigate", f"{SERVER}/upload-target.html?batch={BATCH}", "--match", "upload-target")
        self.cdp("set-fullscreen", "true")
        time.sleep(2.8)
        self.ax("activate", self.chrome_pid)
        time.sleep(2.2)
        state = self.window_state()
        if state.get("windowState") != "fullscreen":
            self.cdp("set-fullscreen", "true")
            time.sleep(2.5)
            self.ax("activate", self.chrome_pid)
            time.sleep(1.5)
        self.ensure_chrome_front()
        return self.window_state()

    def launch_downloadflow(self):
        ART.mkdir(parents=True, exist_ok=True)
        LAUNCHER_ENV.write_text(f"DOWNLOADFLOW_LOG={EVENTS}\n", encoding="utf-8")
        run(["open", "-n", str(ROOT / "tools" / "launchers" / "TestDF.app")])
        ev = self.wait_event("watcher_ready", timeout=25)
        self.df_pid = ev.get("pid")
        out = shell('pgrep -f "DownloadFlow.app/Contents/MacOS/DownloadFlow"').stdout.strip()
        if out:
            self.df_pid = int(out.splitlines()[0])
        return ev

    def ensure_chrome_front(self, tries=4):
        """Make sure the test Chrome's fullscreen Space is the active Space before acting."""
        for _ in range(tries):
            front = self.frontmost()
            visible = False
            try:
                visible = self.page_state().get("visible") == "visible"
            except Exception:  # noqa: BLE001
                visible = False
            if front[1] == self.chrome_pid and visible:
                return True
            self.ax("activate", self.chrome_pid)
            time.sleep(2.4)
        return self.frontmost()[1] == self.chrome_pid

    # ---- panel geometry (mirrors PanelController layout)

    def add_item(self, kind, name, entries=0):
        self.items.insert(0, {"kind": kind, "name": name, "entries": entries})

    def section_height(self, item):
        if item["kind"] == "zip":
            return 44 + item["entries"] * 44 + 34 + 6
        if item["kind"] == "file":
            return 62 + 6
        return 44 + 52 + 6

    def panel_geometry(self):
        """Returns (panel_x, panel_top, total_height) from the latest panel_shown snapshot."""
        self.refresh_events()
        shown = [e for e in self.events if e.get("event") == "panel_shown"]
        f = shown[-1]["panel_frame_top_left"]
        return int(f[0]), int(f[1]), int(f[3])

    def section_top(self, index):
        px, ptop, _ = self.panel_geometry()
        y = ptop + 10
        for i in range(index):
            y += self.section_height(self.items[i]) + 6
        return px, y

    def expected_panel_height(self):
        heights = [self.section_height(it) for it in self.items]
        return min(10 + sum(heights) + 6 * (len(heights) - 1) + 10, 640)

    def zip_row_point(self, item_index, row_index, x_offset=132):
        px, stop = self.section_top(item_index)
        y = stop + 44 + row_index * 44 + 22
        return px + x_offset, y

    def zip_checkbox_point(self, item_index, row_index):
        px, stop = self.section_top(item_index)
        y = stop + 44 + row_index * 44 + 22
        return int(round(px + 32.5)), y

    def file_row_point(self, item_index, x_offset=132):
        px, stop = self.section_top(item_index)
        return px + x_offset, stop + 31

    def drop_target(self):
        st = self.page_state()
        zone = st["zone"]
        return int(st["screenX"] + zone[0]), int(st["screenY"] + zone[1])

    # ---- actions

    def click(self, x, y, count=1):
        self.ax("click", int(round(x)), int(round(y)), count)
        time.sleep(0.28)

    def drag(self, x1, y1, x2, y2, duration=1500, hold=300):
        self.ax("drag", int(round(x1)), int(round(y1)), int(round(x2)), int(round(y2)), duration, hold)

    def trigger_download(self, filename):
        # Use a REAL mouse click on the page's Download button: CDP-only clicks are treated as
        # automatic downloads, and Chrome silently blocks the 2nd+ download from the same site.
        rect = self.cdp_eval(
            "(()=>{const b=document.querySelector('[data-download=\"%s\"]');if(!b)return null;"
            "let r=b.getBoundingClientRect();"
            "if(r.top<0||r.bottom>innerHeight){b.scrollIntoView({block:'center'});r=b.getBoundingClientRect();}"
            "return JSON.stringify({x:r.left+r.width/2,y:r.top+r.height/2});})()" % filename,
            match="upload-target")
        if not rect:
            raise RuntimeError(f"download button not found on page for {filename}")
        pt = json.loads(rect) if isinstance(rect, str) else rect
        page = self.page_state()
        self.ensure_chrome_front()
        self.refresh_events()
        start = len(self.events)
        self.click(int(page["screenX"] + pt["x"]), int(page["screenY"] + pt["y"]))
        ev_det = self.wait_event("download_detected", lambda e: e.get("name", "").endswith(filename), start=start)
        ev_proc = self.wait_event("download_processed", start=start)
        ev_shown = self.wait_event("panel_shown", start=start)
        return ev_det, ev_proc, ev_shown, start

    def panel_evidence(self, ev_shown):
        """Collects post-show state: front app, fullscreen window state, on-screen windows."""
        time.sleep(0.55)
        front = self.frontmost()
        wstate = self.window_state()
        wins = self.windows()
        df_wins = [w for w in wins if w["owner"] == "DownloadFlow"]
        chrome_wins = [w for w in wins if w["owner"] == "Google Chrome"]
        return {
            "frontmost": [front[0], front[1]],
            "window_state": wstate,
            "df_windows": df_wins,
            "chrome_windows": chrome_wins[:6],
            "panel_frame_top_left": ev_shown.get("panel_frame_top_left"),
            "panel_layer": ev_shown.get("own_onscreen_windows", [{}])[0].get("layer") if ev_shown.get("own_onscreen_windows") else None,
        }

    def wait_drag_events(self, start):
        ev_prep = self.wait_event("drag_prepare", start=start, timeout=8)
        ev_began = self.wait_event("drag_began", start=start, timeout=8)
        ev_end = self.wait_event("drag_ended", start=start, timeout=10)
        return ev_prep, ev_began, ev_end

    def verify_uploads(self, expected_names, label):
        time.sleep(0.9)
        page = self.page_state()
        srv = self.server_state()
        by_name = {}
        for rec in page["uploaded"]:
            by_name.setdefault(rec["name"], []).append(rec)
        result = []
        all_ok = True
        for name in expected_names:
            ref = self.refs[name]
            recs = by_name.get(name, [])
            ok_page = any(r["sha256"] == ref["sha256"] and r["size"] == ref["size"] for r in recs)
            ok_srv = any(f["sha256"] == ref["sha256"] and f["size"] == ref["size"] for f in srv["files"])
            all_ok = all_ok and ok_page and ok_srv
            result.append({"name": name, "expected_sha256": ref["sha256"], "expected_size": ref["size"],
                           "page_sha256": [r["sha256"] for r in recs], "page_size": [r["size"] for r in recs],
                           "page_type": [r.get("type", "") for r in recs],
                           "server_match": ok_srv, "page_match": ok_page})
        self.check(f"drag-{label}-bytes",
                   f"上传字节一致（{label}）: {', '.join(expected_names)}",
                   all_ok, {"files": result, "status": page.get("status"), "errors": page.get("errors"),
                            "server_files": len(srv["files"])})
        self.stages.append({"label": label, "expected": expected_names, "ok": all_ok, "files": result})
        return all_ok

    # ---- main scenario

    def run(self):
        if ART.exists():
            shutil.rmtree(ART)
        SHOTS.mkdir(parents=True)
        RECYCLED.mkdir(parents=True)

        self.section("preflight")
        self.origin_front = self.frontmost()
        recycled = self.recycle_fixture_downloads()
        self.cleanup_processes()
        # Clear this batch's server-side uploads if any (inside artifacts only).
        batch_dir = ROOT / "artifacts" / "uploads" / BATCH
        if batch_dir.exists():
            shutil.rmtree(batch_dir)
        health = http_get_json(f"{SERVER}/health")
        self.check("server-health", "本地验收页服务可用", health.get("ok") is True, health)

        # Start screen recording before launching the browser so the run is captured end to end.
        mov = ART / "downloadflow-acceptance.mov"
        if self.video_seconds:
            self.recorder = subprocess.Popen(
                ["screencapture", "-v", f"-V{self.video_seconds}", str(mov)],
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            time.sleep(0.6)

        self.section("launch Chrome (isolated profile) + fullscreen")
        wstate = self.launch_chrome()
        self.check("chrome-fullscreen", "Chrome 处于原生全屏（windowState=fullscreen）",
                   wstate.get("windowState") == "fullscreen", wstate)
        front = self.frontmost()
        self.check("chrome-frontmost", "测试 Chrome 位于前台全屏空间", front[1] == self.chrome_pid,
                   {"frontmost": front, "chrome_pid": self.chrome_pid})
        page = self.page_state()
        zone_center = [int(page["screenX"] + 788), int(page["screenY"] + 244)]
        # Query the real drop zone center from the page.
        zone = self.cdp_eval("(()=>{const r=document.getElementById('drop-zone').getBoundingClientRect();"
                             "return JSON.stringify([Math.round(r.x+r.width/2),Math.round(r.y+r.height/2)])})()",
                             match="upload-target")
        self.zone_client = json.loads(zone) if isinstance(zone, str) else zone
        page = self.page_state()
        self.zone_screen = (page["screenX"] + self.zone_client[0], page["screenY"] + self.zone_client[1])
        self.shot("00-fullscreen-ready")
        print("zone client:", self.zone_client, "screen:", self.zone_screen, "page:", {k: page[k] for k in ("screenY", "iw", "ih")}, flush=True)

        self.section("launch DownloadFlow")
        ready = self.launch_downloadflow()
        self.check("app-watch", "DownloadFlow 启动并监听默认下载目录 ~/Downloads",
                   ready.get("dir", "").endswith("/Downloads") and ready.get("baseline_files", 0) > 0, ready)

        # ---------------- Stage 1: ZIP download -> floating panel over fullscreen Chrome
        self.section("stage 1: download analytics-q4.zip in fullscreen Chrome")
        ev_det, ev_proc, ev_shown, start = self.trigger_download("analytics-q4.zip")
        evd = self.panel_evidence(ev_shown)
        shot = self.shot("01-zip-panel-over-fullscreen")
        px, ptop, ph = self.panel_geometry()
        panel_expected_x = 1440 - PANEL_W - PANEL_H_OFFSET
        df_win = evd["df_windows"][0] if evd["df_windows"] else None
        self.check("zip-panel-auto", "下载 ZIP 完成后自动弹出浮窗（无需 Finder/手动解压）",
                   bool(ev_shown.get("panel_visible")),
                   {"panel_frame_top_left": ev_shown.get("panel_frame_top_left"), "detected_ms": ev_det.get("ts"),
                    "shown_ts": ev_shown.get("ts")})
        self.check("zip-panel-topright", "浮窗位于当前屏幕右上角",
                   abs(px - panel_expected_x) <= 2 and abs(ptop - PANEL_H_OFFSET) <= 2 and df_win is not None
                   and abs(df_win["x"] - panel_expected_x) <= 2 and abs(df_win["y"] - PANEL_H_OFFSET) <= 2,
                   {"expected": [panel_expected_x, PANEL_H_OFFSET], "log_frame": [px, ptop, ph],
                    "onscreen_window": df_win})
        self.check("zip-panel-no-focus-steal", "浮窗未抢占焦点：前台仍是全屏 Chrome，面板不是 key window，App 未激活",
                   ev_shown.get("panel_is_key") is False and ev_shown.get("app_is_active") is False
                   and evd["frontmost"][1] == self.chrome_pid
                   and ev_shown.get("frontmost_before", {}).get("pid") == self.chrome_pid,
                   {"panel_is_key": ev_shown.get("panel_is_key"), "app_is_active": ev_shown.get("app_is_active"),
                    "frontmost_before": ev_shown.get("frontmost_before"), "frontmost_after": evd["frontmost"]})
        self.check("zip-panel-fullscreen-kept", "浮窗出现后 Chrome 仍保持原生全屏且页面可见",
                   evd["window_state"].get("windowState") == "fullscreen" and self.page_state()["visible"] == "visible",
                   {"window_state": evd["window_state"], "page_visible": self.page_state()["visible"]})
        self.check("zip-parse", "正确解析 ZIP 内部文件（5 个文件，路径正确）",
                   ev_proc.get("kind") == "zip" and ev_proc.get("entry_count") == 5
                   and [e["name"] for e in ev_proc.get("entries", [])] == ZIP_FILE_ORDER,
                   {"entries": [(e["name"], e["size"]) for e in ev_proc.get("entries", [])]})
        self.items = [{"kind": "zip", "name": "analytics-q4.zip", "entries": 5}]
        self.check("layout-model", "面板高度与布局模型一致（用于后续真实鼠标坐标）",
                   abs(ph - self.expected_panel_height()) <= 1,
                   {"panel_height": ph, "model_height": self.expected_panel_height()})
        self.stages.append({"stage": 1, "screenshot": shot, "evidence": evd})

        # ---------------- Stage 2: tab switch
        self.section("stage 2: switch browser tabs")
        self.ensure_chrome_front()
        tabs_before = self.tabs()
        self.cdp("newtab", "about:blank")
        time.sleep(1.3)

        def panel_at_home():
            ws = self.panel_windows()
            return ws if ws and ws[0]["x"] == px and ws[0]["y"] == ptop else None

        try:
            wait_until(panel_at_home, timeout=3.0, interval=0.2, desc="panel at home after tab switch")
        except TimeoutError:
            pass
        front2 = self.frontmost()
        df2 = self.panel_windows()
        shot2 = self.shot("02-new-tab-panel-still-visible")
        tabs_now = self.tabs()
        blank_id = [t["id"] for t in tabs_now if t["url"] == "about:blank"]
        self.check("tab-switch-visible", "切到新标签页（about:blank）后浮窗仍在屏幕原位可见",
                   len(tabs_now) == len(tabs_before) + 1 and len(df2) >= 1 and df2[0]["x"] == px and df2[0]["y"] == ptop
                   and front2[1] == self.chrome_pid,
                   {"tabs": [(t["id"][:8], t["url"][:60]) for t in tabs_now], "df_window": df2[:1], "frontmost": front2})
        self.cdp("activate", self.upload_tab_id)
        time.sleep(0.9)
        df3 = self.panel_windows()
        page3 = self.page_state()
        shot3 = self.shot("03-back-to-upload-tab")
        self.check("tab-switch-back", "切回上传页标签后浮窗仍可见可用",
                   len(df3) >= 1 and page3.get("batch") == BATCH and self.frontmost()[1] == self.chrome_pid,
                   {"df_window": df3[:1], "batch": page3.get("batch"), "frontmost": self.frontmost()})
        self.stages.append({"stage": 2, "screenshots": [shot2, shot3]})

        # ---------------- Stage 3: Space switch
        self.section("stage 3: switch desktop Spaces")
        te_before = set(shell("pgrep -x TextEdit").stdout.split())
        run(["open", "-na", "TextEdit"], check=False)
        time.sleep(2.2)
        te_new = set(shell("pgrep -x TextEdit").stdout.split()) - te_before
        front_te = self.frontmost()
        df_te = self.panel_windows()
        shot4 = self.shot("04-other-space-textedit-panel-visible")
        self.check("space-switch-other", "切到另一桌面空间（TextEdit 所在普通空间）后浮窗仍可见",
                   str(front_te[1]) in te_new and len(df_te) >= 1 and df_te[0]["x"] == px and df_te[0]["y"] == ptop,
                   {"frontmost": front_te, "textedit_new_pids": sorted(te_new), "df_window": df_te[:1]})
        self.ax("activate", self.chrome_pid)
        time.sleep(2.6)
        front_back = self.frontmost()
        df_back = self.panel_windows()
        shot5 = self.shot("05-back-to-fullscreen-space-panel-visible")
        self.check("space-switch-back", "切回 Chrome 全屏空间后浮窗仍显示在全屏页面之上",
                   front_back[1] == self.chrome_pid and len(df_back) >= 1 and df_back[0]["x"] == px and df_back[0]["y"] == ptop
                   and self.window_state().get("windowState") == "fullscreen",
                   {"frontmost": front_back, "df_window": df_back[:1], "window_state": self.window_state().get("windowState")})
        for pid in te_new:
            shell(f"kill {int(pid)} 2>/dev/null")
        self.stages.append({"stage": 3, "screenshots": [shot4, shot5]})

        # ---------------- Stage 4+: real mouse drags
        if self.drag_mode != "none":
            self.run_drags()

        # ---------------- wrap up evidence
        self.section("summary")
        self.refresh_events()
        report = {
            "generated_at": datetime.now().isoformat(timespec="seconds"),
            "batch": BATCH,
            "chrome_pid": self.chrome_pid,
            "downloadflow_pid": self.df_pid,
            "drag_mode": self.drag_mode,
            "references": self.refs,
            "checks": self.checks,
            "stages": self.stages,
            "screenshots": sorted(p.name for p in SHOTS.glob("*.png")),
            "event_count": len(self.events),
        }
        (ART / "report.json").write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8")

        passed = sum(1 for c in self.checks if c["passed"])
        failed = [c["id"] for c in self.checks if not c["passed"]]
        print(f"\nTOTAL {passed}/{len(self.checks)} checks passed; failed={failed}", flush=True)

        # Wait for the screen recording to finish and finalize.
        if self.recorder is not None:
            try:
                self.recorder.wait(timeout=self.video_seconds + 20)
            except subprocess.TimeoutExpired:
                self.recorder.terminate()
        return 0 if not failed else 1

    def run_drags(self):
        # ---------------- Stage 4: multi-select two CSVs in the ZIP panel + real drag
        self.section("stage 4: select two CSV rows with real clicks, drag both into page")
        self.ensure_chrome_front()
        zip_idx = 0
        cb0 = self.zip_checkbox_point(zip_idx, 0)
        self.click(*cb0)
        self.wait_event("selection_changed", lambda e: e.get("selected") == ["reports/q4_summary.csv"], timeout=5)
        cb1 = self.zip_checkbox_point(zip_idx, 1)
        self.click(*cb1)
        self.wait_event("selection_changed",
                        lambda e: e.get("selected") == ["reports/q4_summary.csv", "reports/region_breakdown.csv"], timeout=5)
        shot = self.shot("06-two-csv-selected")
        self.check("multiselect-clicks", "真实鼠标点击复选框可多选（2 个 CSV 被选中）", True,
                   {"selection_event": [e for e in self.events if e.get("event") == "selection_changed"][-1]})
        start = len(self.events)
        drag_from = self.zip_row_point(zip_idx, 0)
        self.drag(drag_from[0], drag_from[1], self.zone_screen[0], self.zone_screen[1])
        ev_prep, ev_began, ev_end = self.wait_drag_events(start)
        shot_after = self.shot("07-after-two-csv-drop")
        self.record_drag("multi-csv", ev_prep, ev_began, ev_end, shot_after)
        self.verify_uploads(["q4_summary.csv", "region_breakdown.csv"], "two-csv-from-zip")

        # ---------------- Stage 5: plain PDF
        self.plain_file_stage("invoice.pdf", 5, "invoice-dragged")
        # ---------------- Stage 6: plain CSV
        self.plain_file_stage("metrics.csv", 6, "metrics-dragged")
        # ---------------- Stage 7: plain PNG
        self.plain_file_stage("snapshot.png", 7, "snapshot-dragged")
        # ---------------- Stage 8: select all 5 entries in the ZIP and drag them together
        self.section("stage 8: select all ZIP entries via 全选 button, then drag all five")
        zip_idx = len(self.items) - 1  # oldest item is at the bottom
        px, stop = self.section_top(zip_idx)
        w = PANEL_W - 24
        all_btn = (px + 12 + (w - 80) + 18, stop + 44 + 5 * 44 + 17)
        self.click(*all_btn)
        self.wait_event("selection_changed", lambda e: len(e.get("selected", [])) == 5, timeout=5)
        shot = self.shot("08-all-five-selected")
        self.ensure_chrome_front()
        start = len(self.events)
        drag_from = self.zip_row_point(zip_idx, 0)
        self.drag(drag_from[0], drag_from[1], self.zone_screen[0], self.zone_screen[1], duration=1700, hold=320)
        ev_prep, ev_began, ev_end = self.wait_drag_events(start)
        shot_after = self.shot("09-after-all-five-drop")
        self.record_drag("all-five-zip", ev_prep, ev_began, ev_end, shot_after)
        self.verify_uploads(ZIP_FILE_ORDER, "all-five-from-zip")

        # ---------------- Stage 9: close the top card with a real click in the non-activating panel
        self.section("stage 9: close top card with real mouse click")
        self.ensure_chrome_front()
        px9, ptop9, _ = self.panel_geometry()
        w9 = PANEL_W - 24
        close_pt = (px9 + 12 + (w9 - 30) + 11, ptop9 + 10 + 9 + 11)
        self.click(*close_pt)
        ev_closed = self.wait_event("panel_closed_item", lambda e: e.get("name") == "snapshot.png", timeout=5)
        self.items.pop(0)
        time.sleep(0.6)
        wins9 = self.panel_windows()
        shot10 = self.shot("10-after-close-card")
        exp_h = self.expected_panel_height()
        self.check("close-button",
                   "非激活浮窗内真实点击 ✕ 可关闭对应卡片，面板随之收缩且未抢焦点",
                   len(wins9) == 1 and wins9[0]["h"] == exp_h and self.frontmost()[1] == self.chrome_pid,
                   {"closed_event": ev_closed, "window": wins9[:1], "expected_height": exp_h,
                    "frontmost": self.frontmost(), "screenshot": shot10})

    def record_drag(self, label, ev_prep, ev_began, ev_end, shot=None):
        pb_ok = (ev_began.get("pasteboard_item_count", 0) == ev_prep.get("count")
                 and "public.file-url" in ev_began.get("pasteboard_types", []))
        accepted = bool(ev_end.get("accepted")) and bool(ev_end.get("copy"))
        self.check(f"drag-{label}-pasteboard",
                   f"真实鼠标拖拽产出原生文件拖拽会话（{label}，{ev_prep.get('count')} 个文件，public.file-url）",
                   pb_ok, {"prepare": ev_prep, "began": ev_began})
        self.check(f"drag-{label}-accepted", f"Chrome 页面接受投放（drop 操作 = copy，{label}）",
                   accepted, {"ended": ev_end})

    def plain_file_stage(self, filename, stage_no, shot_name):
        self.section(f"stage {stage_no}: download {filename}, drag plain file into page")
        ev_det, ev_proc, ev_shown, start = self.trigger_download(filename)
        self.add_item("file", filename)
        evd = self.panel_evidence(ev_shown)
        px, ptop, ph = self.panel_geometry()
        self.check(f"plain-{shot_name}-panel",
                   f"普通文件 {filename} 下载完成后同样自动弹出浮窗（新卡片置顶，未抢焦点/未退全屏）",
                   bool(ev_shown.get("panel_visible")) and evd["frontmost"][1] == self.chrome_pid
                   and evd["window_state"].get("windowState") == "fullscreen"
                   and ev_shown.get("panel_is_key") is False and ev_shown.get("app_is_active") is False
                   and ev_proc.get("kind") == "file",
                   {"file": filename, "frontmost": evd["frontmost"], "window_state": evd["window_state"].get("windowState"),
                    "panel_frame": ev_shown.get("panel_frame_top_left")})
        self.check(f"plain-{shot_name}-layout", f"浮窗布局模型与实测一致（{filename} 置顶）",
                   abs(ph - self.expected_panel_height()) <= 1,
                   {"panel_height": ph, "model_height": self.expected_panel_height()})
        self.ensure_chrome_front()
        start = len(self.events)
        from_pt = self.file_row_point(0)
        self.drag(from_pt[0], from_pt[1], self.zone_screen[0], self.zone_screen[1], duration=1400, hold=280)
        ev_prep, ev_began, ev_end = self.wait_drag_events(start)
        shot_after = self.shot(f"{stage_no_and_name(stage_no)}_{shot_name}")
        self.record_drag(shot_name, ev_prep, ev_began, ev_end, shot_after)
        self.verify_uploads([filename], shot_name)


def stage_no_and_name(n):
    return ["00", "01", "02", "03", "04", "05", "06", "07", "08", "09", "10", "11"][n] if n < 12 else str(n)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--video-seconds", type=int, default=78)
    ap.add_argument("--drag-mode", choices=["real", "none"], default="real")
    args = ap.parse_args()
    acc = Acceptance(args.video_seconds, args.drag_mode)
    try:
        code = acc.run()
    except Exception as exc:  # noqa: BLE001
        import traceback
        traceback.print_exc()
        try:
            (ART / "report-partial.json").write_text(json.dumps({
                "error": str(exc), "checks": acc.checks, "stages": acc.stages,
            }, ensure_ascii=False, indent=2), encoding="utf-8")
        except Exception:  # noqa: BLE001
            pass
        code = 1
    finally:
        if acc.recorder is not None:
            try:
                acc.recorder.wait(timeout=acc.video_seconds + 25)
            except Exception:  # noqa: BLE001
                acc.recorder.terminate()
    return code


if __name__ == "__main__":
    sys.exit(main())
