# Changelog

## 2.3 – 2026-12-04
- **Unjoin right after the check-in is done.** `U HOTG` goes out as soon as ANSRVR replies
  `N:HOTG … Messages Sent`, typically a few seconds after the check-in. Previously the script
  always waited a fixed 60 s. `UNJOIN_DELAY` is now the *maximum* wait (default 30 s).
- **No useless RF resends.** The APRS-IS listener now also follows the station's own packets
  (`b/` filter). If a check-in is already on APRS-IS, the script doesn't resend it on RF. A resend
  would only be dropped as a duplicate. One last try is sent only if ANSRVR never answers.
- The log shows which igate carried each message (`igated by OH6RDA (qAR)`). A failed check-in
  says whether it ever reached APRS-IS.
- The APRS-IS listener reconnects automatically if the server drops the connection.
- Each callsign in the same run gets a different greeting.
- The summary line shows how many messages were sent on RF.

## 2.2 – 2026-12-03
- Read-only APRS-IS listener (passcode `-1`, `g/` filter) for acks. ANSRVR's acks often travel only
  on the internet and are never gated to RF, so earlier versions resent every check-in 4 times.
- The log says whether the ack came via `radio` or `APRS-IS`.

## 2.0 / 2.1 – 2026-11-28 … 12-01
- Message numbers `{ID}`, so ANSRVR/APRSPH reply with an ack. Resends with exponential back-off
  (30, 60, 120 s) when no ack arrives.
- Background `kissutil` receiver for incoming frames.
- Each callsign leaves the group (`U HOTG`) right after its own check-in. Previously all of them
  stayed joined for the whole run, and every check-in worldwide was gated to the local channel.
- Time slots + random jitter, so check-ins don't keep hitting the same second as beacons.
- Server replies to our callsigns (e.g. `N:HOTG 8 Messages Sent{CC}`) are acked.
- 67-character limit enforced, `flock` against overlapping runs, timestamps on every log line.
- `TARGET=APRSPH` mode, and environment-variable overrides for testing.

## 1.x – 2025
- Original script: random greeting per callsign, sent once without a message number, and one
  delayed unjoin for all callsigns in the background.
