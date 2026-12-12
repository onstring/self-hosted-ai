"""Request log proxy: sits between Caddy and vLLM and records every request and response.

Caddy -> this proxy (127.0.0.1:PROXY_PORT) -> vLLM (127.0.0.1:PORT)

vLLM still checks the API keys; the proxy only records. Each finished request becomes one
JSON line in LOG_DIR/YYYY-MM-DD.jsonl (local date, mode 600):

    {"id", "ts", "user", "ip", "method", "path", "status", "ms", "request", "response"}

"user" is the key's label from the key file ("-" = no key, "?" = unknown key); the key
itself is never written. Bodies over LOG_MAX_BODY bytes are cut short and marked. Files
older than LOG_RETENTION_DAYS days are deleted at startup and once a day.

Run by the vllm-<name>-proxy systemd service; settings come from the environment.
"""

import asyncio
import datetime as dt
import hashlib
import json
import os
import secrets
import sys
import time
from pathlib import Path

import aiohttp
from aiohttp import web

UPSTREAM = f"http://127.0.0.1:{os.environ['PORT']}"
LISTEN_PORT = int(os.environ["PROXY_PORT"])
LOG_DIR = Path(os.environ["LOG_DIR"])
KEY_FILE = Path(os.environ["KEY_FILE"])
MAX_BODY = int(os.environ.get("LOG_MAX_BODY", "1000000"))
RETENTION_DAYS = int(os.environ.get("LOG_RETENTION_DAYS", "30"))
HEALTH_PATH = "/__logproxy_health"  # Caddy only forwards /v1/*, so this stays private

# Not forwarded in either direction (RFC 9110 hop-by-hop headers, plus ones aiohttp sets).
HOP_HEADERS = {
    "connection", "keep-alive", "proxy-authenticate", "proxy-authorization", "te", "trailer",
    "transfer-encoding", "upgrade", "host", "content-length",
}


class KeyLabels:
    """Maps sha256(key) to its label, reloading the key file when it changes."""

    def __init__(self, path: Path):
        self.path, self.mtime, self.labels = path, None, {}

    def label(self, authorization: str | None) -> str:
        if not authorization or not authorization.lower().startswith("bearer "):
            return "-"
        try:
            mtime = self.path.stat().st_mtime
            if mtime != self.mtime:
                labels = {}
                for line in self.path.read_text().splitlines():
                    parts = line.split()
                    if len(parts) >= 2 and not parts[0].startswith("#"):
                        labels[hashlib.sha256(parts[-1].encode()).digest()] = parts[0]
                self.labels, self.mtime = labels, mtime
        except OSError:
            pass
        digest = hashlib.sha256(authorization[7:].strip().encode()).digest()
        for known, name in self.labels.items():
            if secrets.compare_digest(known, digest):
                return name
        return "?"


def decode_body(raw: bytes, truncated: bool):
    """Returns the body as parsed JSON when possible, else as text."""
    if not raw:
        return None
    if not truncated:
        try:
            return json.loads(raw)
        except ValueError:
            pass
    text = raw.decode("utf-8", "replace")
    return text + f"... [truncated at {MAX_BODY} bytes]" if truncated else text


class Log:
    def __init__(self, directory: Path):
        self.dir = directory
        self.dir.mkdir(parents=True, exist_ok=True)
        os.chmod(self.dir, 0o700)
        self.cleaned_on = None

    def write(self, record: dict) -> None:
        today = dt.date.today()
        if self.cleaned_on != today:
            self.clean(today)
        path = self.dir / f"{today.isoformat()}.jsonl"
        fd = os.open(path, os.O_WRONLY | os.O_APPEND | os.O_CREAT, 0o600)
        with os.fdopen(fd, "a", encoding="utf-8") as f:
            f.write(json.dumps(record, ensure_ascii=False) + "\n")

    def clean(self, today: dt.date) -> None:
        cutoff = today - dt.timedelta(days=RETENTION_DAYS)
        for path in self.dir.glob("*.jsonl"):
            try:
                if dt.date.fromisoformat(path.stem) < cutoff:
                    path.unlink()
            except ValueError:
                continue
        self.cleaned_on = today


async def handle(request: web.Request) -> web.StreamResponse:
    if request.path == HEALTH_PATH:
        return web.Response(text="ok")
    app = request.app
    started = time.monotonic()
    record = {
        "id": secrets.token_hex(6),
        "ts": dt.datetime.now().astimezone().isoformat(timespec="milliseconds"),
        "user": app["keys"].label(request.headers.get("Authorization")),
        "ip": request.headers.get("X-Forwarded-For", request.remote or "").split(",")[0].strip(),
        "method": request.method,
        "path": request.path_qs,
    }
    body = await request.read()
    record["request"] = decode_body(body[:MAX_BODY], len(body) > MAX_BODY)
    # No accept-encoding: keeps upstream responses uncompressed so the log is readable.
    headers = {k: v for k, v in request.headers.items()
               if k.lower() not in HOP_HEADERS and k.lower() != "accept-encoding"}

    captured, size, response = bytearray(), 0, None
    try:
        async with app["session"].request(
            request.method, UPSTREAM + request.path_qs, headers=headers, data=body,
            allow_redirects=False,
        ) as upstream:
            response = web.StreamResponse(status=upstream.status, headers={
                k: v for k, v in upstream.headers.items() if k.lower() not in HOP_HEADERS
            })
            await response.prepare(request)
            async for chunk in upstream.content.iter_any():  # streams (e.g. SSE) pass through
                await response.write(chunk)
                size += len(chunk)
                if len(captured) < MAX_BODY:
                    captured += chunk[: MAX_BODY - len(captured)]
            await response.write_eof()
            record["status"] = upstream.status
    except (aiohttp.ClientError, asyncio.TimeoutError) as e:
        record["status"] = 502
        record["error"] = f"upstream: {e.__class__.__name__}: {e}"
        if response is None:
            response = web.json_response({"error": "model server unavailable"}, status=502)
    except (ConnectionResetError, asyncio.CancelledError):
        record["status"] = record.get("status", 499)
        record["error"] = "client disconnected"
        raise
    finally:
        record["ms"] = round((time.monotonic() - started) * 1000)
        record["response"] = decode_body(bytes(captured), size > MAX_BODY)
        try:
            app["log"].write(record)
        except OSError as e:
            print(f"logproxy: cannot write log: {e}", file=sys.stderr, flush=True)
    return response


async def start_session(app: web.Application):
    timeout = aiohttp.ClientTimeout(total=None, sock_connect=10, sock_read=600)
    app["session"] = aiohttp.ClientSession(timeout=timeout, auto_decompress=False)
    yield
    await app["session"].close()


def main() -> None:
    app = web.Application(client_max_size=64 * 1024 * 1024)
    app["keys"], app["log"] = KeyLabels(KEY_FILE), Log(LOG_DIR)
    app.cleanup_ctx.append(start_session)
    app.router.add_route("*", "/{tail:.*}", handle)
    print(f"logproxy: 127.0.0.1:{LISTEN_PORT} -> {UPSTREAM}, logging to {LOG_DIR}", flush=True)
    web.run_app(app, host="127.0.0.1", port=LISTEN_PORT, access_log=None, print=None)


if __name__ == "__main__":
    main()
