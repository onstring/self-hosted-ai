# vLLM service

Serves models with vLLM, one systemd service per model (`vllm-<name>`), behind HTTPS with API keys.

```
client --HTTPS--> Caddy :443 (Let's Encrypt, only /v1/*)
       --> log proxy 127.0.0.1:<port+1000> (records each request and response)
       --> vLLM 127.0.0.1:<port> (checks the API key)
```

## Deploy a model

You need:

- Ubuntu 24.04 with an NVIDIA driver (tested on a GRID A100D-80C vGPU, driver 580)
- a large disk at `/mnt` (the Decision 3.0 27B model, venv and caches use about 60 GB)
- TCP 80 and 443 open in the cloud security group (80 is only for the certificate check)

```bash
services/vllm/deploy.sh d3
```

The first run installs the system packages, Caddy and the pinned Python packages, creates one API key (`user1`), and starts the model. It then waits for the model to download and load, and runs smoke tests locally and over HTTPS. Read the key with `services/vllm/keys.sh show user1`.

You can run `deploy.sh` again at any time: steps that are already done are skipped, and vLLM restarts only if its service file changed. Add `--restart` after changing a model's settings.

## Models

Each file in `models/` is a model you can deploy, by its file name without `.env`:

| File | Model | Public URL |
|---|---|---|
| `d3.env` | `vllm-sr/d3` (27B) | `https://<domain>/v1` |

To add one, copy `models/_template.env` to `models/<name>.env`, set the model, a unique `PORT` and `ROUTE`, and any limits, then run `deploy.sh <name>`. A model with `ROUTE=chat` is served at `https://<domain>/chat/v1`.

Several models can run at once if they fit in GPU memory together. Decision 3.0 27B uses most of an 80 GB GPU, so it can't share one.

## Settings

Most specific first; the first one to set a value wins:

1. environment variables
2. `models/<name>.local.env` (git-ignored)
3. `config.local.env` at the repo root (git-ignored, for this host)
4. `models/<name>.env`
5. `services/vllm/config.env` (data folder, Python version, GPUs per model)
6. `config.env` at the repo root (`DOMAIN`)

Keep `MAX_MODEL_LEN`, `MAX_NUM_SEQS` and `EXTRA_ARGS` in `d3.env` as they are unless you re-check GPU memory. With vLLM's defaults, the 27B model runs out of memory on an 80 GB GPU.

## API keys

All models on a host share one key file, `/mnt/vllm/api-keys` (mode 600, never in git).

```bash
services/vllm/keys.sh list               # labels
services/vllm/keys.sh add alice          # prints the new key; restarts running models
services/vllm/keys.sh show alice
services/vllm/keys.sh revoke alice       # restarts running models
```

vLLM reads keys only at startup, so adding or revoking one restarts each running model (about a minute each). To keep the same keys on a new VM, copy the key file across securely before deploying.

## Request history

Every public request and its response is recorded in full, including the text users send, by a small proxy in front of vLLM (`logproxy.py`, service `vllm-<name>-proxy`). Records go to one file per day in `/mnt/vllm/logs/requests/<name>/` (mode 600). Each record has the time, the key's label (never the key), the caller's IP address, the path, the status, the duration, and the request and response bodies.

```bash
services/vllm/history.sh d3 -f               # follow new requests live (Ctrl-C to stop)
services/vllm/history.sh d3                  # the last 20 requests today
services/vllm/history.sh d3 --user user2 --state --days 7
services/vllm/history.sh d3 --show <id>      # one request and response in full
services/vllm/history.sh d3 --json | jq .    # raw records
```

The output looks like this (`-` = no key, `?` = unknown key):

```
22:29:27  user2      203.0.113.9     200    0.09s  /v1/systemone   team=identity  outage=0.83  [57d9a82441bb]
22:29:27  ?          198.51.100.7    401    0.00s  /v1/models      Unauthorized  [e8471860a419]
```

Filter with `--user user2` or `--ip <address>`.

Times are shown in your timezone: set `TZ`, for example `TZ=Australia/Sydney services/vllm/history.sh d3 -f`.

Settings in `config.env`:
- `LOG_REQUESTS`: 1 to record, or 0 to turn the proxy off
- `LOG_RETENTION_DAYS`: how many days of files to keep; older ones are deleted automatically (default 30)
- `LOG_MAX_BODY`: bodies larger than this many bytes are cut short (default 1 MB)

Run `deploy.sh <name>` after changing them. Tell users their requests are recorded, and check your organisation's data policies.

## Data folder (`/mnt/vllm`)

| Path | Contents |
|---|---|
| `.venv/` | Python environment with vLLM |
| `hf-cache/` | Downloaded model weights |
| `vllm-cache/`, `cache/`, `uv-cache/` | Compile and package caches |
| `logs/vllm-<name>.log` | vLLM log per model |
| `logs/requests/<name>/` | Request history, one file per day |
| `api-keys` | API keys |

## Operations

| Task | Command |
|---|---|
| Status | `systemctl status vllm-d3 caddy` |
| Log | `tail -f /mnt/vllm/logs/vllm-d3.log` |
| Caddy and certificate log | `sudo journalctl -u caddy -n 50` |
| Smoke tests | `services/vllm/test.sh d3` (local), `services/vllm/test.sh d3 public` |
| Restart | `sudo systemctl restart vllm-d3` |
| Remove a model | `sudo systemctl disable --now vllm-<name>`, then delete `/etc/systemd/system/vllm-<name>.service` and `/etc/caddy/routes/vllm-<name>.caddy` and run `sudo systemctl reload caddy` |

## Upgrading vLLM

On a test VM: `uv pip install -U vllm --torch-backend=auto`, check each model still fits in GPU memory, then `uv pip freeze > requirements.lock` (without the `uv` line) and commit it.

## Files

| File | Purpose |
|---|---|
| `deploy.sh` | Install and update one model |
| `start.sh` | Starts vLLM; run by the systemd service |
| `keys.sh` | API keys for all models |
| `logproxy.py`, `logproxy.sh` | Request log proxy; run by the `vllm-<name>-proxy` service |
| `history.sh`, `history.py` | View the request history |
| `test.sh`, `tests/` | Smoke tests: `chat` (`/v1/chat/completions`), `decision` (`/v1/systemone`) |
| `env.sh` | Settings loading |
| `config.env`, `models/` | Settings |
| `templates/` | systemd units, filled in by `deploy.sh` |
| `requirements.lock` | Exact Python packages (vLLM 0.35.0, torch 2.14.0+cu132) |
