#!/usr/bin/env bash
#
# Passes its arguments straight through to animepahe-dl.sh.
#
# animepahe-dl.sh writes downloads, anime.list and reads config.json relative to
# its own location ($_SCRIPT_PATH), so the script is copied into the mounted data
# directory and run from there. Everything it produces then lands in the volume.
#
# Special first arguments:
#   getcf        run getcf.js to refresh config.json (cf_clearance + user-agent)
#   shell|bash   drop into a shell inside the container

set -euo pipefail

DATA_DIR="${ANIMEPAHE_DATA_DIR:-/data}"
SCRIPT="$DATA_DIR/.animepahe-dl.sh"

die() {
    printf "%b\n" "\033[31m[ERROR]\033[0m $1" >&2
    exit 1
}

mkdir -p "$DATA_DIR" || die "Cannot create $DATA_DIR. Is the volume mounted read-only?"

refresh_config() {
    printf "%b\n" "\033[32m[INFO]\033[0m Fetching a new cf_clearance into $DATA_DIR/config.json..." >&2
    node /app/getcf.js
}

case "${1:-}" in
    getcf)
        shift
        refresh_config "$@"
        exit 0
        ;;
    shell|bash)
        shift
        exec bash "$@"
        ;;
esac

# With `docker compose up`, arguments come from ANIMEPAHE_ARGS instead of argv.
if [[ "$#" -eq 0 && -n "${ANIMEPAHE_ARGS:-}" ]]; then
    eval "set -- $ANIMEPAHE_ARGS"
fi

if [[ ! -s "$DATA_DIR/config.json" ]]; then
    if [[ "${ANIMEPAHE_AUTO_CF:-1}" == "1" ]]; then
        refresh_config
    else
        die "Missing $DATA_DIR/config.json. Run 'getcf', or write it by hand."
    fi
fi

# Cloudflare checks the user-agent against the TLS fingerprint, so a config.json
# written for one browser and a shim impersonating another gets a 403 challenge.
warn_target_mismatch() {
    local ua target family
    ua="$(jq -r '.ua // ""' "$DATA_DIR/config.json" 2>/dev/null || true)"
    target="${CURL_IMPERSONATE_TARGET-chrome154}"
    [[ -z "$ua" || -z "$target" ]] && return 0

    case "$ua" in
        *Firefox/*) family="firefox" ;;
        *Chrome/*)  family="chrome" ;;
        *Safari/*)  family="safari" ;;
        *)          return 0 ;;
    esac

    if [[ "$target" != "$family"* ]]; then
        printf "%b\n" "\033[33m[WARNING]\033[0m config.json's user-agent is $family, but CURL_IMPERSONATE_TARGET is '$target'." >&2
        printf "%b\n" "\033[33m[WARNING]\033[0m Cloudflare will likely answer 403. Set a $family target, or write a $family config.json." >&2
    fi
}
warn_target_mismatch

if ! cmp -s /app/animepahe-dl.sh "$SCRIPT"; then
    cp /app/animepahe-dl.sh "$SCRIPT" || die "Cannot write to $DATA_DIR. Check the volume's permissions."
    chmod +x "$SCRIPT"
fi

exec "$SCRIPT" "$@"
