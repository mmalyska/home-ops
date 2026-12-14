{{/* One workspace entry merged over the defaults, with its required values checked. Returns YAML. */}}
{{- define "workspace.values" -}}
{{- $ws := mustMergeOverwrite (deepCopy .defaults) (deepCopy .entry) -}}
{{- $name := required "workspaces[].name is required" $ws.name -}}
{{- $_ := required (printf "workspace %s: image is required" $name) $ws.image -}}
{{- if not $ws.authorizedKeys -}}
{{- fail (printf "workspace %s: authorizedKeys needs at least one key" $name) -}}
{{- end -}}
{{- if not (has $ws.forwarding (list "no" "local")) -}}
{{- fail (printf "workspace %s: forwarding must be \"no\" or \"local\"" $name) -}}
{{- end -}}
{{- if eq $ws.service.type "LoadBalancer" -}}
{{- if not (and $ws.service.ip $ws.service.sourceRanges) -}}
{{- fail (printf "workspace %s: a LoadBalancer Service needs service.ip and service.sourceRanges" $name) -}}
{{- end -}}
{{- end -}}
{{- toYaml $ws -}}
{{- end -}}

{{- define "workspace.labels" -}}
app.kubernetes.io/name: {{ .appLabel }}
app.kubernetes.io/instance: {{ .name }}
app.kubernetes.io/managed-by: argocd
{{- end -}}

{{/* Data of the ConfigMap; the Deployment carries its checksum, so a change restarts the pod. */}}
{{- define "workspace.config" -}}
startup.sh: |
{{ .Files.Get "files/startup.sh" | indent 2 }}
bootstrap.sh: |
{{ .Files.Get "files/bootstrap.sh" | indent 2 }}
sshd_config: |
{{ .Files.Get "files/sshd_config" | indent 2 }}
  AllowTcpForwarding {{ .ws.forwarding }}
  AllowStreamLocalForwarding {{ .ws.forwarding }}
authorized_keys: |
{{- range .ws.authorizedKeys }}
  {{ . }}
{{- end }}
{{- end -}}
