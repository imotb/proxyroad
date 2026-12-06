#!/usr/bin/env bash
# ProxyRoad - Smart Proxy & Tor Utility
# Interactive installer for Ubuntu and Debian. English-only TUI.
# Network safety: never edits firewall rules or SSH daemon configuration.
set -Eeuo pipefail
IFS=$'\n\t'

APP="proxyroad"
PROXYROAD_VERSION="2.0.3"
ETC="/etc/proxyroad"
STATE="/var/lib/proxyroad"
LOG="/var/log/proxyroad.log"
LOCK_FILE="/run/${APP}.lock"
CLI_ACTION=""
CLI_FULL=0
CLI_NAME=""
CLI_FROM=""
CLI_VALUE=""
CLI_MODE=""
CLI_INTERVAL=""
CLI_JSON=0
CONFIG_DIR="$ETC/configs"
CONFIG_INDEX="$CONFIG_DIR/index.json"
SUB_DIR="$ETC/subscriptions"
SUB_INDEX="$SUB_DIR/index.json"
SUB_TIMER="proxyroad-sub-update.timer"
SUB_SERVICE="proxyroad-sub-update.service"
HIDDIFY_UNIT="proxyroad-hiddify.service"
HIDDIFY_UA="HiddifyNext/4.0.0(linux) like ClashMeta v2ray sing-box"
LAST_CONFIG_ERROR=""
TOR_UNIT="proxyroad-tor.service"
TOR_DATA="/var/lib/tor-proxyroad"
TORRC="$TOR_DATA/torrc"
TRIPLEBIT_URL="https://www.triplebit.org/bridges/"
SOURCES=(
  "https://raw.githubusercontent.com/hiddify/hiddify-app/refs/heads/main/test.configs/warp"
  "https://raw.githubusercontent.com/patterniha/Free-Configs/refs/heads/main/configs.txt"
  "https://raw.githubusercontent.com/hiddify/hiddify-app/refs/heads/main/test.configs/mahsa"
  "https://raw.githubusercontent.com/4n0nymou3/multi-proxy-config-fetcher/refs/heads/main/configs/proxy_configs.txt"
)
SOURCE_NAMES=("Hiddify WARP test config" "Patterniha Free Configs" "Hiddify Mahsa test config" "Multi Proxy Config Fetcher")
RED=$'\033[31m'; GREEN=$'\033[32m'; YELLOW=$'\033[33m'; CYAN=$'\033[36m'; RESET=$'\033[0m'

log(){ printf '[%s] %s\n' "$(date -Is)" "$*" | tee -a "$LOG"; }
die(){ echo -e "${RED}ERROR:${RESET} $*" >&2; exit 1; }
info(){ echo -e "${CYAN}[*]${RESET} $*"; }
ok(){ echo -e "${GREEN}[+]${RESET} $*"; }
warn(){ echo -e "${YELLOW}[!]${RESET} $*"; }
have(){ command -v "$1" >/dev/null 2>&1; }
port_in_use(){
  local p="$1"
  ss -lnt 2>/dev/null | awk '{print $4}' | grep -Eq "[:.]${p}$"
}
find_free_port(){
  local start="${1:-9052}" exclude="${2:-}" p
  for ((p=start; p<start+100; p++)); do
    [[ "$p" == "$exclude" ]] && continue
    if ! port_in_use "$p"; then
      echo "$p"
      return 0
    fi
  done
  return 1
}
distro_tor_present(){
  local unit
  for unit in tor@default.service tor.service; do
    if systemctl is-enabled --quiet "$unit" 2>/dev/null || systemctl is-active --quiet "$unit" 2>/dev/null; then
      return 0
    fi
  done
  return 1
}
select_tor_socks_port(){
  local current_proxyroad_port="" candidate="" choice
  if [[ -r "$TORRC" ]]; then
    current_proxyroad_port=$(awk '/^SocksPort[[:space:]]+127\.0\.0\.1:/ {sub(/^127\.0\.0\.1:/,"",$2); print $2; exit}' "$TORRC" || true)
  fi
  # If ProxyRoad Tor already owns 9050 and distro Tor is not enabled/active, keep 9050.
  if ! distro_tor_present; then
    if ! port_in_use 9050 || { [[ "$current_proxyroad_port" == "9050" ]] && systemctl is-active --quiet "$TOR_UNIT" 2>/dev/null; }; then
      echo "9050"
      return 0
    fi
  fi
  # Find a free isolated port starting at 9052 (allow reusing existing ProxyRoad port if active).
  if [[ -n "$current_proxyroad_port" && "$current_proxyroad_port" != "9050" ]] && systemctl is-active --quiet "$TOR_UNIT" 2>/dev/null; then
    candidate="$current_proxyroad_port"
  else
    candidate=$(find_free_port 9052) || return 1
  fi
  if distro_tor_present; then
    choice=$(menu "Tor Port Conflict Detected" "Distribution Tor (tor@default.service) is enabled or active and reserves 127.0.0.1:9050.\nProxyRoad recommends using an isolated SocksPort (127.0.0.1:${candidate})." \
      "1" "Use isolated port 127.0.0.1:${candidate} (Recommended)" \
      "2" "Disable distribution Tor service and use 127.0.0.1:9050") || return 1
    if [[ "$choice" == "2" ]]; then
      if confirm "Confirm Disabling Distribution Tor" "ProxyRoad did not create tor@default.service / tor.service.\nDisable and stop the distribution Tor service so ProxyRoad can use 127.0.0.1:9050?"; then
        systemctl disable --now tor@default.service tor.service 2>/dev/null || true
        if ! port_in_use 9050; then
          echo "9050"
          return 0
        fi
        warn "Port 9050 is still in use; falling back to 127.0.0.1:${candidate}."
      fi
    fi
  else
    msg "Tor Port Notice" "Port 9050 is already in use on this host.\nProxyRoad will use isolated SOCKS5 port 127.0.0.1:${candidate}." || true
  fi
  echo "$candidate"
}

usage(){
  cat <<EOF
ProxyRoad (Smart Proxy & Tor Utility) v$PROXYROAD_VERSION
Usage: $0 [OPTIONS]

Options:
  --version, -V         Print version and exit
  --help, -h            Show this help and exit
  --action <name>       Run a non-interactive action and exit:
                          snapshot, network-report, status, verify-cli,
                          start-hiddify, stop-hiddify, restart-hiddify,
                          start-tor, stop-tor, restart-tor,
                          tun-rollback, uninstall,
                          config-list, config-import, config-activate,
                          config-validate, config-delete, test-nodes,
                          select-best, sub-list, sub-add, sub-update,
                          sub-update-all, sub-diff, sub-merge,
                          sub-autoupdate, sub-delete
  --name <name>         Config/subscription name for actions
  --from <source>       Import source: url, links, file, paste
  --value <val>         Import value (URL, file path, or text)
  --mode <mode>         select-best (static|urltest) or sub-autoupdate (on|off)
  --interval <dur>      Interval for urltest (default 3m) or sub-autoupdate (default 12h)
  --json                With --action status (or 'proxyroad status --json'), output JSON
  --full                With --action uninstall, also remove $ETC

Environment Variables:
  PROXYROAD_TOR_WAIT_SEC     Max seconds to wait for Tor bootstrap (default: 90)
  PROXYROAD_START_WAIT_SEC   Max seconds to wait for Hiddify readiness (default: 60)
  PROXYROAD_TEST_URL         Probe URL for per-node latency tests
  PROXYROAD_TEST_TIMEOUT     Per-probe timeout seconds (default: 5)
  PROXYROAD_SKIP_EGRESS      Set to 1 to skip external IP checks in status
  PROXYROAD_EGRESS_TIMEOUT   Timeout seconds for proxy/Tor egress checks (default: 4)
EOF
}
parse_args(){
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --version|-V)
        echo "$APP $PROXYROAD_VERSION"
        exit 0
        ;;
      --help|-h)
        usage
        exit 0
        ;;
      --action)
        [[ $# -ge 2 ]] || die "--action requires a value."
        CLI_ACTION="$2"
        shift 2
        ;;
      --name)
        [[ $# -ge 2 ]] || die "--name requires a value."
        CLI_NAME="$2"
        shift 2
        ;;
      --from)
        [[ $# -ge 2 ]] || die "--from requires a value."
        CLI_FROM="$2"
        shift 2
        ;;
      --value)
        [[ $# -ge 2 ]] || die "--value requires a value."
        CLI_VALUE="$2"
        shift 2
        ;;
      --mode)
        [[ $# -ge 2 ]] || die "--mode requires a value."
        CLI_MODE="$2"
        shift 2
        ;;
      --interval)
        [[ $# -ge 2 ]] || die "--interval requires a value."
        CLI_INTERVAL="$2"
        shift 2
        ;;
      --json)
        CLI_JSON=1
        shift
        ;;
      --full)
        CLI_FULL=1
        shift
        ;;
      status)
        CLI_ACTION="status"
        shift
        ;;
      *)
        die "Unknown option: $1 (try --help)"
        ;;
    esac
  done
}
ensure_logrotate(){
  cat > "/etc/logrotate.d/$APP" <<EOF
$LOG {
  weekly
  rotate 8
  compress
  delaycompress
  missingok
  notifempty
  create 0600 root root
}
EOF
  chmod 644 "/etc/logrotate.d/$APP"
}
acquire_lock(){
  if have flock; then
    exec 9>"$LOCK_FILE"
    flock -n 9 || die "Another $APP instance is already running (lock: $LOCK_FILE)."
  fi
}
ensure_deps(){
  local missing=0 cmd
  for cmd in whiptail curl jq ip pgrep lsof less flock; do
    if ! have "$cmd"; then
      missing=1
      break
    fi
  done
  if (( missing == 1 )) || [[ ! -e /etc/ssl/certs/ca-certificates.crt ]]; then
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    apt-get install -y -qq whiptail curl ca-certificates jq iproute2 procps lsof less util-linux >/dev/null
  fi
  have whiptail || die "whiptail could not be installed."
}
init_env(){
  [[ $EUID -eq 0 ]] || die "Run this installer as root: sudo bash install.sh"
  [[ -r /etc/os-release ]] || die "Cannot identify operating system."
  # shellcheck disable=SC1091
  . /etc/os-release
  [[ ${ID:-} == ubuntu || ${ID:-} == debian ]] || die "Supported systems: Ubuntu and Debian only."
  [[ -d /run/systemd/system ]] || die "systemd is required."
  mkdir -p "$ETC" "$STATE"
  chmod 700 "$ETC"
  if [[ -d "$STATE/hiddify" ]] && id -u proxyroad-core >/dev/null 2>&1; then
    chmod 711 "$STATE"
  else
    chmod 700 "$STATE"
  fi
  touch "$LOG"
  chmod 600 "$LOG"
  if [[ "$CLI_ACTION" != "status" ]]; then
    acquire_lock
  fi
  ensure_logrotate
  ensure_deps
  if [[ -f "${BASH_SOURCE[0]}" ]]; then
    local self_path
    self_path=$(readlink -f "${BASH_SOURCE[0]}" 2>/dev/null || echo "${BASH_SOURCE[0]}")
    if [[ "$self_path" != /tmp/* ]] && { [[ ! -e /usr/local/bin/proxyroad ]] || ! grep -Fq "$self_path" /usr/local/bin/proxyroad 2>/dev/null; }; then
      cat > /usr/local/bin/proxyroad <<EOF
#!/usr/bin/env bash
exec bash $(printf '%q' "$self_path") "\$@"
EOF
      chmod 755 /usr/local/bin/proxyroad 2>/dev/null || true
    fi
  fi
}

banner(){
  clear || true
  echo -e "${CYAN}"
  cat <<'ART'
 ____  ____   _____  ____   ______   ___    _    ____
|  _ \|  _ \ / _ \ \/ /\ \ / /  _ \ / _ \  / \  |  _ \
| |_) | |_) | | | \  /  \ V /| |_) | | | |/ _ \ | | | |
|  __/|  _ <| |_| /  \   | | |  _ <| |_| / ___ \| |_| |
|_|   |_| \_\\___/_/\_\  |_| |_| \_\\___/_/   \_\____/

 Smart Proxy & Tor Utility
ART
  echo -e "${RESET}"
  echo "Server Edition | Ubuntu / Debian | systemd"
  echo "OS: ${PRETTY_NAME:-unknown} | Kernel: $(uname -r) | Arch: $(uname -m)"
  echo
}
menu(){ local title="$1" prompt="$2"; shift 2; whiptail --title "$title" --menu "$prompt" 20 78 10 "$@" 3>&1 1>&2 2>&3; }
msg(){ whiptail --title "$1" --msgbox "$2" 14 78 || true; }
confirm(){ whiptail --title "$1" --yesno "$2" 14 78; }
confirm_no(){ whiptail --defaultno --title "$1" --yesno "$2" 14 78; }
input(){ whiptail --title "$1" --inputbox "$2" 12 78 "$3" 3>&1 1>&2 2>&3; }
password(){ whiptail --title "$1" --passwordbox "$2" 12 78 3>&1 1>&2 2>&3; }

snapshot(){
  local stamp backup
  stamp=$(date +%Y%m%d-%H%M%S)
  backup="/var/backups/proxyroad/$stamp"
  mkdir -p "$backup"
  ip -brief address > "$backup/ip-address.txt" 2>&1 || true
  ip route show table all > "$backup/routes.txt" 2>&1 || true
  ip rule show > "$backup/ip-rules.txt" 2>&1 || true
  ss -lntup > "$backup/listeners.txt" 2>&1 || true
  systemctl list-units --type=service --state=running > "$backup/services.txt" 2>&1 || true
  (ufw status verbose || true) > "$backup/ufw.txt" 2>&1
  (nft list ruleset || true) > "$backup/nft.txt" 2>&1
  if have docker && docker info >/dev/null 2>&1; then docker ps --no-trunc > "$backup/docker.txt" 2>&1 || true; fi
  echo "$backup"
}
install_tun_rollback_cmd(){
  cat > /usr/local/bin/proxyroad-tun-rollback <<EOF
#!/usr/bin/env bash
set -euo pipefail
case "\${1:-}" in
  --now)
    systemctl stop proxyroad-tun-rollback.timer 2>/dev/null || true
    systemctl stop proxyroad-tun-rollback.service 2>/dev/null || true
    systemctl stop "$HIDDIFY_UNIT" 2>/dev/null || true
    systemctl reset-failed proxyroad-tun-rollback.service proxyroad-tun-rollback.timer 2>/dev/null || true
    echo "Stopped $HIDDIFY_UNIT immediately."
    ;;
  --cancel)
    systemctl stop proxyroad-tun-rollback.timer 2>/dev/null || true
    systemctl stop proxyroad-tun-rollback.service 2>/dev/null || true
    systemctl reset-failed proxyroad-tun-rollback.service proxyroad-tun-rollback.timer 2>/dev/null || true
    echo "Cancelled pending TUN rollback timer."
    ;;
  --help|-h)
    echo "Usage: proxyroad-tun-rollback [--now|--cancel]"
    echo "Schedules a 120-second rollback timer to stop $HIDDIFY_UNIT."
    ;;
  *)
    systemctl stop proxyroad-tun-rollback.timer 2>/dev/null || true
    systemctl stop proxyroad-tun-rollback.service 2>/dev/null || true
    systemctl reset-failed proxyroad-tun-rollback.service proxyroad-tun-rollback.timer 2>/dev/null || true
    systemd-run --unit=proxyroad-tun-rollback --on-active=120s /usr/bin/systemctl stop "$HIDDIFY_UNIT" >/dev/null
    echo "Scheduled 120-second TUN rollback timer for $HIDDIFY_UNIT."
    ;;
esac
EOF
  chmod 755 /usr/local/bin/proxyroad-tun-rollback
}
network_report(){
  local sshports report
  sshports=$(ss -lntp 2>/dev/null | awk '/sshd/ {print $4}' | sed -E 's/.*:([0-9]+)$/\1/' | sort -nu | paste -sd, -)
  report="SSH listening port(s): ${sshports:-not detected}\n\nListening sockets:\n$(ss -lntup | head -n 22)\n\nUFW: $(ufw status 2>/dev/null | head -n1 || echo unavailable)"
  if have docker && docker info >/dev/null 2>&1; then report+="\n\nRunning Docker containers:\n$(docker ps --format '{{.Names}} {{.Ports}}' | head -n 12)"; fi
  msg "Network Safety Check" "$report\n\nProxyRoad will not edit SSH, UFW, nftables or iptables rules."
}
find_hiddify_core(){
  local candidate
  for candidate in "$(command -v hiddify-core 2>/dev/null || true)" /usr/bin/hiddify-core /usr/local/bin/hiddify-core; do
    if [[ -n "$candidate" && -x "$candidate" ]]; then
      echo "$candidate"
      return 0
    fi
  done
  return 1
}
verify_hiddify_cli(){
  local core="$1" ver_out help_out
  ver_out=$("$core" version 2>&1 || true)
  help_out=$("$core" run --help 2>&1 || true)
  if ! grep -q -- '--in-proxy-port' <<< "$help_out" || ! grep -qE -- '(-c, --config|--config)' <<< "$help_out"; then
    warn "Incompatible hiddify-core CLI (${ver_out:-unknown version}): missing '-c, --config' or '--in-proxy-port' in 'run --help'."
    msg "Incompatible hiddify-core" "Found binary at $core (${ver_out:-unknown version}), but 'run --help' is missing '-c, --config' or '--in-proxy-port' (note: some v4.x builds lacked -c).\nInstall hiddify-core v5.9+ and try again."
    return 1
  fi
  info "Verified CLI contract: $(head -n1 <<< "$ver_out")"
  return 0
}
hiddify_is_ready(){
  local mode="$1" port="$2"
  systemctl is-active --quiet "$HIDDIFY_UNIT" 2>/dev/null || return 1
  if [[ "$mode" == "3" ]]; then
    if port_in_use "$port"; then
      return 0
    fi
    ip -brief link show 2>/dev/null | grep -qE '^tun[0-9]+' && { port_in_use 16756 || port_in_use 17078; }
    return $?
  fi
  port_in_use "$port"
}
capture_hiddify_failure_log(){
  local start_ts="$1" lastlog="/var/log/proxyroad-hiddify-lastlog.txt" full_log="" filtered=""
  full_log=$(journalctl -u "$HIDDIFY_UNIT" --since "$start_ts" --no-pager 2>/dev/null || true)
  if [[ -z "$full_log" ]]; then
    full_log=$(journalctl -u "$HIDDIFY_UNIT" -n 200 --no-pager 2>/dev/null || true)
  fi
  {
    printf '=== ProxyRoad Hiddify Log (%s) ===\n' "$(date -Is)"
    printf '%s\n' "$full_log"
  } >> "$lastlog"
  chmod 600 "$lastlog" 2>/dev/null || true
  filtered=$(printf '%s\n' "$full_log" \
    | grep -vE '\[timing\]|^$' \
    | grep -iE 'error|fail|fatal|panic|denied|refused|timeout|listen|bind|tun|dns' \
    | tail -n 20 || true)
  if [[ -z "$filtered" ]]; then
    filtered=$(printf '%s\n' "$full_log" | tail -n 15 || true)
  fi
  printf '%s\n' "$filtered"
}
install_hiddify(){
  local arch installer core="" core_ver="" need_install=1 mode port prepared_tmp url_tmp boot_enable=0 rc=0 pre_line="" svc_security="" run_config=""
  case "$(uname -m)" in x86_64) arch=amd64;; aarch64|arm64) arch=arm64;; armv7l) arch=armv7;; *) msg "Unsupported Architecture" "Unsupported CPU architecture: $(uname -m)"; return 0;; esac
  core=$(find_hiddify_core || true)
  if [[ -n "$core" ]] && verify_hiddify_cli "$core"; then
    core_ver=$("$core" version 2>/dev/null | head -n1 || true)
    if ! confirm_no "Hiddify Core Already Installed" \
      "An hiddify-core binary is already installed:\n$core (${core_ver:-unknown version})\n\nDownload and install the latest version from upstream?\n\nChoose NO to keep the existing version and continue."; then
      need_install=0
      info "Keeping existing hiddify-core: ${core_ver:-$core}"
    fi
  else
    core=""
  fi
  if (( need_install == 1 )); then
    info "Installing Hiddify Core ($arch) using the official upstream installer..."
    installer=$(mktemp)
    if ! curl -fL --proto '=https' --tlsv1.2 --max-time 60 https://raw.githubusercontent.com/hiddify/hiddify-core/main/installer.sh -o "$installer"; then
      rm -f "$installer"
      if [[ -n "$core" ]]; then
        warn "Could not download the upstream Hiddify Core installer; continuing with existing $core."
      else
        msg "Download Failed" "Could not download the upstream Hiddify Core installer."
        return 0
      fi
    elif ! bash "$installer"; then
      rm -f "$installer"
      if [[ -n "$core" ]]; then
        warn "The upstream Hiddify Core installer failed; continuing with existing $core."
      else
        msg "Installation Failed" "The upstream Hiddify Core installer returned an error."
        return 0
      fi
    else
      rm -f "$installer"
      core=$(find_hiddify_core || true)
      if [[ -z "$core" ]]; then
        msg "Binary Not Found" "hiddify-core binary was not found after upstream installation."
        return 0
      fi
      verify_hiddify_cli "$core" || return 0
    fi
  fi
  prepared_tmp=$(mktemp)
  url_tmp=$(mktemp)
  if ! acquire_validated_hiddify_config "$prepared_tmp" "$url_tmp"; then
    rm -f "$prepared_tmp" "$url_tmp"
    return 0
  fi
  mode=$(menu "Hiddify Routing Mode" "Choose how Hiddify should handle server traffic:" \
    "1" "Local proxy only (recommended first run)" \
    "2" "Shell proxy environment (login shells)" \
    "3" "System-wide VPN / TUN (advanced; SSH safeguards)") || { rm -f "$prepared_tmp" "$url_tmp"; return 0; }
  port=$(input "Local Proxy Port" "Enter local mixed HTTP/SOCKS5 port:" "12334") || { rm -f "$prepared_tmp" "$url_tmp"; return 0; }
  if [[ ! "$port" =~ ^[0-9]+$ ]] || ((port<=1023 || port>=65536)); then
    rm -f "$prepared_tmp" "$url_tmp"
    msg "Invalid Port" "Port must be an integer between 1024 and 65535."
    return 0
  fi
  if port_in_use "$port"; then
    local existing_port=""
    if [[ -r "$STATE/hiddify-start.sh" ]]; then
      existing_port=$(grep -oE -- '--in-proxy-port [^ ]+' "$STATE/hiddify-start.sh" | awk '{print $2}' || true)
    fi
    if ! { [[ "$existing_port" == "$port" ]] && systemctl is-active --quiet "$HIDDIFY_UNIT" 2>/dev/null; }; then
      rm -f "$prepared_tmp" "$url_tmp"
      msg "Port In Use" "Port $port is already in use on this host."
      return 0
    fi
  fi
  local args=()
  case "$mode" in
    1|2) ;;
    3)
      if [[ ! -c /dev/net/tun ]] && ! modprobe tun 2>/dev/null; then
        rm -f "$prepared_tmp" "$url_tmp"
        msg "TUN Unavailable" "TUN device (/dev/net/tun) is unavailable on this host."
        return 0
      fi
      local sship="${SSH_CONNECTION:-}"
      sship=${sship%% *}
      if [[ -z "$sship" ]]; then
        # Non-SSH session: reuse stored management IP if present, otherwise prompt.
        if [[ -r "$ETC/ssh-client-ip" ]]; then
          sship=$(tr -d '[:space:]' < "$ETC/ssh-client-ip" 2>/dev/null || true)
        fi
        if [[ -z "$sship" ]]; then
          sship=$(input "SSH Client IP" "No SSH session detected. This IP protects an SSH session from TUN lockout and is optional in a console session.\n\nEnter management client IPv4/IPv6 to protect (leave blank to skip TUN):" "") || { rm -f "$prepared_tmp" "$url_tmp"; return 0; }
          sship="${sship//[[:space:]]/}"
          if [[ -z "$sship" ]]; then
            rm -f "$prepared_tmp" "$url_tmp"
            warn "TUN mode cancelled (no SSH client IP)."
            msg "TUN Cancelled" "No SSH client IP provided; TUN mode was skipped. In a local console session without SSH, you can use Local proxy mode instead."
            return 0
          fi
        fi
      fi
      sship="${sship//[[:space:]]/}"
      if [[ ! "$sship" =~ ^(([0-9]{1,3}\.){3}[0-9]{1,3}|([0-9a-fA-F]{0,4}:){2,7}[0-9a-fA-F]{0,4})$ ]]; then
        rm -f "$prepared_tmp" "$url_tmp"
        msg "Invalid IP" "A valid SSH client IPv4 or IPv6 address is required (got: '$sship'). This IP protects SSH access from TUN route lockout."
        return 0
      fi
      if ! ip route get "$sship" >/dev/null 2>&1; then
        rm -f "$prepared_tmp" "$url_tmp"
        msg "Unreachable SSH IP" "No current route to SSH client IP $sship."
        return 0
      fi
      if have docker && docker ps -q | grep -q .; then
        confirm "Docker Warning" "Docker containers are running. TUN routing may affect their egress. Continue?" || { rm -f "$prepared_tmp" "$url_tmp"; return 0; }
      fi
      confirm "TUN Safety" "Hiddify TUN can change the default route. A temporary rollback timer will stop Hiddify after 120 seconds unless you confirm connectivity. Continue?" || { rm -f "$prepared_tmp" "$url_tmp"; return 0; }
      confirm_no "Start TUN at Boot?" "Start Hiddify TUN automatically at boot?\n\nDefault is NO (recommended). Enabling TUN at boot can lock out SSH if routes fail after reboot." || rc=$?
      if (( rc == 0 )); then boot_enable=1; elif (( rc == 255 )); then rm -f "$prepared_tmp" "$url_tmp"; return 0; fi
      printf '%s\n' "$sship" > "$ETC/ssh-client-ip"
      chmod 600 "$ETC/ssh-client-ip"
      cat > "$STATE/hiddify-tun-pre.sh" <<EOF
#!/usr/bin/env bash
set -euo pipefail
[[ -r "$ETC/ssh-client-ip" ]] || { echo "Missing $ETC/ssh-client-ip"; exit 1; }
sship=\$(tr -d '[:space:]' < "$ETC/ssh-client-ip")
[[ "\$sship" =~ ^(([0-9]{1,3}\.){3}[0-9]{1,3}|([0-9a-fA-F]{0,4}:){2,7}[0-9a-fA-F]{0,4})$ ]] || { echo "Invalid SSH client IP: \$sship"; exit 1; }
ip route get "\$sship" >/dev/null 2>&1 || { echo "No route to SSH client IP \$sship; refusing to apply TUN"; exit 1; }
EOF
      chmod 700 "$STATE/hiddify-tun-pre.sh"
      pre_line="ExecStartPre=$STATE/hiddify-tun-pre.sh"
      install_tun_rollback_cmd
      ;;
    *) rm -f "$prepared_tmp" "$url_tmp"; return 0;;
  esac
  if [[ "$mode" != "3" ]]; then
    rc=0
    confirm "Start at Boot?" "Enable $HIDDIFY_UNIT to start automatically at boot?" || rc=$?
    if (( rc == 0 )); then boot_enable=1; elif (( rc == 255 )); then rm -f "$prepared_tmp" "$url_tmp"; return 0; fi
  fi
  cp "$prepared_tmp" "$ETC/hiddify-links.txt"
  chmod 600 "$ETC/hiddify-links.txt"
  if [[ -s "$url_tmp" ]]; then
    mv "$url_tmp" "$ETC/hiddify-source-url"
    chmod 600 "$ETC/hiddify-source-url"
  else
    rm -f "$url_tmp" "$ETC/hiddify-source-url"
  fi
  if [[ "$mode" == "3" ]]; then
    install -d -o root -g root -m 700 "$STATE/hiddify"
    mv "$prepared_tmp" "$STATE/hiddify/active-config"
    chmod 600 "$STATE/hiddify/active-config"
    run_config="$STATE/hiddify/active-config"
    args=(run -c "$run_config" --in-proxy-port "$port" --tun)
    svc_security=$'CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_NET_RAW\nAmbientCapabilities=CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_NET_RAW\nReadWritePaths='"$STATE/hiddify"
  else
    id -u proxyroad-core >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin proxyroad-core
    chmod 711 "$STATE"
    install -d -o proxyroad-core -g proxyroad-core -m 700 "$STATE/hiddify"
    mv "$prepared_tmp" "$STATE/hiddify/active-config"
    chown proxyroad-core:proxyroad-core "$STATE/hiddify/active-config"
    chmod 600 "$STATE/hiddify/active-config"
    run_config="$STATE/hiddify/active-config"
    args=(run -c "$run_config" --in-proxy-port "$port")
    svc_security=$'User=proxyroad-core\nGroup=proxyroad-core\nNoNewPrivileges=true\nPrivateTmp=true\nProtectHome=true\nProtectSystem=strict\nCapabilityBoundingSet=\nAmbientCapabilities=\nReadWritePaths='"$STATE/hiddify"
  fi
  {
    echo '#!/usr/bin/env bash'
    echo 'set -euo pipefail'
    printf 'exec %q -D %q' "$core" "$STATE/hiddify"
    for arg in "${args[@]}"; do printf ' %q' "$arg"; done
    echo
  } > "$STATE/hiddify-start.sh"
  if [[ "$mode" == "3" ]]; then
    chown root:root "$STATE/hiddify-start.sh"
    chmod 700 "$STATE/hiddify-start.sh"
  else
    chown root:proxyroad-core "$STATE/hiddify-start.sh"
    chmod 750 "$STATE/hiddify-start.sh"
  fi
  cat > "/etc/systemd/system/$HIDDIFY_UNIT" <<EOF
[Unit]
Description=ProxyRoad Hiddify Core Client
Wants=network-online.target
After=network-online.target
[Service]
Type=simple
${svc_security}
${pre_line:+$pre_line
}ExecStart=$STATE/hiddify-start.sh
Restart=on-failure
RestartSec=5
LimitNOFILE=1048576
[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  if (( boot_enable == 1 )); then
    systemctl enable "$HIDDIFY_UNIT" >/dev/null 2>&1 || true
  else
    systemctl disable "$HIDDIFY_UNIT" >/dev/null 2>&1 || true
  fi
  local start_ts
  start_ts=$(date '+%Y-%m-%d %H:%M:%S')
  if ! systemctl restart "$HIDDIFY_UNIT"; then
    local svc_log=""
    svc_log=$(capture_hiddify_failure_log "$start_ts")
    systemctl stop "$HIDDIFY_UNIT" 2>/dev/null || true
    systemctl reset-failed "$HIDDIFY_UNIT" 2>/dev/null || true
    log "hiddify systemctl restart failed (mode=$mode port=$port)"
    printf '%s\n' "$svc_log" >&2
    msg "Service Start Failed" "$HIDDIFY_UNIT failed to start.\n\nFiltered log:\n${svc_log:-No log entries available.}\n\nFull log saved to: /var/log/proxyroad-hiddify-lastlog.txt"
    return 0
  fi
  local start_wait="${PROXYROAD_START_WAIT_SEC:-60}"
  if [[ ! "$start_wait" =~ ^[0-9]+$ ]] || (( start_wait < 1 )); then
    start_wait=60
  fi
  local max_polls=$(( start_wait * 2 ))
  local port_ready=0 i g elapsed=0 svc_log="" svc_state="" sub_state="" n_restarts=0
  info "Waiting for $HIDDIFY_UNIT readiness (up to ${start_wait}s)..."
  for ((i=1; i<=max_polls; i++)); do
    if hiddify_is_ready "$mode" "$port"; then
      port_ready=1
      elapsed=$(( (i + 1) / 2 ))
      break
    fi
    if (( i % 20 == 0 )); then
      info "Still waiting for $HIDDIFY_UNIT ($((i / 2))s/${start_wait}s)..."
    fi
    sleep 0.5
  done
  if (( port_ready == 0 )); then
    for ((g=1; g<=10; g++)); do
      if hiddify_is_ready "$mode" "$port"; then
        port_ready=1
        elapsed=$(( start_wait + (g + 1) / 2 ))
        break
      fi
      sleep 0.5
    done
  fi
  if (( port_ready == 0 )); then
    svc_state=$(systemctl is-active "$HIDDIFY_UNIT" 2>/dev/null | head -n1 || true)
    sub_state=$(systemctl show -p SubState --value "$HIDDIFY_UNIT" 2>/dev/null | head -n1 || true)
    n_restarts=$(systemctl show -p NRestarts --value "$HIDDIFY_UNIT" 2>/dev/null | head -n1 || echo 0)
    [[ "$n_restarts" =~ ^[0-9]+$ ]] || n_restarts=0
    svc_log=$(capture_hiddify_failure_log "$start_ts")
    log "hiddify start health check failed after ${start_wait}s (mode=$mode port=$port state=${svc_state:-unknown} sub=${sub_state:-unknown} restarts=$n_restarts)"
    if [[ "$svc_state" == "failed" || "$svc_state" == "inactive" || "$svc_state" == "deactivating" || "$sub_state" == "auto-restart" ]] || (( n_restarts > 0 )); then
      systemctl stop "$HIDDIFY_UNIT" 2>/dev/null || true
      systemctl reset-failed "$HIDDIFY_UNIT" 2>/dev/null || true
      warn "Hiddify failed to start (state=${svc_state:-unknown}). Full log saved to /var/log/proxyroad-hiddify-lastlog.txt."
      msg "Hiddify Core Start Failed" "The config parsed, but Hiddify core failed to start (state: ${svc_state:-unknown}, port $port not ready).\n\nFiltered log:\n${svc_log:-No log entries available.}\n\nFull log saved to: /var/log/proxyroad-hiddify-lastlog.txt"
      return 0
    fi
    warn "$HIDDIFY_UNIT is still starting after ${start_wait}s; keeping service running."
    msg "Hiddify Still Starting" "The core is still starting (it can take a few minutes on slow or censored networks with large subscriptions). It will keep running.\n\nMonitor with:\njournalctl -u $HIDDIFY_UNIT -f\n\nFull log saved to: /var/log/proxyroad-hiddify-lastlog.txt"
    return 0
  fi
  if [[ "$mode" == 2 ]]; then
    cat > "$ETC/proxy.env" <<EOF
http_proxy=http://127.0.0.1:$port
https_proxy=http://127.0.0.1:$port
all_proxy=socks5h://127.0.0.1:$port
no_proxy=localhost,127.0.0.1,::1
EOF
    chmod 600 "$ETC/proxy.env"
    msg "Shell Proxy" "Proxy environment saved to $ETC/proxy.env.\nSource it in a shell with:\nsource $ETC/proxy.env\nSystemd services do not automatically inherit this file."
  fi
  if [[ "$mode" == 3 ]]; then
    /usr/local/bin/proxyroad-tun-rollback >/dev/null 2>&1 || true
    sleep 5
    if systemctl is-active --quiet "$HIDDIFY_UNIT"; then
      if confirm "Confirm TUN Connectivity" "Hiddify service is running. Confirm you still have working SSH and outbound connectivity to cancel the automatic 120-second rollback?"; then
        /usr/local/bin/proxyroad-tun-rollback --cancel >/dev/null 2>&1 || true
      else
        /usr/local/bin/proxyroad-tun-rollback --now >/dev/null 2>&1 || true
      fi
    fi
    ok "Hiddify TUN service configured and active after ${elapsed}s (Clash API 127.0.0.1:16756). Test: curl https://api.ipify.org"
    msg "Hiddify Service Ready" "Hiddify TUN service ($HIDDIFY_UNIT) is active after ${elapsed}s (Clash API 127.0.0.1:16756).\n\nTest command:\ncurl https://api.ipify.org\n\nCheck status:\nsystemctl status $HIDDIFY_UNIT"
  else
    ok "Hiddify service configured and listening on 127.0.0.1:$port after ${elapsed}s. Test: curl -x socks5h://127.0.0.1:$port https://api.ipify.org"
    msg "Hiddify Service Ready" "Hiddify service ($HIDDIFY_UNIT) is active and listening on 127.0.0.1:$port after ${elapsed}s.\n\nTest command:\ncurl -x socks5h://127.0.0.1:$port https://api.ipify.org\n\nCheck status:\nsystemctl status $HIDDIFY_UNIT"
  fi
}
choose_hiddify_input(){
  local dest=$1 choice url idx tmp
  choice=$(menu "Hiddify Configuration Source" "Choose a configuration source:" \
    "1" "Enter subscription URL" \
    "2" "Enter a VLESS / proxy share link" \
    "3" "Choose a public sample subscription" \
    "4" "Enter multiple share links") || return 1
  case "$choice" in
    1)
      url=$(input "Subscription URL" "Paste HTTPS subscription URL:" "") || return 1
      if [[ "$url" != https://* && "$url" != http://* ]]; then
        msg "Invalid URL" "Subscription URL must start with http:// or https://."
        return 1
      fi
      printf '%s\n' "$url" > "$dest";;
    2)
      url=$(input "Proxy Link" "Paste VLESS/VMess/Trojan/etc share link:" "") || return 1
      if [[ ! "$url" =~ ^(vless|vmess|trojan|ss|ssr|hysteria2|hy2|tuic|wireguard):// ]]; then
        msg "Unsupported Link" "Unsupported share-link scheme."
        return 1
      fi
      printf '%s\n' "$url" > "$dest";;
    3)
      idx=$(menu "Public Sample Sources" "Public configurations are untrusted third-party data. Review and use only if you accept the risk:" \
        "1" "${SOURCE_NAMES[0]}" "2" "${SOURCE_NAMES[1]}" "3" "${SOURCE_NAMES[2]}" "4" "${SOURCE_NAMES[3]}") || return 1
      url=${SOURCES[$((idx-1))]}
      confirm "Untrusted Public Config" "Download selected public configuration?\n$url\n\nIt may be offline, malicious, or unreliable." || return 1
      tmp=$(mktemp)
      local dl_rc=0
      fetch_subscription_body "$url" "$tmp" || dl_rc=$?
      if (( dl_rc != 0 )); then
        rm -f "$tmp"
        msg "Download Failed" "Failed to download public sample configuration from:\n$url\n\n${LAST_CONFIG_ERROR:-}"
        return 1
      fi
      mv "$tmp" "$dest"
      ;;
    4)
      local count=0 line
      tmp=$(mktemp)
      while true; do
        line=$(input "Multiple Share Links" "Paste share link #$((count+1)) (${count} added; leave blank to finish):" "") || break
        line="${line#"${line%%[![:space:]]*}"}"
        line="${line%"${line##*[![:space:]]}"}"
        [[ -z "$line" ]] && break
        if [[ ! "$line" =~ ^(vless|vmess|trojan|ss|ssr|hysteria2|hy2|tuic|wireguard):// ]]; then
          msg "Unsupported Link" "Unsupported share-link scheme. Supported: vless, vmess, trojan, ss, ssr, hysteria2, hy2, tuic, wireguard."
          continue
        fi
        if grep -Fxq -- "$line" "$tmp" 2>/dev/null; then
          msg "Duplicate Link" "This share link was already added."
          continue
        fi
        printf '%s\n' "$line" >> "$tmp"
        count=$((count + 1))
      done
      if [[ ! -s "$tmp" ]]; then
        rm -f "$tmp"
        msg "No Links Added" "No valid share links were entered."
        return 1
      fi
      mv "$tmp" "$dest"
      ok "Saved $count unique share link(s) to $dest."
      msg "Share Links Saved" "Saved $count unique share link(s)."
      ;;
  esac
  chmod 600 "$dest"
}
normalize_bridge_line(){
  local raw="$1" clean="" tok="" transport="" hostport="" host="" port="" fp=""
  local has_cert=0 has_url=0
  local -a tokens=() params=()
  clean="${raw//$'\r'/ }"
  clean="${clean//$'\t'/ }"
  local IFS=' '
  read -r -a tokens <<< "$clean"
  (( ${#tokens[@]} >= 3 )) || return 1
  if [[ "${tokens[0],,}" == "bridge" ]]; then
    tokens=("${tokens[@]:1}")
  fi
  (( ${#tokens[@]} >= 3 )) || return 1
  transport="${tokens[0],,}"
  case "$transport" in
    obfs4|snowflake|webtunnel) ;;
    *) return 1 ;;
  esac
  hostport="${tokens[1]}"
  if [[ "$hostport" =~ ^\[([0-9a-fA-F:]+)\]:([0-9]+)$ ]]; then
    host="[${BASH_REMATCH[1]}]"
    port="${BASH_REMATCH[2]}"
    [[ "${BASH_REMATCH[1]}" == *:* ]] || return 1
  elif [[ "$hostport" =~ ^([a-zA-Z0-9.-]+):([0-9]+)$ ]]; then
    host="${BASH_REMATCH[1]}"
    port="${BASH_REMATCH[2]}"
    [[ "$host" != .* && "$host" != *. && "$host" != *..* ]] || return 1
    if [[ "$host" =~ ^[0-9.]+$ ]]; then
      [[ "$host" =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]] || return 1
      local o
      for o in "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}" "${BASH_REMATCH[4]}"; do
        (( 10#$o >= 0 && 10#$o <= 255 )) || return 1
      done
    fi
  else
    return 1
  fi
  [[ "$port" =~ ^[0-9]{1,5}$ ]] || return 1
  (( 10#$port >= 1 && 10#$port <= 65535 )) || return 1
  fp="${tokens[2]}"
  [[ "$fp" =~ ^[0-9A-Fa-f]{40}$ ]] || return 1
  if (( ${#tokens[@]} > 3 )); then
    params=("${tokens[@]:3}")
    for tok in "${params[@]}"; do
      if [[ "$tok" == cert=* && ${#tok} -gt 5 ]]; then
        has_cert=1
      elif [[ "$tok" =~ ^url=https?://[^[:space:]]+ ]]; then
        has_url=1
      fi
    done
  fi
  case "$transport" in
    obfs4) (( has_cert == 1 )) || return 1 ;;
    webtunnel) (( has_url == 1 )) || return 1 ;;
    snowflake) ;;
  esac
  local out="Bridge $transport ${host}:${port} $fp"
  if (( ${#params[@]} > 0 )); then
    out+=" ${params[*]}"
  fi
  printf '%s\n' "$out"
}
extract_triplebit_obfs4(){
  local src="$1" out="$2" raw_tmp="" line="" norm=""
  raw_tmp=$(mktemp)
  sed -e 's/&amp;/\&/g; s/&lt;/</g; s/&gt;/>/g; s/&quot;/"/g; s/&#39;/\x27/g; s/&#x27;/\x27/g' \
      -e 's/<[^>]*>/\n/g' "$src" \
    | awk '
      /Bridge[[:space:]]+obfs4[[:space:]]+/ {
        line = $0
        sub(/^.*Bridge[[:space:]]+obfs4[[:space:]]+/, "Bridge obfs4 ", line)
        sub(/["`\r].*$/, "", line)
        gsub(/[[:space:]]+/, " ", line)
        sub(/[[:space:]]+$/, "", line)
        if (line ~ /^Bridge obfs4 [^ ]+:[0-9]+ / && !seen[line]++) {
          print line
        }
      }
    ' > "$raw_tmp"
  : > "$out"
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    if norm=$(normalize_bridge_line "$line"); then
      grep -Fxq -- "$norm" "$out" 2>/dev/null || printf '%s\n' "$norm" >> "$out"
    fi
  done < "$raw_tmp"
  rm -f "$raw_tmp"
}
validate_tor_bridge_line(){
  normalize_bridge_line "$1" >/dev/null
}
find_transport_bin(){
  local transport="$1" b
  case "$transport" in
    obfs4)
      for b in "$(command -v obfs4proxy 2>/dev/null || true)" /usr/bin/obfs4proxy; do
        [[ -n "$b" && -x "$b" ]] && { echo "$b"; return 0; }
      done
      ;;
    snowflake)
      for b in "$(command -v snowflake-client 2>/dev/null || true)" /usr/bin/snowflake-client /usr/local/bin/snowflake-client; do
        [[ -n "$b" && -x "$b" ]] && { echo "$b"; return 0; }
      done
      ;;
    webtunnel)
      for b in "$(command -v webtunnel-client 2>/dev/null || true)" "$(command -v lyrebird 2>/dev/null || true)" /usr/bin/webtunnel-client /usr/local/bin/webtunnel-client /usr/bin/lyrebird /usr/local/bin/lyrebird /usr/bin/webtunnel; do
        [[ -n "$b" && -x "$b" ]] && { echo "$b"; return 0; }
      done
      ;;
  esac
  return 1
}
ensure_tor_transport(){
  local transport="$1" bin=""
  bin=$(find_transport_bin "$transport" || true)
  if [[ -n "$bin" ]]; then
    echo "$bin"
    return 0
  fi
  case "$transport" in
    obfs4)
      apt-get install -y obfs4proxy >/dev/null 2>&1 || true
      ;;
    snowflake)
      info "Installing snowflake-client..."
      apt-get install -y snowflake-client >/dev/null 2>&1 || true
      ;;
    webtunnel)
      if apt-cache show webtunnel-client >/dev/null 2>&1; then
        apt-get install -y webtunnel-client >/dev/null 2>&1 || true
      elif apt-cache show lyrebird >/dev/null 2>&1; then
        apt-get install -y lyrebird >/dev/null 2>&1 || true
      fi
      ;;
  esac
  find_transport_bin "$transport"
}
manual_bridge_entry(){
  local out="$1" filter="${2:-any}" line norm="" norm_tr=""
  msg "Manual Bridge Input" "Next, paste bridge lines one at a time (${filter} transport). The leading 'Bridge ' prefix is optional, and IPv4, bracketed IPv6 ([...]), and hostnames are accepted. Enter a blank line to finish. Use trusted bridge sources only."
  while true; do
    line=$(input "Bridge Line" "Paste one Tor bridge line (blank to finish):" "") || break
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    [[ -z "$line" ]] && break
    if ! norm=$(normalize_bridge_line "$line"); then
      warn "Invalid bridge line format (expected '[Bridge] obfs4|snowflake|webtunnel <host:port> <40-hex-fp> ...')."
      msg "Invalid Bridge Line" "Expected format ('Bridge ' prefix is optional; IPv6 [...] and hostnames are accepted):\n- [Bridge] obfs4 <ip_or_[ipv6]_or_host:port> <40-hex-fp> cert=... [iat-mode=...]\n- [Bridge] snowflake <ip_or_[ipv6]_or_host:port> <40-hex-fp> ...\n- [Bridge] webtunnel <ip_or_[ipv6]_or_host:port> <40-hex-fp> url=https://..."
      continue
    fi
    norm_tr="${norm#Bridge }"
    norm_tr="${norm_tr%% *}"
    if [[ "$filter" != "any" && "$norm_tr" != "$filter" ]]; then
      msg "Transport Mismatch" "Expected a '${filter}' bridge line (got '${norm_tr}')."
      continue
    fi
    if ! grep -Fxq -- "$norm" "$out" 2>/dev/null; then
      printf '%s\n' "$norm" >> "$out"
    fi
  done
  [[ -s "$out" ]]
}
tor_control_getinfo(){
  local key="$1" ctrl_port cookie_file hex resp=""
  ctrl_port=$(awk '/^ControlPort[[:space:]]+127\.0\.0\.1:/ {sub(/^127\.0\.0\.1:/,"",$2); print $2; exit}' "$TORRC" 2>/dev/null || true)
  cookie_file="$TOR_DATA/control.authcookie"
  [[ -n "$ctrl_port" && -r "$cookie_file" ]] || return 1
  hex=$(od -An -tx1 -v "$cookie_file" 2>/dev/null | tr -d ' \n\r')
  [[ -n "$hex" ]] || return 1
  resp=$(timeout 3 bash -c '
    exec 3<>"/dev/tcp/127.0.0.1/'"$ctrl_port"'" 2>/dev/null || exit 1
    printf "AUTHENTICATE %s\r\nGETINFO %s\r\nQUIT\r\n" "$1" "$2" >&3
    cat <&3
    exec 3>&-
  ' _ "$hex" "$key" 2>/dev/null) || return 1
  printf '%s\n' "$resp"
}
wait_for_tor_bootstrap(){
  local start_ts="$1" max_wait="${PROXYROAD_TOR_WAIT_SEC:-90}" elapsed=0 last_pct="" pct="" summary="" ctrl_out jlog state
  info "Waiting for Tor bootstrap (up to ${max_wait}s)..."
  while (( elapsed < max_wait )); do
    state=$(systemctl is-active "$TOR_UNIT" 2>/dev/null || true)
    if [[ "$state" == "failed" || "$state" == "inactive" || "$state" == "deactivating" ]]; then
      jlog=$(journalctl -u "$TOR_UNIT" --since "$start_ts" -n 40 --no-pager 2>/dev/null || true)
      printf '%s\n' "$jlog"
      if grep -qiE 'verify-config|Reading config failed|Failed to bind|Unknown option' <<< "$jlog"; then
        msg "Tor Config Error" "Tor exited due to a configuration or port binding error.\nCheck: journalctl -u $TOR_UNIT -n 40"
      else
        msg "Tor Start Failed" "Tor service stopped unexpectedly (state: $state).\nCheck: journalctl -u $TOR_UNIT -n 40"
      fi
      return 1
    fi

    pct=""; summary=""
    if ctrl_out=$(tor_control_getinfo "status/bootstrap-phase" 2>/dev/null); then
      pct=$(sed -nE 's/.*PROGRESS=([0-9]+).*/\1/p' <<< "$ctrl_out" | head -n1)
      summary=$(sed -nE 's/.*SUMMARY="([^"]*)".*/\1/p' <<< "$ctrl_out" | head -n1)
    fi
    if [[ -z "$pct" ]]; then
      jlog=$(journalctl -u "$TOR_UNIT" --since "$start_ts" -n 30 --no-pager 2>/dev/null || true)
      local b_line
      b_line=$(grep -E 'Bootstrapped [0-9]+%' <<< "$jlog" | tail -n1 || true)
      if [[ -n "$b_line" ]]; then
        pct=$(sed -nE 's/.*Bootstrapped ([0-9]+)%.*/\1/p' <<< "$b_line")
        summary=$(sed -nE 's/.*Bootstrapped [0-9]+% \(([^)]+)\).*/\1/p' <<< "$b_line")
      fi
    fi

    if [[ -n "$pct" && "$pct" != "$last_pct" ]]; then
      info "Tor bootstrap: ${pct}%${summary:+ ($summary)}"
      last_pct="$pct"
    fi
    if [[ "$pct" == "100" ]]; then
      ok "Tor bootstrapped 100%."
      return 0
    fi
    sleep 2
    elapsed=$((elapsed + 2))
  done

  warn "Tor did not complete bootstrap within ${max_wait}s (progress: ${last_pct:-0}%${summary:+ - $summary}). Bridges may be unreachable or blocked."
  if confirm "Tor Bootstrap Stalled" "Tor is running but did not reach 100% within ${max_wait}s (last progress: ${last_pct:-0}% ${summary:-}).\nBridges may be unreachable or stale.\n\nUpdate Tor bridges now?"; then
    return 2
  fi
  return 0
}
install_tor(){
  local mode choice bridges tmp tmp_bridges count tor_port ctrl_port start_ts wait_rc=0 tor_ver="" need_tor_install=1
  if have tor && dpkg-query -W -f='${Status}\n' tor 2>/dev/null | grep -q 'install ok installed'; then
    tor_ver=$(dpkg-query -W -f='${Version}\n' tor 2>/dev/null || true)
    if ! confirm_no "Tor Already Installed" \
      "Tor is already installed (package version: ${tor_ver:-unknown}).\n\nUpdate Tor packages (tor, obfs4proxy) to the latest versions?\n\nChoose NO to keep the existing versions and continue."; then
      need_tor_install=0
      info "Keeping existing Tor package (${tor_ver:-unknown})."
    fi
  fi
  if (( need_tor_install == 1 )); then
    info "Installing Tor daemon and transport support..."
    if ! apt-get install -y tor obfs4proxy; then
      if have tor && dpkg-query -W -f='${Status}\n' tor 2>/dev/null | grep -q 'install ok installed'; then
        warn "Tor package update failed; continuing with existing versions."
      else
        msg "Install Failed" "Failed to install tor / obfs4proxy packages."
        return 0
      fi
    fi
  fi
  mkdir -p "$ETC/tor"
  bridges="$ETC/tor/bridges.txt"
  if ! id debian-tor >/dev/null 2>&1; then
    msg "Tor User Missing" "The tor package did not create the debian-tor system user."
    return 0
  fi

  while true; do
    choice=$(menu "Tor Bridge Setup" "Do you want to use Tor bridges?" \
      "1" "No bridges (direct Tor connection)" \
      "2" "Enter bridge lines manually (obfs4 / snowflake / webtunnel)" \
      "3" "Fetch public obfs4 bridges from Triplebit" \
      "4" "Snowflake bridges (installs snowflake-client)" \
      "5" "WebTunnel bridges (HTTPS tunnel transport)") || return 0
    tmp_bridges=$(mktemp)
    case "$choice" in
      1)
        : > "$tmp_bridges"
        ;;
      2)
        if ! manual_bridge_entry "$tmp_bridges" "any"; then
          rm -f "$tmp_bridges"
          msg "No Bridges Entered" "No valid bridge lines were entered. Existing bridges file was left unchanged."
          return 0
        fi
        ;;
      3)
        if ! confirm "Triplebit Bridge Source" "Fetch currently published public bridge lines from Triplebit?\nThis trusts a third-party bridge operator. Review the source and your threat model before use."; then
          rm -f "$tmp_bridges"
          return 0
        fi
        tmp=$(mktemp)
        if ! curl -fL --proto '=https' --tlsv1.2 --max-time 45 "$TRIPLEBIT_URL" -o "$tmp"; then
          rm -f "$tmp"
          warn "Failed to download bridges from Triplebit ($TRIPLEBIT_URL); network or Cloudflare challenge may have blocked it."
          if confirm "Triplebit Fetch Failed" "Could not download bridges from Triplebit (possibly blocked by Cloudflare or network timeout).\nWould you like to enter bridge lines manually instead?"; then
            if ! manual_bridge_entry "$tmp_bridges" "obfs4"; then
              rm -f "$tmp_bridges"
              msg "No Bridges Entered" "No valid bridge lines were entered. Existing bridges file was left unchanged."
              return 0
            fi
          else
            rm -f "$tmp_bridges"
            return 0
          fi
        else
          extract_triplebit_obfs4 "$tmp" "$tmp_bridges"
          rm -f "$tmp"
          count=$(wc -l < "$tmp_bridges" 2>/dev/null || echo 0)
          info "Extracted $count obfs4 bridge line(s)."
          if [[ ! -s "$tmp_bridges" ]]; then
            warn "No obfs4 bridge lines could be extracted from Triplebit."
            if confirm "No Bridges Found" "No obfs4 bridge lines could be extracted from Triplebit.\nWould you like to enter bridge lines manually instead?"; then
              if ! manual_bridge_entry "$tmp_bridges" "obfs4"; then
                rm -f "$tmp_bridges"
                msg "No Bridges Entered" "No valid bridge lines were entered. Existing bridges file was left unchanged."
                return 0
              fi
            else
              rm -f "$tmp_bridges"
              return 0
            fi
          fi
        fi
        ;;
      4)
        local sf_bin=""
        sf_bin=$(ensure_tor_transport "snowflake" || true)
        if [[ -z "$sf_bin" ]]; then
          rm -f "$tmp_bridges"
          msg "Snowflake Unavailable" "snowflake-client could not be installed or located."
          return 0
        fi
        if confirm "Snowflake Default Bridge" "Use the standard Tor Project Snowflake bridge lines (with $sf_bin)?\nChoose No to paste custom Snowflake bridge lines manually."; then
          cat > "$tmp_bridges" <<'EOF'
Bridge snowflake 192.0.2.3:80 2B280B23E1107BB62ABFC40DDCC8824814F80A72 fingerprint=2B280B23E1107BB62ABFC40DDCC8824814F80A72 url=https://1098762253.rsc.cdn77.org/ fronts=www.cdn77.com,www.phpmyadmin.net ice=stun:stun.l.google.com:19302,stun:stun.antisip.com:3478,stun:stun.bluesip.net:3478,stun:stun.dus.net:3478,stun:stun.epygi.com:3478,stun:stun.sonetel.com:3478,stun:stun.uls.co.za:3478,stun:stun.voipgate.com:3478,stun:stun.voys.nl:3478 utls-imitate=hellorandomizedalpn
EOF
        elif ! manual_bridge_entry "$tmp_bridges" "snowflake"; then
          rm -f "$tmp_bridges"
          msg "No Bridges Entered" "No valid Snowflake bridge lines were entered."
          return 0
        fi
        ;;
      5)
        local wt_bin=""
        wt_bin=$(ensure_tor_transport "webtunnel" || true)
        if [[ -z "$wt_bin" ]]; then
          wt_bin=$(input "WebTunnel Binary" "No webtunnel-client/lyrebird package found in apt.\nEnter path to your webtunnel or lyrebird binary (Cancel to abort):" "/usr/local/bin/webtunnel-client") || { rm -f "$tmp_bridges"; return 0; }
          if [[ ! -x "$wt_bin" ]]; then
            rm -f "$tmp_bridges"
            msg "WebTunnel Binary Missing" "Executable not found at: $wt_bin"
            return 0
          fi
        fi
        if ! manual_bridge_entry "$tmp_bridges" "webtunnel"; then
          rm -f "$tmp_bridges"
          msg "No Bridges Entered" "No valid WebTunnel bridge lines were entered."
          return 0
        fi
        ;;
    esac
    if [[ -s "$bridges" ]]; then
      cp -p "$bridges" "${bridges}.bak"
      chmod 600 "${bridges}.bak"
    fi
    mv "$tmp_bridges" "$bridges"
    chmod 600 "$bridges"

    # Run an isolated Tor instance; do not overwrite the distribution's torrc or service.
    tor_port=$(select_tor_socks_port) || return 0
    ctrl_port=$(find_free_port 9051 "$tor_port") || ctrl_port=9053
    printf '%s\n' "$tor_port" > "$ETC/tor/socks-port"
    chmod 600 "$ETC/tor/socks-port"
    info "Using isolated Tor SOCKS5 endpoint: 127.0.0.1:${tor_port} (ControlPort 127.0.0.1:${ctrl_port})"
    install -d -o debian-tor -g debian-tor -m 700 "$TOR_DATA"
    cat > "$TORRC" <<EOF
ClientOnly 1
SocksPort 127.0.0.1:${tor_port}
ControlPort 127.0.0.1:${ctrl_port}
CookieAuthentication 1
CookieAuthFile $TOR_DATA/control.authcookie
CookieAuthFileGroupReadable 1
DataDirectory $TOR_DATA
Log notice stdout
EOF
    if [[ -s "$bridges" ]]; then
      echo "UseBridges 1" >> "$TORRC"
      local tr tbin
      for tr in obfs4 snowflake webtunnel; do
        if grep -qE "^Bridge[[:space:]]+${tr}[[:space:]]+" "$bridges"; then
          tbin=$(ensure_tor_transport "$tr" || true)
          if [[ -z "$tbin" && "$tr" == "webtunnel" && -n "${wt_bin:-}" ]]; then
            tbin="$wt_bin"
          fi
          if [[ -z "$tbin" ]]; then
            msg "Transport Binary Missing" "Bridge file uses '$tr', but no '$tr' transport binary was found."
            return 0
          fi
          if [[ "$tr" == "snowflake" ]]; then
            echo "ClientTransportPlugin snowflake exec $tbin" >> "$TORRC"
          elif [[ "$tr" == "webtunnel" ]]; then
            echo "ClientTransportPlugin webtunnel exec $tbin" >> "$TORRC"
          else
            echo "ClientTransportPlugin obfs4 exec $tbin" >> "$TORRC"
          fi
        fi
      done
      sed 's/[[:space:]]*$//' "$bridges" >> "$TORRC"
    fi
    chown debian-tor:debian-tor "$TORRC"
    chmod 600 "$TORRC"
    cat > "/etc/systemd/system/$TOR_UNIT" <<EOF
[Unit]
Description=ProxyRoad Tor Client
After=network-online.target
Wants=network-online.target
[Service]
Type=simple
User=debian-tor
Group=debian-tor
ExecStartPre=/usr/bin/tor -f $TORRC --verify-config
ExecStart=/usr/bin/tor -f $TORRC
ExecReload=/bin/kill -HUP \$MAINPID
Restart=on-failure
RestartSec=10
NoNewPrivileges=true
PrivateTmp=true
ProtectHome=true
ProtectSystem=full
ReadWritePaths=$TOR_DATA
[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable "$TOR_UNIT" >/dev/null 2>&1 || true
    start_ts=$(date '+%Y-%m-%d %H:%M:%S')
    if ! systemctl restart "$TOR_UNIT"; then
      journalctl -u "$TOR_UNIT" --since "$start_ts" -n 50 --no-pager || true
      msg "Tor Config/Start Failed" "Tor failed to start. Check bridge format and transport package."
      return 0
    fi
    wait_rc=0
    wait_for_tor_bootstrap "$start_ts" || wait_rc=$?
    if (( wait_rc == 2 )); then
      continue
    elif (( wait_rc != 0 )); then
      return 0
    fi
    break
  done
  mode=$(menu "Tor Traffic Mode" "Tor provides a local SOCKS proxy. Choose how to use it:" \
    "1" "Local SOCKS5 proxy only (127.0.0.1:${tor_port})" \
    "2" "Shell proxy environment (current/new shells)") || return 0
  if [[ "$mode" == 2 ]]; then
    cat > "$ETC/tor/proxy.env" <<EOF
http_proxy=socks5h://127.0.0.1:${tor_port}
https_proxy=socks5h://127.0.0.1:${tor_port}
all_proxy=socks5h://127.0.0.1:${tor_port}
no_proxy=localhost,127.0.0.1,::1
EOF
    chmod 600 "$ETC/tor/proxy.env"
    msg "Tor Shell Proxy" "Use this in a shell:\nsource $ETC/tor/proxy.env\nTor does not automatically proxy every systemd service."
  fi
  ok "Tor service configured. SOCKS5 endpoint: 127.0.0.1:${tor_port}"
}
manage(){
  local choice
  choice=$(menu "Service Management" "Choose a service action:" \
    "1" "Start Hiddify" "2" "Stop Hiddify" "3" "Restart Hiddify" \
    "4" "Hiddify status" "5" "Start Tor" "6" "Stop Tor" \
    "7" "Restart Tor" "8" "Tor status" "9" "View recent ProxyRoad log") || return 0
  case "$choice" in
    1) systemctl start "$HIDDIFY_UNIT" || msg "Service Error" "Failed to start $HIDDIFY_UNIT." ;;
    2) systemctl stop "$HIDDIFY_UNIT" || msg "Service Error" "Failed to stop $HIDDIFY_UNIT." ;;
    3) systemctl restart "$HIDDIFY_UNIT" || msg "Service Error" "Failed to restart $HIDDIFY_UNIT." ;;
    4) systemctl status "$HIDDIFY_UNIT" --no-pager | less || true ;;
    5) systemctl start "$TOR_UNIT" || msg "Service Error" "Failed to start $TOR_UNIT." ;;
    6) systemctl stop "$TOR_UNIT" || msg "Service Error" "Failed to stop $TOR_UNIT." ;;
    7) systemctl restart "$TOR_UNIT" || msg "Service Error" "Failed to restart $TOR_UNIT." ;;
    8) systemctl status "$TOR_UNIT" --no-pager | less || true ;;
    9) tail -n 80 "$LOG" | less || true ;;
  esac
}
perform_uninstall(){
  local mode="${1:-keep}"
  systemctl stop proxyroad-tun-rollback.timer 2>/dev/null || true
  systemctl stop proxyroad-tun-rollback.service 2>/dev/null || true
  systemctl disable --now "$HIDDIFY_UNIT" 2>/dev/null || true
  systemctl disable --now "$TOR_UNIT" 2>/dev/null || true
  rm -f "/etc/systemd/system/$HIDDIFY_UNIT" "/etc/systemd/system/$TOR_UNIT" \
        /etc/systemd/system/proxyroad-*.service /etc/systemd/system/proxyroad-*.timer \
        /usr/local/bin/proxyroad-tun-rollback /usr/local/bin/proxyroad
  systemctl daemon-reload 2>/dev/null || true
  systemctl reset-failed proxyroad-tun-rollback.service proxyroad-tun-rollback.timer "$HIDDIFY_UNIT" "$TOR_UNIT" 2>/dev/null || true
  rm -rf "$STATE" "$TOR_DATA" /var/lib/private/proxyroad
  if id -u proxyroad-core >/dev/null 2>&1; then
    userdel proxyroad-core 2>/dev/null || true
  fi
  if [[ "$mode" == "full" ]]; then
    rm -rf "$ETC" "/etc/logrotate.d/$APP"
  fi
  log "Uninstall completed (mode=$mode)."
}
uninstall(){
  local mode summary u_mode
  mode=$(menu "Uninstall ProxyRoad" "Choose uninstall mode (firewall rules, Docker, SSH, and distro Tor are never modified):" \
    "1" "Keep configs (remove services & runtime state only)" \
    "2" "Full remove (remove services, runtime state, & $ETC)") || return 0
  case "$mode" in
    1)
      confirm "Confirm Uninstall (Keep Configs)" "Stop, disable, and delete all ProxyRoad systemd units and runtime directories ($STATE, $TOR_DATA), while preserving $ETC?" || return 0
      u_mode="keep"
      ;;
    2)
      confirm "Confirm Full Remove" "Stop, disable, and delete all ProxyRoad systemd units, runtime directories ($STATE, $TOR_DATA), AND all configurations in $ETC?" || return 0
      u_mode="full"
      ;;
    *) return 0 ;;
  esac

  perform_uninstall "$u_mode"

  summary="Removed:\n- Systemd units: $HIDDIFY_UNIT, $TOR_UNIT, proxyroad-tun-rollback\n- Runtime state: $STATE, $TOR_DATA"
  if [[ "$u_mode" == "full" ]]; then
    summary+="\n- Configuration directory: $ETC\n- Logrotate rule: /etc/logrotate.d/$APP"
    summary+="\n\nKept intentionally:\n- /var/backups/proxyroad (pre-change safety snapshots)\n- $LOG (audit log)\n- /usr/bin/hiddify-core (upstream binary)\n- Distribution tor package and /etc/tor (distro-owned)"
  else
    summary+="\n\nKept intentionally:\n- $ETC (preserved configs per your choice)\n- /var/backups/proxyroad (pre-change safety snapshots)\n- $LOG (audit log)\n- /usr/bin/hiddify-core (upstream binary)\n- Distribution tor package and /etc/tor (distro-owned)"
  fi
  ok "ProxyRoad uninstall completed."
  msg "Uninstall Summary" "$summary"
}
init_config_store(){
  mkdir -p "$CONFIG_DIR"
  chmod 700 "$CONFIG_DIR"
  if [[ ! -s "$CONFIG_INDEX" ]] || ! jq -e '.configs | type == "object"' "$CONFIG_INDEX" >/dev/null 2>&1; then
    printf '{"active":"","configs":{}}\n' > "$CONFIG_INDEX"
  fi
  chmod 600 "$CONFIG_INDEX"
}
valid_config_name(){
  [[ "$1" =~ ^[a-zA-Z0-9._-]{1,64}$ ]]
}
detect_config_type(){
  local file="$1" first_line
  first_line=$(head -n1 "$file" 2>/dev/null | tr -d '\r' || true)
  if [[ "$first_line" =~ ^https?:// ]] && [[ "$(wc -l < "$file")" -le 2 ]]; then
    echo "subscription"
  elif jq -e '.outbounds | type == "array"' "$file" >/dev/null 2>&1; then
    if jq -e '.outbounds[0].protocol != null' "$file" >/dev/null 2>&1; then
      echo "xray"
    else
      echo "sing-box"
    fi
  elif jq -e '.endpoints | type == "array"' "$file" >/dev/null 2>&1; then
    echo "sing-box"
  elif grep -qE '^proxies:' "$file" 2>/dev/null; then
    echo "clash"
  elif grep -qE '^\[Interface\]' "$file" 2>/dev/null; then
    echo "wireguard"
  else
    echo "share-links"
  fi
}
fetch_subscription_body(){
  local url="$1" out_body="$2" out_hdr="${3:-}" err_tmp="" curl_err=""
  local -a curl_args=(-fsSL --proto '=http,https' --max-time 45 -A "$HIDDIFY_UA" -H "profile-update-interval: 24")
  LAST_CONFIG_ERROR=""
  [[ -n "$out_hdr" ]] && curl_args+=(-D "$out_hdr")
  err_tmp=$(mktemp)
  if ! curl "${curl_args[@]}" "$url" -o "$out_body" 2>"$err_tmp"; then
    curl_err=$(tr '\r' ' ' < "$err_tmp" | head -n 3 || true)
    rm -f "$err_tmp"
    LAST_CONFIG_ERROR="${curl_err:-Failed to fetch subscription URL.}"
    return 3
  fi
  rm -f "$err_tmp"
  if [[ ! -s "$out_body" ]]; then
    LAST_CONFIG_ERROR="Subscription URL returned an empty response body."
    return 3
  fi
  if ! jq -e . "$out_body" >/dev/null 2>&1 && grep -qiE '(<html|<!doctype[[:space:]]+html)' "$out_body" 2>/dev/null; then
    LAST_CONFIG_ERROR="The subscription URL returned an HTML web page instead of a proxy subscription."
    return 4
  fi
  return 0
}
validate_config_with_core(){
  local file="$1" out_json="$2" out_url_file="${3:-}" core ctype tmp_fetch="" parse_target="" parse_err="" fetch_rc=0
  LAST_CONFIG_ERROR=""
  core=$(find_hiddify_core || true)
  if [[ -z "$core" ]]; then
    LAST_CONFIG_ERROR="hiddify-core binary is not installed."
    return 2
  fi
  ctype=$(detect_config_type "$file")
  if [[ "$ctype" == "subscription" ]]; then
    local url
    url=$(head -n1 "$file" | tr -d '\r' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
    tmp_fetch=$(mktemp)
    fetch_subscription_body "$url" "$tmp_fetch" || fetch_rc=$?
    if (( fetch_rc != 0 )); then
      rm -f "$tmp_fetch"
      [[ -n "$LAST_CONFIG_ERROR" ]] && printf '%s\n' "$LAST_CONFIG_ERROR" >&2
      return "$fetch_rc"
    fi
    parse_target="$tmp_fetch"
    if [[ -n "$out_url_file" ]]; then
      printf '%s\n' "$url" > "$out_url_file"
    fi
  else
    parse_target="$file"
    if [[ -n "$out_url_file" ]]; then
      : > "$out_url_file"
    fi
    if ! jq -e . "$parse_target" >/dev/null 2>&1 && grep -qiE '(<html|<!doctype[[:space:]]+html)' "$parse_target" 2>/dev/null; then
      LAST_CONFIG_ERROR="The configuration content is an HTML web page, not a valid subscription."
      printf '%s\n' "$LAST_CONFIG_ERROR" >&2
      return 4
    fi
  fi
  if ! parse_err=$("$core" parse "$parse_target" -o "$out_json" 2>&1); then
    rm -f "$tmp_fetch"
    LAST_CONFIG_ERROR="$parse_err"
    printf '%s\n' "$parse_err" >&2
    if grep -qiE 'HTML|web page' <<< "$parse_err"; then
      return 4
    fi
    return 1
  fi
  rm -f "$tmp_fetch"
  if [[ ! -s "$out_json" ]] || ! jq -e '(.outbounds | type == "array" and length > 0) or (.endpoints | type == "array" and length > 0)' "$out_json" >/dev/null 2>&1; then
    LAST_CONFIG_ERROR="Parsed configuration contains no valid outbounds."
    return 1
  fi
  return 0
}
prepare_active_config(){
  local src_file="$1" out_cfg="$2" url_sidecar="${3:-}"
  local tmp_parsed tmp_url="" rc=0 node_count=0
  LAST_CONFIG_ERROR=""
  if [[ ! -r "$src_file" || ! -s "$src_file" ]]; then
    LAST_CONFIG_ERROR="Configuration source file is missing or empty."
    return 1
  fi
  tmp_parsed=$(mktemp)
  [[ -n "$url_sidecar" ]] && tmp_url=$(mktemp)
  validate_config_with_core "$src_file" "$tmp_parsed" "$tmp_url" || rc=$?
  if (( rc != 0 )); then
    rm -f "$tmp_parsed" "$tmp_url"
    return "$rc"
  fi
  node_count=$(jq '[(.outbounds // [])[]? | select((.type // "") as $t | ($t != "direct" and $t != "block" and $t != "dns" and $t != "selector" and $t != "urltest"))] + (.endpoints // []) | length' "$tmp_parsed" 2>/dev/null || echo 0)
  if (( node_count == 0 )); then
    rm -f "$tmp_parsed" "$tmp_url"
    LAST_CONFIG_ERROR="Parsed configuration contains 0 proxy nodes."
    return 1
  fi
  mkdir -p "$(dirname "$out_cfg")"
  mv "$tmp_parsed" "$out_cfg"
  chmod 600 "$out_cfg"
  if [[ -n "$url_sidecar" ]]; then
    if [[ -s "$tmp_url" ]]; then
      mkdir -p "$(dirname "$url_sidecar")"
      mv "$tmp_url" "$url_sidecar"
      chmod 600 "$url_sidecar"
    else
      rm -f "$tmp_url" "$url_sidecar"
    fi
  fi
  return 0
}
acquire_validated_hiddify_config(){
  local out_prepared="$1" out_url="$2" raw_input rc=0
  raw_input=$(mktemp)
  if ! choose_hiddify_input "$raw_input"; then
    rm -f "$raw_input"
    return 1
  fi
  prepare_active_config "$raw_input" "$out_prepared" "$out_url" || rc=$?
  rm -f "$raw_input"
  if (( rc != 0 )); then
    case "$rc" in
      2)
        msg "hiddify-core Missing" "hiddify-core binary was not found; cannot validate configuration. Install Hiddify Core first."
        ;;
      3)
        msg "Subscription Fetch Failed" "Could not download the subscription URL (empty response, HTTP error, or network failure).\n\n${LAST_CONFIG_ERROR:-Check the subscription URL and connectivity.}"
        ;;
      4)
        msg "Invalid Subscription (HTML)" "The subscription URL returned an HTML web page instead of a valid proxy subscription.\n\nPlease verify the subscription URL."
        ;;
      *)
        msg "Invalid Configuration" "Failed to parse configuration (the subscription URL is invalid, returned an HTML page, or contains no proxy nodes).\n\n${LAST_CONFIG_ERROR:-hiddify-core parse rejected input.}"
        ;;
    esac
    return 1
  fi
  return 0
}
extract_nodes_json(){
  local parsed_json="$1"
  jq -c '[
    (.outbounds[]? | select((.type // "") as $t | ($t != "direct" and $t != "block" and $t != "dns" and $t != "selector" and $t != "urltest")) | {
      tag: (.tag // "unnamed"),
      type: (.type // "unknown"),
      server: (.server // (.local_address[0] // "")),
      server_port: (.server_port // 0),
      fp: ((.type // "") + "|" + (.server // "") + "|" + ((.server_port // 0) | tostring) + "|" + (.uuid // .password // .private_key // ""))
    }),
    (.endpoints[]? | {
      tag: (.tag // "unnamed"),
      type: (.type // "endpoint"),
      server: (.peers[0].address // .address[0] // ""),
      server_port: (.peers[0].port // 0),
      fp: ((.type // "endpoint") + "|" + (.peers[0].address // "") + "|" + ((.peers[0].port // 0) | tostring) + "|" + (.private_key // ""))
    })
  ]' "$parsed_json"
}
config_save_entry(){
  local name="$1" src_file="$2" source_kind="$3" source_ref="${4:-}"
  valid_config_name "$name" || { warn "Invalid config name '$name' (use [a-zA-Z0-9._-])."; return 1; }
  init_config_store
  local parsed_tmp nodes_json node_count ctype now_ts dest_file summary idx_tmp rc=0
  ctype=$(detect_config_type "$src_file")
  parsed_tmp=$(mktemp)
  validate_config_with_core "$src_file" "$parsed_tmp" || rc=$?
  if (( rc == 2 )); then
    rm -f "$parsed_tmp"
    warn "hiddify-core binary is not installed; install Hiddify Core first."
    return 2
  elif (( rc == 3 )); then
    rm -f "$parsed_tmp"
    warn "Failed to fetch subscription URL for validation: ${LAST_CONFIG_ERROR:-}"
    return 3
  elif (( rc == 4 )); then
    rm -f "$parsed_tmp"
    warn "Subscription URL returned an HTML page instead of a proxy configuration."
    return 4
  elif (( rc != 0 )); then
    rm -f "$parsed_tmp"
    warn "Configuration validation failed (hiddify-core parse rejected input)."
    return 1
  fi
  nodes_json=$(extract_nodes_json "$parsed_tmp")
  node_count=$(jq 'length' <<< "$nodes_json")
  if (( node_count == 0 )); then
    rm -f "$parsed_tmp"
    warn "Parsed configuration contains 0 proxy nodes."
    return 1
  fi
  now_ts=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  dest_file="$CONFIG_DIR/${name}.cfg"
  summary="${ctype}: ${node_count} node(s)"
  snapshot >/dev/null
  if [[ "$ctype" == "subscription" || "$source_kind" == "url" ]]; then
    mv "$parsed_tmp" "$dest_file"
  else
    rm -f "$parsed_tmp"
    if [[ "$src_file" != "$dest_file" ]]; then
      cp "$src_file" "$dest_file"
    fi
  fi
  chmod 600 "$dest_file"
  idx_tmp=$(mktemp)
  jq --arg name "$name" \
     --arg file "$dest_file" \
     --arg src "$source_kind" \
     --arg ref "$source_ref" \
     --arg ctype "$ctype" \
     --arg ts "$now_ts" \
     --arg summary "$summary" \
     --argjson cnt "$node_count" \
     --argjson nodes "$nodes_json" \
     '.configs[$name] = {
        name: $name,
        file: $file,
        source: $src,
        source_ref: $ref,
        type: $ctype,
        added_at: (.configs[$name].added_at // $ts),
        updated_at: $ts,
        last_test: (.configs[$name].last_test // null),
        node_count: $cnt,
        parse_summary: $summary,
        nodes: $nodes
      }' "$CONFIG_INDEX" > "$idx_tmp"
  mv "$idx_tmp" "$CONFIG_INDEX"
  chmod 600 "$CONFIG_INDEX"
  log "Saved config '$name' ($summary, source=$source_kind)."
  return 0
}
config_set_active(){
  local name="$1" cfg_file src_kind src_ref tmp_active tmp_url idx_tmp rc=0
  init_config_store
  cfg_file=$(jq -r --arg n "$name" '.configs[$n].file // empty' "$CONFIG_INDEX")
  if [[ -z "$cfg_file" || ! -r "$cfg_file" ]]; then
    warn "Config '$name' not found."
    return 1
  fi
  src_kind=$(jq -r --arg n "$name" '.configs[$n].source // ""' "$CONFIG_INDEX")
  src_ref=$(jq -r --arg n "$name" '.configs[$n].source_ref // ""' "$CONFIG_INDEX")
  tmp_active=$(mktemp)
  tmp_url=$(mktemp)
  prepare_active_config "$cfg_file" "$tmp_active" "$tmp_url" || rc=$?
  if (( rc != 0 )); then
    rm -f "$tmp_active" "$tmp_url"
    warn "Failed to prepare active configuration '$name': ${LAST_CONFIG_ERROR:-validation failed}."
    return 1
  fi
  snapshot >/dev/null
  idx_tmp=$(mktemp)
  jq --arg n "$name" '.active = $n' "$CONFIG_INDEX" > "$idx_tmp"
  mv "$idx_tmp" "$CONFIG_INDEX"
  chmod 600 "$CONFIG_INDEX"
  cp "$tmp_active" "$ETC/hiddify-links.txt"
  chmod 600 "$ETC/hiddify-links.txt"
  if [[ -s "$tmp_url" ]]; then
    mv "$tmp_url" "$ETC/hiddify-source-url"
    chmod 600 "$ETC/hiddify-source-url"
  elif [[ "$src_kind" == "url" && -n "$src_ref" ]]; then
    printf '%s\n' "$src_ref" > "$ETC/hiddify-source-url"
    chmod 600 "$ETC/hiddify-source-url"
    rm -f "$tmp_url"
  else
    rm -f "$tmp_url" "$ETC/hiddify-source-url"
  fi
  if [[ -d "$STATE/hiddify" ]]; then
    mv "$tmp_active" "$STATE/hiddify/active-config"
    if [[ -r "/etc/systemd/system/$HIDDIFY_UNIT" ]] && grep -q '^User=proxyroad-core' "/etc/systemd/system/$HIDDIFY_UNIT" && id -u proxyroad-core >/dev/null 2>&1; then
      chown proxyroad-core:proxyroad-core "$STATE/hiddify/active-config"
    fi
    chmod 600 "$STATE/hiddify/active-config"
    if systemctl is-active --quiet "$HIDDIFY_UNIT" 2>/dev/null; then
      if systemctl restart "$HIDDIFY_UNIT"; then
        local act_port="" act_mode="1" act_wait="${PROXYROAD_START_WAIT_SEC:-5}" act_polls i
        if [[ ! "$act_wait" =~ ^[0-9]+$ ]] || (( act_wait < 1 )); then
          act_wait=5
        fi
        (( act_wait > 5 )) && act_wait=5
        act_polls=$(( act_wait * 2 ))
        if [[ -r "$STATE/hiddify-start.sh" ]]; then
          act_port=$(grep -oE -- '--in-proxy-port [^ ]+' "$STATE/hiddify-start.sh" | awk '{print $2; exit}' || true)
          grep -q -- '--tun' "$STATE/hiddify-start.sh" && act_mode="3"
        fi
        if [[ -n "$act_port" ]]; then
          for ((i=0; i<act_polls; i++)); do
            hiddify_is_ready "$act_mode" "$act_port" && break
            sleep 0.5
          done
        fi
      else
        warn "Failed to restart $HIDDIFY_UNIT after switching config."
      fi
    fi
  else
    rm -f "$tmp_active"
  fi
  log "Activated config '$name' ($cfg_file)."
  return 0
}
config_delete_entry(){
  local name="$1" cfg_file idx_tmp
  init_config_store
  cfg_file=$(jq -r --arg n "$name" '.configs[$n].file // empty' "$CONFIG_INDEX")
  [[ -n "$cfg_file" ]] || { warn "Config '$name' not found."; return 1; }
  snapshot >/dev/null
  rm -f "$cfg_file"
  idx_tmp=$(mktemp)
  jq --arg n "$name" 'del(.configs[$n]) | if .active == $n then .active = "" else . end' "$CONFIG_INDEX" > "$idx_tmp"
  mv "$idx_tmp" "$CONFIG_INDEX"
  chmod 600 "$CONFIG_INDEX"
  log "Deleted config '$name'."
  return 0
}
config_list_text(){
  init_config_store
  jq -r '
    .active as $act |
    if (.configs | length) == 0 then
      "No configurations stored."
    else
      .configs | to_entries | sort_by(.key)[] |
      "\(if .key == $act then "*" else " " end) \(.key) | \(.value.type) | \(.value.node_count) node(s) | added: \(.value.added_at) | last_test: \(.value.last_test // "never")"
    end
  ' "$CONFIG_INDEX"
}
apply_best_node(){
  local name="$1" mode="${2:-static}" interval="${3:-3m}"
  init_config_store
  local cfg_file parsed_tmp out_tmp win_fp win_tag target_name healthy_count
  cfg_file=$(jq -r --arg n "$name" '.configs[$n].file // empty' "$CONFIG_INDEX")
  [[ -r "$cfg_file" ]] || { warn "Config '$name' not found."; return 1; }
  if ! jq -e --arg n "$name" '(.configs[$n].test_results // []) | length > 0' "$CONFIG_INDEX" >/dev/null 2>&1; then
    test_config_nodes "$name" || return 1
  fi
  healthy_count=$(jq -r --arg n "$name" '[.configs[$n].test_results[]? | select(.success_rate > 0)] | length' "$CONFIG_INDEX")
  if (( healthy_count == 0 )); then
    warn "No nodes in '$name' succeeded during probing; applying top-ranked fallback node anyway."
  fi
  parsed_tmp=$(mktemp)
  if ! validate_config_with_core "$cfg_file" "$parsed_tmp"; then
    rm -f "$parsed_tmp"
    warn "Failed to parse config '$name'."
    return 1
  fi
  out_tmp=$(mktemp)
  snapshot >/dev/null
  if [[ "$mode" == "static" ]]; then
    win_fp=$(jq -r --arg n "$name" '.configs[$n].test_results[0].fp // empty' "$CONFIG_INDEX")
    win_tag=$(jq -r --arg n "$name" '.configs[$n].test_results[0].tag // empty' "$CONFIG_INDEX")
    jq --arg fp "$win_fp" --arg tag "$win_tag" '{
      outbounds: ([.outbounds[]? | select(
        ((.type // "") + "|" + (.server // "") + "|" + ((.server_port // 0) | tostring) + "|" + (.uuid // .password // .private_key // "")) == $fp
        or (.tag // "") == $tag
      )] | .[0:1])
    }' "$parsed_tmp" > "$out_tmp"
    target_name="${name}-best"
    if [[ "$(jq '.outbounds | length' "$out_tmp")" -eq 0 ]]; then
      rm -f "$parsed_tmp" "$out_tmp"
      warn "Could not extract winning node '$win_tag' from '$name'."
      return 1
    fi
    config_save_entry "$target_name" "$out_tmp" "best-static" "$name" || { rm -f "$parsed_tmp" "$out_tmp"; return 1; }
    config_set_active "$target_name" || { rm -f "$parsed_tmp" "$out_tmp"; return 1; }
  elif [[ "$mode" == "urltest" ]]; then
    local tags_json
    if (( healthy_count > 0 )); then
      tags_json=$(jq -c --arg n "$name" '[.configs[$n].test_results[] | select(.success_rate > 0) | .tag]' "$CONFIG_INDEX")
    else
      tags_json=$(jq -c --arg n "$name" '[.configs[$n].test_results[] | .tag]' "$CONFIG_INDEX")
    fi
    jq --argjson tags "$tags_json" --arg iv "$interval" '
      (.outbounds | map(select((.type // "") as $t | ($t != "direct" and $t != "block" and $t != "dns" and $t != "selector" and $t != "urltest")))) as $nodes |
      {
        outbounds: ([{
          type: "urltest",
          tag: "auto",
          outbounds: (if ($tags | length) > 0 then $tags else [$nodes[].tag] end),
          url: "https://www.gstatic.com/generate_204",
          interval: $iv,
          tolerance: 50
        }] + $nodes)
      }' "$parsed_tmp" > "$out_tmp"
    target_name="${name}-auto"
    config_save_entry "$target_name" "$out_tmp" "best-urltest" "$name" || { rm -f "$parsed_tmp" "$out_tmp"; return 1; }
    config_set_active "$target_name" || { rm -f "$parsed_tmp" "$out_tmp"; return 1; }
  else
    rm -f "$parsed_tmp" "$out_tmp"
    warn "Unknown selection mode '$mode' (expected static or urltest)."
    return 1
  fi
  rm -f "$parsed_tmp" "$out_tmp"
  log "Applied best node mode=$mode from '$name' -> active='$target_name'."
  return 0
}
select_best_interactive(){
  local name="$1" mode_choice interval="3m"
  if ! jq -e --arg n "$name" '(.configs[$n].test_results // []) | length > 0' "$CONFIG_INDEX" >/dev/null 2>&1; then
    test_config_nodes "$name" || { msg "Benchmark Failed" "Failed to benchmark '$name'."; return 1; }
  fi
  msg "Node Ranking ($name)" "$(format_test_results_table "$name")"
  mode_choice=$(menu "Apply Best Node" "Choose how to apply the ranked results for '$name':" \
    "1" "Static winner (single fastest node)" \
    "2" "Auto urltest (auto-switch best node periodically)") || return 0
  case "$mode_choice" in
    1)
      if apply_best_node "$name" "static"; then
        msg "Best Node Applied" "Created and activated '${name}-best' (static winner)."
      else
        msg "Apply Failed" "Could not apply static winner from '$name'."
      fi
      ;;
    2)
      interval=$(input "URL-Test Interval" "Enter url-test-interval (e.g. 1m, 3m, 5m):" "3m") || return 0
      [[ "$interval" =~ ^[0-9]+(s|m|h)$ ]] || { msg "Invalid Interval" "Use duration like 30s, 3m, or 1h."; return 0; }
      if apply_best_node "$name" "urltest" "$interval"; then
        msg "Auto URLTest Applied" "Created and activated '${name}-auto' (interval=$interval)."
      else
        msg "Apply Failed" "Could not apply auto urltest from '$name'."
      fi
      ;;
  esac
}
config_pick_name(){
  local title="$1" prompt="$2"
  init_config_store
  local -a items=()
  local act n desc
  act=$(jq -r '.active // ""' "$CONFIG_INDEX")
  while IFS=$'\t' read -r n desc; do
    [[ -z "$n" ]] && continue
    [[ "$n" == "$act" ]] && desc="*ACTIVE* $desc"
    items+=("$n" "$desc")
  done < <(jq -r '.configs | to_entries | sort_by(.key)[] | "\(.key)\t\(.value.type) (\(.value.node_count) nodes)"' "$CONFIG_INDEX")
  if (( ${#items[@]} == 0 )); then
    msg "No Configs" "No configurations stored in $CONFIG_DIR yet."
    return 1
  fi
  menu "$title" "$prompt" "${items[@]}"
}
config_import_interactive(){
  local name src_choice tmp_in url fpath text rc=0
  name=$(input "Config Name" "Enter a short name for this configuration (e.g. main, work):" "") || return 0
  name="${name#"${name%%[![:space:]]*}"}"
  name="${name%"${name##*[![:space:]]}"}"
  if ! valid_config_name "$name"; then
    msg "Invalid Name" "Use 1-64 characters from [a-zA-Z0-9._-]."
    return 0
  fi
  src_choice=$(menu "Import Configuration" "Choose import source for '$name':" \
    "1" "Subscription URL (HTTP/HTTPS)" \
    "2" "Share link(s)" \
    "3" "Local file path" \
    "4" "Paste configuration text") || return 0
  tmp_in=$(mktemp)
  case "$src_choice" in
    1)
      url=$(input "Subscription URL" "Paste HTTP(S) subscription URL:" "") || { rm -f "$tmp_in"; return 0; }
      if [[ "$url" != https://* && "$url" != http://* ]]; then
        rm -f "$tmp_in"
        msg "Invalid URL" "URL must start with http:// or https://."
        return 0
      fi
      printf '%s\n' "$url" > "$tmp_in"
      local tmp_prepared
      tmp_prepared=$(mktemp)
      prepare_active_config "$tmp_in" "$tmp_prepared" || rc=$?
      if (( rc == 0 )); then
        config_save_entry "$name" "$tmp_prepared" "url" "$url" || rc=$?
      fi
      rm -f "$tmp_prepared"
      ;;
    2)
      local count=0 line
      while true; do
        line=$(input "Share Links" "Paste share link #$((count+1)) (${count} added; blank to finish):" "") || break
        line="${line#"${line%%[![:space:]]*}"}"
        line="${line%"${line##*[![:space:]]}"}"
        [[ -z "$line" ]] && break
        if [[ ! "$line" =~ ^(vless|vmess|trojan|ss|ssr|hysteria2|hy2|tuic|wireguard):// ]]; then
          msg "Unsupported Link" "Unsupported share-link scheme."
          continue
        fi
        if ! grep -Fxq -- "$line" "$tmp_in" 2>/dev/null; then
          printf '%s\n' "$line" >> "$tmp_in"
          count=$((count + 1))
        fi
      done
      if [[ ! -s "$tmp_in" ]]; then
        rm -f "$tmp_in"
        msg "Cancelled" "No share links were entered."
        return 0
      fi
      config_save_entry "$name" "$tmp_in" "links" "manual" || rc=$?
      ;;
    3)
      fpath=$(input "Local File Path" "Enter path to local config file:" "") || { rm -f "$tmp_in"; return 0; }
      if [[ ! -r "$fpath" || ! -s "$fpath" ]]; then
        rm -f "$tmp_in"
        msg "File Error" "File not readable or empty: $fpath"
        return 0
      fi
      cp "$fpath" "$tmp_in"
      config_save_entry "$name" "$tmp_in" "file" "$fpath" || rc=$?
      ;;
    4)
      text=$(input "Paste Config Text" "Paste JSON / YAML / WireGuard / base64 / links (or leave blank to open editor):" "") || { rm -f "$tmp_in"; return 0; }
      if [[ -z "$text" ]]; then
        "${EDITOR:-vi}" "$tmp_in" || true
      else
        printf '%s\n' "$text" > "$tmp_in"
      fi
      if [[ ! -s "$tmp_in" ]]; then
        rm -f "$tmp_in"
        msg "Empty Config" "No configuration text was provided."
        return 0
      fi
      config_save_entry "$name" "$tmp_in" "paste" "pasted" || rc=$?
      ;;
  esac
  rm -f "$tmp_in"
  if (( rc == 0 )); then
    local sum
    sum=$(jq -r --arg n "$name" '.configs[$n].parse_summary // ""' "$CONFIG_INDEX")
    msg "Config Imported" "Saved '$name' ($sum)."
  elif (( rc == 2 )); then
    msg "hiddify-core Missing" "Install Hiddify Core first so configs can be validated with 'hiddify-core parse'."
  elif (( rc == 3 )); then
    msg "Subscription Fetch Failed" "Could not download subscription URL for '$name'.\n\n${LAST_CONFIG_ERROR:-Check the URL and connectivity.}"
  elif (( rc == 4 )); then
    msg "Invalid Subscription (HTML)" "The subscription URL for '$name' returned an HTML web page instead of a proxy subscription."
  else
    msg "Validation Failed" "Could not validate configuration '$name'. ${LAST_CONFIG_ERROR:-Check format or connectivity.}"
  fi
}
config_manager_menu(){
  local choice name
  init_config_store
  while true; do
    choice=$(menu "Configuration Manager" "Manage Hiddify configurations ($CONFIG_DIR):" \
      "1" "List configurations" \
      "2" "Import configuration" \
      "3" "Set active configuration" \
      "4" "Edit configuration" \
      "5" "Delete configuration" \
      "6" "Re-validate configuration" \
      "7" "Test config nodes (latency & connectivity)" \
      "8" "Select & apply best node (static / urltest)" \
      "9" "Back to Main Menu") || return 0
    case "$choice" in
      1)
        msg "Stored Configurations" "$(config_list_text)"
        ;;
      2)
        config_import_interactive || true
        ;;
      3)
        name=$(config_pick_name "Activate Configuration" "Select configuration to set active:") || continue
        if config_set_active "$name"; then
          msg "Activated" "Active configuration set to '$name'."
        else
          msg "Activation Failed" "Could not activate '$name'."
        fi
        ;;
      4)
        name=$(config_pick_name "Edit Configuration" "Select configuration to edit:") || continue
        local cfg_file edit_tmp rc=0
        cfg_file=$(jq -r --arg n "$name" '.configs[$n].file // empty' "$CONFIG_INDEX")
        [[ -r "$cfg_file" ]] || continue
        edit_tmp=$(mktemp)
        cp "$cfg_file" "$edit_tmp"
        "${EDITOR:-vi}" "$edit_tmp" || true
        if cmp -s "$cfg_file" "$edit_tmp"; then
          rm -f "$edit_tmp"
          msg "Unchanged" "No edits were made to '$name'."
          continue
        fi
        config_save_entry "$name" "$edit_tmp" "edit" "$cfg_file" || rc=$?
        rm -f "$edit_tmp"
        if (( rc == 0 )); then
          msg "Updated" "Updated and validated '$name'."
        else
          msg "Validation Failed" "Edited config was invalid; original '$name' was preserved."
        fi
        ;;
      5)
        name=$(config_pick_name "Delete Configuration" "Select configuration to delete:") || continue
        if confirm "Confirm Delete" "Delete configuration '$name' from $CONFIG_DIR?"; then
          config_delete_entry "$name" && msg "Deleted" "Removed configuration '$name'."
        fi
        ;;
      6)
        name=$(config_pick_name "Re-validate Configuration" "Select configuration to re-validate:") || continue
        local cfg_file rc=0
        cfg_file=$(jq -r --arg n "$name" '.configs[$n].file // empty' "$CONFIG_INDEX")
        [[ -r "$cfg_file" ]] || continue
        config_save_entry "$name" "$cfg_file" "$(jq -r --arg n "$name" '.configs[$n].source' "$CONFIG_INDEX")" "$(jq -r --arg n "$name" '.configs[$n].source_ref' "$CONFIG_INDEX")" || rc=$?
        if (( rc == 0 )); then
          msg "Validated" "'$name': $(jq -r --arg n "$name" '.configs[$n].parse_summary' "$CONFIG_INDEX")"
        else
          msg "Validation Failed" "'$name' failed 'hiddify-core parse'."
        fi
        ;;
      7)
        name=$(config_pick_name "Test Config Nodes" "Select configuration to benchmark:") || continue
        if test_config_nodes "$name"; then
          msg "Node Benchmark Complete" "$(format_test_results_table "$name")"
        else
          msg "Test Failed" "Could not benchmark '$name'."
        fi
        ;;
      8)
        name=$(config_pick_name "Select Best Node" "Choose configuration to rank and apply:") || continue
        select_best_interactive "$name" || true
        ;;
      9) return 0 ;;
    esac
  done
}
cleanup_test_session(){
  local root="$1" pidf pid
  if [[ -n "$root" && -d "$root" ]]; then
    for pidf in "$root"/*/core.pid; do
      [[ -r "$pidf" ]] || continue
      pid=$(cat "$pidf" 2>/dev/null || true)
      [[ -n "$pid" ]] && kill "$pid" 2>/dev/null || true
    done
    rm -rf "$root"
  fi
}
test_single_node_worker(){
  local core="$1" node_json="$2" workdir="$3" port="$4" out_result="$5"
  local test_url="${PROXYROAD_TEST_URL:-https://www.gstatic.com/generate_204}"
  local timeout_sec="${PROXYROAD_TEST_TIMEOUT:-5}"
  local cfg="$workdir/node.json" pid="" health_ok=0 s_ok=0
  local -a lat_ms=()
  mkdir -p "$workdir/data"
  jq -n --argjson node "$node_json" --argjson p "$port" '{
    log: {level: "error"},
    inbounds: [{type: "mixed", tag: "mixed-in", listen: "127.0.0.1", listen_port: $p}],
    outbounds: [$node]
  }' > "$cfg"

  "$core" -D "$workdir" srun -c "$cfg" >"$workdir/core.log" 2>&1 &
  pid=$!
  echo "$pid" > "$workdir/core.pid"

  local ready=0 i
  for ((i=0; i<30; i++)); do
    if ! kill -0 "$pid" 2>/dev/null; then
      break
    fi
    if port_in_use "$port"; then
      ready=1
      break
    fi
    sleep 0.1
  done

  if (( ready == 1 )); then
    if "$core" health --proxy "socks://127.0.0.1:$port" --http --timeout "${timeout_sec}s" >/dev/null 2>&1; then
      health_ok=1
    fi
    local raw code tsec ms
    for _ in 1 2 3; do
      raw=$(curl -x "socks5h://127.0.0.1:$port" --max-time "$timeout_sec" -o /dev/null -sS -w '%{http_code} %{time_total}' "$test_url" 2>/dev/null || echo "000 0")
      code=${raw%% *}
      tsec=${raw#* }
      if [[ "$code" == "204" || "$code" == "200" ]]; then
        s_ok=$((s_ok + 1))
        ms=$(awk -v t="$tsec" 'BEGIN{printf "%.0f", t * 1000}')
        lat_ms+=("$ms")
      fi
    done
  fi

  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  rm -f "$workdir/core.pid"

  local success_rate=$(( s_ok * 100 / 3 ))
  local median_ms="null"
  if (( ${#lat_ms[@]} > 0 )); then
    local -a sorted=()
    mapfile -t sorted < <(printf '%s\n' "${lat_ms[@]}" | sort -n)
    median_ms="${sorted[$(( ${#sorted[@]} / 2 ))]}"
  fi

  jq -n \
    --argjson node "$node_json" \
    --argjson health_ok "$health_ok" \
    --argjson s_ok "$s_ok" \
    --argjson rate "$success_rate" \
    --argjson med "$median_ms" \
    '{
      tag: ($node.tag // "unnamed"),
      type: ($node.type // "unknown"),
      server: ($node.server // ($node.local_address[0] // "")),
      server_port: ($node.server_port // 0),
      fp: (($node.type // "") + "|" + ($node.server // "") + "|" + (($node.server_port // 0) | tostring) + "|" + ($node.uuid // $node.password // $node.private_key // "")),
      health_ok: ($health_ok == 1),
      success_count: $s_ok,
      samples: 3,
      success_rate: $rate,
      median_ms: $med
    }' > "$out_result"
}
test_config_nodes(){
  local name="$1" core cfg_file parsed_tmp nodes_tmp test_root total=0
  init_config_store
  cfg_file=$(jq -r --arg n "$name" '.configs[$n].file // empty' "$CONFIG_INDEX")
  [[ -r "$cfg_file" ]] || { warn "Config '$name' not found."; return 1; }
  core=$(find_hiddify_core || true)
  [[ -n "$core" ]] || { warn "hiddify-core binary not found."; return 1; }

  parsed_tmp=$(mktemp)
  if ! validate_config_with_core "$cfg_file" "$parsed_tmp"; then
    rm -f "$parsed_tmp"
    warn "Failed to parse config '$name'."
    return 1
  fi
  nodes_tmp=$(mktemp)
  jq -c '.outbounds[]? | select((.type // "") as $t | ($t != "direct" and $t != "block" and $t != "dns" and $t != "selector" and $t != "urltest"))' "$parsed_tmp" > "$nodes_tmp"
  rm -f "$parsed_tmp"
  total=$(wc -l < "$nodes_tmp")
  if (( total == 0 )); then
    rm -f "$nodes_tmp"
    warn "No proxy nodes found in '$name'."
    return 1
  fi

  mkdir -p "$STATE/test"
  test_root=$(mktemp -d "$STATE/test/run_XXXXXX")
  local -a pids=()
  local idx=0 port_base=19200 port node_line p
  info "Testing $total node(s) in '$name' (max 3 concurrent, isolated under $STATE/test/)..."

  # shellcheck disable=SC2064
  trap "cleanup_test_session '$test_root'; rm -f '$nodes_tmp'" RETURN INT TERM
  while IFS= read -r node_line; do
    [[ -z "$node_line" ]] && continue
    idx=$((idx + 1))
    port=$(find_free_port $((port_base + (idx % 500)))) || port=$((port_base + idx))
    local wdir="$test_root/n_${idx}"
    local rfile="$test_root/res_${idx}.json"
    mkdir -p "$wdir"
    test_single_node_worker "$core" "$node_line" "$wdir" "$port" "$rfile" &
    pids+=("$!")
    if (( ${#pids[@]} >= 3 )); then
      wait "${pids[0]}" 2>/dev/null || true
      pids=("${pids[@]:1}")
    fi
  done < "$nodes_tmp"
  for p in "${pids[@]}"; do
    wait "$p" 2>/dev/null || true
  done

  local results_json now_ts idx_tmp
  results_json=$(jq -s 'sort_by(-(.success_rate // 0), (.median_ms // 999999))' "$test_root"/res_*.json 2>/dev/null || echo '[]')
  now_ts=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  idx_tmp=$(mktemp)
  jq --arg n "$name" --arg ts "$now_ts" --argjson res "$results_json" \
    '.configs[$n].last_test = $ts | .configs[$n].test_results = $res' "$CONFIG_INDEX" > "$idx_tmp"
  mv "$idx_tmp" "$CONFIG_INDEX"
  chmod 600 "$CONFIG_INDEX"
  cleanup_test_session "$test_root"
  rm -f "$nodes_tmp"
  trap - RETURN INT TERM
  log "Benchmarked $total node(s) in '$name' (best=$(jq -r '.[0].tag // "none"' <<< "$results_json"))."
  return 0
}
format_test_results_table(){
  local name="$1"
  init_config_store
  jq -r --arg n "$name" '
    "Rank | Tag | Type | Server | Success | Median",
    "-----|-----|------|--------|---------|-------",
    ((.configs[$n].test_results // []) | to_entries[] |
      "\(.key + 1) | \(.value.tag) | \(.value.type) | \(.value.server):\(.value.server_port) | \(.value.success_rate)% (\(.value.success_count)/\(.value.samples)) | \(if .value.median_ms == null then "fail" else "\(.value.median_ms)ms" end)")
  ' "$CONFIG_INDEX"
}
init_sub_store(){
  mkdir -p "$SUB_DIR"
  chmod 700 "$SUB_DIR"
  if [[ ! -s "$SUB_INDEX" ]] || ! jq -e '.subscriptions | type == "object"' "$SUB_INDEX" >/dev/null 2>&1; then
    printf '{"subscriptions":{}}\n' > "$SUB_INDEX"
  fi
  chmod 600 "$SUB_INDEX"
}
sub_fetch_and_parse(){
  local name="$1" url="$2" interval="${3:-}" core tmp_raw tmp_hdr tmp_parsed nodes_json node_count now_ts prev_nodes idx_tmp hdr_iv body_iv
  valid_config_name "$name" || { warn "Invalid subscription name '$name'."; return 1; }
  init_sub_store
  core=$(find_hiddify_core || true)
  [[ -n "$core" ]] || { warn "hiddify-core binary not found."; return 1; }
  tmp_raw=$(mktemp)
  tmp_hdr=$(mktemp)
  tmp_parsed=$(mktemp)
  local fetch_rc=0
  fetch_subscription_body "$url" "$tmp_raw" "$tmp_hdr" || fetch_rc=$?
  if (( fetch_rc != 0 )); then
    rm -f "$tmp_raw" "$tmp_hdr" "$tmp_parsed"
    warn "Failed to fetch subscription '$name' from $url (${LAST_CONFIG_ERROR:-fetch error})."
    return 1
  fi
  if ! "$core" parse "$tmp_raw" -o "$tmp_parsed" >/dev/null 2>&1 || [[ ! -s "$tmp_parsed" ]]; then
    rm -f "$tmp_raw" "$tmp_hdr" "$tmp_parsed"
    warn "Failed to parse fetched subscription '$name'."
    return 1
  fi
  nodes_json=$(extract_nodes_json "$tmp_parsed")
  node_count=$(jq 'length' <<< "$nodes_json")

  # Detect profile-update-interval from response header or subscription comments.
  hdr_iv=$(awk -F: 'tolower($1) ~ /^profile-update-interval/ {gsub(/[^0-9]/,"",$2); if($2!="") print $2"h"; exit}' "$tmp_hdr" 2>/dev/null || true)
  body_iv=$(grep -iE '^(//|#)profile-update-interval:' "$tmp_raw" 2>/dev/null | head -n1 | sed -E 's/[^0-9]//g' || true)
  [[ -n "$body_iv" ]] && body_iv="${body_iv}h"
  if [[ -z "$interval" ]]; then
    interval="${hdr_iv:-${body_iv:-$(jq -r --arg n "$name" '.subscriptions[$n].profile_update_interval // "24h"' "$SUB_INDEX")}}"
  fi

  snapshot >/dev/null
  if [[ -s "$SUB_DIR/${name}.parsed.json" ]]; then
    cp "$SUB_DIR/${name}.parsed.json" "$SUB_DIR/${name}.prev.json"
    chmod 600 "$SUB_DIR/${name}.prev.json"
  fi
  mv "$tmp_raw" "$SUB_DIR/${name}.raw"
  mv "$tmp_parsed" "$SUB_DIR/${name}.parsed.json"
  chmod 600 "$SUB_DIR/${name}.raw" "$SUB_DIR/${name}.parsed.json"
  rm -f "$tmp_hdr"

  now_ts=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  prev_nodes=$(jq -c --arg n "$name" '.subscriptions[$n].nodes // []' "$SUB_INDEX")
  idx_tmp=$(mktemp)
  jq --arg n "$name" \
     --arg url "$url" \
     --arg ts "$now_ts" \
     --arg iv "$interval" \
     --argjson cnt "$node_count" \
     --argjson nodes "$nodes_json" \
     --argjson prev "$prev_nodes" \
     '.subscriptions[$n] = {
        name: $n,
        url: $url,
        added_at: (.subscriptions[$n].added_at // $ts),
        last_fetch: $ts,
        node_count: $cnt,
        profile_update_interval: $iv,
        auto_update: (.subscriptions[$n].auto_update // false),
        nodes: $nodes,
        prev_nodes: $prev
      }' "$SUB_INDEX" > "$idx_tmp"
  mv "$idx_tmp" "$SUB_INDEX"
  chmod 600 "$SUB_INDEX"
  log "Fetched subscription '$name' ($node_count node(s), interval=$interval)."
  return 0
}
sub_list_text(){
  init_sub_store
  local timer_state
  timer_state=$(systemctl is-enabled "$SUB_TIMER" 2>/dev/null || echo "disabled")
  echo "Auto-update timer ($SUB_TIMER): $timer_state"
  jq -r '
    if (.subscriptions | length) == 0 then
      "No subscriptions configured."
    else
      .subscriptions | to_entries | sort_by(.key)[] |
      "\(.key) | \(.value.node_count) node(s) | interval: \(.value.profile_update_interval) | last_fetch: \(.value.last_fetch // "never") | \(.value.url)"
    end
  ' "$SUB_INDEX"
}
sub_pick_name(){
  local title="$1" prompt="$2"
  init_sub_store
  local -a items=()
  local n desc
  while IFS=$'\t' read -r n desc; do
    [[ -z "$n" ]] && continue
    items+=("$n" "$desc")
  done < <(jq -r '.subscriptions | to_entries | sort_by(.key)[] | "\(.key)\t\(.value.node_count) nodes (\(.value.profile_update_interval))"' "$SUB_INDEX")
  if (( ${#items[@]} == 0 )); then
    msg "No Subscriptions" "No subscriptions configured in $SUB_DIR yet."
    return 1
  fi
  menu "$title" "$prompt" "${items[@]}"
}
sub_diff_text(){
  local name="$1"
  init_sub_store
  jq -e --arg n "$name" '.subscriptions[$n] != null' "$SUB_INDEX" >/dev/null 2>&1 || { warn "Subscription '$name' not found."; return 1; }
  jq -r --arg n "$name" '
    .subscriptions[$n] as $s |
    ($s.prev_nodes // []) as $prev |
    ($s.nodes // []) as $cur |
    ([$prev[].fp] | INDEX(.[]; .)) as $pmap |
    ([$cur[].fp] | INDEX(.[]; .)) as $cmap |
    [$cur[] | select($pmap[.fp] == null)] as $added |
    [$prev[] | select($cmap[.fp] == null)] as $lost |
    "Subscription: \($n) (prev: \($prev|length), current: \($cur|length))",
    "Added (\($added|length)):",
    (if ($added|length) == 0 then "  (none)" else ($added[] | "  + \(.tag) [\(.type) \(.server):\(.server_port)]") end),
    "Lost (\($lost|length)):",
    (if ($lost|length) == 0 then "  (none)" else ($lost[] | "  - \(.tag) [\(.type) \(.server):\(.server_port)]") end)
  ' "$SUB_INDEX"
}
sub_merge_configs(){
  local target_name="${1:-merged-subs}"
  init_sub_store
  local -a pfiles=()
  local f merged_tmp total=0
  for f in "$SUB_DIR"/*.parsed.json; do
    [[ -r "$f" ]] && pfiles+=("$f")
  done
  if (( ${#pfiles[@]} == 0 )); then
    warn "No fetched subscriptions available to merge."
    return 1
  fi
  merged_tmp=$(mktemp)
  jq -s '{
    outbounds: (
      [.[].outbounds[]? | select((.type // "") as $t | ($t != "direct" and $t != "block" and $t != "dns" and $t != "selector" and $t != "urltest"))]
      | reduce .[] as $o (
          {seen: {}, list: []};
          (($o.type // "") + "|" + ($o.server // "") + "|" + (($o.server_port // 0) | tostring) + "|" + ($o.uuid // $o.password // $o.private_key // "")) as $fp |
          if .seen[$fp] then . else
            .seen[$fp] = true |
            .list += [$o + {tag: (($o.tag // "node") + " #" + ((.list | length) + 1 | tostring))}]
          end
        )
      | .list
    )
  }' "${pfiles[@]}" > "$merged_tmp"
  total=$(jq '.outbounds | length' "$merged_tmp")
  if (( total == 0 )); then
    rm -f "$merged_tmp"
    warn "Merged subscription output contained 0 nodes."
    return 1
  fi
  config_save_entry "$target_name" "$merged_tmp" "merged" "subscriptions"
  local rc=$?
  rm -f "$merged_tmp"
  (( rc == 0 )) && log "Merged ${#pfiles[@]} subscription(s) into config '$target_name' ($total unique nodes)."
  return $rc
}
set_sub_autoupdate(){
  local state="$1" interval="${2:-12h}" self_script
  self_script=$(readlink -f "${BASH_SOURCE[0]}" 2>/dev/null || echo "$0")
  if [[ "$state" == "on" ]]; then
    [[ "$interval" =~ ^[0-9]+(m|h|d)$ ]] || interval="12h"
    snapshot >/dev/null
    cat > "/etc/systemd/system/$SUB_SERVICE" <<EOF
[Unit]
Description=ProxyRoad Subscription Auto-Update
After=network-online.target
Wants=network-online.target
[Service]
Type=oneshot
ExecStart=/usr/bin/env bash $self_script --action sub-update-all
EOF
    cat > "/etc/systemd/system/$SUB_TIMER" <<EOF
[Unit]
Description=ProxyRoad Subscription Auto-Update Timer
[Timer]
OnBootSec=10m
OnUnitActiveSec=$interval
Persistent=true
[Install]
WantedBy=timers.target
EOF
    systemctl daemon-reload
    systemctl enable --now "$SUB_TIMER" >/dev/null 2>&1 || true
    log "Enabled subscription auto-update timer ($SUB_TIMER, interval=$interval)."
  else
    systemctl disable --now "$SUB_TIMER" 2>/dev/null || true
    systemctl stop "$SUB_SERVICE" 2>/dev/null || true
    rm -f "/etc/systemd/system/$SUB_TIMER" "/etc/systemd/system/$SUB_SERVICE"
    systemctl daemon-reload 2>/dev/null || true
    systemctl reset-failed "$SUB_TIMER" "$SUB_SERVICE" 2>/dev/null || true
    log "Disabled subscription auto-update timer."
  fi
}
sub_update_all(){
  init_sub_store
  local n url updated=0 failed=0
  while IFS=$'\t' read -r n url; do
    [[ -z "$n" || -z "$url" ]] && continue
    if sub_fetch_and_parse "$n" "$url"; then
      updated=$((updated + 1))
    else
      failed=$((failed + 1))
    fi
  done < <(jq -r '.subscriptions | to_entries[] | "\(.key)\t\(.value.url)"' "$SUB_INDEX")
  info "Updated $updated subscription(s) ($failed failed)."
  (( failed == 0 ))
}
sub_delete_entry(){
  local name="$1" idx_tmp
  init_sub_store
  jq -e --arg n "$name" '.subscriptions[$n] != null' "$SUB_INDEX" >/dev/null 2>&1 || { warn "Subscription '$name' not found."; return 1; }
  snapshot >/dev/null
  rm -f "$SUB_DIR/${name}.raw" "$SUB_DIR/${name}.parsed.json" "$SUB_DIR/${name}.prev.json"
  idx_tmp=$(mktemp)
  jq --arg n "$name" 'del(.subscriptions[$n])' "$SUB_INDEX" > "$idx_tmp"
  mv "$idx_tmp" "$SUB_INDEX"
  chmod 600 "$SUB_INDEX"
  log "Deleted subscription '$name'."
}
subscription_manager_menu(){
  local choice name url interval
  init_sub_store
  while true; do
    choice=$(menu "Multi-Subscription Manager" "Manage named subscriptions ($SUB_DIR):" \
      "1" "List subscriptions" \
      "2" "Add subscription" \
      "3" "Update subscription now" \
      "4" "Update all subscriptions" \
      "5" "Show node diff (new vs lost)" \
      "6" "Merge all subscriptions (deduplicated)" \
      "7" "Configure auto-update timer (opt-in)" \
      "8" "Delete subscription" \
      "9" "Back to Main Menu") || return 0
    case "$choice" in
      1)
        msg "Subscriptions" "$(sub_list_text)"
        ;;
      2)
        name=$(input "Subscription Name" "Enter a short name (e.g. sub1):" "") || continue
        name="${name#"${name%%[![:space:]]*}"}"
        name="${name%"${name##*[![:space:]]}"}"
        valid_config_name "$name" || { msg "Invalid Name" "Use [a-zA-Z0-9._-] only."; continue; }
        url=$(input "Subscription URL" "Paste HTTP(S) subscription URL:" "") || continue
        if [[ "$url" != https://* && "$url" != http://* ]]; then
          msg "Invalid URL" "Subscription URL must start with http:// or https://."
          continue
        fi
        if sub_fetch_and_parse "$name" "$url"; then
          msg "Subscription Added" "Fetched '$name' ($(jq -r --arg n "$name" '.subscriptions[$n].node_count' "$SUB_INDEX") nodes)."
        else
          msg "Fetch Failed" "Failed to fetch or parse subscription '$name'."
        fi
        ;;
      3)
        name=$(sub_pick_name "Update Subscription" "Select subscription to refresh:") || continue
        url=$(jq -r --arg n "$name" '.subscriptions[$n].url' "$SUB_INDEX")
        if sub_fetch_and_parse "$name" "$url"; then
          msg "Updated" "$(sub_diff_text "$name")"
        else
          msg "Update Failed" "Failed to update '$name'."
        fi
        ;;
      4)
        sub_update_all || true
        msg "Update All Complete" "$(sub_list_text)"
        ;;
      5)
        name=$(sub_pick_name "Subscription Diff" "Select subscription to inspect diff:") || continue
        msg "Node Diff ($name)" "$(sub_diff_text "$name")"
        ;;
      6)
        name=$(input "Merged Config Name" "Save merged deduplicated config as:" "merged-subs") || continue
        valid_config_name "$name" || { msg "Invalid Name" "Use [a-zA-Z0-9._-] only."; continue; }
        if sub_merge_configs "$name"; then
          msg "Merged Config Saved" "Saved deduplicated config '$name' ($(jq -r --arg n "$name" '.configs[$n].node_count' "$CONFIG_INDEX") unique nodes) in Configuration Manager."
        else
          msg "Merge Failed" "No subscription nodes could be merged."
        fi
        ;;
      7)
        local rc=0
        confirm_no "Auto-Update Timer" "Enable background systemd timer ($SUB_TIMER) to update subscriptions automatically?\n\nDefault is NO (opt-in). Choose No to disable." || rc=$?
        if (( rc == 0 )); then
          interval=$(input "Update Interval" "Enter timer interval (e.g. 6h, 12h, 24h):" "12h") || continue
          set_sub_autoupdate "on" "$interval"
          msg "Timer Enabled" "Enabled $SUB_TIMER (interval: $interval)."
        elif (( rc == 1 )); then
          set_sub_autoupdate "off"
          msg "Timer Disabled" "Subscription auto-update timer disabled."
        fi
        ;;
      8)
        name=$(sub_pick_name "Delete Subscription" "Select subscription to delete:") || continue
        if confirm "Confirm Delete" "Delete subscription '$name'?"; then
          sub_delete_entry "$name" && msg "Deleted" "Removed subscription '$name'."
        fi
        ;;
      9) return 0 ;;
    esac
  done
}
collect_diagnostics_json(){
  local h_active h_enabled t_active t_enabled h_port="" t_port=""
  h_active=$(systemctl is-active "$HIDDIFY_UNIT" 2>/dev/null | head -n1 || true)
  h_active=${h_active:-inactive}
  h_enabled=$(systemctl is-enabled "$HIDDIFY_UNIT" 2>/dev/null | head -n1 || true)
  h_enabled=${h_enabled:-disabled}
  t_active=$(systemctl is-active "$TOR_UNIT" 2>/dev/null | head -n1 || true)
  t_active=${t_active:-inactive}
  t_enabled=$(systemctl is-enabled "$TOR_UNIT" 2>/dev/null | head -n1 || true)
  t_enabled=${t_enabled:-disabled}

  if [[ -r "$STATE/hiddify-start.sh" ]]; then
    h_port=$(grep -oE -- '--in-proxy-port [^ ]+' "$STATE/hiddify-start.sh" | awk '{print $2; exit}' || true)
  fi
  if [[ -r "$ETC/tor/socks-port" ]]; then
    t_port=$(tr -d '[:space:]' < "$ETC/tor/socks-port" || true)
  elif [[ -r "$TORRC" ]]; then
    t_port=$(awk '/^SocksPort[[:space:]]+127\.0\.0\.1:/ {sub(/^127\.0\.0\.1:/,"",$2); print $2; exit}' "$TORRC" 2>/dev/null || true)
  fi

  local active_cfg=""
  if [[ -r "$CONFIG_INDEX" ]]; then
    active_cfg=$(jq -r '.active // ""' "$CONFIG_INDEX" 2>/dev/null || true)
  fi

  # Clash API (/proxies) and gRPC status
  local clash_json="" clash_ok="false" selected_proxy="" proxies_json="[]" grpc_up="false"
  local clash_secret=""
  if [[ -r "$STATE/hiddify/data/current-config.json" ]]; then
    clash_secret=$(jq -r '.experimental.clash_api.secret // ""' "$STATE/hiddify/data/current-config.json" 2>/dev/null || true)
  fi
  if [[ "$h_active" == "active" ]]; then
    port_in_use 17078 && grpc_up="true"
    local cport cauth=()
    [[ -n "$clash_secret" ]] && cauth=(-H "Authorization: Bearer $clash_secret")
    for cport in 16756 6756; do
      if port_in_use "$cport"; then
        clash_json=$(curl -fsS --max-time 1 "${cauth[@]}" "http://127.0.0.1:${cport}/proxies" 2>/dev/null || true)
        if [[ -n "$clash_json" ]] && jq -e '.proxies' <<< "$clash_json" >/dev/null 2>&1; then
          clash_ok="true"
          selected_proxy=$(jq -r '(.proxies.GLOBAL.now // .proxies.select.now // .proxies.auto.now // "")' <<< "$clash_json")
          proxies_json=$(jq -c '[.proxies | to_entries[] | {name: .key, type: .value.type, now: (.value.now // null), delay_ms: (.value.history[-1].delay // null)}]' <<< "$clash_json")
          break
        fi
      fi
    done
    if [[ "$clash_ok" == "false" && -r "$STATE/hiddify/data/current-config.json" ]]; then
      selected_proxy=$(jq -r '(.outbounds[]? | select(.type=="selector" or .type=="urltest") | .default // .outbounds[0] // "")' "$STATE/hiddify/data/current-config.json" 2>/dev/null | head -n1 || true)
    fi
  fi

  # Tor bootstrap & current bridge/transport
  local tor_pct=0 tor_summary="inactive" tor_transport="direct" tor_bridge=""
  if [[ "$t_active" == "active" ]]; then
    local ctrl_out
    if ctrl_out=$(tor_control_getinfo "status/bootstrap-phase" 2>/dev/null); then
      tor_pct=$(sed -nE 's/.*PROGRESS=([0-9]+).*/\1/p' <<< "$ctrl_out" | head -n1)
      tor_summary=$(sed -nE 's/.*SUMMARY="([^"]*)".*/\1/p' <<< "$ctrl_out" | head -n1)
    fi
    if [[ -z "$tor_pct" || "$tor_pct" == "0" ]]; then
      local jb
      jb=$(journalctl -u "$TOR_UNIT" -n 50 --no-pager 2>/dev/null | grep -E 'Bootstrapped [0-9]+%' | tail -n1 || true)
      if [[ -n "$jb" ]]; then
        tor_pct=$(sed -nE 's/.*Bootstrapped ([0-9]+)%.*/\1/p' <<< "$jb")
        tor_summary=$(sed -nE 's/.*Bootstrapped [0-9]+% \(([^)]+)\).*/\1/p' <<< "$jb")
      fi
    fi
    tor_pct=${tor_pct:-0}
    tor_summary=${tor_summary:-unknown}
  fi
  if [[ -s "$ETC/tor/bridges.txt" ]]; then
    tor_bridge=$(head -n1 "$ETC/tor/bridges.txt" | awk '{print $2" "$3}')
    tor_transport=$(awk 'NR==1 {print $2}' "$ETC/tor/bridges.txt")
  elif [[ -r "$TORRC" ]] && grep -q '^UseBridges 1' "$TORRC"; then
    tor_transport="bridged"
  fi

  # Parallel egress IP probes with short timeouts
  local tmp_eg dir_ip="" h_ip="" t_ip="" t_istor="false"
  tmp_eg=$(mktemp -d)
  if [[ "${PROXYROAD_SKIP_EGRESS:-0}" != "1" ]]; then
    curl -fsS --max-time 2 https://api.ipify.org >"$tmp_eg/direct" 2>/dev/null &
    local p_dir=$! p_hid="" p_tor=""
    if [[ "$h_active" == "active" && -n "$h_port" ]] && port_in_use "$h_port"; then
      curl -fsS --max-time "${PROXYROAD_EGRESS_TIMEOUT:-4}" -x "socks5h://127.0.0.1:${h_port}" https://api.ipify.org >"$tmp_eg/hiddify" 2>/dev/null &
      p_hid=$!
    fi
    if [[ "$t_active" == "active" && -n "$t_port" ]] && port_in_use "$t_port"; then
      curl -fsS --max-time "${PROXYROAD_EGRESS_TIMEOUT:-4}" --socks5-hostname "127.0.0.1:${t_port}" https://check.torproject.org/api/ip >"$tmp_eg/tor" 2>/dev/null &
      p_tor=$!
    fi
    wait "$p_dir" 2>/dev/null || true
    [[ -n "$p_hid" ]] && wait "$p_hid" 2>/dev/null || true
    [[ -n "$p_tor" ]] && wait "$p_tor" 2>/dev/null || true
    [[ -r "$tmp_eg/direct" ]] && dir_ip=$(tr -d '[:space:]' < "$tmp_eg/direct" || true)
    [[ -r "$tmp_eg/hiddify" ]] && h_ip=$(tr -d '[:space:]' < "$tmp_eg/hiddify" || true)
    if [[ -s "$tmp_eg/tor" ]]; then
      t_ip=$(jq -r '.IP // ""' "$tmp_eg/tor" 2>/dev/null || true)
      t_istor=$(jq -r '.IsTor // false' "$tmp_eg/tor" 2>/dev/null || echo "false")
    fi
  fi
  rm -rf "$tmp_eg"

  local ports_json h_err_json t_err_json
  ports_json=$(ss -lnt 2>/dev/null | awk 'NR>1 {print $4}' | sort -u | jq -R . | jq -s .) || ports_json="[]"
  h_err_json=$(journalctl -u "$HIDDIFY_UNIT" -n 60 --no-pager 2>/dev/null | awk 'tolower($0) ~ /err|warn|fatal|fail/' | tail -n 10 | jq -R . | jq -s .) || h_err_json="[]"
  t_err_json=$(journalctl -u "$TOR_UNIT" -n 60 --no-pager 2>/dev/null | awk 'tolower($0) ~ /err|warn|fatal|fail/' | tail -n 10 | jq -R . | jq -s .) || t_err_json="[]"

  jq -n \
    --arg ver "$PROXYROAD_VERSION" \
    --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --arg h_act "$h_active" \
    --arg h_ena "$h_enabled" \
    --arg h_port "${h_port:-}" \
    --arg act_cfg "$active_cfg" \
    --argjson clash_ok "$clash_ok" \
    --argjson grpc_up "$grpc_up" \
    --arg sel_proxy "$selected_proxy" \
    --argjson proxies "$proxies_json" \
    --argjson h_errs "$h_err_json" \
    --arg t_act "$t_active" \
    --arg t_ena "$t_enabled" \
    --arg t_port "${t_port:-}" \
    --argjson t_pct "$tor_pct" \
    --arg t_sum "$tor_summary" \
    --arg t_tr "$tor_transport" \
    --arg t_br "$tor_bridge" \
    --argjson t_errs "$t_err_json" \
    --arg dir_ip "$dir_ip" \
    --arg h_ip "$h_ip" \
    --arg t_ip "$t_ip" \
    --argjson t_istor "$t_istor" \
    --argjson ports "$ports_json" \
    '{
      version: $ver,
      timestamp: $ts,
      hiddify: {
        unit: "proxyroad-hiddify.service",
        active: $h_act,
        enabled: $h_ena,
        port: (if $h_port == "" then null else ($h_port | tonumber) end),
        active_config: (if $act_cfg == "" then null else $act_cfg end),
        clash_api_reachable: $clash_ok,
        grpc_listening: $grpc_up,
        selected_proxy: (if $sel_proxy == "" then null else $sel_proxy end),
        proxies: $proxies,
        recent_errors: $h_errs
      },
      tor: {
        unit: "proxyroad-tor.service",
        active: $t_act,
        enabled: $t_ena,
        socks_port: (if $t_port == "" then null else ($t_port | tonumber) end),
        bootstrap_pct: $t_pct,
        bootstrap_summary: $t_sum,
        transport: $t_tr,
        current_bridge: (if $t_br == "" then null else $t_br end),
        recent_errors: $t_errs
      },
      egress: {
        direct_ip: (if $dir_ip == "" then null else $dir_ip end),
        hiddify_ip: (if $h_ip == "" then null else $h_ip end),
        tor_ip: (if $t_ip == "" then null else $t_ip end),
        tor_verified: $t_istor
      },
      listening_ports: $ports
    }'
}
render_diagnostics_text(){
  local data="$1"
  jq -r '
    "=== ProxyRoad Live Diagnostics (\(.timestamp)) ===",
    "",
    "Services:",
    "  Hiddify (\(.hiddify.unit)): \(.hiddify.active) / \(.hiddify.enabled) | port=\(.hiddify.port // "none") | config=\(.hiddify.active_config // "default")",
    "    Clash API(16756): \(.hiddify.clash_api_reachable) | gRPC(17078): \(.hiddify.grpc_listening) | selected: \(.hiddify.selected_proxy // "n/a")",
    (if (.hiddify.proxies | length) > 0 then
      "    Proxies: " + ([.hiddify.proxies[] | "\(.name)(\(.type):\(.delay_ms // "-")ms)"] | join(", "))
    else empty end),
    "  Tor (\(.tor.unit)): \(.tor.active) / \(.tor.enabled) | socks=\(.tor.socks_port // "none") | bootstrap=\(.tor.bootstrap_pct)% (\(.tor.bootstrap_summary))",
    "    Transport: \(.tor.transport) | bridge=\(.tor.current_bridge // "direct")",
    "",
    "Egress IPs:",
    "  Direct:  \(.egress.direct_ip // "unavailable")",
    "  Hiddify: \(.egress.hiddify_ip // "unavailable")",
    "  Tor:     \(.egress.tor_ip // "unavailable") (verified=\(.egress.tor_verified))",
    "",
    "Listening TCP Sockets:",
    "  " + (.listening_ports | .[0:12] | join(", ")),
    "",
    "Recent Errors (Hiddify):",
    (if (.hiddify.recent_errors | length) == 0 then "  (none)" else (.hiddify.recent_errors[] | "  " + .) end),
    "Recent Errors (Tor):",
    (if (.tor.recent_errors | length) == 0 then "  (none)" else (.tor.recent_errors[] | "  " + .) end)
  ' <<< "$data"
}
live_diagnostics_panel(){
  local data key="" esc_rest=""
  while true; do
    data=$(collect_diagnostics_json)
    clear || true
    render_diagnostics_text "$data"
    echo
    echo "Refreshing every 3s... Press ESC or 'q' to return."
    if read -rsn1 -t 3 key; then
      if [[ "$key" == $'\x1b' ]]; then
        read -rsn2 -t 0.05 esc_rest || true
        [[ -z "$esc_rest" ]] && break
        continue
      elif [[ "$key" == "q" || "$key" == "Q" ]]; then
        break
      fi
    fi
  done
  return 0
}
diagnostics_menu(){
  local choice
  choice=$(menu "Diagnostics & Safety" "Choose diagnostics view:" \
    "1" "Live Diagnostics Panel (ESC to exit)" \
    "2" "Network Safety Report & Snapshot" \
    "3" "Back to Main Menu") || return 0
  case "$choice" in
    1) live_diagnostics_panel || true ;;
    2) network_report || true; snapshot | xargs -r echo "Snapshot:" ;;
    3) return 0 ;;
  esac
}
run_action(){
  local act="$1" core
  case "$act" in
    snapshot)
      snapshot
      ;;
    network-report|diagnostics)
      local sshports
      sshports=$(ss -lntp 2>/dev/null | awk '/sshd/ {print $4}' | sed -E 's/.*:([0-9]+)$/\1/' | sort -nu | paste -sd, -)
      echo "SSH ports: ${sshports:-not detected}"
      ss -lntup | head -n 22
      ufw status 2>/dev/null | head -n1 || echo "UFW: unavailable"
      ;;
    status)
      if (( CLI_JSON == 1 )); then
        collect_diagnostics_json
      else
        echo "Hiddify ($HIDDIFY_UNIT): $(systemctl is-active "$HIDDIFY_UNIT" 2>/dev/null || echo inactive) / $(systemctl is-enabled "$HIDDIFY_UNIT" 2>/dev/null || echo disabled)"
        echo "Tor ($TOR_UNIT): $(systemctl is-active "$TOR_UNIT" 2>/dev/null || echo inactive) / $(systemctl is-enabled "$TOR_UNIT" 2>/dev/null || echo disabled)"
      fi
      ;;
    verify-cli)
      core=$(find_hiddify_core) || die "hiddify-core binary not found."
      verify_hiddify_cli "$core"
      ;;
    start-hiddify) systemctl start "$HIDDIFY_UNIT" ;;
    stop-hiddify) systemctl stop "$HIDDIFY_UNIT" ;;
    restart-hiddify) systemctl restart "$HIDDIFY_UNIT" ;;
    start-tor) systemctl start "$TOR_UNIT" ;;
    stop-tor) systemctl stop "$TOR_UNIT" ;;
    restart-tor) systemctl restart "$TOR_UNIT" ;;
    tun-rollback)
      systemctl stop proxyroad-tun-rollback.timer 2>/dev/null || true
      systemctl stop proxyroad-tun-rollback.service 2>/dev/null || true
      systemctl stop "$HIDDIFY_UNIT" 2>/dev/null || true
      systemctl reset-failed proxyroad-tun-rollback.service proxyroad-tun-rollback.timer 2>/dev/null || true
      log "Executed non-interactive tun-rollback."
      ;;
    uninstall)
      if (( CLI_FULL == 1 )); then
        perform_uninstall full
      else
        perform_uninstall keep
      fi
      ;;
    config-list)
      config_list_text
      ;;
    config-import)
      [[ -n "$CLI_NAME" && -n "$CLI_FROM" ]] || die "--action config-import requires --name and --from."
      local imp_tmp rc=0
      imp_tmp=$(mktemp)
      case "$CLI_FROM" in
        url)
          [[ -n "$CLI_VALUE" ]] || { rm -f "$imp_tmp"; die "--value URL is required."; }
          [[ "$CLI_VALUE" == https://* || "$CLI_VALUE" == http://* ]] || { rm -f "$imp_tmp"; die "URL must be HTTP(S)."; }
          printf '%s\n' "$CLI_VALUE" > "$imp_tmp"
          local imp_prepared
          imp_prepared=$(mktemp)
          prepare_active_config "$imp_tmp" "$imp_prepared" || rc=$?
          if (( rc == 0 )); then
            config_save_entry "$CLI_NAME" "$imp_prepared" "url" "$CLI_VALUE" || rc=$?
          fi
          rm -f "$imp_prepared"
          ;;
        links)
          [[ -n "$CLI_VALUE" ]] || { rm -f "$imp_tmp"; die "--value share link(s) required."; }
          printf '%s\n' "$CLI_VALUE" | tr ',' '\n' > "$imp_tmp"
          config_save_entry "$CLI_NAME" "$imp_tmp" "links" "cli" || rc=$?
          ;;
        file)
          [[ -n "$CLI_VALUE" && -r "$CLI_VALUE" ]] || { rm -f "$imp_tmp"; die "Readable --value file path required."; }
          cp "$CLI_VALUE" "$imp_tmp"
          config_save_entry "$CLI_NAME" "$imp_tmp" "file" "$CLI_VALUE" || rc=$?
          ;;
        paste)
          if [[ -n "$CLI_VALUE" ]]; then
            printf '%s\n' "$CLI_VALUE" > "$imp_tmp"
          else
            cat > "$imp_tmp"
          fi
          config_save_entry "$CLI_NAME" "$imp_tmp" "paste" "cli" || rc=$?
          ;;
        *)
          rm -f "$imp_tmp"
          die "Unsupported --from '$CLI_FROM' (expected url|links|file|paste)."
          ;;
      esac
      rm -f "$imp_tmp"
      (( rc == 0 )) || die "Failed to import configuration '$CLI_NAME' (rc=$rc)."
      ok "Imported config '$CLI_NAME'."
      ;;
    config-activate)
      [[ -n "$CLI_NAME" ]] || die "--action config-activate requires --name."
      config_set_active "$CLI_NAME" || die "Failed to activate '$CLI_NAME'."
      ok "Activated config '$CLI_NAME'."
      ;;
    config-validate)
      [[ -n "$CLI_NAME" ]] || die "--action config-validate requires --name."
      init_config_store
      local vfile
      vfile=$(jq -r --arg n "$CLI_NAME" '.configs[$n].file // empty' "$CONFIG_INDEX")
      [[ -r "$vfile" ]] || die "Config '$CLI_NAME' not found."
      config_save_entry "$CLI_NAME" "$vfile" "$(jq -r --arg n "$CLI_NAME" '.configs[$n].source' "$CONFIG_INDEX")" "$(jq -r --arg n "$CLI_NAME" '.configs[$n].source_ref' "$CONFIG_INDEX")" || die "Validation failed for '$CLI_NAME'."
      ok "Validated '$CLI_NAME': $(jq -r --arg n "$CLI_NAME" '.configs[$n].parse_summary' "$CONFIG_INDEX")"
      ;;
    config-delete)
      [[ -n "$CLI_NAME" ]] || die "--action config-delete requires --name."
      config_delete_entry "$CLI_NAME" || die "Failed to delete '$CLI_NAME'."
      ok "Deleted config '$CLI_NAME'."
      ;;
    test-nodes)
      [[ -n "$CLI_NAME" ]] || die "--action test-nodes requires --name."
      test_config_nodes "$CLI_NAME" || die "Failed to test nodes for '$CLI_NAME'."
      format_test_results_table "$CLI_NAME"
      ;;
    select-best)
      [[ -n "$CLI_NAME" ]] || die "--action select-best requires --name."
      apply_best_node "$CLI_NAME" "${CLI_MODE:-static}" "${CLI_INTERVAL:-3m}" || die "Failed to select/apply best node for '$CLI_NAME'."
      format_test_results_table "$CLI_NAME"
      ;;
    sub-list)
      sub_list_text
      ;;
    sub-add)
      [[ -n "$CLI_NAME" && -n "$CLI_VALUE" ]] || die "--action sub-add requires --name and --value <url>."
      [[ "$CLI_VALUE" == https://* || "$CLI_VALUE" == http://* ]] || die "Subscription URL must be HTTP(S)."
      sub_fetch_and_parse "$CLI_NAME" "$CLI_VALUE" "${CLI_INTERVAL:-}" || die "Failed to add subscription '$CLI_NAME'."
      ok "Added subscription '$CLI_NAME'."
      ;;
    sub-update)
      if [[ -n "$CLI_NAME" ]]; then
        init_sub_store
        local surl
        surl=$(jq -r --arg n "$CLI_NAME" '.subscriptions[$n].url // empty' "$SUB_INDEX")
        [[ -n "$surl" ]] || die "Subscription '$CLI_NAME' not found."
        sub_fetch_and_parse "$CLI_NAME" "$surl" || die "Failed to update '$CLI_NAME'."
        sub_diff_text "$CLI_NAME"
      else
        sub_update_all
      fi
      ;;
    sub-update-all)
      sub_update_all
      ;;
    sub-diff)
      [[ -n "$CLI_NAME" ]] || die "--action sub-diff requires --name."
      sub_diff_text "$CLI_NAME"
      ;;
    sub-merge)
      sub_merge_configs "${CLI_NAME:-merged-subs}" || die "Failed to merge subscriptions."
      ok "Merged subscriptions into '${CLI_NAME:-merged-subs}'."
      ;;
    sub-autoupdate)
      local smode="${CLI_MODE:-off}"
      [[ "$smode" == "on" || "$smode" == "off" ]] || die "--mode must be 'on' or 'off'."
      set_sub_autoupdate "$smode" "${CLI_INTERVAL:-12h}"
      ;;
    sub-delete)
      [[ -n "$CLI_NAME" ]] || die "--action sub-delete requires --name."
      sub_delete_entry "$CLI_NAME" || die "Failed to delete '$CLI_NAME'."
      ok "Deleted subscription '$CLI_NAME'."
      ;;
    *)
      die "Unknown action: $act (run with --help for valid actions)"
      ;;
  esac
}
main(){
  parse_args "$@"
  init_env
  if [[ -n "$CLI_ACTION" ]]; then
    run_action "$CLI_ACTION"
    return 0
  fi
  local choice backup backend
  while true; do
    banner
    choice=$(menu "ProxyRoad Main Menu" "Select an operation:" \
      "1" "Install & Configure" \
      "2" "Configuration Manager" \
      "3" "Multi-Subscription Manager" \
      "4" "Manage Services" \
      "5" "Network Diagnostics & Safety Snapshot" \
      "6" "Uninstall ProxyRoad Services" \
      "7" "Exit") || exit 0
    case "$choice" in
      1)
        backup=$(snapshot)
        info "Safety snapshot created: $backup"
        backend=$(menu "Select Proxy Engine" "Choose the engine to install:" \
          "1" "Hiddify Core" "2" "Tor daemon") || continue
        if [[ "$backend" == 1 ]]; then install_hiddify || true; else install_tor || true; fi
        read -r -p "Press Enter to return to menu..." || true ;;
      2) config_manager_menu || true ;;
      3) subscription_manager_menu || true ;;
      4) manage || true ;;
      5) diagnostics_menu || true ;;
      6) uninstall || true ;;
      7) exit 0 ;;
    esac
  done
}
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
