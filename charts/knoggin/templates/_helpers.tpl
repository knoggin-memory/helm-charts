{{- /* SPDX-License-Identifier: Apache-2.0 */ -}}

{{- /* The base name of every object: the release name when it holds "knoggin", else
<release>-knoggin, at most 42 characters, so that the longest derived names fit their
kinds: <name>-lifecycle (a CronJob, 52) and <name>-admin-<8 hex> (a Job, 63). */ -}}
{{- define "knoggin.fullname" -}}
{{- $name := ternary .Release.Name (printf "%s-knoggin" .Release.Name) (contains "knoggin" .Release.Name) -}}
{{- $name | trunc 42 | trimSuffix "-" -}}
{{- end -}}

{{- define "knoggin.routerName" -}}{{ include "knoggin.fullname" . }}-router{{- end -}}
{{- define "knoggin.internalName" -}}{{ include "knoggin.fullname" . }}-internal{{- end -}}
{{- define "knoggin.lifecycleName" -}}{{ include "knoggin.fullname" . }}-lifecycle{{- end -}}
{{- define "knoggin.userName" -}}{{ include "knoggin.fullname" . }}-user{{- end -}}

{{- define "knoggin.clusterMode" -}}{{ ternary "true" "" (eq .Values.installMode "cluster") }}{{- end -}}

{{- /* Where user pods run. */ -}}
{{- define "knoggin.usersNamespace" -}}
{{- if include "knoggin.clusterMode" . -}}
{{- $name := default (printf "%s-users" .Release.Namespace) .Values.users.namespace.name -}}
{{- if gt (len $name) 63 -}}
{{- fail (printf "the users namespace %s is longer than 63 characters; set users.namespace.name" $name) -}}
{{- end -}}
{{- $name -}}
{{- else -}}
{{- .Release.Namespace -}}
{{- end -}}
{{- end -}}

{{- define "knoggin.image" -}}{{ .Values.image.repository }}@{{ .Values.image.digest }}{{- end -}}

{{- /* Labels on every object. */ -}}
{{- define "knoggin.labels" -}}
app.kubernetes.io/name: knoggin
app.kubernetes.io/instance: {{ .Release.Name | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service | quote }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | quote }}
{{- end -}}

{{- /* The labels that pick one component's pods. Call with (list $ "router"). */ -}}
{{- define "knoggin.selector" -}}
{{- $root := index . 0 -}}
app.kubernetes.io/name: knoggin
app.kubernetes.io/instance: {{ $root.Release.Name | quote }}
app.kubernetes.io/component: {{ index . 1 | quote }}
{{- end -}}

{{- /* User pods and the helm test probe: one policy fences both, so the probe tests the
real rules. */ -}}
{{- define "knoggin.fencedSelector" -}}
matchLabels:
  app.kubernetes.io/name: knoggin
  app.kubernetes.io/instance: {{ .Release.Name | quote }}
matchExpressions:
  - key: app.kubernetes.io/component
    operator: In
    values: [user, isolation-probe]
{{- end -}}

{{- /* A NetworkPolicy peer: a namespace and pods in it, never pods alone. */ -}}
{{- define "knoggin.routerPeer" -}}
- namespaceSelector:
    matchLabels:
      kubernetes.io/metadata.name: {{ .Release.Namespace | quote }}
  podSelector:
    matchLabels:
      {{- include "knoggin.selector" (list . "router") | nindent 6 }}
{{- end -}}

{{- define "knoggin.fencedPeer" -}}
- namespaceSelector:
    matchLabels:
      kubernetes.io/metadata.name: {{ include "knoggin.usersNamespace" . | quote }}
  podSelector:
    {{- include "knoggin.fencedSelector" . | nindent 4 }}
{{- end -}}

{{- /* Pod and container security contexts that meet Pod Security "restricted". */ -}}
{{- define "knoggin.podSecurity" -}}
runAsNonRoot: true
runAsUser: 65532
runAsGroup: 65532
fsGroup: 65532
seccompProfile:
  type: RuntimeDefault
{{- end -}}

{{- define "knoggin.containerSecurity" -}}
privileged: false
allowPrivilegeEscalation: false
readOnlyRootFilesystem: true
capabilities:
  drop: ["ALL"]
{{- end -}}

{{- /* Sidecars become init containers that run for the pod's whole life. */ -}}
{{- define "knoggin.sidecars" -}}
{{- $sidecars := list -}}
{{- range . -}}
{{- $sidecars = append $sidecars (merge (dict "restartPolicy" "Always") (deepCopy .)) -}}
{{- end -}}
{{- toYaml $sidecars -}}
{{- end -}}

{{- /* The config and Secret volumes of a Knoggin pod. Call with (list $ "<secret>"). */ -}}
{{- define "knoggin.volumes" -}}
{{- $root := index . 0 -}}
- name: config
  configMap:
    name: {{ include "knoggin.fullname" $root }}
- name: secrets
  secret:
    secretName: {{ index . 1 | quote }}
    defaultMode: 0440
{{- end -}}

{{- define "knoggin.volumeMounts" -}}
- name: config
  mountPath: /etc/knoggin/config.toml
  subPath: config.toml
  readOnly: true
- name: secrets
  mountPath: /run/secrets/knoggin
  readOnly: true
{{- end -}}

{{- define "knoggin.pullSecrets" -}}
{{- $items := list -}}
{{- range . -}}
{{- $items = append $items (dict "name" .) -}}
{{- end -}}
{{- toYaml $items -}}
{{- end -}}

{{- /* Refusals that a schema cannot express. Every template set includes the ConfigMap,
so it calls this once. */ -}}
{{- define "knoggin.validate" -}}
{{- if eq .Values.installMode "namespace" -}}
{{- if .Values.users.readNodes -}}
{{- fail "installMode \"namespace\" cannot use users.readNodes: it needs a cluster-wide right" -}}
{{- end -}}
{{- if .Values.users.namespace.name -}}
{{- fail "installMode \"namespace\" runs user pods in the release namespace; remove users.namespace.name" -}}
{{- end -}}
{{- end -}}
{{- if lt (int .Values.users.cpu.limitMillis) (int .Values.users.cpu.requestMillis) -}}
{{- fail "users.cpu.limitMillis must be at least users.cpu.requestMillis" -}}
{{- end -}}
{{- if and .Values.metrics.enabled (not .Values.metrics.from) -}}
{{- fail "metrics.enabled needs metrics.from: the metrics port has no sign-in, so name the peers that may scrape it" -}}
{{- end -}}
{{- end -}}

{{- /* users.nodeSelector as the launcher's key=value items, in key order. */ -}}
{{- define "knoggin.nodeSelectorItems" -}}
{{- range $k, $_ := .Values.users.nodeSelector -}}
{{- if or (eq $k "kubernetes.io/hostname") (hasPrefix "node-role.kubernetes.io/" $k) -}}
{{- fail (printf "users.nodeSelector: %s would pick one node or a node role" $k) -}}
{{- end -}}
{{- end -}}
{{- $items := list -}}
{{- range $k := keys .Values.users.nodeSelector | sortAlpha -}}
{{- $items = append $items (printf "%s=%v" $k (index $.Values.users.nodeSelector $k)) -}}
{{- end -}}
{{- toJson $items -}}
{{- end -}}

{{- /* users.tolerations as the launcher's key=value:Effect (Equal) or key:Effect (Exists)
items. */ -}}
{{- define "knoggin.tolerationItems" -}}
{{- $items := list -}}
{{- range .Values.users.tolerations -}}
{{- if hasKey . "tolerationSeconds" -}}
{{- fail (printf "users.tolerations: %s has tolerationSeconds, which user pods cannot carry" (toJson .)) -}}
{{- end -}}
{{- if not .key -}}
{{- fail (printf "users.tolerations: %s has no key" (toJson .)) -}}
{{- end -}}
{{- if not (has .effect (list "NoSchedule" "NoExecute" "PreferNoSchedule")) -}}
{{- fail (printf "users.tolerations: %s needs an effect: NoSchedule, NoExecute or PreferNoSchedule" (toJson .)) -}}
{{- end -}}
{{- $op := default "Equal" .operator -}}
{{- if eq $op "Exists" -}}
{{- if .value -}}
{{- fail (printf "users.tolerations: %s has operator Exists and a value" (toJson .)) -}}
{{- end -}}
{{- $items = append $items (printf "%s:%s" .key .effect) -}}
{{- else if eq $op "Equal" -}}
{{- $items = append $items (printf "%s=%v:%s" .key (default "" .value) .effect) -}}
{{- else -}}
{{- fail (printf "users.tolerations: %s has operator %s; use Equal or Exists" (toJson .) $op) -}}
{{- end -}}
{{- end -}}
{{- toJson $items -}}
{{- end -}}
