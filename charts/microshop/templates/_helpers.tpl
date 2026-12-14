{{/*
Expand the name of the chart.
*/}}
{{- define "microshop.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
*/}}
{{- define "microshop.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "microshop.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels applied to all resources.
*/}}
{{- define "microshop.labels" -}}
helm.sh/chart: {{ include "microshop.chart" . }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: {{ include "microshop.name" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
{{- end }}

{{/*
Component-specific selector labels.
Expects dict: (dict "root" . "component" "<component-name>")
*/}}
{{- define "microshop.selectorLabels" -}}
app.kubernetes.io/name: {{ include "microshop.name" .root }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
app.kubernetes.io/component: {{ .component }}
{{- end }}

{{/*
Component-specific full labels (common + selector).
Expects dict: (dict "root" . "component" "<component-name>")
*/}}
{{- define "microshop.componentLabels" -}}
{{ include "microshop.labels" .root }}
{{ include "microshop.selectorLabels" . }}
{{- end }}

{{/*
Name of the ServiceAccount to use.
*/}}
{{- define "microshop.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "microshop.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
Name of the Secret containing credentials and tokens.
*/}}
{{- define "microshop.secretName" -}}
{{- if .Values.secrets.existingSecret }}
{{- .Values.secrets.existingSecret }}
{{- else }}
{{- printf "%s-secrets" (include "microshop.fullname" .) }}
{{- end }}
{{- end }}

{{/*
Name of the ConfigMap containing non-sensitive configuration.
*/}}
{{- define "microshop.configMapName" -}}
{{- printf "%s-config" (include "microshop.fullname" .) }}
{{- end }}

{{/*
Resolve a container image reference with optional global.imageRegistry and default tag.
Expects dict: (dict "root" . "repository" "..." "tag" "...")
*/}}
{{- define "microshop.image" -}}
{{- $tag := default .root.Values.image.tag .tag -}}
{{- if .root.Values.global.imageRegistry -}}
{{- printf "%s/%s:%s" (trimSuffix "/" .root.Values.global.imageRegistry) .repository $tag -}}
{{- else -}}
{{- printf "%s:%s" .repository $tag -}}
{{- end -}}
{{- end }}
