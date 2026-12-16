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

{{/* env and envFrom of every container: the workspace's variables and secrets. */}}
{{- define "workspace.containerEnv" -}}
{{- $ws := . -}}
env:
  - name: HOME
    value: /home/vscode
  # The in-pod ssh-agent that holds the signing key.
  - name: SSH_AUTH_SOCK
    value: /run/signing/agent.sock
  # kubectl's discovery cache, off the backed-up home volume.
  - name: KUBECACHEDIR
    value: /cache/kube
  {{- if $ws.talosAccess }}
  # A mounted credential that Talos renews, never a copy. It has no nodes list: pass --nodes.
  - name: TALOSCONFIG
    value: /var/run/secrets/talos.dev/config
  {{- end }}
  - name: WORKSPACE_BOOTSTRAP
    value: {{ $ws.bootstrap | quote }}
  - name: WORKSPACE_GIT_CONFIGURE
    value: {{ $ws.git.configure | quote }}
  {{- with $ws.git.userName }}
  - name: WORKSPACE_GIT_USER_NAME
    value: {{ . | quote }}
  {{- end }}
  {{- with $ws.git.userEmail }}
  - name: WORKSPACE_GIT_USER_EMAIL
    value: {{ . | quote }}
  {{- end }}
  {{- range $key, $value := $ws.env }}
  - name: {{ $key }}
    value: {{ $value | quote }}
  {{- end }}
  {{- if $ws.secrets.bws }}
  {{- range list "BWS_ACCESS_TOKEN" "BWS_PROJECT_ID" }}
  - name: {{ . }}
    valueFrom:
      secretKeyRef:
        name: {{ $ws.name }}-bws
        key: {{ . }}
  {{- end }}
  {{- end }}
{{- if $ws.secrets.env }}
envFrom:
  - secretRef:
      name: {{ $ws.name }}-env
{{- end }}
{{- end -}}

{{/* volumeMounts of a container: dict ws (the workspace) and main (true for the sshd container). Only the main
container mounts the signing key file, which its startup script loads into the ssh-agent; daemons sign through the
agent's socket on the signing volume. */}}
{{- define "workspace.volumeMounts" -}}
{{- $ws := .ws -}}
volumeMounts:
  - name: home
    mountPath: /home/vscode
  - name: src
    mountPath: /workspaces
  - name: cache
    mountPath: /cache
  - name: tmp
    mountPath: /tmp
  - name: signing
    mountPath: /run/signing
  - name: config
    mountPath: /etc/workspace
    readOnly: true
  {{- if $ws.talosAccess }}
  # A directory mount, not subPath, so the renewed credential reaches the pod.
  - name: talos
    mountPath: /var/run/secrets/talos.dev
    readOnly: true
  {{- end }}
  {{- if and .main $ws.secrets.signing }}
  - name: signing-src
    mountPath: /run/signing-src
    readOnly: true
  {{- end }}
{{- end -}}
