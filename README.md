<h1 align="center">🐺 Direwolf-APRSThursday</h1>

<p align="center">
A Bash script that checks one or more callsigns in to the weekly <b>#APRSThursday</b> net
through <b>Dire Wolf</b> (KISS TCP), confirms delivery, and leaves the group again.
Built for an unattended Raspberry Pi + cron setup.
</p>

---

## ✨ What it does

For every callsign in the list, in turn:

1. **Check in.** It sends `CQ HOTG <random greeting>` to **ANSRVR** on RF, with an APRS message number `{ID}`.
2. **Confirm.** It watches for ANSRVR's `ack` in two places:
   - on RF, through a background `kissutil` receiver
   - on **APRS-IS**, through a read-only connection (passcode `-1`, it can't transmit anything).

   ANSRVR's acks often never get gated back to RF, so the APRS-IS check is what normally confirms delivery.
3. **Resend only when it's needed.**

   | Situation | What the script does |
   |---|---|
   | Ack received | Done. Nothing else is sent. |
   | Packet already on APRS-IS (an igate carried it) | No RF resends. A resend would only be dropped as a duplicate. One last try is sent only if ANSRVR never answers. |
   | Neither | Resends after 30, 60 and 120 s. |

4. **Leave the group right away.** As soon as ANSRVR replies `N:HOTG … Messages Sent`, the script sends `U HOTG`. Usually that is a few seconds after the check-in. Otherwise every check-in in the world would be gated to your local RF channel all evening.
5. **Ack every reply** that ANSRVR or APRSPH sends to your callsigns, so the servers don't keep retrying them on the air.

The log tells you exactly what happened, including which igate carried each packet:

```
2026-12-04 19:00:03 == OH6KW check-in ==
2026-12-04 19:00:03   -> [1/4] OH6KW>APRS,WIDE1-1,WIDE2-1::ANSRVR   :CQ HOTG 73 and all the best from the OH-land!{3NW
2026-12-04 19:00:05   <- ACK 3NW (ANSRVR -> OH6KW) on attempt 1, via APRS-IS, igated by OH6RDA (qAR)
2026-12-04 19:00:05   -> ack CC: OH6KW -> ANSRVR (N:HOTG 9 Messages Sent{CC)
2026-12-04 19:00:08   Unjoin OH6KW
2026-12-04 19:00:08   -> [1/2] OH6KW>APRS,WIDE1-1,WIDE2-1::ANSRVR   :U HOTG{WLF
2026-12-04 19:00:10   <- ACK WLF (ANSRVR -> OH6KW) on attempt 1, via APRS-IS, igated by OH6RDA (qAR)
...
2026-12-04 20:45:31 == Done: 8 acked, 0 without ack - 16 messages sent on RF ==
```

If a check-in fails, the log says whether the packet reached APRS-IS at all:
- `never seen on APRS-IS (no igate heard it?)`
- `it reached APRS-IS via OH6V (qAR), ANSRVR did not answer`

### Other features

- **Multiple callsigns**, each in its own time slot (`CALL_DELAY` + random `JITTER`), so the check-ins don't collide with each other or with periodic beacons.
- **Random greeting** from a list, different for every callsign in the same run. Texts over the 67-character APRS limit are truncated.
- **`TARGET=APRSPH` mode** sends `HOTG <text>` to APRSPH instead. The check-in is logged on aprsthursday.net without being relayed to the whole group, and no unjoin is needed.
- **Safe for cron.** A `flock` stops overlapping runs, every log line has a timestamp, and the APRS-IS listener reconnects by itself.
- **Every setting can be overridden from the environment** for testing.

## ⚙️ Requirements

- Linux with **Bash** (Raspberry Pi OS, Debian, Ubuntu…). Standard tools are used: `flock`, `getent`, `grep`, `sed`, `awk`, `pgrep`.
- **Dire Wolf** with KISS TCP enabled (`KISSPORT 8001` in `direwolf.conf`).
- **`kissutil`** (comes with Dire Wolf) in `PATH` or at `/usr/local/bin/kissutil`.
- *Optional but recommended:* outbound TCP to an APRS-IS server, port 14580, for the ack listener. Without it the script still works, but it sees only the acks that come over RF.

## 🛠️ Installation

```bash
sudo cp APRSThursday.sh /usr/local/bin/aprsthursday.sh
sudo chmod 755 /usr/local/bin/aprsthursday.sh
```

Then edit the **USER SETTINGS** block at the top of the script. At minimum, set your callsigns:

```bash
CALL_SIGNS=("N0CALL" "N0CALL-9")
```

## 🔧 Settings

| Variable | Default | Meaning |
|---|---|---|
| `CALL_SIGNS` | – | Callsigns to check in, in this order. Env: `CALLS="A B C"` |
| `TARGET` | `ANSRVR` | `ANSRVR` = normal `CQ HOTG` net; `APRSPH` = log-only check-in |
| `CUSTOM_MESSAGES` | 47 greetings | One is picked at random per callsign |
| `CALL_DELAY` | `900` | Seconds between callsign slots |
| `JITTER` | `90` | Random 0…N s added to each slot |
| `MAX_TRIES` | `4` | Check-in attempts (1 + 3 resends) |
| `RETRY_BASE` | `30` | First ack wait in seconds; doubles each time (30, 60, 120, 240) |
| `UNJOIN_DELAY` | `30` | Max seconds to wait for ANSRVR's `Messages Sent` before `U HOTG` |
| `UNJOIN_TRIES` | `2` | Unjoin attempts |
| `APRS_PATH_FIELD` | `APRS,WIDE1-1,WIDE2-1` | Tocall + digipeater path |
| `KISSHOST` / `KISSPORT` | `127.0.0.1` / `8001` | Dire Wolf KISS TCP |
| `IS_HOST` | `rotate.aprs2.net` | APRS-IS server for the ack listener. The worldwide rotation works everywhere; a regional pool (`euro.`, `noam.`, `asia.`, `aunz.`, `soam.aprs2.net`) or your nearest Tier 2 server is a bit closer. Set it empty (`IS_HOST=`) to disable. |
| `IS_PORT` | `14580` | APRS-IS filter port |
| `IS_LOGIN` | first call + `-14` | Read-only login name (passcode `-1`) |

## 🧪 Testing

Every setting can be overridden on the command line, so you can test without editing the script.

```bash
# 1. One callsign, logged at APRSPH only (no group join, nothing relayed to the net)
CALLS="N0CALL" TARGET=APRSPH /usr/local/bin/aprsthursday.sh

# 2. One callsign through ANSRVR, the real check-in + unjoin
CALLS="N0CALL" /usr/local/bin/aprsthursday.sh

# 3. Two callsigns quickly, 60 s apart instead of 15 min
CALLS="N0CALL N0CALL-9" CALL_DELAY=60 JITTER=0 /usr/local/bin/aprsthursday.sh

# 4. Without the APRS-IS listener (acks from RF only)
CALLS="N0CALL" TARGET=APRSPH IS_HOST= /usr/local/bin/aprsthursday.sh

# 5. Another APRS-IS server or another Dire Wolf
CALLS="N0CALL" TARGET=APRSPH IS_HOST=euro.aprs2.net KISSHOST=192.168.1.50 KISSPORT=8001 /usr/local/bin/aprsthursday.sh
```

What to look for in the output:
- `APRS-IS listener: … as N0CALL-14, filter g/N0CALL b/N0CALL` means the listener connected.
- `<- ACK … via APRS-IS, igated by XXXX (qAR)` means the server confirmed the message, and tells you which igate carried it.
- `== Done: 1 acked, 0 without ack - 2 messages sent on RF ==` is the summary line.

**Check that your check-in arrived** on the public #APRSThursday lists:
- https://aprsph.net/aprsthursday/
- https://aprs.to/events/aprs_thursday_checkins.php

> The net runs on Thursdays (UTC). Test check-ins on other days may get an ack but won't show up on the lists, so do the real check on a Thursday.

## 📅 Cron

#APRSThursday runs the whole Thursday, 00:00–23:59 **UTC**. This example starts every Thursday at 19:00 system local time:

```cron
# APRSThursday check-ins every Thursday at 19:00
00 19 * * 4 /usr/local/bin/aprsthursday.sh >> /home/pi/aprsthursday.log 2>&1
```

With 8 callsigns and the default 15-minute slots, a run takes about 1 h 50 min.

## 📡 Good to know

- **Why unjoin?** Sending `CQ HOTG` joins you to the group. While you're a member, ANSRVR sends you every check-in from around the world, and your igate transmits each of them on the local RF channel. Leaving right after your own check-in keeps the channel usable for everybody else.
- **Own-call digipeaters.** A digipeater doesn't repeat packets whose source is its own callsign. If a callsign in the list belongs to a digi, its check-in is only heard directly by nearby igates.
- **Logged on aprsthursday.net.** ANSRVR check-ins appear there automatically. Thanks to the acks, you'll know they arrived.

## 📝 Changelog

See [CHANGELOG.md](CHANGELOG.md).

---
73 de OH6KW
