# ProxyRoad — Smart Proxy & Tor Toolkit

Interactive terminal installer, configuration manager, and service toolkit for **Ubuntu and Debian** servers.

> Status: v2.0.0 — tested in disposable Debian 12 and Ubuntu 24.04 systemd containers. Always review third-party proxy configurations and test on a disposable VM before production use.

## Features

- English-language ASCII terminal UI powered by `whiptail`, with full cancel/Esc safety and non-interactive `--action` CLI support.
- **Hiddify Core** installation via the official upstream installer (`proxyroad-hiddify.service`), hardened as unprivileged `proxyroad-core` in local-proxy modes, with optional TUN mode guarded by a 120-second rollback timer (`proxyroad-tun-rollback`) and SSH client route check.
- **Configuration Manager**: named configurations in `/etc/proxyroad/configs/` (`index.json`), imported from subscription URLs, share links, local files, or pasted text, and validated natively with `hiddify-core parse`.
- **Latency Benchmark & Best-Node Selection**: concurrent single-node probing under `/var/lib/proxyroad/test/` with `hiddify-core health` + `curl`, ranked results, static winner or `urltest` auto-switching.
- **Multi-Subscription Manager**: named subscriptions under `/etc/proxyroad/subscriptions/` with `profile-update-interval` tracking, added/lost node diffs, fingerprint-deduplicated merging, and an opt-in systemd update timer (`proxyroad-sub-update.timer`).
- **Isolated Tor Daemon** (`proxyroad-tor.service`): own `/var/lib/tor-proxyroad/torrc` (`debian-tor`), collision-safe `SocksPort` detection (leaves `tor@default.service` and `/etc/tor/torrc` untouched unless you consent), authenticated `ControlPort` bootstrap monitoring, and support for **obfs4** (Triplebit or manual), **Snowflake**, and **WebTunnel** bridges.
- **Live Diagnostics & JSON Status**: real-time redrawing diagnostics panel (ESC exits cleanly) and `proxyroad status --json` reporting systemd status, Clash/gRPC proxy state, Tor bootstrap/bridge info, parallel egress IPs, listening sockets, and recent service errors.
- Network safety invariant: never edits UFW, nftables, iptables, or `sshd_config`, and captures pre-change snapshots under `/var/backups/proxyroad/`.

## Supported systems

- Ubuntu 24.04+ with systemd
- Debian 12+ with systemd
- CPU architectures supported by the upstream Hiddify Core installer

## Quick start

```bash
sudo apt-get update
sudo apt-get install -y git
git clone https://github.com/imotb/proxyroad.git
cd proxyroad
sudo bash install.sh
```

Or run non-interactively via CLI flags:

```bash
sudo bash install.sh --version
sudo bash install.sh --help
sudo proxyroad status --json
```

## Hiddify modes

1. **Local proxy** — Hiddify Core listens on a local mixed HTTP/SOCKS5 port (default `12334`) under the unprivileged `proxyroad-core` user.
2. **Shell proxy** — writes an optional environment file under `/etc/proxyroad/proxy.env`. Source it explicitly:
   `source /etc/proxyroad/proxy.env`.
3. **TUN** — system-wide traffic capture (`--tun`). Boot persistence is off by default; when opted in, `ExecStartPre` verifies the stored `/etc/proxyroad/ssh-client-ip` is routable before starting, and `proxyroad-tun-rollback` provides a 120-second rollback safety net.

## Tor modes and bridges

ProxyRoad configures an isolated Tor client (auto-selecting a free port such as `9052` if `9050` or `tor@default.service` is already present). Supported bridge modes:

- Direct Tor connection (no bridges)
- Manual bridge lines (`obfs4`, `snowflake`, or `webtunnel`)
- Fetching public `obfs4` bridge lines from Triplebit (with manual fallback if challenged)
- **Snowflake** bridges (installs `snowflake-client`)
- **WebTunnel** bridges (HTTPS tunnel transport; requires `webtunnel-client` or `lyrebird` binary)

Tor is **not** configured as a full-system VPN. Shell proxy variables are opt-in and do not automatically route systemd services.

## Public sample subscriptions

The installer lists optional third-party public sample sources and asks before downloading. Public proxy lists are untrusted, may be stale, and may expose metadata.

## Service management

```bash
systemctl status proxyroad-hiddify.service
journalctl -u proxyroad-hiddify.service -f
systemctl status proxyroad-tor.service
journalctl -u proxyroad-tor.service -f
proxyroad status --json
```

## Configuration locations

- `/etc/proxyroad/` — ProxyRoad-managed configurations, subscriptions, and Tor bridge metadata (`0700` root-only)
- `/var/lib/proxyroad/` — Hiddify runtime state and isolated test workspaces
- `/var/lib/tor-proxyroad/` — Isolated Tor `DataDirectory`, `torrc`, and control cookie (`debian-tor`)
- `/var/log/proxyroad.log` — Installer and action log (rotated via `/etc/logrotate.d/proxyroad`)
- `/var/backups/proxyroad/` — Pre-change network snapshots
- `/usr/local/bin/proxyroad` — CLI wrapper installed on first root run
- `/usr/local/bin/proxyroad-tun-rollback` — Manual 120s TUN rollback helper

## Upgrading from the old project name

If you previously installed the earlier release under a different project name, run that earlier release's full uninstall first so its legacy systemd units and directories are removed cleanly before installing ProxyRoad. ProxyRoad does not include automatic migration shims for legacy paths.

## Security notes

- Run only after reviewing `install.sh`.
- The upstream Hiddify installer is downloaded and executed from the official Hiddify Core repository.
- Tor bridge lines and third-party proxy subscriptions are untrusted external metadata.
- The script never modifies firewall rules (`ufw`, `nftables`, `iptables`) or `sshd_config`.

## License

MIT. See [LICENSE](LICENSE).
