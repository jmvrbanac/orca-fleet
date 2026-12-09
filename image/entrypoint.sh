#!/bin/sh
# Starts `orca-ide serve` for this instance. Per-instance config comes from env:
#   ORCA_PAIRING_ADDRESS  (required) address clients use to reach this server
#   ORCA_PORT             (optional, default 6768)
set -eu

if [ -z "${ORCA_PAIRING_ADDRESS:-}" ]; then
  echo "orca-entrypoint: ORCA_PAIRING_ADDRESS is not set; set it to the address clients reach this instance at" >&2
  exit 1
fi

export ORCA_SERVE_RUNTIME="${ORCA_SERVE_RUNTIME:-orcad}"
exec orca-ide serve --bind 0.0.0.0 --port "${ORCA_PORT:-6768}" \
  --pairing-address "$ORCA_PAIRING_ADDRESS" "$@"
