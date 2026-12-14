{{/* Same labels as the workspace's pod (charts/workspace). */}}
{{- define "agent-workspaces.labels" -}}
app.kubernetes.io/name: agent-workspace
app.kubernetes.io/instance: {{ .name }}
app.kubernetes.io/managed-by: argocd
{{- end -}}
