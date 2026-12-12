# Shared helpers for every service in this repo. Source it; don't run it.
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

step() { echo; echo "==> $*"; }
die() { echo "ERROR: $*" >&2; exit 1; }

# load_env FILE...  Reads KEY=value lines. The first source to set a key wins, and values
# already in the environment beat every file, so list files from most to least specific.
# Bash array values (KEY=(a b)) are allowed but can't be overridden from the environment.
load_env() {
  local f line key
  for f in "$@"; do
    [[ -f "$f" ]] || continue
    while IFS= read -r line; do
      [[ "$line" =~ ^[[:space:]]*([A-Z_][A-Z0-9_]*)= ]] || continue
      key="${BASH_REMATCH[1]}"
      [[ -n "${!key+x}" ]] && continue
      eval "$line"
      [[ "$(declare -p "$key" 2>/dev/null)" == "declare -a"* ]] || export "$key"
    done < "$f"
  done
}

# Host-wide settings: config.local.env (git-ignored) beats config.env.
load_host_config() { load_env "$REPO_ROOT/config.local.env" "$REPO_ROOT/config.env"; }

# Prints the public HTTPS hostname: $DOMAIN, or <public-ip-with-dashes>.sslip.io.
public_domain() {
  if [[ -n "${DOMAIN:-}" ]]; then echo "$DOMAIN"; return; fi
  local ip
  ip="$(curl -s -m5 https://checkip.amazonaws.com || true)"
  [[ "$ip" =~ ^[0-9]+(\.[0-9]+){3}$ ]] || { echo "Cannot find public IP; set DOMAIN in config.local.env" >&2; return 1; }
  echo "${ip//./-}.sslip.io"
}

require_sudo() { sudo -n true 2>/dev/null || sudo true || die "sudo access is needed"; }

# render_template FILE  Replaces each @NAME@ with the value of $NAME; fails on unset names.
render_template() {
  local out name
  out="$(<"$1")"
  for name in $(grep -oE '@[A-Z_][A-Z0-9_]*@' "$1" | sort -u | tr -d @); do
    [[ -n "${!name+x}" ]] || die "$1 uses @$name@ but \$$name is not set"
    out="${out//@$name@/${!name}}"
  done
  printf '%s\n' "$out"
}

# install_if_changed SRC DEST [MODE]  Copies with sudo only if different. Returns 0 if changed.
install_if_changed() {
  if sudo cmp -s "$1" "$2" 2>/dev/null; then return 1; fi
  sudo install -D -m "${3:-644}" "$1" "$2"; echo "updated $2"
}

# apt_install PKG...  Installs only what is missing.
apt_install() {
  local need=() p
  for p in "$@"; do dpkg -s "$p" >/dev/null 2>&1 || need+=("$p"); done
  ((${#need[@]})) || return 0
  sudo apt-get update -qq
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "${need[@]}"
}
