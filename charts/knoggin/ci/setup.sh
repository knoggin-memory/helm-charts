#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
#
# Prepares the kind cluster for the two installs of the kind job:
#
# - the stand-ins of deps.yaml in knoggin-deps, and their bucket;
# - the namespaces <cluster-ns> and <namespace-ns>, each with the chart's two Secrets
#   (the same keys in both, since both installs share one database). The image makes the
#   keys and the internal certificate itself, as the chart README shows;
# - <namespace-ns> labelled for Pod Security "restricted", and a kubeconfig whose user
#   has only the built-in admin role there. Its path is printed as
#   KNOGGIN_NAMESPACE_KUBECONFIG=<file> (append it to $GITHUB_ENV in CI).
#
# Usage: ci/setup.sh <cluster-ns> <namespace-ns>
# Needs KNOGGIN_KIND_KUBECONFIG and KNOGGIN_KIND_IMAGE from scripts/kind-up.sh, docker,
# kubectl and openssl. KIND_CONTEXT overrides the context (kind-knoggin-test).
set -eu

if [ $# -ne 2 ]; then
    echo "usage: $0 <cluster-ns> <namespace-ns>" >&2
    exit 2
fi
here=$(cd "$(dirname "$0")" && pwd)
config=${KNOGGIN_KIND_KUBECONFIG:?run scripts/kind-up.sh first}
image=${KNOGGIN_KIND_IMAGE:?run scripts/kind-up.sh first}
ctx=${KIND_CONTEXT:-kind-knoggin-test}
kc() { kubectl --kubeconfig "$config" --context "$ctx" "$@"; }

out=$(mktemp -d)
chmod 700 "$out"
trap 'rm -rf "$out"' EXIT
mkdir "$out/router" "$out/lifecycle"
pw() { openssl rand -hex 24; }
s3_key() { printf '[default]\naws_access_key_id = %s\naws_secret_access_key = %s\n' "$1" "$2"; }
identity() {
    printf '{"name":"%s","credentials":[{"accessKey":"%s","secretKey":"%s"}],"actions":[%s]}' "$1" "$2" "$3" "$4"
}

# The image's own commands make the keys and the certificate.
run() { docker run --rm --user "$(id -u):$(id -g)" -v "$out/router:/out" "$image" "$@" >&2; }
run key generate --out /out/master_key
run key generate --out /out/state_key
run admin internal-cert --out-dir /out
openssl rand -base64 32 > "$out/router/internal_secret"
# The test sign-in service's client secret.
printf 'test-secret\n' > "$out/router/web_client_secret"

router_pw=$(pw)
lifecycle_pw=$(pw)
db='postgres.knoggin-deps.svc:5432/knoggin?sslmode=disable'
printf 'postgres://knoggin:%s@%s\n' "$router_pw" "$db" > "$out/router/postgres_url"
printf 'postgres://knoggin_lifecycle:%s@%s\n' "$lifecycle_pw" "$db" > "$out/lifecycle/postgres_url"
cp "$out/router/state_key" "$out/lifecycle/state_key"
router_id=$(pw) router_secret=$(pw) lifecycle_id=$(pw) lifecycle_secret=$(pw)
s3_key "$router_id" "$router_secret" > "$out/router/s3_credentials"
s3_key "$lifecycle_id" "$lifecycle_secret" > "$out/lifecycle/s3_credentials"

# The stand-ins.
kc create namespace knoggin-deps >&2
{
    printf '{"identities":['
    identity router "$router_id" "$router_secret" '"Read","Write","List"'
    printf ','
    identity lifecycle "$lifecycle_id" "$lifecycle_secret" '"Admin","Read","Write","List","Tagging"'
    printf ']}\n'
} > "$out/s3.json"
pw > "$out/superuser_password"
printf '%s' "$router_pw" > "$out/router_password"
printf '%s' "$lifecycle_pw" > "$out/lifecycle_password"
kc -n knoggin-deps create secret generic deps --from-file="$out/s3.json" \
    --from-file="$out/superuser_password" --from-file="$out/router_password" \
    --from-file="$out/lifecycle_password" >&2
sed "s#KNOGGIN_IMAGE#$image#" "$here/deps.yaml" | kc apply -f - >&2
for d in postgres object-store test-issuer; do
    kc -n knoggin-deps rollout status "deployment/$d" --timeout=300s >&2
done
tries=0
until kc -n knoggin-deps exec deployment/object-store -- sh -c \
    "echo s3.bucket.create -name knoggin | timeout 60 weed shell -master=127.0.0.1:9333 >/dev/null; echo s3.bucket.list | timeout 60 weed shell -master=127.0.0.1:9333 | grep -qw knoggin" >&2; do
    tries=$((tries + 1))
    if [ "$tries" -ge 60 ]; then
        echo "setup: the bucket could not be made" >&2
        exit 1
    fi
    sleep 3
done

# The two release namespaces and their Secrets.
for ns in "$1" "$2"; do
    kc create namespace "$ns" >&2
    kc -n "$ns" create secret generic knoggin --from-file="$out/router" >&2
    kc -n "$ns" create secret generic knoggin-lifecycle --from-file="$out/lifecycle" >&2
done

# The one-namespace install: restricted Pod Security, and an installer with the admin
# role in that namespace only.
ns=$2
kc label namespace "$ns" pod-security.kubernetes.io/enforce=restricted \
    pod-security.kubernetes.io/audit=restricted pod-security.kubernetes.io/warn=restricted >&2
kc -n "$ns" create serviceaccount installer >&2
kc -n "$ns" create rolebinding installer-admin --clusterrole=admin \
    --serviceaccount="$ns:installer" >&2
token=$(kc -n "$ns" create token installer --duration=4h)
server=$(kc config view --minify -o jsonpath='{.clusters[0].cluster.server}')
kc config view --raw --minify -o jsonpath='{.clusters[0].cluster.certificate-authority-data}' |
    openssl base64 -d -A > "$out/ca.crt"
installer=$(dirname "$config")/namespace-admin.kubeconfig
rm -f "$installer"
ki() { kubectl --kubeconfig "$installer" "$@" >/dev/null; }
ki config set-cluster kind --server "$server" --certificate-authority "$out/ca.crt" --embed-certs
ki config set-credentials installer --token "$token"
ki config set-context "$ctx" --cluster kind --user installer --namespace "$ns"
ki config use-context "$ctx"
chmod 600 "$installer"

echo "KNOGGIN_NAMESPACE_KUBECONFIG=$installer"
