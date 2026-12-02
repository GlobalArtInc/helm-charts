{{- define "hail.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "hail.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 53 | trimSuffix "-" -}}
{{- else -}}
{{- $name := include "hail.name" . -}}
{{- if contains $name .Release.Name -}}
{{- .Release.Name | trunc 53 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 53 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "hail.baseLabels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version }}
app.kubernetes.io/version: {{ default .Chart.AppVersion .Values.image.tag | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{- define "hail.instanceSelectorLabels" -}}
app.kubernetes.io/name: {{ include "hail.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "hail.selectorLabels" -}}
{{ include "hail.instanceSelectorLabels" . }}
app.kubernetes.io/component: server
{{- end -}}

{{- define "hail.labels" -}}
{{ include "hail.baseLabels" . }}
{{ include "hail.selectorLabels" . }}
{{- end -}}

{{- define "hail.metrics.labels" -}}
{{ include "hail.baseLabels" . }}
{{ include "hail.instanceSelectorLabels" . }}
app.kubernetes.io/component: metrics
{{- end -}}

{{- define "hail.image" -}}
{{- $tag := default .Chart.AppVersion .Values.image.tag -}}
{{- if .Values.image.digest -}}
{{- printf "%s:%s@%s" .Values.image.repository $tag .Values.image.digest -}}
{{- else -}}
{{- printf "%s:%s" .Values.image.repository $tag -}}
{{- end -}}
{{- end -}}

{{- define "hail.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}
{{- default (include "hail.fullname" .) .Values.serviceAccount.name -}}
{{- else -}}
{{- default "default" .Values.serviceAccount.name -}}
{{- end -}}
{{- end -}}

{{- define "hail.route.tlsSecretName" -}}
{{- if .Values.route.tls.certificate.enabled -}}
{{- default (printf "tls-%s" (include "hail.fullname" .)) .Values.route.tls.secretName -}}
{{- else -}}
{{- .Values.route.tls.secretName -}}
{{- end -}}
{{- end -}}

{{- define "hail.route.parentRef" -}}
{{- if .ctx.Values.route.listenerSet.enabled -}}
- group: gateway.networking.k8s.io
  kind: ListenerSet
  name: {{ include "hail.fullname" .ctx }}-listeners
  sectionName: {{ .listener }}
{{- else -}}
- group: gateway.networking.k8s.io
  kind: Gateway
  name: {{ .ctx.Values.route.gateway.name }}
  namespace: {{ .ctx.Values.route.gateway.namespace }}
  {{- with .sectionName }}
  sectionName: {{ . }}
  {{- end }}
{{- end -}}
{{- end -}}

{{- define "hail.terminationGracePeriodSeconds" -}}
{{- if kindIs "invalid" .Values.terminationGracePeriodSeconds -}}
{{- add (int .Values.shutdown.drainSecs) (int .Values.shutdown.timeoutSecs) (int .Values.shutdown.marginSecs) -}}
{{- else -}}
{{- int .Values.terminationGracePeriodSeconds -}}
{{- end -}}
{{- end -}}

{{- define "hail.databaseUrlDir" -}}
/etc/hail/database
{{- end -}}

{{- define "hail.managedEnv" -}}
HAIL_SERVER_LISTEN HAIL_SERVER_METRICS_LISTEN HAIL_SERVER_SHUTDOWN_TIMEOUT_SECS HAIL_SERVER_DRAIN_SECS HAIL_DATABASE_URL HAIL_DATABASE_URL_FILE HAIL_DATABASE_MAX_CONNECTIONS HAIL_LOG_LEVEL HAIL_LOG_FORMAT
{{- end -}}

{{- define "hail.env" -}}
- name: HAIL_SERVER_LISTEN
  value: "0.0.0.0:8080"
- name: HAIL_SERVER_METRICS_LISTEN
  value: "0.0.0.0:9090"
- name: HAIL_SERVER_DRAIN_SECS
  value: {{ int .Values.shutdown.drainSecs | quote }}
- name: HAIL_SERVER_SHUTDOWN_TIMEOUT_SECS
  value: {{ int .Values.shutdown.timeoutSecs | quote }}
- name: HAIL_DATABASE_URL_FILE
  value: {{ printf "%s/url" (include "hail.databaseUrlDir" .) | quote }}
- name: HAIL_DATABASE_MAX_CONNECTIONS
  value: {{ int .Values.database.maxConnections | quote }}
- name: HAIL_LOG_LEVEL
  value: {{ .Values.log.level | quote }}
- name: HAIL_LOG_FORMAT
  value: {{ .Values.log.format | quote }}
{{- with .Values.extraEnv }}
{{ toYaml . }}
{{- end }}
{{- end -}}
