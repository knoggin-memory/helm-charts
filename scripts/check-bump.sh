#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
#
# Runs scripts/bump.sh in a scratch copy of the repository and fails unless the bump
# writes the new image digest into charts/knoggin/ci/gke-values.yaml, on exactly the
# lines that held the old digest, leaving every other line of the file untouched.
#
# Usage: scripts/check-bump.sh
set -eu

root=$(git rev-parse --show-toplevel)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$root"
git ls-files -z | tar --null -T - -cf - | tar -xf - -C "$tmp"
cd "$tmp"
git init -q .

f=charts/knoggin/ci/gke-values.yaml
new=sha256:$(printf 'b%.0s' $(seq 64))
old=$(sed -n 's/^ *"digest": *"\(sha256:[0-9a-f]*\)".*/\1/p' "$f")
[ -n "$old" ] || { echo "check-bump: no image digest in $f" >&2; exit 1; }
cp "$f" before.yaml

scripts/bump.sh 99.1.0 "$new" > /dev/null

# What the file must become: the old digest replaced everywhere, nothing else changed.
sed "s/$old/$new/g" before.yaml > want.yaml
cmp -s want.yaml "$f" || { echo "check-bump: $f differs from the old file with only the digest replaced" >&2; diff before.yaml "$f" >&2 || true; exit 1; }
[ "$(grep -c "$new" "$f")" -eq "$(grep -c "$old" before.yaml)" ] || { echo "check-bump: digest count changed" >&2; exit 1; }
! grep -q "$old" "$f" || { echo "check-bump: old digest left in $f" >&2; exit 1; }
cmp -s before.yaml "$f" && { echo "check-bump: $f did not change" >&2; exit 1; }
echo "check-bump: ok"
