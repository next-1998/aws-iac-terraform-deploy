{{/* 공통: 적용 동작, 대상 리소스(Pod와 Pod를 만드는 리소스), 제외 namespace, 컨테이너 목록 */}}
{{- define "iac-policies.common" -}}
validationActions: {{ toJson .Values.validationActions }}
failurePolicy: {{ .Values.failurePolicy }}
evaluation:
  background:
    enabled: true
matchConstraints:
  {{- with .Values.excludeNamespaces }}
  namespaceSelector:
    matchExpressions:
      - key: kubernetes.io/metadata.name
        operator: NotIn
        values: {{ toJson . }}
  {{- end }}
  resourceRules:
    - apiGroups: [""]
      apiVersions: [v1]
      operations: [CREATE, UPDATE]
      resources: [pods]
    - apiGroups: [apps]
      apiVersions: [v1]
      operations: [CREATE, UPDATE]
      resources: [deployments, statefulsets, daemonsets, replicasets]
    - apiGroups: [batch]
      apiVersions: [v1]
      operations: [CREATE, UPDATE]
      resources: [jobs, cronjobs]
variables:
  - name: podSpec
    expression: >-
      object.kind == 'CronJob' ? object.spec.jobTemplate.spec.template.spec :
      (has(object.spec.template) ? object.spec.template.spec : object.spec)
  - name: allContainers
    expression: >-
      variables.podSpec.containers + variables.podSpec.?initContainers.orValue([]) +
      variables.podSpec.?ephemeralContainers.orValue([])
{{- end -}}
