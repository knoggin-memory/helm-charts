#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
#
# Removes what scripts/kind-up.sh made: the cluster, the registry container and the
# kubeconfig file. Reads the same KIND_CLUSTER, KIND_REGISTRY and KIND_KUBECONFIG.
set -eu

top=$(cd "$(dirname "$0")/.." && pwd)
cluster=${KIND_CLUSTER:-knoggin-test}
reg=${KIND_REGISTRY:-knoggin-registry}
config=${KIND_KUBECONFIG:-$top/.kind/$cluster.kubeconfig}

case "$cluster" in
    (knoggin-test | knoggin-test-*) ;;
    (*) echo "kind-down: KIND_CLUSTER must be knoggin-test or knoggin-test-<suffix>" >&2; exit 2 ;;
esac

if kind get clusters 2>/dev/null | grep -qx "$cluster"; then
    kind delete cluster --name "$cluster" --kubeconfig "$config"
fi
docker rm -f "$reg" >/dev/null 2>&1 || true
rm -f "$config"
