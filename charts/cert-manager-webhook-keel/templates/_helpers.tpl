{{- define "cert-manager-webhook-keel.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "cert-manager-webhook-keel.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 40 | trimSuffix "-" -}}
{{- else -}}
{{- $name := include "cert-manager-webhook-keel.name" . -}}
{{- if contains $name .Release.Name -}}
{{- .Release.Name | trunc 40 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 40 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "cert-manager-webhook-keel.selectorLabels" -}}
app.kubernetes.io/name: {{ include "cert-manager-webhook-keel.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "cert-manager-webhook-keel.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" }}
app.kubernetes.io/version: {{ default .Chart.AppVersion .Values.image.tag | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{ include "cert-manager-webhook-keel.selectorLabels" . }}
{{- end -}}

{{- define "cert-manager-webhook-keel.image" -}}
{{- printf "%s:%s" .Values.image.repository (default .Chart.AppVersion .Values.image.tag) -}}
{{- end -}}

{{- define "cert-manager-webhook-keel.groupName" -}}
{{- required "groupName must name the API group the webhook serves" .Values.groupName -}}
{{- end -}}

{{- define "cert-manager-webhook-keel.selfSignedIssuer" -}}
{{- printf "%s-selfsign" (include "cert-manager-webhook-keel.fullname" .) -}}
{{- end -}}

{{- define "cert-manager-webhook-keel.caIssuer" -}}
{{- printf "%s-ca" (include "cert-manager-webhook-keel.fullname" .) -}}
{{- end -}}

{{- define "cert-manager-webhook-keel.caCertificate" -}}
{{- printf "%s-ca" (include "cert-manager-webhook-keel.fullname" .) -}}
{{- end -}}

{{- define "cert-manager-webhook-keel.servingCertificate" -}}
{{- printf "%s-tls" (include "cert-manager-webhook-keel.fullname" .) -}}
{{- end -}}
