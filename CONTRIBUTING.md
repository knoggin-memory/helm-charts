<!-- SPDX-License-Identifier: Apache-2.0 -->
# Contributing

Changes come as pull requests against `main`. The check `ci-ok` must pass.

## Sign-off

Every commit carries a `Signed-off-by` line (`git commit -s`), certifying the
[Developer Certificate of Origin](https://developercertificate.org/). CI checks it.

## Running the checks

With Helm 4 (or the last Helm 3) and the [helm-unittest](https://github.com/helm-unittest/helm-unittest)
plugin:

```sh
cd charts/knoggin
for f in ci/*-values.yaml; do helm lint --strict . -f "$f"; done
helm unittest .
cd ../..
scripts/check-schema.sh       # values the chart must refuse
scripts/check-policy-env.sh   # the admission policy's environment name pattern
scripts/check-versions.sh     # the version rules
scripts/scan.sh               # no private references; licence lines
shellcheck scripts/*.sh charts/knoggin/ci/*.sh   # shellcheck 0.11.0, as CI pins it
```

CI also checks the rendered chart against the API schemas of each supported Kubernetes
minor with kubeconform, and the workflows with actionlint and zizmor. The tools CI uses,
with their checksums, are in `scripts/ci-tools.sh`.

The `kind` job installs the chart in both modes on a local cluster. To run it yourself,
with Docker, kind, kubectl and helm, build `knoggin:test` from a Knoggin checkout at the
commit in `charts/knoggin/ci/knoggin.ref`
(`docker build -f deploy/Dockerfile --build-arg SKIP_MODEL=1 -t knoggin:test .`), then:

```sh
eval "$(scripts/kind-up.sh | sed 's/^/export /')"
eval "$(charts/knoggin/ci/setup.sh knoggin knoggin-ns | sed 's/^/export /')"
# then the steps of the kind job in .github/workflows/ci.yml
scripts/kind-down.sh
```

## Rules for changes

- Every file that can hold a comment starts with `SPDX-License-Identifier: Apache-2.0`.
- Comments, docs, test names and commit messages describe behaviour and stand alone.
- Every new tool, image or action is at least seven days old when pinned, by checksum,
  digest or commit.
- A change to how user pods are fenced comes with unit tests that fail without it.

## Versions and releases

The chart's MAJOR.MINOR follows Knoggin's; its PATCH is the chart's own.

1. Verify the new Knoggin image's signature with the command in the Knoggin README.
2. `scripts/bump.sh <knoggin version> <image digest>` sets `appVersion`, `image.digest` (in the values and in `ci/gke-values.yaml`),
   the chart version and its row in the chart README's versions table. Open a pull
   request with the result.
3. After it merges, the owner pushes the tag `knoggin-<chart version>` and approves the
   `release` environment. The release workflow checks the tag against the chart, pushes
   the chart to `oci://ghcr.io/knoggin-memory/charts`, signs it with cosign (keyless)
   and attaches a build attestation. A published version is never replaced.

`charts/knoggin/ci/knoggin.ref` names the Knoggin commit this chart is written against.
A change that needs both repositories lands in Knoggin first, then here, then the ref
moves.
