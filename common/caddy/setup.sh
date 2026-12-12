# Caddy helpers for service deploy scripts. Source after common/lib.sh.
#   caddy_setup                 install Caddy and the main Caddyfile for $DOMAIN
#   caddy_route NAME FILE       install FILE as /etc/caddy/routes/NAME.caddy and reload

CADDY_ROUTES=/etc/caddy/routes

caddy_setup() {
  if ! command -v caddy >/dev/null; then
    apt_install curl gnupg debian-keyring debian-archive-keyring
    curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' \
      | sudo gpg --batch --yes --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
    curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' \
      | sudo tee /etc/apt/sources.list.d/caddy-stable.list >/dev/null
    apt_install caddy
  fi
  sudo mkdir -p "$CADDY_ROUTES"
  local tmp; tmp="$(mktemp)"
  render_template "$REPO_ROOT/common/caddy/Caddyfile" > "$tmp"
  if install_if_changed "$tmp" /etc/caddy/Caddyfile; then CADDY_RELOAD=1; fi
  rm -f "$tmp"
  sudo systemctl enable -q --now caddy
}

caddy_route() { # name file
  local dest="$CADDY_ROUTES/$1.caddy"
  if install_if_changed "$2" "$dest"; then CADDY_RELOAD=1; fi
  if [[ "${CADDY_RELOAD:-0}" == 1 ]]; then
    caddy_validate || { sudo rm -f "$dest"; die "Caddy config invalid after adding $dest; removed it"; }
    sudo systemctl reload-or-restart caddy
    CADDY_RELOAD=0
  else
    echo "unchanged"
  fi
}

caddy_validate() {
  sudo caddy validate --adapter caddyfile --config /etc/caddy/Caddyfile >/dev/null 2>&1 \
    || { sudo caddy validate --adapter caddyfile --config /etc/caddy/Caddyfile 2>&1 | tail -3 >&2; return 1; }
}
