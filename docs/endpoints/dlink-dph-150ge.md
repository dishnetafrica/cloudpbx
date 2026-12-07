# D-Link DPH-150GE on DishNet Cloud PBX

Status: **to be confirmed on the real phone in Phase 2.** I have not seen this phone's
admin guide; field names below are the standard SIP account fields and may be labelled
differently in its web UI. Record the actual labels and results here during testing.

## Before you start

* Firmware: note the current version (web UI → status page). Upgrade only to a
  version from D-Link's official support site, and record it below.
* Change the phone's web admin password from the factory default.
* Disable any "SIP ALG"/"SIP helper" on the customer router if calls lose audio
  or drop after ~30 s (common cause, not a PBX fault).

## SIP account settings (account 1)

| Setting (typical label) | Value |
|---|---|
| Account active | Enabled |
| Display name | staff name |
| SIP user ID / Register name | `1001` (… `1010`) |
| Authentication ID / user | `1001` (same as extension) |
| Password | the extension's password from FusionPBX (type it in; never email it) |
| SIP server / Registrar / Domain | `pilot.sip.dishnetuganda.com` |
| Port | `5060` (UDP/TCP) — `5061` for TLS |
| Outbound proxy | `sip.dishnetuganda.com` (port as above) — try without first |
| Transport | **TLS** if offered; otherwise **TCP**; UDP last |
| SRTP | **Optional** first; then **Compulsory/Required** if the phone supports it |
| Registration expiry | `120` s (keeps NAT/CGNAT bindings alive) |
| NAT keep-alive | Enabled, 15–30 s, if offered |
| STUN | Off (the PBX has a public IP and handles NAT) |
| Codecs (order) | G.722, PCMA (G.711A), PCMU (G.711U); disable others |
| DTMF | RFC 2833 / RFC 4733 |
| Voicemail number | `*97` (FusionPBX default feature code) |

## Results (fill in)

| Phone MAC (last 6) | Extension | Firmware | Transport used | TLS works? | SRTP works? | Notes |
|---|---|---|---|---|---|---|
| | 1001 | | | | | |
| | 1002 | | | | | |
| | … | | | | | |

## Automatic provisioning

FusionPBX 5.6 ships provisioning templates for Yealink, Grandstream, Polycom, Cisco,
Snom, Fanvil and others, but **no D-Link template**. After manual configuration works,
we decide in Phase 3 whether the DPH-150GE supports config-file provisioning well
enough to write a template (needs its configuration-file format from D-Link).
