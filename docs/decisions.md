# DishNet Cloud PBX — Architecture decision record

Each decision is **Proposed** until DishNet approves it; then it is binding and
changes only by editing this file first. Context: [`phase1-architecture.md`](phase1-architecture.md).

| # | Decision | Status | Why / section |
|---|---|---|---|
| D-CP1 | Voice engine: FreeSWITCH, as built by the official FusionPBX installer (compiled from source — upstream default since late 2026; no SignalWire token needed) on Debian 12/13. *Amended 2026-12-07 after reading the installer.* | **Approved 2026-12-07** | §2, §3 |
| D-CP2 | PBX management and multi-tenancy: stock FusionPBX, one domain per customer, no local code modifications. | **Approved 2026-12-07** | §2.3, §4 |
| D-CP3 | FS PBX gets a one-week bake-off in the Phase 2 lab; D-CP2 is revisited only if FS PBX wins clearly. | **Approved 2026-12-07** | §2.4 |
| D-CP4 | FreePBX/Asterisk not used (no open-source multi-tenancy; per-tenant instances do not scale operationally). | **Approved 2026-12-07** | §2.2 |
| D-CP5 | CloudBSS is the commercial system of record; a separate Laravel "PBX Integration Service" (PIS) owns PBX provisioning, CDR rating, fraud controls and the customer portal. No shared database with CloudBSS. | **Approved 2026-12-07** | §5 |
| D-CP6 | PIS changes the PBX only via FreeSWITCH ESL and FusionPBX's own PostgreSQL tables (version-pinned, contract-tested on every upgrade); CDRs read-only. | **Approved 2026-12-07** | §5.4 |
| D-CP7 | FusionPBX UI, SSH, databases, ESL, Redis and monitoring are never exposed publicly; staff reach them via the DishNet Secure Connect VPN / DO VPC. | **Approved 2026-12-07** | §7.2 |
| D-CP8 | Docker for PIS, Redis and monitoring only; FreeSWITCH, FusionPBX and its PostgreSQL run directly on the host. | **Approved 2026-12-07** | §3.3 |
| D-CP9 | International and premium destinations disabled by default per tenant; per-tenant concurrency and spend limits mandatory. | **Approved 2026-12-07** | §7.1 |
| D-CP10 | SIP passwords are system-generated (24+ chars), shown once in the portal, never emailed, logged or sent to CloudBSS. | **Approved 2026-12-07** | §7.1 |
| D-CP11 | PSTN access only through licensed operators' SIP trunks; no PSTN launch in a country until the licence position is confirmed in writing. Uganda first. | **Approved 2026-12-07** | §6 |
| D-CP12 | Pilot on DigitalOcean; region chosen from measured latency; local edge node reconsidered at the Growth stage. | **Approved 2026-12-07** | §3.5 |
| D-CP13 | PIS and PBX deployment code live in a new private repository `dishnetafrica/cloudpbx`, separate from Secure Connect. | **Approved 2026-12-07** (DishNet created the repository) | §10 |

## Phase 2 decisions (2026-12-07)

| # | Decision | Status | Why |
|---|---|---|---|
| D-CP14 | Service hostname `sip.dishnetuganda.com` (DishNet admin domain); tenants are `<tenant>.sip.dishnetuganda.com` with a wildcard DNS record. | **Approved** (DishNet chose the hostname) | §3.6 |
| D-CP15 | Install with the official `fusionpbx-install.sh`, pinned to a reviewed commit (`6ce315e`, FusionPBX 5.6). The pin changes only after review on a lab server. | Proposed | Use the supported method; avoid unreviewed upstream changes. |
| D-CP16 | Keep the installer's iptables (legacy) firewall rather than nftables, because FusionPBX's Event Guard (SIP brute-force blocking) manages iptables chains. harden.sh regenerates the full rule set; DO Cloud Firewall mirrors it. | Proposed | Event Guard compatibility. |
| D-CP17 | Post-install hardening per `deploy/pbx/harden.sh`: snmpd off, secret-file modes, random ESL password, 22/443 allowlist, 7443/1194 closed, IPv6 inbound closed, unattended security updates. | Proposed | Findings from reading the installer (runbook §6). |
| D-CP18 | SIP TLS enabled (`internal_ssl_enable=true`) with TLS 1.2 only; Let's Encrypt renewed daily by timer; SIP profile restarted only when no calls are up. | Proposed | Installer default is TLS off, TLS 1.0+ allowed, and no renewal. |
| D-CP19 | Phase 2 access model: DishNet runs the scripts and pastes outputs, as for Secure Connect. | Assumed — confirm | No server access for Claude. |
| D-CP20 | Staff access without fixed IPs (Starlink CGNAT): web UI only through a WireGuard admin VPN on the PBX (`10.99.0.0/24`, UDP 51820, one key per staff laptop, generated on the laptop); SSH open to the internet for DigitalOcean's web console, protected by fail2ban, moving to key-only. | **Approved 2026-12-07** (DishNet: no fixed public IP, wants the web console) | Runbook §2, §5a |
