#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
#
# Checks the admission policy's pattern for user pod environment names against real
# names: those Knoggin sets must pass, others must not.
#
# Usage: scripts/check-policy-env.sh   (needs helm)
set -eu

cd "$(git rev-parse --show-toplevel)/charts/knoggin"

pattern=$(helm template knoggin . -n knoggin -f tests/values/required.yaml \
    --show-only templates/users-admission-policy.yaml |
    sed -n "s/^ *expression: \"'\(\^KNOGGIN_[^']*\)'\"\$/\1/p")
[ -n "$pattern" ] || { echo "check-policy-env: no environment name pattern in the policy" >&2; exit 1; }

status=0
for name in KNOGGIN_ROUTER_CERT_SHA256 KNOGGIN_LOG__LEVEL KNOGGIN_LAUNCH_SECRET KNOGGIN_CONTAINER_ID KNOGGIN_ROUTER_URL KNOGGIN_TEST_MODE; do
    printf '%s\n' "$name" | grep -Eq "$pattern" || { echo "refused, but must pass: $name"; status=1; }
done
for name in PATH LD_PRELOAD knoggin_log KNOGGIN_ KNOGGIN-X AWS_REGION; do
    printf '%s\n' "$name" | grep -Eq "$pattern" && { echo "passed, but must be refused: $name"; status=1; }
done
[ "$status" -eq 0 ] && echo "check-policy-env: $pattern holds"
exit "$status"
