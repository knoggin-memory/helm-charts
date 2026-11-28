#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
#
# Checks the chart's version rules: the chart version has the same MAJOR.MINOR as the
# Knoggin version in appVersion, and the README's versions table has a row for the chart
# version whose Knoggin version is appVersion and whose digest is image.digest in
# values.yaml ("not released yet" while that is empty).
#
# Usage: scripts/check-versions.sh
set -eu

cd "$(git rev-parse --show-toplevel)/charts/knoggin"

version=$(sed -n 's/^version: *//p' Chart.yaml)
app=$(sed -n 's/^appVersion: *"\{0,1\}\([^"]*\)"\{0,1\}$/\1/p' Chart.yaml)
digest=$(sed -n 's/^  digest: *"\{0,1\}\([^"]*\)"\{0,1\}$/\1/p' values.yaml)
status=0
fail() { echo "check-versions: $*" >&2; status=1; }

semver='^[0-9]+\.[0-9]+\.[0-9]+$'
printf '%s\n' "$version" | grep -Eq "$semver" || fail "Chart.yaml version \"$version\" is not X.Y.Z"
printf '%s\n' "$app" | grep -Eq "$semver" || fail "Chart.yaml appVersion \"$app\" is not X.Y.Z"
[ "${version%.*}" = "${app%.*}" ] || fail "chart $version and Knoggin $app differ in MAJOR.MINOR"
[ -z "$digest" ] || printf '%s\n' "$digest" | grep -Eq '^sha256:[0-9a-f]{64}$' ||
    fail "values.yaml image.digest \"$digest\" is not sha256:<64 hex>"

# The row: | <chart> | <knoggin> | <digest or "not released yet"> | <kubernetes> |
row=$(awk -F'|' -v v="$version" '{ c = $2; gsub(/ /, "", c) } c == v { print; exit }' README.md)
if [ -z "$row" ]; then
    fail "README.md has no versions row for chart $version"
else
    row_app=$(printf '%s\n' "$row" | awk -F'|' '{ gsub(/ /, "", $3); print $3 }')
    row_digest=$(printf '%s\n' "$row" | awk -F'|' '{ gsub(/^ +| +$/, "", $4); gsub(/`/, "", $4); print $4 }')
    [ "$row_app" = "$app" ] || fail "the README row for chart $version names Knoggin $row_app, not $app"
    want=${digest:-not released yet}
    [ "$row_digest" = "$want" ] || fail "the README row for chart $version has digest \"$row_digest\", not \"$want\""
fi

[ "$status" -eq 0 ] && echo "check-versions: chart $version, Knoggin $app, ${digest:-no image yet}"
exit "$status"
