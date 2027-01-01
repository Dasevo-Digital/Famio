#!/usr/bin/env bash
# Runs the tests of the shared package, the client and the server as if it
# were another day, to find those that hang on today's date before they turn
# red: New Year's Eve, the end of February, the changes of the clocks, the
# summer holidays (#679). Needs Docker; the working tree is only read.
#
#   tool/shifted_clock/run.sh "2027-03-28 12:00"
#   TZ=UTC tool/shifted_clock/run.sh "2027-12-31 23:58" server
#
# Red without a fault: temp_files_test (files keep their real times),
# encryption_test and data_access_test (the container's network and root),
# deploy_files_test (the files it reads are not copied).
set -euo pipefail

if [ $# -lt 1 ]; then
  sed -n '2,13p' "$0"
  exit 64
fi
date=$1
shift
packages=("$@")
[ ${#packages[@]} -gt 0 ] ||
  packages=(packages/famio_shared packages/famio_client server)

root=$(cd "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
(cd "$root" && git ls-files -co --exclude-standard -z packages server tool |
  while IFS= read -r -d '' file; do
    if [ -f "$file" ]; then printf '%s\0' "$file"; fi
  done | tar --null -T - -cf - | tar -xf - -C "$work")
hooks=${FAMIO_HOOK_CACHE:-$HOME/.cache/famio/sqlite3-hook}
mkdir -p "$hooks"

docker build -q -t famio-shifted-clock "$root/tool/shifted_clock" >/dev/null
docker run --rm \
  -v "$work:/src:ro" -v "$hooks:/hooks:ro" \
  -v famio-shifted-clock-pub:/pub -e PUB_CACHE=/pub \
  -e TZ="${TZ:-Europe/Berlin}" -e DAY="$date" -e PACKAGES="${packages[*]}" \
  famio-shifted-clock bash -c '
    set -e
    cp -r /src /tmp/famio && cd /tmp/famio
    FAMIO_HOOK_CACHE=/hooks bash tool/hook_cache.sh restore
    for p in $PACKAGES; do (cd "$p" && dart pub get >/dev/null); done
    export CLOCK_SHIFT=$(($(date -d "$DAY" +%s) - $(date +%s)))
    export LD_PRELOAD=/shift.so
    date
    failed=0
    for p in $PACKAGES; do
      echo "== $p"
      (cd "$p" && dart test -r failures-only) || failed=1
    done
    exit $failed'
