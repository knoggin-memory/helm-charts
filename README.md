<!-- SPDX-License-Identifier: Apache-2.0 -->
# Helm charts for Knoggin

The Helm chart for [Knoggin](https://github.com/knoggin-memory/knoggin), a memory server
for AI agents. It is published as a signed OCI chart:

```sh
helm install knoggin oci://ghcr.io/knoggin-memory/charts/knoggin --version <version> \
  -n knoggin --create-namespace -f values.yaml --wait
```

`--wait` makes Helm hold until the routers are up, so the install-only hook runs against running routers.

[`charts/knoggin/README.md`](charts/knoggin/README.md) covers requirements, the two
install modes, the Secrets to make first, every value, verifying the chart, upgrades,
admin commands, uninstalling, and which chart version goes with which Knoggin release.

Licensed under the Apache License 2.0 ([`LICENSE`](LICENSE)). Report security issues as
[`SECURITY.md`](SECURITY.md) describes. Contributions: [`CONTRIBUTING.md`](CONTRIBUTING.md).
