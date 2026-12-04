#!/usr/bin/env bash
# APRSThursday check-in script for several callsigns via Dire Wolf (KISS TCP).
# https://github.com/oh6kw/Direwolf-APRSThursday
#
# What it does, for each callsign in turn:
#   1. Sends "CQ HOTG <random greeting>" to ANSRVR on RF, with a message number {ID}.
#   2. Watches both RF (kissutil) and APRS-IS (read-only) for ANSRVR's ack.
#      - ack seen               -> done, no more transmissions
#      - packet seen on APRS-IS -> an igate already delivered it, so no RF resends
#                                  (one last try only if ANSRVR never answers)
#      - neither                -> resend after 30, 60, 120 s ...
#   3. Leaves the group (U HOTG) as soon as ANSRVR reports "Messages Sent",
#      so the rest of the net isn't gated to the local RF channel all evening.
#   4. Acks every reply ANSRVR/APRSPH sends to our callsigns.
# Callsigns are spread into slots (CALL_DELAY + random JITTER) to keep the channel calm.
# TARGET=APRSPH logs the check-ins at aprsph.net only (no group, no relay, no unjoin).
# Every setting below can be overridden with an environment variable when testing, e.g.
#   CALLS="N0CALL" TARGET=APRSPH ./APRSThursday.sh
#
# Version history: see CHANGELOG.md. This is v2.3 (2026-12-04).

# =================================================================
# USER SETTINGS
# =================================================================

CALL_SIGNS=("CA1LL" "CA2LL" "CA3LL-9")
# Testing: CALLS="OH6KW" overrides the list (space-separated)
[ -n "$CALLS" ] && read -r -a CALL_SIGNS <<< "$CALLS"

# ANSRVR = normal CQ HOTG (relayed to the whole group, requires an unjoin)
# APRSPH = "HOTG text" to APRSPH: logged on the aprsthursday page, not relayed
#          to everyone and no group membership -> much less RF traffic
TARGET="${TARGET:-ANSRVR}"

# Message text (prefix is added automatically). Max 67 chars including the prefix:
# "CQ HOTG " leaves 59 chars for the text.
CUSTOM_MESSAGES=(
    "Happy APRSThursday from Finland!"
    "Greetings from the land of aurora borealis!"
    "73 and all the best from the OH-land!"
    "QSY to the HOTG net freq, listening for traffic!"
    "Checking in from the shack for some Thursday fun."
    "Another week, another check-in! 73s to all."
    "Hope everyone is having a great thursday."
    "Enjoying the propagation tonight! Good luck to all."
    "Just testing. Cheers!"
    "APRS signals are strong tonight. Thanks for digipeating!"
    "Ready for the weekly APRS net. QSL?"
    "Sending QSLs digitally via this tiny packet."
    "Greetings from Finland, where the air is fresh!"
    "Running my QRP setup today. Low power, high hopes."
    "Enjoying a hot cup of coffee and the APRS net."
    "Have a fantastic evening, all net participants!"
    "This packet is dedicated to the digi-gods. Tnx!"
    "May your SWR be low and your signals strong."
    "73 to all the I-gates and digipeaters out there."
    "APRS is still the coolest tech in ham radio!"
    "Glad to be part of the HOTG community!"
    "Celebrating another #APRSThursday with good packets!"
    "Thursday is for tiny packets and big fun. 73!"
    "Keep calm and APRS on - it's Thursday!"
    "Tune in, turn on, send a packet. Happy #APRSThursday!"
    "Sending my best 73s into the Thursday night air!"
    "Checking the map for all the fellow Thursday trackers!"
    "Making some QRM with my message on this #APRSThursday."
    "The best day for APRS? Thursday, of course! CU on the air."
    "Just a friendly Thursday beacon spreading the ham love."
    "Another successful week of packet radio. Tnx to the net!"
    "My Thursday evening ritual: coffee, Direwolf, and packets."
    "Hope the digis have as much fun as I do this Thursday!"
    "Good luck with your Thursday projects and packets!"
    "CQ HOTG and happy #APRSThursday!"
    "Packet radio: the original social media. Tnx for the QSL!"
    "Testing my antenna for the Thursday net. 73!"
    "APRS: no fiber optics needed for connection."
    "My weekly Thursday status update, 1200 baud style."
    "The original 'like' button was a successful digipeat. Tnx!"
    "If you can read this, my radio works fine with aprs"
    "Packet radio: slow, reliable, and immune to server outages."
    "QSL? This is my Thursday tweet for the ham world."
    "Before push notifications, there was AX.25. Happy Thursday!"
    "Checking in via the invisible network. Happy #APRSThursday!"
    "This tiny packet is a digital hug from my shack to yours."
    "One packet at a time. The future is now (1980s edition)."
)

CALL_DELAY=${CALL_DELAY:-900}          # interval between callsign slots (s)
JITTER=${JITTER:-90}               # random 0..JITTER s added to each slot
UNJOIN_DELAY=${UNJOIN_DELAY:-30}         # max wait for ANSRVR's "Messages Sent" before U HOTG (s)
MAX_TRIES=${MAX_TRIES:-4}             # check-in send attempts (1 + 3 retries)
RETRY_BASE=${RETRY_BASE:-30}           # first ack wait time, doubles: 30, 60, 120, 240
UNJOIN_TRIES=${UNJOIN_TRIES:-2}

APRS_PATH_FIELD="APRS,WIDE1-1,WIDE2-1"
KISSHOST="${KISSHOST:-127.0.0.1}"
KISSPORT="${KISSPORT:-8001}"

# APRS-IS listener (read-only, passcode -1) for acks. ANSRVR's acks often travel only on the
# internet and are never gated to RF, so without this the script resends every check-in 4 times.
# IS_HOST="" disables it.
IS_HOST="${IS_HOST-rotate.aprs2.net}"   # or a regional pool: euro. noam. asia. aunz. soam.aprs2.net
IS_PORT="${IS_PORT:-14580}"
IS_LOGIN="${IS_LOGIN:-}"            # empty = first callsign with SSID -14
# The filter is g/ (messages TO our callsigns) + b/ (packets FROM our callsigns), so the
# script also sees which igate carried each check-in to the internet.

# =================================================================
# SYSTEM (no need to change)
# =================================================================
VERSION="2.3"
GROUP="HOTG"
MAX_TEXT=67
LOCKFILE="/tmp/aprsthursday.lock"

KISSUTIL=$(command -v kissutil || echo "/usr/local/bin/kissutil")

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*"; }

if [ ! -x "$KISSUTIL" ]; then
    log "ERROR: kissutil not found ($KISSUTIL)."
    exit 1
fi

# Only one copy at a time
exec 8>"$LOCKFILE"
if ! flock -n 8; then
    log "ERROR: a previous run is still in progress, exiting."
    exit 1
fi

WORKDIR=$(mktemp -d /tmp/aprsthursday.XXXXXX)
RXDIR="$WORKDIR/rx"
mkdir -p "$RXDIR"
LISTENER_PID=""
IS_PID=""

cleanup() {
    [ -n "$LISTENER_PID" ] && kill "$LISTENER_PID" 2>/dev/null
    # loop + its children (cat/sleep) in one go, so the loop can't reconnect in between
    [ -n "$IS_PID" ] && kill "$IS_PID" $(pgrep -P "$IS_PID") 2>/dev/null
    exec 9>&- 2>/dev/null
    rm -rf "$WORKDIR"
}
trap cleanup EXIT
trap 'log "Interrupted."; exit 130' INT TERM

# --- Background receiver: kissutil writes every received frame into RXDIR ---
# Its stdin is a FIFO held open read-write, so it never gets EOF and keeps running.
mkfifo "$WORKDIR/in"
exec 9<>"$WORKDIR/in"
"$KISSUTIL" -h "$KISSHOST" -p "$KISSPORT" -o "$RXDIR" <&9 >"$WORKDIR/listener.log" 2>&1 &
LISTENER_PID=$!
sleep 2
if ! kill -0 "$LISTENER_PID" 2>/dev/null; then
    log "ERROR: kissutil listener did not start:"
    cat "$WORKDIR/listener.log"
    exit 1
fi

# --- APRS-IS listener: messages to / packets from our callsigns into RXDIR/aprs-is.txt ---
# Reconnects by itself if the server drops the connection during the ~2 h run.
IS_FILE="$RXDIR/aprs-is.txt"
if [ -n "$IS_HOST" ]; then
    [ -n "$IS_LOGIN" ] || IS_LOGIN="${CALL_SIGNS[0]%%-*}-14"
    # IPv4 address explicitly (a broken IPv6 route would otherwise hang the connection)
    IS_IP=$(getent ahostsv4 "$IS_HOST" 2>/dev/null | awk 'NR==1{print $1}')
    IS_FILTER="$(IFS=/; echo "g/${CALL_SIGNS[*]} b/${CALL_SIGNS[*]}")"
    (
        while :; do
            (
                exec 3<>"/dev/tcp/${IS_IP:-$IS_HOST}/$IS_PORT" || exit 1
                printf 'user %s pass -1 vers aprsthursday %s filter %s\r\n' "$IS_LOGIN" "$VERSION" "$IS_FILTER" >&3
                exec cat <&3
            )
            echo "# aprsthursday: APRS-IS connection lost, reconnecting"
            sleep 15
        done
    ) >> "$IS_FILE" 2>/dev/null &
    IS_PID=$!
    sleep 3
    if grep -qi "logresp" "$IS_FILE" 2>/dev/null; then
        log "APRS-IS listener: $IS_HOST ${IS_IP:+($IS_IP) }as $IS_LOGIN, filter $IS_FILTER"
    else
        log "WARNING: APRS-IS listener did not connect ($IS_HOST) - acks only from RF"
    fi
fi

# Short (3 char) message ID, A-Z0-9
new_id() {
    local chars=ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 id="" i
    for i in 1 2 3; do id+=${chars:RANDOM%36:1}; done
    echo "$id"
}

# Ack replies from ANSRVR/APRSPH to our callsigns: "ANSRVR>...::OH6KW    :text{ID"
# (also in third-party form "}ANSRVR>..."). Each one only once.
ACKED="$WORKDIR/acked"; touch "$ACKED"
ack_incoming() {
    local line call id key
    grep -rhoE '(ANSRVR|APRSPH)>[^:]*::[A-Z0-9 -]{9}:[^{]*\{[A-Za-z0-9]{1,5}' "$RXDIR" 2>/dev/null | sort -u |
    while IFS= read -r line; do
        call=${line#*::}; call=${call:0:9}; call=${call%% *}
        id=${line##*\{}
        printf '%s\n' "${CALL_SIGNS[@]}" | grep -qxF -- "$call" || continue
        key="$call|${line%%>*}|$id"
        grep -qxF -- "$key" "$ACKED" && continue
        echo "$key" >> "$ACKED"
        echo "${call}>${APRS_PATH_FIELD}::$(printf '%-9s' "${line%%>*}"):ack${id}" | "$KISSUTIL" -h "$KISSHOST" -p "$KISSPORT" >/dev/null 2>&1
        log "  -> ack $id: $call -> ${line%%>*} (${line#*::??????????})"
    done
}

# idle <seconds>: wait, acking server replies meanwhile
idle() {
    local end=$(( $(date +%s) + $1 ))
    while [ "$(date +%s)" -lt "$end" ]; do ack_incoming; sleep 2; done
}

# is_gated <src> <addressee> <id>: was our own message seen on APRS-IS?
# Prints the igate and q-construct, e.g. "OH6RDA (qAR)". Returns 1 if not seen.
is_gated() {
    local line
    line=$(grep -sF -- "{$3" "$IS_FILE" | grep -F -- "::$(printf '%-9s' "$2"):" | grep -m1 -- "^$1>")
    [ -n "$line" ] || return 1
    line=$(sed -nE 's/^[^>]*>[^:]*,(qA[A-Za-z]),([^,:]+)[,:].*/\2 (\1)/p' <<< "$line")
    echo "${line:-APRS-IS}"
}

# wait_ack <src> <id> <timeout>  -> 0=ack, 2=rej, 1=timeout
wait_ack() {
    local me end
    me=$(printf '%-9s' "$1")
    end=$(( $(date +%s) + $3 ))
    while [ "$(date +%s)" -lt "$end" ]; do
        if grep -rqsF -- "::${me}:ack$2" "$RXDIR"; then
            if grep -rlsF -- "::${me}:ack$2" "$RXDIR" | grep -qv 'aprs-is.txt$'; then ACK_VIA="radio"; else ACK_VIA="APRS-IS"; fi
            return 0
        fi
        if grep -rqsF -- "::${me}:rej$2" "$RXDIR"; then return 2; fi
        ack_incoming
        sleep 2
    done
    return 1
}

# wait_reply <src> <seconds>: wait for ANSRVR's "N:HOTG ..." reply to <src> (Messages Sent etc.)
wait_reply() {
    local me end
    me=$(printf '%-9s' "$1")
    end=$(( $(date +%s) + $2 ))
    while [ "$(date +%s)" -lt "$end" ]; do
        ack_incoming
        grep -rqsF -- "::${me}:N:${GROUP}" "$RXDIR" && return 0
        sleep 1
    done
    return 1
}

# send_msg <src> <addressee> <text> <tries>  -> 0 if acked
TX_COUNT=0
send_msg() {
    local src=$1 dest=$2 text=$3 tries=$4
    local id addr frame wait n rc gw=""
    if [ ${#text} -gt $MAX_TEXT ]; then
        log "  !! Text over $MAX_TEXT chars, truncated: $text"
        text=${text:0:$MAX_TEXT}
    fi
    id=$(new_id)
    addr=$(printf '%-9s' "$dest")
    frame="${src}>${APRS_PATH_FIELD}::${addr}:${text}{${id}"
    wait=$RETRY_BASE
    for (( n=1; n<=tries; n++ )); do
        # Already on APRS-IS: a resend would only be dropped as a duplicate.
        # Transmit again only on the very last try, in case ANSRVR missed it.
        if [ -z "$gw" ] || [ "$n" -eq "$tries" ]; then
            log "  -> [$n/$tries] $frame"
            if echo "$frame" | "$KISSUTIL" -h "$KISSHOST" -p "$KISSPORT" >/dev/null 2>&1; then
                TX_COUNT=$((TX_COUNT+1))
            else
                log "  !! kissutil send failed"
            fi
        fi
        wait_ack "$src" "$id" "$wait"; rc=$?
        [ -z "$gw" ] && gw=$(is_gated "$src" "$dest" "$id")
        if [ $rc -eq 0 ]; then
            log "  <- ACK $id ($dest -> $src) on attempt $n, via $ACK_VIA${gw:+, igated by $gw}"
            return 0
        fi
        if [ $rc -eq 2 ]; then log "  <- REJ $id ($dest rejected the message)"; return 1; fi
        [ -n "$gw" ] && [ "$n" -lt "$tries" ] && log "  .. on APRS-IS via $gw, no ack yet - waiting, not resending"
        wait=$(( wait * 2 ))
    done
    if [ -n "$gw" ]; then
        log "  !! NO ACK for $id after $tries attempts ($src) - it reached APRS-IS via $gw, $dest did not answer"
    else
        log "  !! NO ACK for $id after $tries attempts ($src) - never seen on APRS-IS (no igate heard it?)"
    fi
    return 1
}

# =================================================================
# MAIN LOOP
# =================================================================
log "== APRSThursday v$VERSION start, target $TARGET, ${#CALL_SIGNS[@]} callsigns =="
START=$(date +%s)
OK=0; FAIL=0; FAILED_CALLS=(); USED_MSGS=()
LAST=$(( ${#CALL_SIGNS[@]} - 1 ))

for i in "${!CALL_SIGNS[@]}"; do
    SRC=${CALL_SIGNS[$i]}

    # Wait until this callsign's slot (first slot without jitter)
    if [ "$i" -gt 0 ]; then
        TARGET_TIME=$(( START + i * CALL_DELAY + RANDOM % (JITTER + 1) ))
        NOW=$(date +%s)
        [ "$TARGET_TIME" -gt "$NOW" ] && idle $(( TARGET_TIME - NOW ))
    fi

    # Random greeting, a different one for every callsign in the same run
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        k=$(( RANDOM % ${#CUSTOM_MESSAGES[@]} ))
        [[ " ${USED_MSGS[*]} " == *" $k "* ]] || break
    done
    USED_MSGS+=("$k")
    MSG=${CUSTOM_MESSAGES[k]}
    log ""
    log "== $SRC check-in =="

    if [ "$TARGET" = "APRSPH" ]; then
        send_msg "$SRC" "APRSPH" "${GROUP} ${MSG}" "$MAX_TRIES"
        RC=$?
    else
        send_msg "$SRC" "ANSRVR" "CQ ${GROUP} ${MSG}" "$MAX_TRIES"
        RC=$?
    fi
    if [ $RC -eq 0 ]; then OK=$((OK+1)); else FAIL=$((FAIL+1)); FAILED_CALLS+=("$SRC"); fi

    # Leave the group right away (ANSRVR only), so the net traffic doesn't flood the local
    # RF channel. ANSRVR's "N:HOTG x Messages Sent" means the check-in has been relayed.
    if [ "$TARGET" = "ANSRVR" ]; then
        if wait_reply "$SRC" "$UNJOIN_DELAY"; then
            sleep 3      # let the reply's ack go out first
        else
            log "  (no Messages Sent reply in $UNJOIN_DELAY s)"
        fi
        log "  Unjoin $SRC"
        send_msg "$SRC" "ANSRVR" "U ${GROUP}" "$UNJOIN_TRIES" || true
    fi

    [ "$i" -lt "$LAST" ] && log "  >> Next callsign in its slot (~$CALL_DELAY s from previous)"
done

idle 20      # last replies (Removed From Group etc.) get acked too
log ""
log "== Done: $OK acked, $FAIL without ack ${FAILED_CALLS[*]:+(${FAILED_CALLS[*]}) }- $TX_COUNT messages sent on RF =="
exit 0
