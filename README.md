# DishNet Cloud PBX

Multi-tenant hosted PBX service for DishNet Africa Ltd (Uganda, South Sudan):
FreeSWITCH + FusionPBX for voice, a Laravel **PBX Integration Service** between
the PBX and DishNet CloudBSS, customer self-service and staff portals, deployed
on DigitalOcean.

**Status: Phase 1 — architecture proposal awaiting DishNet approval. No code
yet; nothing deployed.**

## Documents

* [`docs/phase1-architecture.md`](docs/phase1-architecture.md) — architecture, technology comparison (FusionPBX / FS PBX / FreePBX), multi-tenancy, CloudBSS integration, security, regulatory notes, costs, phased plan
* [`docs/decisions.md`](docs/decisions.md) — architecture decision record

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
