# Phase 2 test plan — core PBX with D-Link DPH-150GE

Run after `verify.sh` passes and the phones are registered. Fill **Result**
(PASS / FAIL / N/A) and **Notes**, then paste the table back. Tools on the server:
`fs_cli`, `sngrep` (installed by the official installer) for SIP traces.

Phones: A = 1001, B = 1002, C = 1003 in `pilot`; X = 1001 in `pilot2`.

## Registration and security

| # | Test | Expected | Result | Notes |
|---|---|---|---|---|
| R1 | A registers over UDP | **Status → Registrations** shows 1001@pilot | | |
| R2 | A registers over TCP | registered | | |
| R3 | A registers over TLS 5061 | registered; `sngrep` shows no plaintext SIP for A | | |
| R4 | Wrong password on a spare phone, 10 attempts | rejected; source IP appears on the **Event Guard** page (blocked) | | unblock it afterwards |
| R5 | A's credentials with domain `pilot2…` | rejected (403/401) | | tenant isolation |
| R6 | Phone behind home router NAT | registers; stays registered 30 min | | |
| R7 | Phone on 4G hotspot / Starlink (CGNAT) | registers; stays registered 30 min | | |
| R8 | Pull network cable 2 min, reconnect | re-registers within 2 min | | |

## Calls (pilot tenant)

| # | Test | Expected | Result | Notes |
|---|---|---|---|---|
| C1 | A calls B | rings; two-way audio within 1 s of answer | | |
| C2 | Audio quality 5 min call | no one-way audio, no drop; note MOS/jitter if phone shows | | |
| C3 | Call over TLS + SRTP | audio OK; `fs_cli -x "show channels"` / phone shows SRTP | | |
| C4 | Hold / resume (A holds B) | B hears music on hold; resume restores audio | | |
| C5 | Mute | other side hears nothing; unmute restores | | |
| C6 | Blind transfer A→B→C | C rings, B–C talk, A free | | |
| C7 | Attended transfer | consult C, then complete; B–C talk | | |
| C8 | Call waiting | A on call with B, C calls A: tone + second line | | |
| C9 | Call forward always (`*72`/phone setting) A→C | B calls A → C rings | | |
| C10 | Forward on busy / no answer | as configured | | |
| C11 | DND | caller goes to voicemail/busy | | |
| C12 | Voicemail: leave + retrieve (`*97`) | message plays; MWI lamp on phone | | |
| C13 | Voicemail to email | email arrives with audio (needs SMTP — see note) | | |
| C14 | 3 simultaneous calls (6 phones) | all clear audio | | |

## Isolation smoke test (full suite in Phase 3)

| # | Test | Expected | Result | Notes |
|---|---|---|---|---|
| I1 | X (pilot2/1001) dials 1002 | reaches pilot2/1002 only — never pilot/1002 | | |
| I2 | X dials 1003 (exists only in pilot) | not found / error tone | | |
| I3 | X dials `*97` | X's own mailbox only | | |
| I4 | pilot admin user logged into the UI cannot switch to pilot2 | domain not selectable | | create a domain-admin user in pilot first |

## Not in scope yet

PSTN in/out (no trunk), IVR/queues/recording/conferences (Phase 3), automatic
provisioning (Phase 3), mobile push (Phase 3).

Note on C13: voicemail-to-email needs an SMTP relay configured in **Advanced → Default
Settings → email**. Which relay DishNet uses (and its credentials) is a DishNet decision;
skip C13 if none is available yet.
