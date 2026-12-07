# Phase 2 runbook — build the pilot PBX `pbx-01`

Status: **ready for DishNet to execute. Nothing has been run yet.**
Who runs it: DishNet (Claude has no access to DigitalOcean or the server). Paste the
outputs marked **[paste]** back; they contain no secrets. Never paste anything
marked **[secret]**.

| | |
|---|---|
| Hostname | `sip.dishnetuganda.com` (DishNet admin domain in FusionPBX) |
| Test tenant | `pilot.sip.dishnetuganda.com` — 10 extensions 1001–1010 for the 10 D-Link DPH-150GE |
| Second tenant (isolation smoke test) | `pilot2.sip.dishnetuganda.com` — extensions 1001–1002 |
| Software | official `fusionpbx-install.sh` @ `6ce315e`, FusionPBX 5.6, FreeSWITCH built from source, PostgreSQL 18 |

Time: about 2–3 hours, mostly waiting for FreeSWITCH to compile.

---

## 1. Measure latency first (decision D-CP12) — 30 minutes per site

At 2–3 customer sites (fibre, wireless and a Starlink site if possible):

```bash
SITE=kampala-office bash tools/latency-test.sh
```

Windows: `powershell -ExecutionPolicy Bypass -File tools\latency-test.ps1 -Site kampala-office`

**[paste]** the tables. I recommend the region with the lowest average and jitter;
FRA1 is the default if there is no clear winner.

## 2. DigitalOcean resources (control panel)

1. **Droplet** `pbx-01`: Debian 12 x64 · Premium AMD (or Intel) **4 vCPU / 8 GB / 160 GB** ·
   region from §1 · VPC: default for the region · **SSH key authentication only** ·
   enable the free Monitoring agent · IPv6 **off**.
2. **Reserved IP** → assign to `pbx-01`. All DNS points at the Reserved IP, so the
   Droplet can be rebuilt without touching phones.
3. **Cloud Firewall** `cloudpbx-pbx` → apply to `pbx-01`:

   | Type | Protocol | Ports | Sources |
   |---|---|---|---|
   | Inbound | TCP | 22 | All IPv4 (DigitalOcean web console; staff on Starlink have no fixed IP) |
   | Inbound | UDP | 51820 | All IPv4 (admin VPN — the only way to the web UI) |
   | Inbound | TCP | 80 | All IPv4 (Let's Encrypt; nginx redirects to 443) |
   | Inbound | UDP + TCP | 5060–5061 | All IPv4 (phones) |
   | Inbound | UDP | 16384–32768 | All IPv4 (voice) |
   | Inbound | ICMP | — | All IPv4 |
   | Outbound | all | all | all |

   Port 443 is **not** opened: the FusionPBX web UI is reached only through the
   admin VPN (traffic arrives inside UDP 51820). Ports 5080–5081 (SIP trunks) stay
   closed until a carrier is contracted. The server applies the same rules itself
   (`harden.sh`), so either layer alone still protects it.

4. **Staff access path (decision D-CP20):** DishNet staff work over Starlink (CGNAT,
   no fixed public IP), so access cannot be limited by IP. Instead:
   * **Web UI:** a small WireGuard VPN on the PBX itself (`admin-vpn.sh`); each
     staff laptop has its own key in the WireGuard app; 443 accepts only the VPN subnet `10.99.0.0/24`.
   * **SSH:** open (`CLOUDPBX_SSH_OPEN=yes`) so DigitalOcean's web console works;
     fail2ban bans after 6 failed logins; move to key-only SSH (§6a).

## 3. DNS (at the `dishnetuganda.com` DNS provider)

| Name | Type | Value |
|---|---|---|
| `sip.dishnetuganda.com` | A | Reserved IP |
| `*.sip.dishnetuganda.com` | A | Reserved IP (tenant domains) |

TTL 300 while testing.

## 4. Prepare the server

```bash
ssh root@sip.dishnetuganda.com
apt-get update && apt-get install -y git curl
git clone https://github.com/dishnetafrica/cloudpbx.git /opt/cloudpbx
```

(The repository is private: use a read-only deploy key or clone on a PC and `scp` it.)

```bash
install -d -m 700 /etc/cloudpbx
install -m 600 /opt/cloudpbx/deploy/pbx/cloudpbx.env.example /etc/cloudpbx/cloudpbx.env
nano /etc/cloudpbx/cloudpbx.env     # set CLOUDPBX_LE_EMAIL and CLOUDPBX_ADMIN_ALLOW
bash /opt/cloudpbx/deploy/pbx/preflight.sh
```

**[paste]** the preflight output. Continue only on `RESULT: PASS`.

## 5. Install (official installer, pinned)

```bash
bash /opt/cloudpbx/deploy/pbx/install.sh            # dry run — [paste]
bash /opt/cloudpbx/deploy/pbx/install.sh --apply    # 30–60 min
```

Use `tmux` or `screen` so a dropped SSH session does not kill the compile.
**[paste]** the last lines (the `/etc/cloudpbx/versions` block).
**[secret]** `/root/cloudpbx-install-*.log` holds the FusionPBX admin password:
read it on the server (`grep -A1 'username:' /root/cloudpbx-install-*.log`), do not paste it.

Rollback for this step: destroy and re-create the Droplet (Reserved IP/DNS unchanged).

## 5a. Admin VPN (before hardening)

```bash
bash /opt/cloudpbx/deploy/pbx/admin-vpn.sh setup --apply
```

On each staff Mac/PC: install **WireGuard** (Mac App Store / wireguard.com) →
**Add Empty Tunnel** → name it `DishNet PBX` → copy the **public key** it shows. On the server:

```bash
bash /opt/cloudpbx/deploy/pbx/admin-vpn.sh add-peer staff-name PUBLIC_KEY --apply
```

Paste the printed `[Peer]` block and `Address` line into the tunnel (keep the app's
own `PrivateKey` line), save, activate. Set the env file:

```bash
sed -i -e 's/^CLOUDPBX_ADMIN_ALLOW=.*/CLOUDPBX_ADMIN_ALLOW=10.99.0.0\/24/' /etc/cloudpbx/cloudpbx.env
grep -q '^CLOUDPBX_ADMIN_VPN_PORT=' /etc/cloudpbx/cloudpbx.env || echo 'CLOUDPBX_ADMIN_VPN_PORT=51820' >> /etc/cloudpbx/cloudpbx.env
grep -q '^CLOUDPBX_SSH_OPEN=' /etc/cloudpbx/cloudpbx.env || echo 'CLOUDPBX_SSH_OPEN=yes' >> /etc/cloudpbx/cloudpbx.env
```

The VPN starts answering once `harden.sh` opens UDP 51820. Web UI:
`https://10.99.0.1` (accept the certificate warning — the certificate names
`sip.dishnetuganda.com`), log in as `admin@sip.dishnetuganda.com`.

## 6. Harden

```bash
bash /opt/cloudpbx/deploy/pbx/harden.sh             # dry run — [paste]
bash /opt/cloudpbx/deploy/pbx/harden.sh --apply
```

When it reaches the firewall, **open a second SSH session (or a second web-console tab)**, confirm it connects,
then answer `y` in the first. If you do nothing, the old rules come back after 60 s.

What it changes and why (all found by reading the pinned installer):

| Installer default | Risk | harden.sh |
|---|---|---|
| `snmpd` enabled with community `public` | information disclosure | disabled |
| `/etc/fusionpbx/config.conf` mode 664 (DB password, world-readable) | any local user reads DB password | 640 root:www-data |
| `/etc/cron.daily/fusionpbx-*` mode 755 with the DB password inside | same | 700 |
| event socket password `ClueCon` | local privilege abuse of FreeSWITCH | random, stored in config.conf + `/root/.fs_cli_conf` |
| 22, 443, 7443, 1194 open to the internet | admin UI / SSH brute force | 22/443 allowlist only; 7443/1194 closed |
| IPv6 inbound open | bypasses IPv4 rules | dropped |
| no automatic security updates | unpatched OS | `unattended-upgrades` (no auto-reboot) |

Backups of every replaced file: `/var/backups/cloudpbx/<stamp>/`.

### 6a. Key-only SSH (recommended soon)

On your Mac: `ssh-keygen -t ed25519` then `cat ~/.ssh/id_ed25519.pub`; on the server,
append that line to `/root/.ssh/authorized_keys`. Test a new SSH login with the key,
then (only then) set `PasswordAuthentication no` in `/etc/ssh/sshd_config.d/50-cloudpbx.conf`
and `systemctl reload ssh`. The DigitalOcean Recovery Console remains the fallback.

## 7. TLS certificate

```bash
bash /opt/cloudpbx/deploy/pbx/tls.sh               # dry run
bash /opt/cloudpbx/deploy/pbx/tls.sh --apply
```

Then **enable SIP over TLS** in FusionPBX (it is off by default in 5.6), over the admin VPN: `https://10.99.0.1` → log in as admin →
**change the admin password** → **Advanced → Variables**:

| Variable | Set to |
|---|---|
| `internal_ssl_enable` | `true` |
| `sip_tls_version` | `tlsv1.2` (default also allows TLS 1.0/1.1) |

Save, then **Status → SIP Status → internal → Restart** (or `fs_cli -x "sofia profile internal restart"`).

## 8. Verify

```bash
bash /opt/cloudpbx/deploy/pbx/verify.sh            # [paste]
```

Must end `RESULT: PASS`.

## 9. Test tenants and extensions (FusionPBX UI)

1. **Advanced → Domains → +**: `pilot.sip.dishnetuganda.com`, then `pilot2.sip.dishnetuganda.com`.
2. Switch to `pilot.sip.dishnetuganda.com` (domain selector, top right) →
   **Accounts → Extensions → +**: extension `1001`, range `10` (creates 1001–1010).
   Leave the generated passwords (FusionPBX generates random ones). Enable voicemail.
3. Switch to `pilot2…` → extensions `1001`–`1002`.
4. Record which physical phone (MAC) gets which extension in the table in
   `docs/endpoints/dlink-dph-150ge.md` — **without** passwords.

SIP passwords go into the phones directly from the FusionPBX screen; do not send them by email or chat.

## 10. Phones and tests

Configure the D-Links per [`endpoints/dlink-dph-150ge.md`](endpoints/dlink-dph-150ge.md),
then run [`phase2-test-plan.md`](phase2-test-plan.md) and **[paste]** the filled table.

## 11. FS PBX bake-off (decision D-CP3) — separate, throwaway Droplet

After §10 passes: a separate 2 vCPU / 4 GB Debian 12 Droplet (`lab-fspbx`), installed
following the FS PBX README, same firewall restriction for its web UI. We repeat
§9–10 with 2–3 phones and score it against FusionPBX (isolation, provisioning,
API for the integration service, upgrade path, customer UI). Destroy it afterwards.
