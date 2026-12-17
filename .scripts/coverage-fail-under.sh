#!/usr/bin/env sh
set -eu

# REQ-TEST-003 rule 2 / REQ-TEST-006: fail (exit 1) when the line coverage of a PHPUnit Clover report is below a minimum.
# Usage: coverage-fail-under.sh [coverage.xml] [min-percent]   (defaults: coverage.xml, 99)

XML_FILE="${1:-coverage.xml}"
MIN_PCT="${2:-99}"

if [ ! -f "$XML_FILE" ]; then
  echo "ERROR: Clover report not found: $XML_FILE" >&2
  exit 1
fi

# The project-level <metrics> element (the only one with a "files" attribute).
LINE="$(grep -m1 -E '<metrics [^>]*files=' "$XML_FILE" || true)"
STATEMENTS="$(printf '%s\n' "$LINE" | sed -n 's/.* statements="\([0-9]*\)".*/\1/p')"
COVERED="$(printf '%s\n' "$LINE" | sed -n 's/.* coveredstatements="\([0-9]*\)".*/\1/p')"

if [ -z "${STATEMENTS:-}" ] || [ -z "${COVERED:-}" ] || [ "$STATEMENTS" -eq 0 ]; then
  echo "ERROR: Could not read the project statement counts from ${XML_FILE}" >&2
  exit 1
fi

VALUE="$(awk -v c="$COVERED" -v s="$STATEMENTS" 'BEGIN { printf "%.2f", c * 100 / s }')"

if awk -v v="$VALUE" -v m="$MIN_PCT" 'BEGIN { exit !(v + 0 < m + 0) }'; then
  echo "ERROR: Line coverage ${VALUE}% (${COVERED}/${STATEMENTS}) is below required minimum ${MIN_PCT}%." >&2
  exit 1
fi

echo "OK: Line coverage ${VALUE}% (${COVERED}/${STATEMENTS}, minimum ${MIN_PCT}%)."
