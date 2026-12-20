#!/usr/bin/env bash
# install.sh - install a FiveM or RedM server (FXServer + txAdmin) on a Linux server in one command.
#
# Downloads the recommended FXServer build from Cfx.re, runs it with txAdmin as a
# systemd service under its own user, installs MariaDB with a database ready for
# the txAdmin recipes, opens the firewall and sets up nightly backups.
# The same script, installed as fx-ctl, does status, PIN, logs, backup, update
# and uninstall.
#
# Debian 12/13, Ubuntu 22.04/24.04/26.04 (x86_64 only: FXServer has no arm64 build).
#
# Source: https://github.com/ACL-Cloud/fivem-server-installer
# License: MIT (c) ACLClouds

set -Eeuo pipefail

SCRIPT_VERSION="1.0.0"
REPO_URL="https://github.com/ACL-Cloud/fivem-server-installer"
# where fx-ctl is fetched from when the installer is piped into bash (the variable is for tests)
RAW_URL=${FX_INSTALLER_RAW_URL:-https://raw.githubusercontent.com/ACL-Cloud/fivem-server-installer/main/install.sh}
ABOUT_URL="https://aclclouds.com/en/games/fivem?utm_source=github&utm_medium=cli&utm_campaign=fivem-server-installer"
UA="fivem-server-installer/$SCRIPT_VERSION (+$REPO_URL)"
VERSIONS_API="https://changelogs-live.fivem.net/api/changelog/versions/linux/server"

# ---------------------------------------------------------------- paths
BASE=/opt/fivem
ARTIFACTS=$BASE/artifacts
CURRENT=$BASE/server          # symlink to the artifact in use
TXDATA=$BASE/txData
CONF=$BASE/installer.conf
ENV_DIR=/etc/fivem
ENV_FILE=$ENV_DIR/txhost.env
BACKUP_DIR=/var/backups/fivem
LOG_FILE=/var/log/fivem-server-installer.log
CLI_BIN=/usr/local/bin/fx-ctl
SERVICE=fivem
FX_USER=fivem

# -------------------------------------------------------------- options
ACTION=install
OPT_GAME=""
OPT_CHANNEL=""
OPT_PORT=""
OPT_TXA_PORT=""
OPT_KEEP=""
OPT_KEY=""
OPT_SLOTS=""
NO_DB=0
ASSUME_YES=0
PURGE=0

# ------------------------------------------- settings kept in $CONF
GAME=fivem            # fivem | redm
CHANNEL=recommended   # recommended | latest
BUILD=""
GAME_PORT=30120
TXA_PORT=40120
KEEP=7
DB=1
DB_NAME=fivem
DB_USER=fivem

if [[ -t 1 ]]; then B=$'\e[1m' G=$'\e[32m' Y=$'\e[33m' R=$'\e[31m' N=$'\e[0m'; else B="" G="" Y="" R="" N=""; fi

log()  { printf '%s\n' "$*" >>"$LOG_FILE" 2>/dev/null || true; }
say()  { printf '%s\n' "$*"; log "$*"; }
step() { printf '\n%s==> %s%s\n' "$B" "$*" "$N"; log "==> $*"; }
ok()   { printf '  %s✓%s %s\n' "$G" "$N" "$*"; log "ok: $*"; }
warn() { printf '  %s!%s %s\n' "$Y" "$N" "$*" >&2; log "warn: $*"; }
die()  { printf '%sError:%s %s\n' "$R" "$N" "$*" >&2; log "error: $*"; exit 1; }

usage() {
  cat <<EOF
${B}fivem-server-installer${N} $SCRIPT_VERSION - a FiveM or RedM server (FXServer + txAdmin) as a systemd service, in one command

Usage: sudo bash install.sh [options]
       sudo fx-ctl <status|pin|start|stop|restart|logs|backup|update|uninstall>

Install options (run again with other options to change an existing server):
  --game NAME          fivem (default) or redm: only that game's recipes in the txAdmin setup
  --channel NAME       recommended (default) or latest FXServer build
  --port N             game port, TCP and UDP (default 30120)
  --txadmin-port N     txAdmin web panel port (default 40120)
  --license-key KEY    your cfxk_... key from https://portal.cfx.re, filled in the txAdmin setup
  --max-slots N        refuse more than N player slots in server.cfg
  --no-db              do not install MariaDB (only for servers without ESX/QBCore)
  --keep N             nightly backups to keep (default 7)
  -y, --yes            no questions

Other actions:
  --status | --pin | --start | --stop | --restart | --logs
  --backup | --update [--channel latest] [--game redm] | --uninstall [--purge]
  -h, --help | --about

Examples:
  curl -fsSL $RAW_URL | sudo bash
  curl -fsSL $RAW_URL | sudo bash -s -- --license-key cfxk_xxxxxxxx --yes
  curl -fsSL $RAW_URL | sudo bash -s -- --game redm --yes
  sudo fx-ctl pin
  sudo fx-ctl update

Rather not run the server yourself? FiveM hosting from ACLClouds: $ABOUT_URL
EOF
}

parse_args() {
  while (($#)); do
    case $1 in
      --game) OPT_GAME=${2:?}; shift ;;
      --channel) OPT_CHANNEL=${2:?}; shift ;;
      --port) OPT_PORT=${2:?}; shift ;;
      --txadmin-port) OPT_TXA_PORT=${2:?}; shift ;;
      --license-key) OPT_KEY=${2:?}; shift ;;
      --max-slots) OPT_SLOTS=${2:?}; shift ;;
      --no-db) NO_DB=1 ;;
      --keep) OPT_KEEP=${2:?}; shift ;;
      -y|--yes) ASSUME_YES=1 ;;
      --status|status) ACTION=status ;;
      --pin|pin) ACTION=pin ;;
      --start|start) ACTION=start ;;
      --stop|stop) ACTION=stop ;;
      --restart|restart) ACTION=restart ;;
      --logs|logs) ACTION=logs ;;
      --backup|backup) ACTION=backup ;;
      --update|update) ACTION=update ;;
      --uninstall|uninstall) ACTION=uninstall ;;
      --purge) PURGE=1 ;;
      --about) ACTION=about ;;
      -h|--help|help) ACTION=help ;;
      *) die "unknown option: $1 (see --help)" ;;
    esac
    shift
  done
}

# ------------------------------------------------------------ helpers
need_root() { [[ $EUID -eq 0 ]] || die "run as root: sudo bash install.sh"; }

confirm() { # confirm "question" (default yes); reads the terminal even when the script is piped
  (( ASSUME_YES )) && return 0
  local a
  if [[ -t 0 ]]; then read -r -p "  $1 [Y/n] " a
  elif { : </dev/tty; } 2>/dev/null; then read -r -p "  $1 [Y/n] " a </dev/tty
  else return 0; fi
  [[ -z $a || $a =~ ^[Yy] ]]
}

detect_os() {
  [[ -r /etc/os-release ]] || die "unsupported system (no /etc/os-release)"
  # shellcheck disable=SC1091
  . /etc/os-release
  case "${ID:-} ${ID_LIKE:-}" in
    *debian*|*ubuntu*) ;;
    *) die "unsupported distribution: ${ID:-unknown} (Debian and Ubuntu only)" ;;
  esac
  command -v systemctl >/dev/null || die "systemd is required"
  [[ $(uname -m) == x86_64 ]] || die "unsupported CPU architecture: $(uname -m) (FXServer for Linux is x86_64 only)"
}

# A fresh VPS often runs unattended-upgrades or cloud-init apt at boot: wait for it.
wait_pkg_lock() {
  local waited=0
  while pgrep -x 'apt|apt-get|dpkg' >/dev/null 2>&1 || pgrep -f '/usr/bin/unattended-upgrade( |$)' >/dev/null 2>&1; do
    (( waited == 0 )) && say "  waiting for the system package manager to finish (automatic updates)..."
    (( waited >= 600 )) && die "the package manager has been busy for 10 minutes"
    sleep 5; waited=$((waited + 5))
  done
}

apt_install() {
  wait_pkg_lock
  DEBIAN_FRONTEND=noninteractive apt-get update -qq >>"$LOG_FILE" 2>&1
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$@" >>"$LOG_FILE" 2>&1 || die "could not install: $* (see $LOG_FILE)"
}

mem_mb() { awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo; }
disk_free_mb() { df -Pm "${1:-/}" | awk 'NR==2 {print $4}'; }
rand() { local s; s=$(head -c 2048 /dev/urandom | LC_ALL=C tr -dc 'A-Za-z0-9'); printf '%s' "${s:0:${1:-32}}"; }

public_ip() {
  local ip="" u
  for u in https://api.ipify.org https://icanhazip.com; do
    ip=$(curl -4 -fsS --max-time 6 "$u" 2>/dev/null | tr -d '[:space:]') || true
    [[ $ip =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] && { echo "$ip"; return; }
  done
  ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<NF;i++) if($i=="src") print $(i+1)}'
}

port_owner() { # prints the process listening on TCP port $1, empty if free
  ss -Hltnp "sport = :$1" 2>/dev/null | sed -n 's/.*users:(("\([^"]*\)".*/\1/p' | head -1
}

fetch() { curl -fsSL --retry 3 --retry-delay 2 --max-time 60 -A "$UA" "$@"; }

valid_port() { [[ $1 =~ ^[0-9]+$ ]] && (( $1 >= 1024 && $1 <= 65535 )); }

CONF_LOADED=0
load_conf() {
  [[ -f $CONF ]] || return 1
  # shellcheck disable=SC1090
  . "$CONF"
  CONF_LOADED=1
}

save_conf() {
  cat >"$CONF" <<EOF
# written by fivem-server-installer, read by fx-ctl
GAME=$GAME
CHANNEL=$CHANNEL
BUILD=$BUILD
GAME_PORT=$GAME_PORT
TXA_PORT=$TXA_PORT
KEEP=$KEEP
DB=$DB
DB_NAME=$DB_NAME
DB_USER=$DB_USER
EOF
  chmod 644 "$CONF"
}

# loads the settings once: a second load would undo options given on the command line
require_installed() { (( CONF_LOADED )) || load_conf || die "no FiveM server installed here ($CONF missing)"; }
is_running() { systemctl is-active --quiet "$SERVICE"; }
env_get() { [[ -f $ENV_FILE ]] || return 0; sed -n "s/^$1=//p" "$ENV_FILE" | tail -1; }

# ------------------------------------------------------------ install
apply_options() {
  load_conf || true
  [[ -n $OPT_GAME ]] && GAME=$OPT_GAME
  [[ $GAME == fivem || $GAME == redm ]] || die "--game must be fivem or redm"
  [[ -n $OPT_CHANNEL ]] && CHANNEL=$OPT_CHANNEL
  [[ $CHANNEL == recommended || $CHANNEL == latest ]] || die "--channel must be recommended or latest"
  [[ -n $OPT_PORT ]] && GAME_PORT=$OPT_PORT
  [[ -n $OPT_TXA_PORT ]] && TXA_PORT=$OPT_TXA_PORT
  [[ -n $OPT_KEEP ]] && KEEP=$OPT_KEEP
  valid_port "$GAME_PORT" || die "--port must be between 1024 and 65535"
  valid_port "$TXA_PORT" || die "--txadmin-port must be between 1024 and 65535"
  [[ $GAME_PORT != "$TXA_PORT" ]] || die "the game port and the txAdmin port must differ"
  [[ $TXA_PORT != 30120 ]] || die "txAdmin refuses port 30120 (it is the game port)"
  [[ $GAME_PORT != 40120 ]] || die "FXServer refuses port 40120 (it is the txAdmin port)"
  if ! [[ $KEEP =~ ^[0-9]+$ ]] || (( KEEP < 1 )); then die "--keep must be a number, at least 1"; fi
  [[ -z $OPT_SLOTS || $OPT_SLOTS =~ ^[0-9]+$ ]] || die "--max-slots must be a number"
  [[ -z $OPT_KEY || $OPT_KEY =~ ^cfxk_[A-Za-z0-9_]+$ ]] || die "--license-key must look like cfxk_xxxxxxxx (from https://portal.cfx.re)"
  (( NO_DB )) && DB=0
  return 0
}

check_resources() {
  local mem disk owner p
  mem=$(mem_mb); disk=$(disk_free_mb /)
  (( mem >= 1800 )) || warn "only ${mem} MB of RAM: FXServer with ESX or QBCore wants 4 GB or more"
  (( disk >= 4000 )) || die "only ${disk} MB free on /: at least 4 GB are needed (server files, database, backups)"
  for p in "$GAME_PORT" "$TXA_PORT"; do
    owner=$(port_owner "$p")
    [[ -z $owner || $owner == FXServer || $owner == ld-musl* ]] || die "TCP port $p is already used by $owner"
  done
  ok "${mem} MB RAM, ${disk} MB free, ports $GAME_PORT (game) and $TXA_PORT (txAdmin)"
}

resolve_build() { # -> NEW_BUILD NEW_URL NEW_TXA
  local json
  json=$(fetch "$VERSIONS_API") || die "could not reach the Cfx.re build list ($VERSIONS_API)"
  NEW_BUILD=$(jq -r --arg c "$CHANNEL" '.[$c] // empty' <<<"$json")
  NEW_URL=$(jq -r --arg c "${CHANNEL}_download" '.[$c] // empty' <<<"$json")
  NEW_TXA=$(jq -r --arg c "${CHANNEL}_txadmin" '.[$c] // empty' <<<"$json")
  [[ $NEW_BUILD =~ ^[0-9]+$ && $NEW_URL == https://* ]] || die "unexpected answer from the Cfx.re build list"
}

install_artifact() { # installs build $NEW_BUILD from $NEW_URL, keeps the previous one
  local dir=$ARTIFACTS/$NEW_BUILD tmp
  if [[ -x $dir/run.sh ]]; then ok "FXServer build $NEW_BUILD already downloaded"; return; fi
  tmp=$(mktemp -d)
  curl -fsSL --retry 3 --retry-delay 2 --max-time 900 -A "$UA" -o "$tmp/fx.tar.xz" "$NEW_URL" >>"$LOG_FILE" 2>&1 \
    || { rm -rf "$tmp"; die "download failed: $NEW_URL"; }
  mkdir -p "$tmp/x"
  tar -xJf "$tmp/fx.tar.xz" -C "$tmp/x" >>"$LOG_FILE" 2>&1 || { rm -rf "$tmp"; die "the FXServer archive is damaged"; }
  [[ -f $tmp/x/run.sh ]] || { rm -rf "$tmp"; die "the FXServer archive has no run.sh"; }
  mkdir -p "$ARTIFACTS"
  rm -rf "$dir"; mv "$tmp/x" "$dir"; rm -rf "$tmp"
  chmod 755 "$dir/run.sh"
  chown -R root:"$FX_USER" "$dir"; chmod -R g+rX,o-rwx "$dir"
  ok "FXServer build $NEW_BUILD (txAdmin ${NEW_TXA:-?}) in $dir"
}

prune_artifacts() { # keeps the build in use and the one before it
  local keep_n=0 d
  while IFS= read -r d; do
    keep_n=$((keep_n + 1))
    (( keep_n <= 2 )) && continue
    [[ $(basename "$d") == "$BUILD" ]] && continue
    rm -rf "$d"; log "removed old artifact $d"
  done < <(find "$ARTIFACTS" -mindepth 1 -maxdepth 1 -type d -printf '%T@ %p\n' | sort -rn | cut -d' ' -f2-)
}

setup_user() {
  id "$FX_USER" >/dev/null 2>&1 || useradd --system --home-dir "$BASE" --shell /usr/sbin/nologin "$FX_USER"
  install -d -o root -g "$FX_USER" -m 750 "$BASE"
  install -d -o "$FX_USER" -g "$FX_USER" -m 750 "$TXDATA"
}

setup_db() {
  (( DB )) || return 0
  if ! command -v mariadb >/dev/null; then
    say "  installing MariaDB..."
    apt_install mariadb-server
  fi
  systemctl enable --now mariadb >>"$LOG_FILE" 2>&1 || die "MariaDB does not start (see $LOG_FILE)"
  local pass
  pass=$(env_get TXHOST_DEFAULT_DBPASS)
  [[ -n $pass ]] || pass=$(rand 28)
  # The txAdmin recipes create their own database (the name is asked in the setup, prefilled with $DB_NAME):
  # the user gets every right on $DB_NAME and on databases starting with ${DB_NAME}_, nothing else.
  mariadb --protocol=socket <<EOF >>"$LOG_FILE" 2>&1 || die "could not create the database (see $LOG_FILE)"
CREATE DATABASE IF NOT EXISTS \`$DB_NAME\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS '$DB_USER'@'localhost' IDENTIFIED BY '$pass';
ALTER USER '$DB_USER'@'localhost' IDENTIFIED BY '$pass';
GRANT ALL PRIVILEGES ON \`$DB_NAME\`.* TO '$DB_USER'@'localhost';
GRANT ALL PRIVILEGES ON \`${DB_NAME}\_%\`.* TO '$DB_USER'@'localhost';
FLUSH PRIVILEGES;
EOF
  DB_PASS=$pass
  ok "MariaDB ready: database $DB_NAME, user $DB_USER (local only)"
}

write_env() {
  # txAdmin 8 reads its settings from TXHOST_* variables; only systemd and root can read this file.
  install -d -m 700 "$ENV_DIR"
  local key slots
  key=${OPT_KEY:-$(env_get TXHOST_DEFAULT_CFXKEY)}
  slots=${OPT_SLOTS:-$(env_get TXHOST_MAX_SLOTS)}
  {
    echo "# written by fivem-server-installer"
    echo "TXHOST_DATA_PATH=$TXDATA"
    echo "TXHOST_GAME_NAME=$GAME"
    echo "TXHOST_TXA_PORT=$TXA_PORT"
    echo "TXHOST_FXS_PORT=$GAME_PORT"
    echo "TXHOST_IGNORE_DEPRECATED_CONFIGS=true"
    if (( DB )); then
      echo "TXHOST_DEFAULT_DBHOST=127.0.0.1"
      echo "TXHOST_DEFAULT_DBPORT=3306"
      echo "TXHOST_DEFAULT_DBUSER=$DB_USER"
      echo "TXHOST_DEFAULT_DBPASS=${DB_PASS:-$(env_get TXHOST_DEFAULT_DBPASS)}"
      echo "TXHOST_DEFAULT_DBNAME=$DB_NAME"
    fi
    [[ -n $key ]] && echo "TXHOST_DEFAULT_CFXKEY=$key"
    [[ -n $slots ]] && echo "TXHOST_MAX_SLOTS=$slots"
  } >"$ENV_FILE.new"
  chmod 600 "$ENV_FILE.new"; mv -f "$ENV_FILE.new" "$ENV_FILE"
}

write_service() {
  cat >"/etc/systemd/system/$SERVICE.service" <<EOF
[Unit]
Description=FiveM server (FXServer + txAdmin, fivem-server-installer)
After=network-online.target mariadb.service
Wants=network-online.target

[Service]
User=$FX_USER
Group=$FX_USER
WorkingDirectory=$TXDATA
EnvironmentFile=$ENV_FILE
ExecStart=$CURRENT/run.sh
Restart=always
RestartSec=10
# txAdmin stops its FXServer itself: signal it alone, then clean up (with the whole group it hangs until the timeout)
KillMode=mixed
TimeoutStopSec=30
# txAdmin exits on SIGTERM by a signal of its own
SuccessExitStatus=SIGTERM SIGSEGV
LimitNOFILE=65535
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=full
ProtectHome=true
ReadWritePaths=$TXDATA

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
}

open_firewall() {
  if command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q '^Status: active'; then
    { ufw allow "$GAME_PORT"/tcp; ufw allow "$GAME_PORT"/udp; ufw allow "$TXA_PORT"/tcp; } >>"$LOG_FILE" 2>&1
    ok "UFW: opened $GAME_PORT (TCP and UDP) and $TXA_PORT (TCP)"
  fi
}

wait_ready() { # waits until txAdmin answers on its port
  local limit=${1:-180} t=0
  say "  waiting for txAdmin to answer..."
  while (( t < limit )); do
    if curl -fs -o /dev/null --max-time 3 "http://127.0.0.1:$TXA_PORT/"; then ok "txAdmin ready after about ${t}s"; return 0; fi
    is_running || break
    sleep 3; t=$((t + 3))
  done
  journalctl -u "$SERVICE" -n 30 --no-pager >&2 || true
  die "txAdmin did not answer on port $TXA_PORT (log above, full log: journalctl -u $SERVICE)"
}

current_pin() { # the 4-digit PIN txAdmin prints until the first admin account exists
  journalctl -u "$SERVICE" --no-pager -n 400 -o cat 2>/dev/null \
    | sed 's/\x1b\[[0-9;]*m//g' | grep -oE 'PIN[^0-9]{0,40}[0-9]{4}' | grep -oE '[0-9]{4}$' | tail -1 || true
}

has_admin() { [[ -s $TXDATA/admins.json ]]; }

install_cli() {
  # fx-ctl: this same script, kept on the server for status, PIN, backups and updates.
  local self=${BASH_SOURCE[0]:-}
  if [[ -n $self && -f $self ]]; then
    [[ $(readlink -f "$self") == "$CLI_BIN" ]] || install -m 755 "$self" "$CLI_BIN"
  else
    curl -fsSL -A "$UA" "$RAW_URL" -o "$CLI_BIN.partial" && mv -f "$CLI_BIN.partial" "$CLI_BIN" && chmod 755 "$CLI_BIN"
  fi
}

setup_backups() {
  install -d -m 700 "$BACKUP_DIR"
  cat >/etc/systemd/system/fivem-backup.service <<EOF
[Unit]
Description=FiveM backup (fivem-server-installer)
[Service]
Type=oneshot
ExecStart=$CLI_BIN --backup --yes
EOF
  cat >/etc/systemd/system/fivem-backup.timer <<'EOF'
[Unit]
Description=Nightly FiveM backup
[Timer]
OnCalendar=*-*-* 04:45:00
RandomizedDelaySec=20m
Persistent=true
[Install]
WantedBy=timers.target
EOF
  systemctl daemon-reload
  systemctl enable --now fivem-backup.timer >>"$LOG_FILE" 2>&1
  ok "backup every night at about 04:45, $KEEP kept, in $BACKUP_DIR"
}

game_label() { case ${GAME:-fivem} in redm) printf 'RedM' ;; *) printf 'FiveM' ;; esac; }

summary() {
  local ip pin
  ip=$(public_ip)
  printf '\n%sYour %s server is running.%s\n\n' "$B" "$(game_label)" "$N"
  printf '  %-14s %s\n' "txAdmin" "http://${ip:-YOUR-IP}:$TXA_PORT"
  printf '  %-14s %s\n' "Game" "${ip:-YOUR-IP}:$GAME_PORT (after the txAdmin setup)"
  printf '  %-14s %s\n' "FXServer" "build $BUILD ($CHANNEL)"
  printf '  %-14s %s\n' "Files" "$TXDATA"
  (( DB )) && printf '  %-14s %s\n' "Database" "MariaDB, $DB_NAME / $DB_USER (filled in the txAdmin setup)"
  if ! has_admin; then
    pin=$(current_pin)
    printf '\n  Next: open txAdmin, enter the PIN %s%s%s, link your Cfx.re account,\n' "$B" "${pin:-(sudo fx-ctl pin)}" "$N"
    if [[ $GAME == redm ]]; then
      printf '  then pick a RedM recipe. The database is already filled in.\n'
    else
      printf '  then pick a recipe (ESX Legacy, QBCore or a blank server). The database is already filled in.\n'
    fi
    printf '  You need a server key from https://portal.cfx.re (free).\n'
  fi
  cat <<EOF

  sudo fx-ctl status              state, build, last backup
  sudo fx-ctl pin                 the txAdmin setup PIN
  sudo fx-ctl backup | update | logs | restart

  Open TCP and UDP port $GAME_PORT and TCP port $TXA_PORT in your provider's firewall if it has one.

  Rather not run the server yourself? FiveM hosting from ACLClouds:
  $ABOUT_URL
EOF
}

do_install() {
  printf '%sfivem-server-installer %s%s  %s\n' "$B" "$SCRIPT_VERSION" "$N" "$REPO_URL"
  detect_os
  apply_options
  step "Checking the server"
  check_resources
  apt_install curl ca-certificates jq xz-utils tar iproute2
  step "Looking up the $CHANNEL FXServer build"
  resolve_build
  ok "build $NEW_BUILD, txAdmin ${NEW_TXA:-?}"
  if [[ -n $BUILD && $BUILD == "$NEW_BUILD" && -x $CURRENT/run.sh && $ACTION == update ]]; then
    # a game change still has to rewrite txhost.env and the saved settings
    local current_game; current_game=$(env_get TXHOST_GAME_NAME)
    [[ -n $current_game ]] || current_game=fivem
    if [[ $current_game == "$GAME" ]]; then
      ok "already on build $BUILD, nothing to update"; return 0
    fi
    say "  game changes from $current_game to $GAME"
  fi
  if [[ $ACTION == update ]] && is_running; then do_backup; fi
  step "Installing"
  setup_user
  install_artifact
  setup_db
  write_env
  BUILD=$NEW_BUILD
  ln -sfn "$ARTIFACTS/$BUILD" "$CURRENT"
  write_service
  save_conf
  install_cli
  setup_backups
  open_firewall
  prune_artifacts
  step "Starting the server"
  systemctl enable "$SERVICE" >>"$LOG_FILE" 2>&1
  systemctl restart "$SERVICE"
  wait_ready 240
  summary
}

# ------------------------------------------------------------ actions
do_status() {
  require_installed
  local state last size
  state=$(systemctl is-active "$SERVICE" 2>/dev/null || true)
  last=$(find "$BACKUP_DIR" -maxdepth 1 -name 'fivem-*.tar.gz' -printf '%TY-%Tm-%Td %TH:%TM  %f\n' 2>/dev/null | sort | tail -1 || true)
  size=$(du -sh "$TXDATA" 2>/dev/null | cut -f1 || true)
  printf '%-14s %s\n' "Service" "$state"
  printf '%-14s %s\n' "Game" "$GAME"
  printf '%-14s %s\n' "FXServer" "build $BUILD ($CHANNEL)"
  printf '%-14s %s\n' "txAdmin" "port $TXA_PORT$(curl -fs -o /dev/null --max-time 3 "http://127.0.0.1:$TXA_PORT/" && echo ", answering" || echo ", not answering")"
  printf '%-14s %s\n' "Game port" "$GAME_PORT"
  printf '%-14s %s\n' "Admin account" "$(has_admin && echo created || echo "not yet (sudo fx-ctl pin)")"
  (( DB )) && printf '%-14s %s\n' "Database" "$(systemctl is-active mariadb 2>/dev/null || true), $DB_NAME"
  printf '%-14s %s\n' "Server files" "${size:-?} in $TXDATA"
  printf '%-14s %s\n' "Last backup" "${last:-none yet}"
  printf '%-14s %s MB\n' "Disk free" "$(disk_free_mb /)"
}

do_pin() {
  require_installed
  if has_admin; then say "The txAdmin admin account already exists: log in at http://$(public_ip):$TXA_PORT"; return 0; fi
  local pin; pin=$(current_pin)
  [[ -n $pin ]] || die "no PIN in the recent log: restart the server (sudo fx-ctl restart) and run this again"
  say "txAdmin PIN: $pin  (http://$(public_ip):$TXA_PORT)"
}

backup_dbs() { # every database of the server user
  mariadb --protocol=socket -N -e "SELECT schema_name FROM information_schema.schemata WHERE schema_name = '$DB_NAME' OR schema_name LIKE '${DB_NAME}\_%'" 2>>"$LOG_FILE"
}

do_backup() {
  require_installed
  install -d -m 700 "$BACKUP_DIR"
  local stamp tmp out dbs
  stamp=$(date +%Y%m%d-%H%M%S)
  tmp=$(mktemp -d)
  out=$BACKUP_DIR/fivem-$stamp.tar.gz
  if (( DB )) && systemctl is-active --quiet mariadb; then
    dbs=$(backup_dbs | tr '\n' ' ')
    if [[ -n ${dbs// } ]]; then
      # shellcheck disable=SC2086
      mariadb-dump --protocol=socket --single-transaction --routines --events --databases $dbs >"$tmp/databases.sql" 2>>"$LOG_FILE" \
        || { rm -rf "$tmp"; die "database dump failed (see $LOG_FILE)"; }
    fi
  fi
  # txData holds server.cfg, resources, txAdmin admins and logs; the build cache is left out.
  local extra=()
  [[ -s $tmp/databases.sql ]] && extra=(-C "$tmp" databases.sql)
  tar -czf "$out.partial" --exclude='txData/cache' --exclude='*/cache/files' \
    -C "$BASE" txData "${extra[@]}" 2>>"$LOG_FILE" \
    || { rm -rf "$tmp" "$out.partial"; die "backup failed (see $LOG_FILE)"; }
  mv -f "$out.partial" "$out"; chmod 600 "$out"; rm -rf "$tmp"
  ok "backup written: $out ($(du -h "$out" | cut -f1))"
  find "$BACKUP_DIR" -maxdepth 1 -name 'fivem-*.tar.gz' -printf '%T@ %p\n' | sort -rn | tail -n +"$((KEEP + 1))" | cut -d' ' -f2- | xargs -r rm -f
}

do_update() {
  require_installed
  local old=$BUILD
  do_install
  [[ $BUILD != "$old" ]] && say "  Updated from build $old to $BUILD. The previous build is kept in $ARTIFACTS/$old."
  return 0
}

do_uninstall() {
  require_installed
  if (( PURGE )); then
    confirm "Remove the server, its files and its databases? Backups in $BACKUP_DIR are kept." || die "cancelled"
    if is_running; then do_backup; fi
  fi
  systemctl disable --now "$SERVICE" fivem-backup.timer >>"$LOG_FILE" 2>&1 || true
  rm -f "/etc/systemd/system/$SERVICE.service" /etc/systemd/system/fivem-backup.service /etc/systemd/system/fivem-backup.timer
  systemctl daemon-reload
  if (( PURGE )); then
    if (( DB )) && systemctl is-active --quiet mariadb; then
      local d
      for d in $(backup_dbs); do mariadb --protocol=socket -e "DROP DATABASE \`$d\`" >>"$LOG_FILE" 2>&1 || true; done
      mariadb --protocol=socket -e "DROP USER IF EXISTS '$DB_USER'@'localhost'" >>"$LOG_FILE" 2>&1 || true
    fi
    rm -rf "$BASE" "$ENV_DIR"
    userdel "$FX_USER" >>"$LOG_FILE" 2>&1 || true
    ok "server, files and databases removed; backups kept in $BACKUP_DIR"
  else
    ok "service removed; files kept in $TXDATA, database kept, backups in $BACKUP_DIR"
    say "  Run the installer again to bring the server back as it was."
  fi
  rm -f "$CLI_BIN"
}

on_error() { printf '%sError:%s line %s failed (exit %s). Details in %s\n' "$R" "$N" "$1" "$2" "$LOG_FILE" >&2; log "error: line $1 exit $2"; }

main() {
  trap 'on_error $LINENO $?' ERR
  parse_args "$@"
  case $ACTION in
    help) usage; exit 0 ;;
    about) echo "fivem-server-installer $SCRIPT_VERSION - $REPO_URL"; echo "Made by ACLClouds - $ABOUT_URL"; exit 0 ;;
  esac
  need_root
  touch "$LOG_FILE" 2>/dev/null && chmod 600 "$LOG_FILE"
  case $ACTION in
    install) do_install ;;
    update) do_update ;;
    status) do_status ;;
    pin) do_pin ;;
    start) require_installed; systemctl start "$SERVICE"; wait_ready 240 ;;
    stop) require_installed; systemctl stop "$SERVICE"; ok "server stopped" ;;
    restart) require_installed; systemctl restart "$SERVICE"; wait_ready 240 ;;
    logs) require_installed; journalctl -u "$SERVICE" -n 200 -f ;;
    backup) do_backup ;;
    uninstall) do_uninstall ;;
  esac
}

main "$@"
