#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
#
# Installs pinned tools for CI into $RUNNER_TEMP/bin (or ./.tools), each checked
# against its SHA-256, and puts that folder on the job's PATH. Linux x86-64 only.
#
# Usage: scripts/ci-tools.sh <tool>...   (helm, helm3, unittest, kubeconform, cosign,
#                                          actionlint, zizmor, shellcheck, kind, kubectl)
set -eu

bin="${RUNNER_TEMP:-$PWD/.tools}/bin"
plugins="${RUNNER_TEMP:-$PWD/.tools}/helm-plugins"
tmp="${RUNNER_TEMP:-$PWD/.tools}/download"
mkdir -p "$bin" "$plugins" "$tmp"

# fetch <url> <sha256>: downloads to $tmp/<file> and checks it.
fetch() {
    file="$tmp/${1##*/}"
    curl -fsSL --retry 3 -o "$file" "$1"
    echo "$2  $file" | sha256sum -c - >/dev/null
    echo "$file"
}

for tool in "$@"; do
    case "$tool" in
        (helm)
            f=$(fetch https://get.helm.sh/helm-v4.3.2-linux-amd64.tar.gz \
                d1c0278d46beab79582d7e50f5b3dc206944ba8e577cde618513fd07daa53983)
            tar -xzf "$f" -C "$tmp" linux-amd64/helm && mv "$tmp/linux-amd64/helm" "$bin/helm" ;;
        (helm3)
            f=$(fetch https://get.helm.sh/helm-v3.22.1-linux-amd64.tar.gz \
                896cf63684a42a723d61c980369d6e588330927deb13676ca0d85006dd6da0ea)
            tar -xzf "$f" -C "$tmp" linux-amd64/helm && mv "$tmp/linux-amd64/helm" "$bin/helm" ;;
        (unittest)
            f=$(fetch https://github.com/helm-unittest/helm-unittest/releases/download/v1.2.1/unittest-1.2.1.tgz \
                bbcebd42631dff9fc595462fad839c49a1b06f9635e952e7e837d7e5fe82865f)
            tar -xzf "$f" -C "$plugins" ;;
        (kubeconform)
            f=$(fetch https://github.com/yannh/kubeconform/releases/download/v0.8.0/kubeconform-linux-amd64.tar.gz \
                9bc2bffbf71f261128533edaf912153948b7ff238f9a531ae6d34466ec287883)
            tar -xzf "$f" -C "$bin" kubeconform ;;
        (cosign)
            f=$(fetch https://github.com/sigstore/cosign/releases/download/v3.1.4/cosign-linux-amd64 \
                424e2c97d0b45fd7a6b608a87f090f35633f4c23ece5f092d48bba11aaf4bbfa)
            install -m 0755 "$f" "$bin/cosign" ;;
        (actionlint)
            f=$(fetch https://github.com/rhysd/actionlint/releases/download/v1.7.12/actionlint_1.7.12_linux_amd64.tar.gz \
                8aca8db96f1b94770f1b0d72b6dddcb1ebb8123cb3712530b08cc387b349a3d8)
            tar -xzf "$f" -C "$bin" actionlint ;;
        (zizmor)
            f=$(fetch https://github.com/zizmorcore/zizmor/releases/download/v1.32.0/zizmor-x86_64-unknown-linux-gnu.tar.gz \
                bb110cc765eca9cd7efb2e284a956be5974c60027b0970f16397d86208a9957b)
            tar -xzf "$f" -C "$bin" zizmor ;;
        (shellcheck)
            f=$(fetch https://github.com/koalaman/shellcheck/releases/download/v0.11.0/shellcheck-v0.11.0.linux.x86_64.tar.gz \
                b7af85e41cc99489dcc21d66c6d5f3685138f06d34651e6d34b42ec6d54fe6f6)
            tar -xzf "$f" -C "$tmp" shellcheck-v0.11.0/shellcheck && mv "$tmp/shellcheck-v0.11.0/shellcheck" "$bin/shellcheck" ;;
        (kind)
            f=$(fetch https://github.com/kubernetes-sigs/kind/releases/download/v0.33.0/kind-linux-amd64 \
                aee6151561422756b764a4ae28e7f44cda5af5a9eead3cc9985112b1de8d8e0d)
            install -m 0755 "$f" "$bin/kind" ;;
        (kubectl)
            f=$(fetch https://dl.k8s.io/release/v1.37.2/bin/linux/amd64/kubectl \
                c04487523e7aa7d1493f7808174c899db93d7a9cf57531420cd76b9bd415f8f4)
            install -m 0755 "$f" "$bin/kubectl" ;;
        (*) echo "ci-tools: unknown tool $tool" >&2; exit 2 ;;
    esac
done

if [ -n "${GITHUB_PATH:-}" ]; then
    echo "$bin" >> "$GITHUB_PATH"
    echo "HELM_PLUGINS=$plugins" >> "$GITHUB_ENV"
fi
