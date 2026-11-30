#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
#
# Moves the chart to a new Knoggin release: sets appVersion and image.digest (also in
# ci/gke-values.yaml, which the Google module compares with its own copy at the chart's
# release tag), sets the chart version (PATCH + 1 within the same MAJOR.MINOR, X.Y.0 for a new one, or keeps a
# version that was never released) and writes its row in the README's versions table.
# Verify the image's signature first, with the command in the Knoggin README.
#
# Usage: scripts/bump.sh <knoggin version> <image digest>
set -eu

[ $# -eq 2 ] || { echo "usage: scripts/bump.sh <knoggin version> sha256:<64 hex>" >&2; exit 2; }
knoggin=$1
digest=$2
printf '%s\n' "$knoggin" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || { echo "bump: $knoggin is not X.Y.Z" >&2; exit 2; }
printf '%s\n' "$digest" | grep -Eq '^sha256:[0-9a-f]{64}$' || { echo "bump: $digest is not sha256:<64 hex>" >&2; exit 2; }

cd "$(git rev-parse --show-toplevel)/charts/knoggin"

current=$(sed -n 's/^version: *//p' Chart.yaml)
# The Kubernetes column of the newest row, the first one under the header.
kube=$(awk -F'|' '$2 ~ /^ *[0-9]+\.[0-9]+\.[0-9]+ *$/ { gsub(/^ +| +$/, "", $5); print $5; exit }' README.md)
unreleased=$(awk -F'|' -v v="$current" '{ c = $2; gsub(/ /, "", c) } c == v && $4 ~ /not released yet/ { print "yes" }' README.md)

# Never go back to an older MAJOR.MINOR: its versions may already be published.
cur_major=${current%%.*}
cur_minor=${current#*.}
cur_minor=${cur_minor%%.*}
new_major=${knoggin%%.*}
new_minor=${knoggin#*.}
new_minor=${new_minor%%.*}
if [ "$new_major" -lt "$cur_major" ] || { [ "$new_major" -eq "$cur_major" ] && [ "$new_minor" -lt "$cur_minor" ]; }; then
    echo "bump: Knoggin $knoggin is older than the chart's $current; the chart only moves forward" >&2
    exit 2
fi

if [ -n "$unreleased" ] && [ "${current%.*}" = "${knoggin%.*}" ]; then
    version=$current
elif [ "${current%.*}" = "${knoggin%.*}" ]; then
    version="${current%.*}.$((${current##*.} + 1))"
else
    version="${knoggin%.*}.0"
fi

sed -i.bak -e "s/^version: .*/version: $version/" -e "s/^appVersion: .*/appVersion: \"$knoggin\"/" Chart.yaml
sed -i.bak -e "s/^  digest: .*/  digest: \"$digest\"/" values.yaml
row="| $version | $knoggin | \`$digest\` | $kube |"
awk -v v="$version" -v row="$row" '
    { split($0, f, "|"); c = f[2]; gsub(/ /, "", c) }
    c == v { if (!done) print row; done = 1; next }
    /^\| --- \| --- \| --- \| --- \|$/ && !done { print; print row; done = 1; next }
    { print }
' README.md > README.md.new
mv README.md.new README.md
# The Google module's golden values copy: its digest key, nothing else in the file.
sed -i.bak -e "s/^\( *\"digest\": *\)\"sha256:[0-9a-f]*\"/\1\"$digest\"/" ci/gke-values.yaml
rm -f ci/gke-values.yaml.bak Chart.yaml.bak values.yaml.bak

echo "bump: chart $version for Knoggin $knoggin ($digest)"
../../scripts/check-versions.sh
