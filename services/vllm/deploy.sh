#!/usr/bin/env bash
# Deploys or updates one vLLM model on this host, behind HTTPS with API keys. Safe to run
# again: each step skips work that is already done.
# Usage: services/vllm/deploy.sh <name> [--restart] [--no-test]
#   <name>      a file in services/vllm/models/, without .env (e.g. d3)
#   --restart   restart vLLM even if its service file did not change (e.g. after editing settings)
#   --no-test   skip the smoke tests at the end
# Needs: Ubuntu 24.04, an NVIDIA driver, sudo, and DATA_DIR on a large disk.
# Not done here: opening TCP 80 and 443 in the cloud security group.
set -euo pipefail
source "$(dirname "$(readlink -f "$0")")/env.sh"
source "$REPO_ROOT/common/caddy/setup.sh"

NAME_ARG=""; RESTART=0; TEST=1
for a in "$@"; do
  case "$a" in
    --restart) RESTART=1 ;;
    --no-test) TEST=0 ;;
    -*) sed -n '2,9p' "$0"; exit 1 ;;
    *) NAME_ARG="$a" ;;
  esac
done
[[ -n "$NAME_ARG" ]] || { sed -n '2,9p' "$0"; echo "Models: $(list_models | xargs)"; exit 1; }
load_vllm_config "$NAME_ARG"
SVC_USER="$(id -un)"
tmp="$(mktemp)"; trap 'rm -f "$tmp"' EXIT

step "Checks ($NAME: $MODEL)"
[[ "$SVC_USER" != root ]] || die "run as the normal user (e.g. ubuntu), not root; sudo is used where needed"
require_sudo
nvidia-smi --query-gpu=name,memory.total,memory.used --format=csv,noheader || die "no NVIDIA driver/GPU found"
[[ -d "$DATA_DIR" ]] || { sudo mkdir -p "$DATA_DIR" && sudo chown "$SVC_USER:" "$DATA_DIR"; }
[[ -w "$DATA_DIR" ]] || die "$DATA_DIR is not writable by $SVC_USER"
df -h "$DATA_DIR" | tail -1
mkdir -p "$DATA_DIR"/{hf-cache,vllm-cache,cache,uv-cache,logs}
# Each model needs its own port and public path.
MY_PORT="$PORT"; MY_ROUTE="$ROUTE"
for unit in /etc/systemd/system/vllm-*.service; do
  [[ -e "$unit" ]] || continue
  other="$(basename "$unit" .service)"; other="${other#vllm-}"
  [[ "$other" == "$NAME" || ! -f "$VLLM_DIR/models/$other.env" ]] && continue
  ( unset MODEL PORT ROUTE MAX_MODEL_LEN MAX_NUM_SEQS EXTRA_ARGS TESTS PROXY_PORT LOG_DIR
    load_vllm_config "$other"
    [[ "$PORT" != "$MY_PORT" && "$PROXY_PORT" != "$MY_PORT" ]] \
      || die "port $MY_PORT is already used by vllm-$other"
    [[ "$ROUTE" != "$MY_ROUTE" ]] || die "public path '/${ROUTE:+$ROUTE/}v1' is already used by vllm-$other"
  ) || exit 1
done
DOMAIN="$(public_domain)"; export DOMAIN
echo "Public URL: https://$DOMAIN/${ROUTE:+$ROUTE/}v1"

step "System packages"
apt_install "${PYTHON}-venv" curl openssl
caddy_setup
echo "ok"

step "Python environment ($DATA_DIR/.venv)"
VENV="$DATA_DIR/.venv"
[[ -x "$VENV/bin/python" ]] || "$PYTHON" -m venv "$VENV"
[[ -x "$VENV/bin/uv" ]] || "$VENV/bin/python" -m pip install -q uv
UV_CACHE_DIR="$DATA_DIR/uv-cache" "$VENV/bin/uv" pip install --python "$VENV/bin/python" \
  --torch-backend=auto -r "$VLLM_DIR/requirements.lock"
"$VENV/bin/vllm" --version 2>/dev/null | tail -1

step "API keys ($KEY_FILE)"
if [[ ! -s "$KEY_FILE" ]]; then
  NO_RESTART=1 "$VLLM_DIR/keys.sh" add user1 >/dev/null
  echo "created key 'user1'; see it with services/vllm/keys.sh show user1"
else
  echo "$(awk 'NF && $1 !~ /^#/' "$KEY_FILE" | wc -l) key(s) present"
fi

step "Service $SERVICE"
export NAME MODEL DATA_DIR VLLM_DIR SVC_USER
render_template "$VLLM_DIR/templates/vllm.service" > "$tmp"
if install_if_changed "$tmp" "/etc/systemd/system/$SERVICE.service"; then
  sudo systemctl daemon-reload; RESTART=1
fi
# A vLLM started by hand (not by systemd) holds the port and GPU memory.
for pid in $(pgrep -u "$SVC_USER" -f "bin/vllm serve" || true); do
  unit="$(ps -o unit= -p "$pid" 2>/dev/null | tr -d ' ')"
  [[ "$unit" == vllm-*.service ]] || die "vLLM process $pid is not managed by systemd; stop it first"
done
sudo systemctl enable -q "$SERVICE"
if ! systemctl is-active -q "$SERVICE"; then
  sudo systemctl start "$SERVICE"; echo "started"
elif ((RESTART)); then
  sudo systemctl restart "$SERVICE"; echo "restarted"
else
  echo "running, unchanged"
fi

step "Request log ($PROXY_SERVICE)"
PROXY_UNIT="/etc/systemd/system/$PROXY_SERVICE.service"
if [[ "${LOG_REQUESTS:-0}" == 1 ]]; then
  PROXY_CODE_HASH="$(cat "$VLLM_DIR/logproxy.py" "$VLLM_DIR/logproxy.sh" | sha256sum | cut -c1-12)"
  export PROXY_CODE_HASH PROXY_PORT PORT
  render_template "$VLLM_DIR/templates/vllm-proxy.service" > "$tmp"
  PROXY_RESTART=0
  if install_if_changed "$tmp" "$PROXY_UNIT"; then sudo systemctl daemon-reload; PROXY_RESTART=1; fi
  sudo systemctl enable -q "$PROXY_SERVICE"
  if ! systemctl is-active -q "$PROXY_SERVICE"; then sudo systemctl start "$PROXY_SERVICE"; echo "started"
  elif ((PROXY_RESTART)); then sudo systemctl restart "$PROXY_SERVICE"; echo "restarted"
  else echo "running, unchanged"; fi
  for i in $(seq 30); do
    curl -sf -m2 "http://127.0.0.1:$PROXY_PORT/__logproxy_health" >/dev/null && break
    ((i < 30)) || die "$PROXY_SERVICE did not start; see $DATA_DIR/logs/$PROXY_SERVICE.log"
    sleep 1
  done
  echo "logging to $LOG_DIR (kept $LOG_RETENTION_DAYS days); view with: services/vllm/history.sh $NAME -f"
  UPSTREAM_PORT="$PROXY_PORT"
else
  if [[ -e "$PROXY_UNIT" ]]; then
    sudo systemctl disable -q --now "$PROXY_SERVICE"; sudo rm -f "$PROXY_UNIT"; sudo systemctl daemon-reload
    echo "removed $PROXY_SERVICE (LOG_REQUESTS is not 1)"
  else
    echo "off (LOG_REQUESTS is not 1)"
  fi
  UPSTREAM_PORT="$PORT"
fi

step "HTTPS route"
# Only /v1/* is public, so vLLM's unauthenticated /metrics, /health and /docs stay private.
{
  echo "# Written by services/vllm/deploy.sh for $SERVICE ($MODEL)."
  echo "handle /${ROUTE:+$ROUTE/}v1/* {"
  [[ -n "$ROUTE" ]] && echo "	uri strip_prefix /$ROUTE"
  cat <<EOF
	reverse_proxy 127.0.0.1:$UPSTREAM_PORT {
		flush_interval -1
		transport http {
			read_timeout 10m
		}
	}
}
EOF
} > "$tmp"
caddy_route "$SERVICE" "$tmp"

step "Waiting for vLLM (the first start downloads the model, which can take a while)"
LOG="$DATA_DIR/logs/$SERVICE.log"
for ((i = 0; ; i += 10)); do
  curl -sf -m5 "http://127.0.0.1:$PORT/health" >/dev/null && { echo "healthy after ${i}s"; break; }
  systemctl is-active -q "$SERVICE" || die "$SERVICE stopped; see: tail -50 $LOG"
  ((i % 60 == 0)) && echo "  ${i}s: $(tail -1 "$LOG" 2>/dev/null | tr '\r' '\n' | tail -1 | cut -c1-100)"
  sleep 10
done

if ((TEST)); then
  step "Smoke tests (local)"
  "$VLLM_DIR/test.sh" "$NAME"
  step "Smoke tests (public)"
  if ! "$VLLM_DIR/test.sh" "$NAME" public; then
    echo "Public tests failed. Check the security group allows TCP 80 and 443, then:"
    echo "  sudo journalctl -u caddy -n 20    # certificate errors"
    exit 1
  fi
fi

echo
echo "Done. https://$DOMAIN/${ROUTE:+$ROUTE/}v1   Keys: services/vllm/keys.sh list"
