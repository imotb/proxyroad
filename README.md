# ProxyRoad

**Smart Proxy & Tor Utility for Ubuntu / Debian servers**
**پروکسی‌رود — ابزار هوشمند پروکسی و تور برای سرورهای اوبونتو و دبیان**

[![Version](https://img.shields.io/badge/version-2.0.3-blue)](https://github.com/imotb/proxyroad/releases)
[![Platform](https://img.shields.io/badge/platform-Ubuntu%20%7C%20Debian-orange)](#requirements)
[![Shell](https://img.shields.io/badge/bash-single--file-green)](#what-is-proxyroad)
[![License](https://img.shields.io/badge/license-TBD-lightgrey)](#-license)

**English** | [فارسی](#فارسی)

---

## What is ProxyRoad?

ProxyRoad is a **single-file Bash installer and TUI** (`install.sh`) for
Ubuntu/Debian servers that installs and manages two independent egress engines:

1. **Hiddify Core client** — installed through the official upstream installer
   and run as `proxyroad-hiddify.service`, exposing a local **mixed HTTP/SOCKS5**
   inbound (default port `12334`), with an optional system-wide **TUN/VPN mode**
   protected by a 120-second rollback timer.
2. **An isolated Tor daemon** — `proxyroad-tor.service` with its own torrc, its
   own data directory and SOCKS5 endpoint, supporting **obfs4** (manual or
   [Triplebit](https://www.triplebit.org/bridges/)), **Snowflake** and
   **WebTunnel** bridges.

It is designed to be run **over SSH, as root**, with a `whiptail` menu interface
and an English-only ASCII TUI. Everything it changes lives under ProxyRoad-owned
paths; it **never** edits firewall rules or the SSH daemon configuration.

## Key features

- **Least privilege by default** — in local-proxy mode the service runs as an
  unprivileged `proxyroad-core` user with **zero capabilities**
  (`NoNewPrivileges`, `ProtectSystem=strict`); root / `CAP_NET_ADMIN` is used
  only for TUN mode.
- **SSH-safety guardrails** — before enabling TUN, the script checks `SSH_CONNECTION` (or `/etc/proxyroad/ssh-client-ip`, or prompts for an optional IPv4/IPv6 management IP in a local console session; leaving it blank cleanly cancels TUN mode), verifies the IP is routable, offers an opt-in boot toggle (default **off**), schedules a **120-second rollback timer**, and ships a manual `proxyroad-tun-rollback [--now|--cancel]` command.
- **Never touches distro services** — uses its own isolated Tor instance; if the distribution Tor occupies port 9050, ProxyRoad auto-selects a free isolated port (e.g. `9052`) and only disables the distro service after explicit consent.
- **Validated subscription & config pipeline** — subscription URLs (including `#fragment` names) are fetched with the `HiddifyNext/4.0.0` User-Agent, checked against HTML error pages and empty/HTTP-error responses, normalized via `hiddify-core parse` into `/var/lib/proxyroad/hiddify/active-config` (never passing a raw URL line to `run -c`), and verified with a configurable post-start health check (`PROXYROAD_START_WAIT_SEC`, default `60`s).
- **Non-destructive re-runs (ask before updating)** — if Hiddify Core or Tor is already installed, **Install & Configure** asks before downloading updates (default **No** keeps the existing installed component).
- **Flexible Tor bridge input** — manual bridge entry accepts `obfs4`, `snowflake`, and `webtunnel` lines with or without a leading `Bridge ` prefix, supporting IPv4, bracketed IPv6 (`[...]`), and hostnames, and normalizes them into `torrc`.
- **Per-node benchmark** — splits a config into single-node probes (max **3
  concurrent**, isolated working dirs, always cleaned up), measures median
  latency and success rate, caches results in `index.json`.
- **Best-node selection** — rank by *(success rate desc, median latency asc)* and
  apply a **static winner** or an **auto urltest** outbound with a configurable
  interval.
- **Multi-subscription manager** — named subscriptions, on-demand or
  opt-in systemd-timer auto-update, node **diff (added/lost)**, and
  **deduplicated merge** across subscriptions.
- **Live diagnostics** — a redrawing panel and `proxyroad status --json` showing
  service states, Clash API (`127.0.0.1:16756`) proxies/latencies, gRPC
  (`127.0.0.1:17078`), Tor bootstrap phase, parallel egress IPs
  (direct / proxy / Tor), listening ports and the last 10 error lines per service.
- **Operations hygiene** — `flock` single-instance lock, logrotate rule,
  pre-change `snapshot()` backups to `/var/backups/proxyroad`, cancel-safe
  dialogs everywhere (`Esc`/Cancel always returns cleanly).

## Requirements

- Ubuntu 20.04+ or Debian 12+ (x86_64 / arm64 / armv7)
- `systemd`, root (via SSH or console)
- Outbound internet for first install
- Dependencies (`whiptail`, `curl`, `jq`, …) are installed automatically

## Quick start

```bash
curl -fsSL https://raw.githubusercontent.com/imotb/proxyroad/main/install.sh -o proxyroad.sh
sudo bash proxyroad.sh
```

A CLI wrapper is installed to `/usr/local/bin/proxyroad`, so you can also run
`proxyroad status`, `proxyroad --help`, etc. afterwards.

## Main menu

```
1) Install & Configure       (Hiddify Core or Tor daemon)
2) Configuration Manager     (import / validate / benchmark / best-node)
3) Multi-Subscription Manager(add / update / diff / merge / auto-update)
4) Manage Services           (start / stop / restart / status)
5) Network Diagnostics & Safety Snapshot
6) Uninstall ProxyRoad Services
7) Exit
```

## Non-interactive CLI

For scripts and CI, every core operation also works without the TUI:

```bash
proxyroad status --json
proxyroad config-import  --name main --from file --value ./links.txt
proxyroad config-list
proxyroad config-validate --name main
proxyroad test-nodes     --name main
proxyroad select-best    --name main --mode urltest --interval 3m
proxyroad sub-add        --name sub1 --value https://provider.example/sub
proxyroad sub-update     --name sub1
proxyroad sub-diff       --name sub1
proxyroad sub-merge      --name merged
proxyroad sub-autoupdate --mode on --interval 12h
proxyroad uninstall      [--full]
```

`--from` accepts `url | links | file | paste`. Run `proxyroad --help` for the
full option reference (`--name`, `--value`, `--mode`, `--interval`, `--json`,
`--full`).

## Paths and services (created by ProxyRoad)

| Path / Unit | Purpose |
| :--- | :--- |
| `/etc/proxyroad/` | Configs (`configs/index.json`), subscriptions, `hiddify-source-url`, Tor bridges, `ssh-client-ip` |
| `/var/lib/proxyroad/` | Runtime state (`hiddify-start.sh`, benchmark dirs) |
| `/var/lib/tor-proxyroad/` | Isolated Tor data dir + `torrc` (owner `debian-tor`, mode `0600`) |
| `/var/log/proxyroad.log` | Audit log (logrotate-managed) |
| `/var/backups/proxyroad/` | Pre-change safety snapshots |
| `proxyroad-hiddify.service` | Hiddify Core client |
| `proxyroad-tor.service` | Isolated Tor client |
| `proxyroad-sub-update.timer/.service` | Opt-in subscription auto-update |
| `proxyroad-tun-rollback` | Manual 120-second TUN rollback command |

## Environment variables

| Variable | Default | Purpose |
| :--- | :--- | :--- |
| `PROXYROAD_TOR_WAIT_SEC` | `90` | Max wait for Tor bootstrap before warning |
| `PROXYROAD_START_WAIT_SEC` | `60` | Max wait for Hiddify core readiness (port/TUN) |
| `PROXYROAD_TEST_URL` | `https://www.gstatic.com/generate_204` | Benchmark target URL |
| `PROXYROAD_TEST_TIMEOUT` | `5` | Per-probe timeout (seconds) |
| `PROXYROAD_SKIP_EGRESS` | `0` | Set `1` to skip egress-IP probing in diagnostics |
| `PROXYROAD_EGRESS_TIMEOUT` | `4` | Egress probe timeout (seconds) |


## Safety promises

ProxyRoad **never** edits `ufw` / `nftables` / `iptables` rules, `sshd_config`,
distribution Tor files (`/etc/tor/torrc`, `tor@default.service`), or anything
that could drop your SSH session. Public configurations and bridges are treated
as untrusted third-party data: validated, never executed, and confirmed before use.

## Uninstall

```bash
proxyroad uninstall        # keep configs (/etc/proxyroad preserved)
proxyroad uninstall --full # remove everything incl. /etc/proxyroad
```

Snapshots in `/var/backups/proxyroad` and the audit log are kept intentionally.

## FAQ

**Does it change my server's routing?** Only in TUN mode (opt-in), which is
guarded by the 120-second rollback timer and the SSH-route pre-check.

**Can I run Hiddify and Tor at the same time?** Yes — they are independent
services; use Tor for a SOCKS5 endpoint and Hiddify for a mixed port.

**Where do benchmark results come from?** `hiddify-core health` plus 3 `curl`
samples per node; the median latency and success rate are stored in
`configs/index.json`.

### Subscription & TUN behavior and limitations

- **Subscription URLs (`install`, `config-import`, `config-activate`)**:
  ProxyRoad always fetches the subscription body using the Hiddify User-Agent
  (`HiddifyNext/4.0.0(linux) like ClashMeta v2ray sing-box`), validates that the
  response is non-empty and not an HTML page, parses it into normalized
  sing-box JSON with `hiddify-core parse`, and writes the parsed JSON to
  `/var/lib/proxyroad/hiddify/active-config` (saving the raw URL in
  `/etc/proxyroad/hiddify-source-url` or `configs/index.json`).
  - *Limitation*: Fetching a URL requires outbound connectivity at install,
    import, or activation time. After installation, `proxyroad-hiddify.service`
    starts from the already-parsed `active-config` on disk, so reboots do not
    depend on the subscription server being reachable; to pull fresh nodes from
    a subscription, use the Multi-Subscription Manager (`sub-update` /
    `sub-autoupdate`).
- **TUN mode without SSH (local console)**:
  When `SSH_CONNECTION` is unset, ProxyRoad checks `/etc/proxyroad/ssh-client-ip`
  and otherwise prompts for an optional IPv4/IPv6 management address. Leaving
  the prompt blank cancels TUN mode cleanly so you can use **Local proxy only**
  mode on a local console. Note that `hiddify-core --tun` creates `tun0` and
  Clash/gRPC APIs (`127.0.0.1:16756` / `17078`) rather than a mixed TCP port,
  so TUN readiness checks `tun*` + Clash/gRPC API while Local/Env modes check
  the configured proxy port. On slow/censored networks where the unit stays
  `active`/`activating` past `PROXYROAD_START_WAIT_SEC`, ProxyRoad reports a
  soft "still starting" notice instead of stopping the service; full startup
  logs are saved to `/var/log/proxyroad-hiddify-lastlog.txt`.
- **Re-install & Tor bridge normalization**:
  Re-running **Install & Configure** prompts before re-downloading an already
  installed Hiddify Core binary or updating installed `tor`/`obfs4proxy`
  packages (default **No** reuses the existing installation). Manual Tor bridge
  lines accept an optional `Bridge ` prefix, IPv4, bracketed IPv6 (`[...]`),
  and hostnames, and are normalized with `Bridge ` before writing `torrc`.


---
---

# فارسی

**پروکسی‌رود — ابزار هوشمند پروکسی و تور برای سرورهای اوبونتو و دبیان**

[English](#what-is-proxyroad) | **فارسی**

## پروکسی‌رود چیست؟

پروکسی‌رود یک **نصاب و رابط منویی تک‌فایلی** به زبان بش (`install.sh`) برای
سرورهای اوبونتو و دبیان است که دو موتور خروجی مستقل را نصب و مدیریت می‌کند:

1. **کلاینت هیدیفای‌کور** — با نصب‌کننده رسمی پروژه هیدیفای نصب می‌شود و به
   شکل سرویس `proxyroad-hiddify.service` اجرا می‌گردد؛ یک پورت محلی
   **HTTP/SOCKS5 ترکیبی** (پیش‌فرض `12334`) در اختیار می‌گذارد و در صورت نیاز
   حالت **TUN/VPN سراسری** با تایمر بازگشت خودکار ۱۲۰ ثانیه‌ای را نیز پشتیبانی می‌کند.
2. **سرویس تور ایزوله** — سرویس `proxyroad-tor.service` با torrc و پوشه داده و
   پورت SOCKS5 مستقل خودش، با پشتیبانی از بریج‌های **obfs4** (دستی یا از
   [تریپل‌بیت](https://www.triplebit.org/bridges/))، **Snowflake** و **WebTunnel**.

این ابزار برای اجرای **روی سرور، از طریق SSH و با کاربر root** طراحی شده است و
رابط آن منوی `whiptail` با TUI انگلیسی (ASCII) است. همه تغییرات فقط در مسیرهای
متعلق به خود پروژه انجام می‌شود و هرگز قوانین فایروال یا تنظیمات SSH سرور را
دستکاری نمی‌کند.

## ویژگی‌های کلیدی

- **کمترین دسترسی به‌صورت پیش‌فرض** — در حالت پروکسی محلی، سرویس با کاربر
  غیرممتاز `proxyroad-core` و **بدون هیچ قابلیت (capability)** اجرا می‌شود
  (`NoNewPrivileges`، `ProtectSystem=strict`)؛ دسترسی root و `CAP_NET_ADMIN`
  فقط در حالت TUN استفاده می‌شود.
- **محافظت از اتصال SSH** — پیش از فعال‌سازی TUN، متغیر `SSH_CONNECTION` (یا فایل
  `/etc/proxyroad/ssh-client-ip` و در نشست کنسول محلی دریافت اختیاری IPv4/IPv6؛
  خالی‌گذاشتن باعث لغو تمیز حالت TUN می‌شود) و مسیرپذیری آن بررسی می‌شود،
  گزینه بوت خودکار به‌صورت انتخابی (پیش‌فرض **خیر**) ارائه می‌شود و **تایمر
  بازگشت ۱۲۰ ثانیه‌ای** به‌همراه دستور دستی `proxyroad-tun-rollback [--now|--cancel]`
  در دسترس است.
- **دست‌نزدن به سرویس‌های سیستمی** — تورِ اختصاصی و ایزوله اجرا می‌شود؛ اگر تورِ
  توزیع پورت 9050 را اشغال کرده باشد، پروکسی‌رود به‌طور خودکار یک پورت ایزوله
  آزاد (مثلاً `9052`) انتخاب می‌کند و تنها با تأیید صریح شما سرویس سیستمی را غیرفعال می‌کند.
- **دریافت و اعتبارسنجی اشتراک‌ها** — آدرس اشتراک (حتی با `#fragment`) با
  User-Agent رسمی `HiddifyNext/4.0.0` دریافت می‌شود، صفحات HTML یا پاسخ‌های
  خالی پیش از ساخت سرویس رد می‌شوند، خروجی با `hiddify-core parse` به JSON
  استاندارد تبدیل و در `/var/lib/proxyroad/hiddify/active-config` ذخیره می‌شود
  و پس از راه‌اندازی با زمان انتظار قابل‌تنظیم (`PROXYROAD_START_WAIT_SEC`، پیش‌فرض ۶۰ ثانیه) بررسی می‌گردد.
- **پرهیز از دانلود تکراری** — اگر هسته هیدیفای یا تور از قبل نصب باشند، بخش
  **Install & Configure** پیش از دانلود/به‌روزرسانی سؤال می‌پرسد (پیش‌فرض **خیر** نسخه موجود را حفظ می‌کند).
- **پشتیبانی انعطاف‌پذیر از بریج‌های تور** — ورود دستی بریج‌های `obfs4`،
  `snowflake` و `webtunnel` چه با پیشوند `Bridge ` و چه بدون آن، همراه با
  آدرس‌های IPv4، IPv6 داخل کروشه (`[...]`) و نام دامنه پذیرفته و به‌صورت استاندارد در `torrc` ثبت می‌شود.
- **تست سرعت هر نود** — هر کانفیگ به نودهای تک‌تک شکسته می‌شود (حداکثر **۳
  probe هم‌زمان**، پوشه کاری ایزوله و با پاک‌سازی خودکار)، میانه تأخیر و نرخ
  موفقیت اندازه‌گیری و در `index.json` ذخیره می‌شود.
- **انتخاب بهترین نود** — رتبه‌بندی بر اساس *(نرخ موفقیت نزولی، میانه تأخیر صعودی)*
  و اعمال نود برنده (**استاتیک**) یا خروجی **urltest خودکار** با فاصله زمانی دلخواه.
- **مدیریت چند اشتراک** — اشتراک‌های نام‌دار، به‌روزرسانی دستی یا تایمر سیستمی
  (اختیاری)، **گزارش تغییر نودها (اضافه/حذف‌شده)** و **ادغام بدون تکرار** اشتراک‌ها.
- **دیاگنوستیک زنده** — پنل زنده و دستور `proxyroad status --json` شامل وضعیت
  سرویس‌ها، پروکسی‌ها و تأخیرها از Clash API (`127.0.0.1:16756`)، gRPC
  (`127.0.0.1:17078`)، مرحله bootstrap تور، IPهای خروجی (مستقیم / پروکسی / تور)،
  پورت‌های شنونده و ۱۰ خطای آخر هر سرویس.
- **بهداشت عملیات** — قفل تک‌نمونه با `flock`، قانون logrotate، **snapshot**
  ایمن پیش از هر تغییر در `/var/backups/proxyroad` و لغوپذیریِ همه دیالوگ‌ها
  (با `Esc`/Cancel همیشه به‌صورت تمیز برمی‌گردد).

## پیش‌نیازها

- اوبونتو ۲۰.۰۴ به بالا یا دبیان ۱۲ به بالا (x86_64 / arm64 / armv7)
- `systemd` و دسترسی root (از طریق SSH یا کنسول)
- اینترنت خروجی برای نصب اولیه
- پیش‌نیازها (`whiptail`، `curl`، `jq` و …) به‌صورت خودکار نصب می‌شوند

## شروع سریع

```bash
curl -fsSL https://raw.githubusercontent.com/imotb/proxyroad/main/install.sh -o proxyroad.sh
sudo bash proxyroad.sh
```

پس از نصب، یک لفاف اجرایی در `/usr/local/bin/proxyroad` ساخته می‌شود تا بتوانید
مستقیماً `proxyroad status` یا `proxyroad --help` را اجرا کنید.

## منوی اصلی

```
1) Install & Configure        (نصب هیدیفای‌کور یا تور)
2) Configuration Manager      (ورود / اعتبارسنجی / تست نودها / بهترین نود)
3) Multi-Subscription Manager (افزودن / به‌روزرسانی / مقایسه / ادغام / خودکار)
4) Manage Services            (start / stop / restart / status)
5) Network Diagnostics & Safety Snapshot
6) Uninstall ProxyRoad Services
7) Exit
```

## استفاده بدون رابط گرافیکی (CLI)

برای اسکریپت‌ها و CI همه عملیات اصلی بدون TUI هم در دسترس است:

```bash
proxyroad status --json
proxyroad config-import  --name main --from file --value ./links.txt
proxyroad config-list
proxyroad config-validate --name main
proxyroad test-nodes     --name main
proxyroad select-best    --name main --mode urltest --interval 3m
proxyroad sub-add        --name sub1 --value https://provider.example/sub
proxyroad sub-update     --name sub1
proxyroad sub-diff       --name sub1
proxyroad sub-merge      --name merged
proxyroad sub-autoupdate --mode on --interval 12h
proxyroad uninstall      [--full]
```

مقدار `--from` می‌تواند `url | links | file | paste` باشد. فهرست کامل گزینه‌ها
(`--name`، `--value`، `--mode`، `--interval`، `--json`، `--full`) در
`proxyroad --help` آمده است.

## مسیرها و سرویس‌ها (ساخته‌شده توسط پروکسی‌رود)

| مسیر / سرویس | کاربرد |
| :--- | :--- |
| `/etc/proxyroad/` | کانفیگ‌ها (`configs/index.json`)، اشتراک‌ها، `hiddify-source-url`، بریج‌های تور، `ssh-client-ip` |
| `/var/lib/proxyroad/` | وضعیت زمان اجرا (`hiddify-start.sh`، پوشه‌های تست) |
| `/var/lib/tor-proxyroad/` | پوشه داده تور ایزوله + `torrc` (مالک `debian-tor`، دسترسی `0600`) |
| `/var/log/proxyroad.log` | گزارش عملیات (با logrotate مدیریت می‌شود) |
| `/var/backups/proxyroad/` | snapshotهای ایمن پیش از تغییر |
| `proxyroad-hiddify.service` | کلاینت هیدیفای‌کور |
| `proxyroad-tor.service` | کلاینت تور ایزوله |
| `proxyroad-sub-update.timer/.service` | به‌روزرسانی خودکار اشتراک‌ها (اختیاری) |
| `proxyroad-tun-rollback` | دستور بازگشت ۱۲۰ ثانیه‌ای TUN |

## متغیرهای محیطی

| متغیر | پیش‌فرض | کاربرد |
| :--- | :--- | :--- |
| `PROXYROAD_TOR_WAIT_SEC` | `90` | حداکثر انتظار برای bootstrap تور قبل از هشدار |
| `PROXYROAD_START_WAIT_SEC` | `60` | حداکثر انتظار برای آماده‌شدن هیدیفای‌کور (پورت یا TUN) |
| `PROXYROAD_TEST_URL` | `https://www.gstatic.com/generate_204` | آدرس هدف تست نودها |
| `PROXYROAD_TEST_TIMEOUT` | `5` | مهلت هر probe (ثانیه) |
| `PROXYROAD_SKIP_EGRESS` | `0` | با `1` بررسی IP خروجی در دیاگنوستیک غیرفعال می‌شود |
| `PROXYROAD_EGRESS_TIMEOUT` | `4` | مهلت probe خروجی (ثانیه) |


## تعهدات ایمنی

پروکسی‌رود **هرگز** قوانین `ufw` / `nftables` / `iptables`، فایل
`sshd_config`، فایل‌های تورِ توزیع (`/etc/tor/torrc`، `tor@default.service`) یا
هر چیزی که بتواند اتصال SSH شما را قطع کند را ویرایش نمی‌کند. کانفیگ‌ها و
بریج‌های عمومی به‌عنوان داده غیرقابل‌اعتماد شخص ثالث در نظر گرفته می‌شوند:
اعتبارسنجی می‌شوند، هرگز اجرا نمی‌شوند و پیش از استفاده تأیید می‌گیرند.

## حذف نصب

```bash
proxyroad uninstall        # کانفیگ‌ها حفظ می‌شوند (/etc/proxyroad باقی می‌ماند)
proxyroad uninstall --full # حذف کامل شامل /etc/proxyroad
```

snapshotهای `/var/backups/proxyroad` و گزارش عملیات عمداً حفظ می‌شوند.

## پرسش‌های متداول

**آیا مسیریابی سرور را تغییر می‌دهد؟** فقط در حالت TUN (اختیاری) که با تایمر
بازگشت ۱۲۰ ثانیه‌ای و بررسی پیشینی مسیر SSH محافظت می‌شود.

**آیا می‌توانم هیدیفای و تور را هم‌زمان اجرا کنم؟** بله — دو سرویس مستقل‌اند؛
از تور برای پورت SOCKS5 و از هیدیفای برای پورت ترکیبی استفاده کنید.

**نتیجه تست نودها از کجا می‌آید؟** از `hiddify-core health` به‌همراه ۳ نمونه
`curl` برای هر نود؛ میانه تأخیر و نرخ موفقیت در `configs/index.json` ذخیره می‌شود.

### رفتار و محدودیت‌های اشتراک و حالت TUN

- **آدرس‌های اشتراک (`install`، `config-import`، `config-activate`)**:
  متن اشتراک همیشه با User-Agent هیدیفای دریافت، از نظر HTML/خالی‌بودن بررسی،
  با `hiddify-core parse` به JSON نرمال‌سازی و در `active-config` ذخیره می‌شود
  (آدرس خام در `/etc/proxyroad/hiddify-source-url` یا `configs/index.json`
  نگهداری می‌شود و هرگز به‌عنوان فایل کانفیگ مستقیم به `run -c` داده نمی‌شود).
  *محدودیت*: در زمان نصب/ورود/فعال‌سازی از URL دسترسی به سرور اشتراک لازم است؛
  اما پس از آن سرویس از `active-config` محلی بالا می‌آید و برای به‌روزرسانی دوره‌ای
  نودها باید از بخش Multi-Subscription Manager استفاده کرد.
- **حالت TUN بدون SSH (کنسول محلی)**:
  در نبود `SSH_CONNECTION`، در صورت نبودن `/etc/proxyroad/ssh-client-ip`، IP
  مدیریتی به‌صورت اختیاری پرسیده می‌شود و خالی گذاشتن آن حالت TUN را بدون خطا
  لغو می‌کند تا بتوانید از حالت پروکسی محلی استفاده کنید.


  در حالت `--tun`، هسته هیدیفای به‌جای پورت TCP محلی، رابط `tun0` و Clash API (`127.0.0.1:16756`) را بالا می‌آورد؛ همچنین اگر در شبکه‌های کند سرویس پس از `PROXYROAD_START_WAIT_SEC` همچنان در حال راه‌اندازی باشد، به‌جای توقف سرویس پیام راهنما نمایش داده می‌شود و گزارش کامل در `/var/log/proxyroad-hiddify-lastlog.txt` ذخیره می‌گردد.
- **حفظ نسخه موجود و نرمال‌سازی بریج تور**:
  در اجرای مجدد **Install & Configure** برای هیدیفای یا تور، پیش از دانلود
  نسخه جدید تأیید گرفته می‌شود (پیش‌فرض **خیر**). خطوط بریج دستی بدون نیاز
  به نوشتن `Bridge ` در ابتدا و با پشتیبانی از IPv6 کروشه‌دار (`[...]`) پذیرفته می‌شوند.


## 📜 License
This project is licensed under the [MIT License](https://raw.githubusercontent.com/imotb/proxyroad/refs/heads/main/LICENSE).
