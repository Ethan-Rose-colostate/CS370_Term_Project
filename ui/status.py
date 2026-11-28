#!/usr/bin/env python3
"""LAN status page for the plant monitor.

Serves one page showing the latest light and moisture readings (read with
build/ringdump), and the most recent NOTIFY and WARN lines from the log.
The page sends the phone's clock back; if it differs from the device clock
by more than 2 minutes, a clock warning is appended to the log. The system
clock and the ring files are never changed.

This is the only network code in the repo. It only accepts connections from
private, loopback, or link-local addresses and makes no outbound connections.
Standard library only.

Exit codes: 0 on SIGTERM/SIGINT, 1 on fatal error, 2 on bad usage.
"""

import argparse
import html
import ipaddress
import json
import os
import re
import signal
import subprocess
import sys
import time
from http.server import BaseHTTPRequestHandler, HTTPServer

CLOCK_TOLERANCE_S = 120
LOG_TAIL_BYTES = 256 * 1024
NOTIFY_SHOWN = 20
WARN_SHOWN = 10
MAX_BODY = 256
RINGDUMP_TIMEOUT_S = 5

NOTIFY_RE = re.compile(r"^\S+ \S+ [A-Z]+ NOTIFY\b")
WARN_RE = re.compile(r"^\S+ \S+ WARN ")


def stamp():
    """Local time to the minute, matching src/log.c."""
    return time.strftime("%Y-%m-%d %H:%M")


def log(level, msg):
    """Our own log line to stderr, in the same format as the C daemons."""
    try:
        sys.stderr.write(f"{stamp()} {level} status: {msg}\n")
        sys.stderr.flush()
    except OSError:
        pass  # stderr is the only sink; nowhere else to report it


def append_log(path, level, tag, msg):
    """Append one line to the shared log file with a single O_APPEND write,
    so it can't interleave with lines from the C daemons."""
    line = f"{stamp()} {level} {tag}: {msg}\n".encode()
    try:
        fd = os.open(path, os.O_WRONLY | os.O_APPEND | os.O_CREAT, 0o644)
    except OSError as e:
        log("ERROR", f"open {path} failed (errno={e.errno})")
        return False
    try:
        os.write(fd, line)
        return True
    except OSError as e:
        log("ERROR", f"write {path} failed (errno={e.errno})")
        return False
    finally:
        try:
            os.close(fd)
        except OSError as e:
            log("WARN", f"close {path} failed (errno={e.errno})")


def latest_record(ringdump, ring):
    """Newest record in a ring as a dict, or None (with a reason)."""
    try:
        out = subprocess.run([ringdump, ring], capture_output=True, text=True,
                             timeout=RINGDUMP_TIMEOUT_S, check=False)
    except (OSError, subprocess.TimeoutExpired) as e:
        log("WARN", f"ringdump {ring} failed ({e})")
        return None, "ringdump failed"
    if out.returncode != 0:
        log("WARN", f"ringdump {ring} exited {out.returncode}")
        return None, "no ring file"
    lines = out.stdout.strip().splitlines()
    if len(lines) < 2:
        return None, "no readings yet"
    # columns: seq, date, time, reading, fault (see tools/ringdump.c)
    parts = lines[-1].split()
    if len(parts) != 5:
        log("WARN", f"ringdump {ring}: unexpected line {lines[-1]!r}")
        return None, "unreadable"
    return {"seq": parts[0], "time": f"{parts[1]} {parts[2]}",
            "reading": parts[3], "fault": parts[4] != "0"}, None


def recent_lines(path):
    """Most recent NOTIFY and WARN lines (newest first) from the log tail."""
    try:
        with open(path, "rb") as f:
            f.seek(0, os.SEEK_END)
            size = f.tell()
            f.seek(max(0, size - LOG_TAIL_BYTES))
            data = f.read()
    except OSError as e:
        log("WARN", f"read {path} failed (errno={e.errno})")
        return None, None
    lines = data.decode("utf-8", "replace").splitlines()
    if size > LOG_TAIL_BYTES and lines:
        lines = lines[1:]  # first line may be cut in half
    notify = [l for l in lines if NOTIFY_RE.match(l)][-NOTIFY_SHOWN:]
    warn = [l for l in lines if WARN_RE.match(l)][-WARN_SHOWN:]
    return notify[::-1], warn[::-1]


def reading_row(name, rec, why, light):
    if rec is None:
        return f"<tr><th>{name}</th><td colspan=3>{html.escape(why)}</td></tr>"
    if rec["fault"]:
        value = "fault (no reading)"
    elif light:
        value = "bright" if rec["reading"] == "1" else "dark"
    else:
        value = f"raw {html.escape(rec['reading'])}"
    fault = "yes" if rec["fault"] else "no"
    return (f"<tr><th>{name}</th><td>{value}</td>"
            f"<td>{html.escape(rec['time'])}</td><td>{fault}</td></tr>")


def line_list(lines, empty):
    if lines is None:
        return "<p>log file not readable</p>"
    if not lines:
        return f"<p>{empty}</p>"
    items = "".join(f"<li><code>{html.escape(l)}</code></li>" for l in lines)
    return f"<ul>{items}</ul>"


PAGE = """<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Plant Monitor</title>
<style>
body {{ font-family: sans-serif; margin: 16px; background: #fff; color: #1e293b; }}
table {{ border-collapse: collapse; }}
th, td {{ text-align: left; padding: 4px 12px 4px 0; }}
code {{ white-space: pre-wrap; word-break: break-word; }}
</style>
</head>
<body>
<h1>Plant Monitor</h1>
<p>Device time: {now}</p>
<h2>Latest readings</h2>
<table>
<tr><th></th><th>Reading</th><th>Time</th><th>Fault</th></tr>
{light}
{moisture}
</table>
<h2>Notifications</h2>
{notify}
<h2>Warnings</h2>
{warn}
<p id="clock">Checking clock&hellip;</p>
<script>
fetch("/time", {{method: "POST", headers: {{"Content-Type": "application/json"}},
                body: JSON.stringify({{ms: Date.now()}})}})
  .then(r => r.json())
  .then(j => {{
    document.getElementById("clock").textContent = j.warned
      ? "Device clock is off by " + Math.round(j.offset_s) + " s; warning logged."
      : "Device clock matches this phone (within 2 min).";
  }})
  .catch(() => {{ document.getElementById("clock").textContent = "Clock check failed."; }});
</script>
</body>
</html>
"""


def make_handler(args):
    light_ring = os.path.join(args.data, "light.ring")
    moisture_ring = os.path.join(args.data, "moisture.ring")

    class Handler(BaseHTTPRequestHandler):
        server_version = "PlantMonitor"
        sys_version = ""

        def log_message(self, fmt, *a):
            log("INFO", f"{self.client_address[0]} {fmt % a}")

        def allowed(self):
            try:
                ip = ipaddress.ip_address(self.client_address[0])
            except ValueError:
                return False
            if getattr(ip, "ipv4_mapped", None):
                ip = ip.ipv4_mapped
            if ip.is_private or ip.is_loopback or ip.is_link_local:
                return True
            log("WARN", f"refused non-LAN client {ip}")
            self.send_error(403, "LAN only")
            return False

        def send(self, code, ctype, body):
            data = body.encode()
            self.send_response(code)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(data)

        def do_GET(self):
            if not self.allowed():
                return
            if self.path != "/":
                self.send_error(404)
                return
            light, lwhy = latest_record(args.ringdump, light_ring)
            moist, mwhy = latest_record(args.ringdump, moisture_ring)
            notify, warn = recent_lines(args.log)
            page = PAGE.format(
                now=html.escape(time.strftime("%Y-%m-%d %H:%M:%S")),
                light=reading_row("Light", light, lwhy, True),
                moisture=reading_row("Moisture", moist, mwhy, False),
                notify=line_list(notify, "No notifications."),
                warn=line_list(warn, "No warnings."))
            self.send(200, "text/html; charset=utf-8", page)

        def do_POST(self):
            if not self.allowed():
                return
            if self.path != "/time":
                self.send_error(404)
                return
            try:
                n = int(self.headers.get("Content-Length", ""))
            except ValueError:
                n = -1
            if n < 0 or n > MAX_BODY:
                self.send_error(400, "bad length")
                return
            try:
                phone_s = float(json.loads(self.rfile.read(n))["ms"]) / 1000.0
            except (ValueError, KeyError, TypeError, OSError):
                self.send_error(400, "bad body")
                return
            if phone_s != phone_s or abs(phone_s) > 1e11:  # NaN or absurd
                self.send_error(400, "bad time")
                return
            offset = time.time() - phone_s
            warned = abs(offset) > CLOCK_TOLERANCE_S
            if warned:
                append_log(args.log, "WARN", "clock", "inaccurate needs correction")
            self.send(200, "application/json",
                      json.dumps({"offset_s": offset, "warned": warned}))

    return Handler


def main():
    p = argparse.ArgumentParser(description="Plant monitor LAN status page")
    p.add_argument("--log", default="plant.log", help="daemon log file (default plant.log)")
    p.add_argument("--port", type=int, default=8080, help="port (default 8080)")
    p.add_argument("--bind", default="0.0.0.0", help="address to listen on (default 0.0.0.0)")
    p.add_argument("--data", default="data", help="directory with the ring files (default data)")
    p.add_argument("--ringdump", default="build/ringdump", help="ringdump program (default build/ringdump)")
    args = p.parse_args()

    def stop(signo, _frame):
        log("INFO", f"signal {signo}, exiting")
        raise SystemExit(0)

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)

    try:
        server = HTTPServer((args.bind, args.port), make_handler(args))
    except OSError as e:
        log("ERROR", f"listen on {args.bind}:{args.port} failed (errno={e.errno})")
        return 1
    log("INFO", f"heartbeat: started, listening on {args.bind}:{args.port}, log {args.log}")
    try:
        server.serve_forever()
    finally:
        server.server_close()
        log("INFO", "exit 0")
    return 0


if __name__ == "__main__":
    sys.exit(main())
