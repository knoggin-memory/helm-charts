{{- /* SPDX-License-Identifier: Apache-2.0 */ -}}

{{- /* The pod of a one-off admin Job: the router's identity, config, Secret and sidecars.
Call with (list $ <args>). */ -}}
{{- define "knoggin.adminPod" -}}
{{- $root := index . 0 -}}
metadata:
  labels:
    {{- include "knoggin.labels" $root | nindent 4 }}
    app.kubernetes.io/component: admin
spec:
  restartPolicy: Never
  serviceAccountName: {{ include "knoggin.routerName" $root }}
  automountServiceAccountToken: true
  enableServiceLinks: false
  securityContext:
    {{- include "knoggin.podSecurity" $root | nindent 4 }}
  {{- with $root.Values.imagePullSecrets }}
  imagePullSecrets:
    {{- include "knoggin.pullSecrets" . | nindent 4 }}
  {{- end }}
  {{- with $root.Values.router.sidecars }}
  initContainers:
    {{- include "knoggin.sidecars" . | nindent 4 }}
  {{- end }}
  containers:
    - name: admin
      image: {{ include "knoggin.image" $root | quote }}
      imagePullPolicy: IfNotPresent
      args: {{ toJson (index . 1) }}
      {{- with $root.Values.router.extraEnv }}
      env:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      securityContext:
        {{- include "knoggin.containerSecurity" $root | nindent 8 }}
      volumeMounts:
        {{- include "knoggin.volumeMounts" $root | nindent 8 }}
  volumes:
    {{- include "knoggin.volumes" (list $root $root.Values.secrets.existingSecret) | nindent 4 }}
{{- end -}}
