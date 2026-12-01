#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
#
# A local cluster for the kind job: kind with one node, Calico so that NetworkPolicy is
# enforced, and a registry container the node pulls from. It pushes a Knoggin image you
# have built (with SKIP_MODEL=1) to that registry, because the chart and the routers name
# images by digest and an image loaded with `kind load` has none. It prints, for the
# install (append to $GITHUB_ENV in CI):
#
#   KNOGGIN_KIND_KUBECONFIG=<this cluster's kubeconfig file>
#   KNOGGIN_KIND_IMAGE=localhost:<port>/knoggin@sha256:<digest>
#
# Logs go to standard error. The kubeconfig is a file of its own; ~/.kube/config is never
# read or written, and every kubectl call here names the file and the context.
# scripts/kind-down.sh removes the cluster, the registry and the file.
#
# Needs docker, kind, kubectl and curl. Optional settings:
#   KIND_CLUSTER        knoggin-test (or knoggin-test-<suffix>); the context is kind-<name>
#   KIND_REGISTRY       registry container name, knoggin-registry
#   KIND_REGISTRY_PORT  its port on 127.0.0.1, 5001
#   KIND_KUBECONFIG     the kubeconfig file, .kind/<cluster>.kubeconfig
#   KNOGGIN_IMAGE       the local image to push, knoggin:test
#   KIND_EXPERIMENTAL_DOCKER_NETWORK  the Docker network kind uses, kind
set -eu

top=$(cd "$(dirname "$0")/.." && pwd)
cluster=${KIND_CLUSTER:-knoggin-test}
reg=${KIND_REGISTRY:-knoggin-registry}
reg_port=${KIND_REGISTRY_PORT:-5001}
config=${KIND_KUBECONFIG:-$top/.kind/$cluster.kubeconfig}
local_image=${KNOGGIN_IMAGE:-knoggin:test}
net=${KIND_EXPERIMENTAL_DOCKER_NETWORK:-kind}
ctx=kind-$cluster

case "$cluster" in
    (knoggin-test | knoggin-test-*) ;;
    (*) echo "kind-up: KIND_CLUSTER must be knoggin-test or knoggin-test-<suffix>" >&2; exit 2 ;;
esac

# Pins. The node image is kind v0.33.0's for Kubernetes 1.37.0 (amd64 and arm64); the
# Calico manifest names its images by tag, so the manifest itself is checked.
kind_node=kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5
registry_image=registry:3.1.2@sha256:82f6ff4a7f982960c8aa51617fea3aabc485df6e55cce80d22deb1de36f1bc3c
calico=https://raw.githubusercontent.com/projectcalico/calico/v3.33.1/manifests/calico.yaml
calico_sum=3368e62807b949438842e31f46c9b6df741731b4c755d0a622dd062b2cb20495

log() { echo "kind-up: $*" >&2; }
kc() { kubectl --kubeconfig "$config" --context "$ctx" "$@"; }
digest_of() {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1
}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$(dirname "$config")"

# 1. The registry, on loopback only.
if [ "$(docker inspect -f '{{.State.Running}}' "$reg" 2>/dev/null || true)" != true ]; then
    log "registry $reg on 127.0.0.1:$reg_port"
    docker run -d --restart=always --name "$reg" --network bridge \
        -p "127.0.0.1:$reg_port:5000" "$registry_image" >/dev/null
fi

# 2. The cluster, without the default network plugin.
if ! kind get clusters 2>/dev/null | grep -qx "$cluster"; then
    log "cluster $cluster"
    cat > "$work/kind.yaml" <<EOF
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
networking:
  disableDefaultCNI: true
  podSubnet: 192.168.0.0/16
EOF
    kind create cluster --name "$cluster" --image "$kind_node" --config "$work/kind.yaml" \
        --kubeconfig "$config" >&2
fi
kind get kubeconfig --name "$cluster" > "$config"
chmod 600 "$config"

# On a laptop the node gets two cores and 6 GiB.
if [ "$(uname -s)" = Darwin ]; then
    docker update --cpus 2 --memory 6g --memory-swap 6g "$cluster-control-plane" >/dev/null
fi

# 3. localhost:<port> on the node means the registry container (kind's local registry
# recipe).
for node in $(kind get nodes --name "$cluster"); do
    dir=/etc/containerd/certs.d/localhost:$reg_port
    docker exec "$node" mkdir -p "$dir"
    printf '[host."http://%s:5000"]\n' "$reg" | docker exec -i "$node" cp /dev/stdin "$dir/hosts.toml"
done
if [ "$(docker inspect -f "{{json (index .NetworkSettings.Networks \"$net\")}}" "$reg")" = null ]; then
    docker network connect "$net" "$reg"
fi
kc apply -f - >&2 <<EOF
apiVersion: v1
kind: ConfigMap
metadata:
  name: local-registry-hosting
  namespace: kube-public
data:
  localRegistryHosting.v1: |
    host: "localhost:$reg_port"
    help: "https://kind.sigs.k8s.io/docs/user/local-registry/"
EOF

# 4. Calico.
curl -fsSL --retry 5 --retry-all-errors --retry-delay 2 -o "$work/calico.yaml" "$calico"
if [ "$(digest_of "$work/calico.yaml")" != "$calico_sum" ]; then
    log "the Calico manifest's checksum does not match"
    exit 1
fi
log "Calico"
kc apply --server-side -f "$work/calico.yaml" >/dev/null
kc -n kube-system rollout status daemonset/calico-node --timeout=600s >&2
kc wait --for=condition=Ready node --all --timeout=300s >&2

# 5. The image, by the digest the registry gives it.
pushed=localhost:$reg_port/knoggin:${local_image##*:}
docker tag "$local_image" "$pushed"
docker push "$pushed" > "$work/push.txt"
digest=$(sed -n 's/.*digest: \(sha256:[0-9a-f]\{64\}\).*/\1/p' "$work/push.txt" | head -n 1)
if [ -z "$digest" ]; then
    log "the push printed no digest"
    cat "$work/push.txt" >&2
    exit 1
fi

echo "KNOGGIN_KIND_KUBECONFIG=$config"
echo "KNOGGIN_KIND_IMAGE=localhost:$reg_port/knoggin@$digest"
