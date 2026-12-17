#!/usr/bin/env bash
# Turns compiler and test failures in a log into GitHub annotations, so they
# show on the run's summary page without opening the full log.
# Usage: annotate-errors.sh <title> <logfile>
set -u
title="$1"
log="$2"
[ -f "$log" ] || exit 0

# Lines that explain a failure, without duplicates, in the order they appeared.
lines=$(grep -E 'error:|warning: .*(Sendable|actor-isolated|main actor)|✘|Test Case .* failed|\*\* (BUILD|TEST) FAILED|fatal error' "$log" \
  | sed -E "s#${GITHUB_WORKSPACE:-/nonexistent}/##g" \
  | awk '!seen[$0]++' | head -n 240)
[ -n "$lines" ] || exit 0

encode() { sed -e 's/%/%25/g' -e 's/\r/%0D/g' | awk 'BEGIN{ORS="%0A"} {print}'; }

# At most 4 annotations of 60 lines each (GitHub keeps 10 per step).
part=1
while [ -n "$lines" ] && [ $part -le 4 ]; do
  chunk=$(printf '%s\n' "$lines" | head -n 60)
  lines=$(printf '%s\n' "$lines" | tail -n +61)
  echo "::error title=${title} (part ${part})::$(printf '%s\n' "$chunk" | encode)"
  part=$((part + 1))
done
