# DishNet Cloud PBX

Multi-tenant hosted PBX service for DishNet Africa Ltd (Uganda, South Sudan):
FreeSWITCH + FusionPBX for voice, a Laravel **PBX Integration Service** between
the PBX and DishNet CloudBSS, customer self-service and staff portals, deployed
on DigitalOcean.

**Status: Phase 1 approved (2026-12-07). Phase 2 — pilot PBX build scripts and
runbook ready for DishNet to execute; nothing deployed yet.**

## Documents

* [`docs/phase1-architecture.md`](docs/phase1-architecture.md) — architecture, technology comparison (FusionPBX / FS PBX / FreePBX), multi-tenancy, CloudBSS integration, security, regulatory notes, costs, phased plan
* [`docs/decisions.md`](docs/decisions.md) — architecture decision record
* [`docs/phase2-runbook.md`](docs/phase2-runbook.md) — build `pbx-01` (sip.dishnetuganda.com) step by step
* [`docs/phase2-test-plan.md`](docs/phase2-test-plan.md) — registration, calls, isolation smoke tests
* [`docs/endpoints/dlink-dph-150ge.md`](docs/endpoints/dlink-dph-150ge.md) — D-Link DPH-150GE settings and results sheet

## Phase 2 tooling

| Path | Purpose |
|---|---|
| `deploy/pbx/preflight.sh` | read-only checks of a fresh Droplet (OS, RAM, DNS, ports) |
| `deploy/pbx/install.sh` | official FusionPBX installer, pinned commit; dry run by default |
| `deploy/pbx/harden.sh` | fixes installer defaults (SNMP, secret files, ESL password, firewall, IPv6, updates) |
| `deploy/pbx/tls.sh`, `tls-renew.sh` | Let's Encrypt for web + SIP TLS, with daily renewal |
| `deploy/pbx/verify.sh` | read-only PASS/FAIL report, safe to paste |
| `tools/latency-test.sh` / `.ps1` | region latency from customer sites |
| `tests/run.sh` | unit tests (CI also validates the generated firewall with `iptables-restore --test`) |

```bash
bash tests/run.sh
```

## Planned layout (after approval)

| Path | Contents |
|---|---|
| `pis/` | PBX Integration Service (Laravel): REST API for CloudBSS, customer portal, staff console, CDR rating, fraud controls |
| `deploy/` | Dry-run-first installers, firewall, backup and rollback scripts for the PBX and app servers |
| `docs/` | Architecture, decisions, runbooks |

## Rules

* No production change without DishNet approval.
* No credentials, SIP passwords or private keys in this repository.
* Every architectural decision is recorded in `docs/decisions.md`.
