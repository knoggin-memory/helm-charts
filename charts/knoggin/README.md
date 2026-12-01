<!-- SPDX-License-Identifier: Apache-2.0 -->
# Knoggin chart

Installs [Knoggin](https://github.com/knoggin-memory/knoggin), a memory server for AI
agents, on Kubernetes: the routers, the lifecycle job, and the fence around the pods that
hold each user's memories.

## What it installs

- **Routers**: a Deployment (two by default) behind a Service on port 8080. They sign
  people in, start and stop user pods, and relay every snapshot between user pods and the
  bucket.
- **User pods**: not installed by the chart. The routers start one pod per active user
  (and one per isolated or shared app) from a shape fixed in Knoggin's code: no
  volumes, no DNS, no service account token, read-only root, every capability dropped.
- **The fence**: network policies that let user pods talk to the routers' link port
  (8443) and nothing else, a ServiceAccount with no rights for user pods, and a Role that
  lets the routers create, read, list and delete pods and create Secrets where user pods
  run. In a cluster install also a separate namespace with Pod Security `restricted`, a
  default-deny policy, a pod quota and an admission policy that pins the user pod shape.
- **Lifecycle job**: a CronJob, every 10 minutes, that thins snapshots and erases
  deleted stores and users. It uses its own Secret and never the master key.
- **Hooks and jobs**: an uninstall hook that parks every user first, an install hook that clears the uninstall stop, an optional admin
  Job for commands that need the routers stopped, and a `helm test` probe.

The chart never makes a Secret, a key or a certificate. You make them first (below).

## Requirements

- Kubernetes 1.33 or newer, with IPv4 pod addresses.
- A network plugin that enforces NetworkPolicy: Calico, Cilium, GKE Dataplane V2, or the
  EKS network plugin with policy turned on (strict mode recommended). Flannel alone does
  not. Without enforcement user pods are not fenced off the network; Knoggin keeps
  running and warns (`isolation_not_enforced` in the router log, the metric
  `knoggin_isolation_warnings_total`), and `helm test` fails.
- No service-mesh injection and no address masquerading between user pods and routers.
- Node settings Knoggin cannot set per pod: a process limit (`podPidsLimit`), swap off
  or `NoSwap`, and container log rotation.
- Encryption of Secrets at rest.
- A PostgreSQL database or DynamoDB table, an S3-compatible bucket or GCS, and an OpenID
  Connect sign-in provider.
- OpenShift is not supported: it adds `seLinuxOptions` to pods, which the admission
  policy refuses.

## Two install modes

| | `installMode: cluster` (default) | `installMode: namespace` |
| --- | --- | --- |
| Who installs | a cluster admin | someone with the built-in `admin` role in one namespace |
| Where user pods run | a separate users namespace (default `<namespace>-users`) | the release namespace |
| Cluster-wide objects | the users Namespace, the admission policy and its binding; a node-reader ClusterRole with `users.readNodes` | none |
| Pod Security | the chart labels the users namespace `restricted` | every pod meets `restricted`; the namespace owner sets the labels |
| Admission policy | pins the user pod shape | none; Knoggin checks the shape itself and tries a trial pod at start |
| Pod quota | `containers.max + 3` pods | none; `containers.max` is the bound |
| Network policy | default deny in the users namespace, plus the fence | the fence only, selected by labels |
| Node reads | optional | not available |
| Uninstall | the hook parks everyone; Helm deletes the users namespace | the hook parks everyone and deletes every user pod |

**What the one-namespace install gives up.** Use it when you are given one namespace and
cannot create cluster-wide objects. It is as fenced as one namespace allows, and less
than the cluster install:

- Launch secrets and the routers' Secret live in one namespace. Anyone who can create
  pods or read Secrets there can read every key.
- There is no admission policy. A pod the routers make, or anyone else makes, can use
  the lifecycle service account (whose cloud identity may delete snapshots) and can mount
  any Secret in the namespace. A pod someone else makes with a user pod's labels gets the
  user pods' network rules; one with the routers' labels counts as a router.
- There is no pod quota as a backstop.
- Pod Security holds only if the namespace owner sets the labels.

In both modes the pod shape, the routers' Role, the relay, the start-up checks and
`helm test` are the same.

## Install

### Make the Secrets

Two Secrets, in the release namespace. The image makes the keys; run this on a machine
with Docker, then remove the folder:

```sh
mkdir out && chmod 700 out
docker run --rm --user "$(id -u):$(id -g)" -v "$PWD/out:/out" <image> key generate --out /out/master_key
docker run --rm --user "$(id -u):$(id -g)" -v "$PWD/out:/out" <image> key generate --out /out/state_key
docker run --rm --user "$(id -u):$(id -g)" -v "$PWD/out:/out" <image> admin internal-cert --out-dir /out
openssl rand -base64 32 > out/internal_secret
# write out/postgres_url, out/s3_credentials and out/web_client_secret yourself
kubectl -n <namespace> create secret generic knoggin --from-file=out/
rm -r out
```

| Secret | Keys |
| --- | --- |
| `secrets.existingSecret` (routers, admin jobs) | `internal_secret`, `internal_cert.pem`, `internal_key.pem`, `web_client_secret`; `master_key` with `keys.provider: key_file`; `postgres_url` and `state_key` with PostgreSQL; `s3_credentials` (the bucket key; with `storage.provider: gcs` always, an HMAC key; otherwise not with workload identity) |
| `secrets.existingLifecycleSecret` (lifecycle job) | `postgres_url` (the lifecycle login), `state_key`, `s3_credentials` (a key that may delete: with `storage.provider: gcs` always, an HMAC key; otherwise none with workload identity). Never the master key |

Both are mounted read-only at `/run/secrets/knoggin` with mode 0440. Extra keys are
allowed; a setting that names a file points at `/run/secrets/knoggin/<key>`.

### Cluster install

```sh
helm install knoggin oci://ghcr.io/knoggin-memory/charts/knoggin --version <version> \
  -n knoggin --create-namespace -f values.yaml --wait
helm test knoggin -n knoggin
```

`--wait` makes Helm hold until the routers are up, so the install-only hook runs against running routers.

With `users.namespace.create: false`, make the users namespace yourself first and give
it the three Pod Security labels shown below.

### One-namespace install

Set `installMode: namespace`, then the same two commands without `--create-namespace`.
Whoever may label the namespace sets Pod Security:

```sh
kubectl label namespace <namespace> pod-security.kubernetes.io/enforce=restricted \
  pod-security.kubernetes.io/audit=restricted pod-security.kubernetes.io/warn=restricted
```

### The smallest values file

```yaml
image:
  digest: sha256:<digest of the Knoggin release>
server:
  publicUrl: https://memory.example.com
auth:
  issuer: https://auth.example.com
  webClientId: <client id>
  adminSubjects: [<your subject>]
  allowedEmailDomains: [example.com]   # or allowedEmails: [<address>]
storage:
  bucket: <bucket>
  region: <region>
secrets:
  existingSecret: knoggin
  existingLifecycleSecret: knoggin-lifecycle
ingress:
  enabled: true
  host: memory.example.com
```

The routers refuse to start unless `auth.allowedEmails` or `auth.allowedEmailDomains` lists who may sign in, or `auth.openSignUp: true` lets anyone with an account at the sign-in provider in; `auth.adminSubjects` does not count.

`server.publicUrl` must be the exact address people use, and the Ingress or route must
not rewrite paths: access tokens are bound to that address.

## Values

`values.schema.json` refuses any key not listed here.

| Value | Default | Meaning |
| --- | --- | --- |
| `installMode` | `cluster` | `cluster` or `namespace` (above) |
| `image.repository`, `image.digest` | `ghcr.io/knoggin-memory/knoggin`, empty | The Knoggin image, by digest. Each chart release sets the digest |
| `imagePullSecrets` | `[]` | Secret names for the router, lifecycle and job pods |
| `server.publicUrl` | required | `https://<host>`; plain http only on a loopback address in test mode |
| `server.trustedProxies` | `[]` | CIDRs of the proxy that sets `X-Forwarded-For` |
| `auth.issuer`, `auth.webClientId` | required | The sign-in provider and the web app's client ID |
| `auth.providerName`, `auth.audiences`, `auth.adminSubjects`, `auth.adminEmails`, `auth.allowedEmails`, `auth.allowedEmailDomains` | empty | Sign-in settings |
| `auth.openSignUp` | `false` | Let anyone with an account at the sign-in provider in, instead of an allow-list |
| `state.backend` | `postgres` | `postgres` or `dynamodb` (with `state.dynamodbTable`) |
| `state.postgresLifecycleRole` | empty | A database role for the lifecycle job |
| `keys.provider` | `key_file` | `key_file`, `kms` (with `keys.kmsKeyId`) or `cloud_kms` (with `keys.cloudKmsKey`, `projects/<project>/locations/<location>/keyRings/<ring>/cryptoKeys/<key>`) |
| `storage.bucket` | required | The snapshot bucket |
| `storage.provider`, `storage.region`, `storage.endpointUrl`, `storage.forcePathStyle` | `s3`, empty, empty, `false` | `s3`, or `gcs` for Google Cloud Storage through an HMAC key in `s3_credentials` (always read from the Secret; region and path style do not apply) |
| `storage.credentialsFromSecret` | `true` | `false` with workload identity |
| `storage.routerMayDelete` | `false` | Only for a store that cannot give the routers a write-only credential |
| `secrets.existingSecret`, `secrets.existingLifecycleSecret` | required | The two Secrets |
| `containers.memoryMib` | `1536` | Memory of one user pod (request equals limit), 1024 to 65536 |
| `containers.poolTarget`, `containers.max` | `2`, `20` | Warm pods, and the most user pods at once |
| `retention.days` | Knoggin's default (7) | Days of daily snapshots to keep, 1 to 3650 |
| `limits.storedBytesPerUser`, `limits.storedBytesPerSharedApp` | Knoggin's default (256 MiB) | The most one user, or one shared app, may store, in bytes; 0 turns a limit off; 1 to 1048575 are refused |
| `containers.idleSeconds`, `containers.maxLifetimeHours`, `containers.startSeconds` | `600`, `24`, `300` | When a pod parks, when it is replaced, how long it may take to start |
| `users.namespace.create`, `users.namespace.name` | `true`, empty | Cluster mode: make the users namespace; its name (default `<namespace>-users`) |
| `users.runtimeClassName` | empty | Empty: the cluster's default runtime. `gvisor` or a Kata class for a stronger wall; the routers refuse to start if it does not exist |
| `users.cpu.requestMillis`, `users.cpu.limitMillis` | `100`, `1000` | CPU reserved and the cap of one user pod |
| `users.priorityClassName`, `users.nodeSelector`, `users.tolerations`, `users.imagePullSecrets` | empty | Placement of user pods. Tolerations need a key and an effect, and no `tolerationSeconds` |
| `users.hostUsers` | `true` | `false` runs user pods in their own user namespace |
| `users.readNodes` | `false` | Cluster mode: lets the routers read nodes |
| `router.replicas` | `2` | Set 0 only for the admin steps below |
| `router.resources`, `router.nodeSelector`, `router.tolerations`, `router.affinity`, `router.podAnnotations` | | The router pods |
| `router.serviceAccount.annotations`, `lifecycle.serviceAccount.annotations` | `{}` | For IRSA, EKS Pod Identity or GKE Workload Identity |
| `router.sidecars`, `lifecycle.sidecars` | `[]` | Containers beside the router or the job, such as a database proxy; they run as native sidecars |
| `router.ingressFrom` | `[]` | NetworkPolicy peers that may reach port 8080; empty: anywhere |
| `router.extraEnv`, `lifecycle.extraEnv` | `[]` | Any other Knoggin setting, as `KNOGGIN_<SECTION>__<KEY>` name/value pairs |
| `lifecycle.schedule`, `lifecycle.resources` | `*/10 * * * *` | The lifecycle job |
| `lifecycle.suspend` | `false` | Pauses the lifecycle job (sets the CronJob's `spec.suspend`). Set it here: a GitOps tool reverts a `kubectl patch` |
| `ingress.*`, `httpRoute.*` | off | An Ingress or a Gateway API HTTPRoute to the routers, path `/`, no rewrites |
| `metrics.enabled`, `metrics.from` | `false`, `[]` | Prometheus text on port 9091. It has no sign-in, so `from` (the peers that may scrape) is required |
| `networkPolicy.routerEgress.restrict`, `networkPolicy.routerEgress.rules` | `false`, `[]` | Router egress is open by default. With `restrict: true` only user pods, cluster DNS and the egress rules in `rules` are allowed; they must cover the cluster API, the database, the bucket, the key service and the sign-in provider |
| `admin.args` | `[]` | A command for the admin Job (below) |
| `tests.image` | busybox, by digest | The `helm test` probe |
| `extraObjects` | `[]` | More manifests, each rendered with `tpl` |

Where the cluster changes pods on its own, mirror it in the values:

- A RuntimeClass with scheduling rules (such as gVisor on GKE), or GKE Autopilot, adds
  node selector entries and a matching toleration for each to user pods; that is
  allowed. Any other toleration must be in `users.tolerations`, apart from the two timed
  ones the API server adds to every pod. No node selector may name one node
  (`kubernetes.io/hostname`) or a node role.
- A cluster-wide default PriorityClass is allowed when `users.priorityClassName` is
  empty, unless its name starts with `system-`.
- GKE Autopilot may lower a pod's CPU limit to its request; the admission policy allows
  any CPU limit up to `users.cpu.limitMillis`.

## Verify

The chart is signed, and has a build attestation:

```sh
cosign verify \
  --certificate-identity "https://github.com/knoggin-memory/helm-charts/.github/workflows/release.yml@refs/tags/knoggin-<version>" \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com \
  ghcr.io/knoggin-memory/charts/knoggin:<version>
gh attestation verify oci://ghcr.io/knoggin-memory/charts/knoggin:<version> --owner knoggin-memory
```

The image the chart names is signed by the Knoggin repository; its README gives the
command.

## `helm test`

Run `helm test <release> -n <namespace>` after every install and upgrade. It starts a
probe pod under the user pods' network policy, placed like a user pod. Its exit code is
the first check that failed:

| Code | Means |
| --- | --- |
| 10 | The probe's own tools do not work, so the other checks prove nothing |
| 11 to 15 | A user pod can reach the cluster API, DNS, its node's kubelet, a cloud metadata or credential address, or the internet: NetworkPolicy is not enforced there |
| 16 | One-namespace install: a user pod can reach the routers' public port |
| 17 | One-namespace install: a user pod cannot reach the routers' link port, so user pods cannot start |

In a cluster install the probe cannot learn the routers' addresses, so it runs checks 10
to 15 only.

## Upgrade

In the commands below, `<name>` is the release name, or `<release>-knoggin` when the
release name does not contain `knoggin`.

`helm upgrade` with the new chart version or values, then `helm test`.

- A changed value rolls the routers (the config's checksum is on the pods). A changed
  Secret does not: run `kubectl -n <namespace> rollout restart deploy/<name>-router`.
- A change to the image, the memory, the CPU or the runtime class moves the warm pool to
  the new shape; running user pods keep theirs until they park.
- When the image repository or the runtime class changes, or the CPU limit or the
  memory goes down, pods the old routers launch no longer fit the new admission
  policy: their launches pause (one try a minute) until the rolling update has replaced
  them. Running pods are not touched.

## Admin commands

While the routers run, use any router pod. The image has no shell; exec runs the binary:

```sh
kubectl -n <namespace> exec deploy/<name>-router -- knoggin admin <command>
```

For a command that needs the routers stopped:

1. `kubectl -n <namespace> exec deploy/<name>-router -- knoggin admin retire-before now --wait 300`
2. `helm upgrade <release> <chart> --reuse-values --set router.replicas=0 --set-json 'admin.args=["admin","<command>"]'`
3. Wait for the Job `<name>-admin-<hash>` and read its log.
4. `helm upgrade <release> <chart> --reuse-values --set router.replicas=2 --set-json 'admin.args=[]'`

Under Argo CD or Flux it is the same: commit, sync, revert. The Job mounts the routers'
Secret read-only.

## Uninstall

1. Stop client traffic: remove the Ingress or route.
2. Stop the warm pool: `helm upgrade <release> <chart> --reuse-values --set containers.poolTarget=0`.
3. `helm uninstall <release> -n <namespace>`.

Keep the routers running: the uninstall hook asks every user's pod to park, and parked
pods save their memories through the routers. Then it removes every user pod. A request
that arrives during the uninstall can lose what it writes after the hook has run. A
failed hook stops the uninstall. Do not pass `--no-hooks`.

The uninstall hook also tells the routers to launch no user pods, and that stop is kept in
the state database, which outlives the release. Installing again over a kept database runs
a hook that clears the stop (`knoggin admin retire-before clear`), so the new routers launch
pods. An upgrade leaves the stop alone.

## Google Cloud

The [Google Cloud module](https://github.com/knoggin-memory/terraform-google-knoggin)
builds a GKE Autopilot cluster, Cloud SQL, a Cloud Storage bucket and the master key in
Cloud KMS, and installs this chart with values for them: `keys.provider: cloud_kms`
with `keys.cloudKmsKey`, `storage.provider: gcs`, the Cloud SQL Auth Proxy as a sidecar
of the routers and the lifecycle job, Workload Identity annotations, and a Gateway.
Cloud Storage is reached with an HMAC key of each service account, in the
`s3_credentials` key of each Secret; the module's README gives the commands.
`ci/gke-values.yaml` is a copy of the values it renders in its tests, and the module
renders this chart with them in its own CI.

## Per-platform notes

- **GKE**: Dataplane V2 enforces network policy. `users.runtimeClassName: gvisor` works
  on Autopilot and on sandbox node pools.
- **EKS**: turn network policy on in the network plugin, preferably in strict mode. Do
  not run user pods on Fargate, which has no NetworkPolicy. There is no managed gVisor.
  Add an S3 gateway endpoint, because every snapshot crosses the routers.
- **AKS**: use Cilium for network policy, and `kata-vm-isolation` as the runtime class
  for a stronger wall. An S3-compatible store is needed.
- **Other clusters**: Calico or Cilium.

## Versions

The chart's MAJOR.MINOR follows Knoggin's; its PATCH is its own. The Kubernetes column
lists the versions whose API schemas the rendered chart is checked against in CI.

| Chart | Knoggin | Image digest | Kubernetes |
| --- | --- | --- | --- |
| 0.1.0 | 0.1.0 | not released yet | 1.33 to 1.37 |
