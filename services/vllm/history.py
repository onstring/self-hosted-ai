"""Shows the request log written by logproxy.py. Run through history.sh.

One line per request:  time  user  status  duration  path  summary
"""

import argparse
import datetime as dt
import json
import os
import sys
import time
from pathlib import Path

LOG_DIR = Path(os.environ["LOG_DIR"])
COLOUR = sys.stdout.isatty() and not os.environ.get("NO_COLOR")


def paint(text: str, code: str) -> str:
    return f"\033[{code}m{text}\033[0m" if COLOUR else text


def short(value, width: int = 60) -> str:
    text = value if isinstance(value, str) else json.dumps(value, ensure_ascii=False)
    text = " ".join(text.split())
    return text if len(text) <= width else text[: width - 3] + "..."


def summary(rec: dict) -> str:
    """What the model said, in a few words."""
    resp = rec.get("response")
    if rec.get("error"):
        return rec["error"]
    if isinstance(resp, dict):
        if "answers" in resp:  # Decision 3.0 /v1/systemone
            parts = []
            for name, a in resp["answers"].items():
                if "choice" in a:
                    parts.append(f"{name}={a['choice']}")
                else:
                    v = a.get("noul", a.get("score"))
                    parts.append(f"{name}={v:.2f}" if isinstance(v, (int, float)) else f"{name}={v}")
            return "  ".join(parts)
        if resp.get("choices"):  # chat or completion
            c = resp["choices"][0]
            return short((c.get("message") or {}).get("content") or c.get("text") or "")
        if "error" in resp or "detail" in resp:
            err = resp.get("error", resp.get("detail"))
            return short(err.get("message", err) if isinstance(err, dict) else err)
        if resp.get("object") == "list":
            return "models: " + ", ".join(m.get("id", "?") for m in resp.get("data", []))
    if isinstance(resp, str) and resp.startswith("data:"):
        return "(streamed response)"
    return short(resp) if resp else ""


def line(rec: dict, show_state: bool) -> str:
    try:  # shown in the viewer's timezone (set TZ, e.g. TZ=Australia/Sydney)
        ts = dt.datetime.fromisoformat(rec["ts"]).astimezone().strftime("%H:%M:%S")
    except (KeyError, ValueError):
        ts = "??:??:??"
    status = rec.get("status", "?")
    status_text = paint(str(status), "32" if status == 200 else "31")
    out = (f"{ts}  {rec.get('user', '?'):<10} {rec.get('ip') or '-':<15} "
           f"{status_text}  {rec.get('ms', 0)/1000:6.2f}s  "
           f"{rec.get('path', ''):<22} {summary(rec)}")
    if show_state and isinstance(rec.get("request"), dict) and "state" in rec["request"]:
        out += "\n" + paint(f"          state: {short(rec['request']['state'], 100)}", "2")
    return out + paint(f"  [{rec.get('id', '')}]", "2")


def records(path: Path):
    try:
        with path.open(encoding="utf-8") as f:
            for raw in f:
                try:
                    yield json.loads(raw)
                except ValueError:
                    continue
    except FileNotFoundError:
        return


def wanted(rec: dict, args) -> bool:
    if args.user and rec.get("user") != args.user:
        return False
    if args.ip and rec.get("ip") != args.ip:
        return False
    if not args.all and rec.get("method") == "GET":
        return False
    return True


def log_files(days: int):
    today = dt.date.today()
    return [LOG_DIR / f"{(today - dt.timedelta(days=d)).isoformat()}.jsonl" for d in range(days - 1, -1, -1)]


def follow(args) -> None:
    """Like tail -f, and moves to the next day's file at midnight."""
    path = log_files(1)[0]
    f = path.open("rb") if path.exists() else None
    if f:
        f.seek(0, os.SEEK_END)
    buf = b""
    print(paint(f"Following {LOG_DIR} (Ctrl-C to stop)", "2"), flush=True)
    while True:
        chunk = f.read() if f else b""
        if chunk:
            buf += chunk
            *complete, buf = buf.split(b"\n")  # keep a partial last line for next time
            for raw in complete:
                try:
                    rec = json.loads(raw)
                except ValueError:
                    continue
                if wanted(rec, args):
                    print(json.dumps(rec, ensure_ascii=False) if args.json else line(rec, args.state),
                          flush=True)
            continue
        time.sleep(0.5)
        today = log_files(1)[0]
        if (today != path or f is None) and today.exists():
            if f:
                f.close()
            path, f, buf = today, today.open("rb"), b""


def main() -> None:
    p = argparse.ArgumentParser(prog="history.sh", description="Show the model request log.")
    p.add_argument("-f", "--follow", action="store_true", help="show new requests as they arrive")
    p.add_argument("-n", type=int, default=20, help="how many recent requests to show (default 20)")
    p.add_argument("--days", type=int, default=1, help="look back this many days (default 1 = today)")
    p.add_argument("--user", help="only this key label, e.g. user2")
    p.add_argument("--ip", help="only requests from this IP address")
    p.add_argument("--all", action="store_true", help="include GET requests (e.g. /v1/models)")
    p.add_argument("--state", action="store_true", help="also show the text that was sent")
    p.add_argument("--json", action="store_true", help="print raw JSON lines")
    p.add_argument("--show", metavar="ID", help="print one request and its response in full")
    args = p.parse_args()

    if not LOG_DIR.exists():
        sys.exit(f"No request log yet in {LOG_DIR}")
    if args.show:
        for path in reversed(sorted(LOG_DIR.glob("*.jsonl"))):
            for rec in records(path):
                if rec.get("id") == args.show:
                    print(json.dumps(rec, indent=2, ensure_ascii=False))
                    return
        sys.exit(f"No request with id {args.show}")
    if args.follow:
        try:
            follow(args)
        except KeyboardInterrupt:
            pass
        return
    recent = [r for path in log_files(args.days) for r in records(path) if wanted(r, args)]
    for rec in recent[-args.n:] if args.n > 0 else recent:
        print(json.dumps(rec, ensure_ascii=False) if args.json else line(rec, args.state))
    if not recent:
        print(paint("No matching requests.", "2"))


if __name__ == "__main__":
    main()
