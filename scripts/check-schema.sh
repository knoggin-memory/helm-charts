#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
#
# Renders the chart with values it must refuse, with whichever helm is on PATH, and
# fails unless each render fails with the expected text.
#
# Usage: scripts/check-schema.sh
set -eu

cd "$(git rev-parse --show-toplevel)/charts/knoggin"

status=0
# refuse <expected text> <helm arguments...>
refuse() {
    want=$1
    shift
    if out=$(helm template knoggin . -n knoggin -f tests/values/required.yaml "$@" 2>&1); then
        echo "rendered, but must be refused: $*"
        status=1
    elif ! printf '%s\n' "$out" | grep -Fq -- "$want"; then
        echo "refused without \"$want\": $*"
        printf '%s\n' "$out" | sed 's/^/  /'
        status=1
    fi
}

refuse digest --set image.digest=0.1.0
refuse digest --set image.digest=
refuse replicaCount --set router.replicaCount=3
refuse publicUrl --set server.publicUrl=
refuse issuer --set auth.issuer=
refuse webClientId --set auth.webClientId=
refuse bucket --set storage.bucket=
refuse existingSecret --set secrets.existingSecret=
refuse existingLifecycleSecret --set secrets.existingLifecycleSecret=
refuse installMode --set installMode=cluster-admin
refuse cloudKmsKey --set keys.provider=cloud_kms --set keys.cloudKmsKey=
refuse cloudKmsKey --set keys.provider=cloud_kms \
    --set keys.cloudKmsKey=projects/p/locations/l/keyRings/r/cryptoKeys/k/cryptoKeyVersions/1
refuse provider --set storage.provider=azure
refuse cloudKmsKey --set keys.provider=cloud_kms \
    --set keys.cloudKmsKey=//cloudkms.googleapis.com/projects/p/locations/l/keyRings/r/cryptoKeys/k
refuse days --set retention.days=0
refuse storedBytesPerUser --set limits.storedBytesPerUser=1048575
refuse 'installMode "namespace" cannot use users.readNodes: it needs a cluster-wide right' \
    --set installMode=namespace --set users.readNodes=true
refuse 'installMode "namespace" runs user pods in the release namespace; remove users.namespace.name' \
    --set installMode=namespace --set users.namespace.name=memory-users

helm template knoggin . -n knoggin -f tests/values/required.yaml >/dev/null ||
    { echo "the required values alone do not render"; status=1; }

[ "$status" -eq 0 ] && echo "check-schema: every bad value is refused ($(helm version --short))"
exit "$status"
