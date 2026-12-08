#!/bin/bash
# Creates NS_COUNT namespaces (default 200) each with a log-generator Deployment.
# Namespaces are named <NS_PREFIX>-NNN (zero-padded, e.g. log-sim-001).
#
# Env (optional):
#   KUBECONFIG_PATH
#   NS_COUNT    — number of namespaces to create (default 200)
#   NS_PREFIX   — namespace name prefix (default log-sim)
#   ROLLOUT_TIMEOUT — seconds to wait for each rollout check (default 60)
#   WAIT_ROLLOUTS   — set to "true" to wait for every Deployment to roll out (slow for 200; default false)

set -euo pipefail

if [[ -n "${KUBECONFIG_PATH:-}" ]]; then
  OC_KC=(oc --kubeconfig "${KUBECONFIG_PATH}")
else
  OC_KC=(oc)
fi

NS_COUNT="${NS_COUNT:-200}"
NS_PREFIX="${NS_PREFIX:-log-sim}"
ROLLOUT_TIMEOUT="${ROLLOUT_TIMEOUT:-60}"
WAIT_ROLLOUTS="${WAIT_ROLLOUTS:-false}"

echo "Creating ${NS_COUNT} namespaces with prefix '${NS_PREFIX}' and a log-generator Deployment in each."

for i in $(seq 1 "${NS_COUNT}"); do
  ns=$(printf '%s-%03d' "${NS_PREFIX}" "${i}")

  "${OC_KC[@]}" apply -f - <<EOF
apiVersion: v1
kind: Namespace
metadata:
  name: ${ns}
  labels:
    app.kubernetes.io/name: log-generator
    app.kubernetes.io/part-of: log-sim
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: log-generator
  namespace: ${ns}
  labels:
    app.kubernetes.io/name: log-generator
    app.kubernetes.io/part-of: log-sim
spec:
  replicas: 1
  selector:
    matchLabels:
      app.kubernetes.io/name: log-generator
      app.kubernetes.io/part-of: log-sim
  template:
    metadata:
      labels:
        app.kubernetes.io/name: log-generator
        app.kubernetes.io/part-of: log-sim
    spec:
      containers:
        - name: log-generator
          image: registry.access.redhat.com/ubi9/ubi-minimal
          imagePullPolicy: IfNotPresent
          resources:
            requests:
              cpu: 5m
              memory: 16Mi
            limits:
              cpu: 20m
              memory: 32Mi
          securityContext:
            allowPrivilegeEscalation: false
            runAsNonRoot: true
            seccompProfile:
              type: RuntimeDefault
            capabilities:
              drop: [ALL]
          command:
            - /bin/sh
            - -c
            - |
              LEVELS="critical error warning info debug"
              pick_level() {
                set -- \$LEVELS
                shift \$((RANDOM % 5))
                echo "\$1"
              }
              burst=0
              while true; do
                burst=\$((burst + 1))
                seq=1
                while [ \$seq -le 20 ]; do
                  level=\$(pick_level)
                  roll=\$((RANDOM % 10))
                  if [ \$roll -lt 7 ]; then
                    printf 'namespace=${ns} level=%s burst=%04d seq=%03d msg=log-generator-line\n' "\$level" "\$burst" "\$seq"
                  elif [ \$roll -lt 9 ]; then
                    printf 'namespace=${ns} level=%s burst=%04d seq=%03d msg=exception-thrown\n' "\$level" "\$burst" "\$seq"
                    printf 'java.lang.NullPointerException: value was null\n'
                    printf '  at com.example.service.OrderProcessor.validate(OrderProcessor.java:142)\n'
                    printf '  at com.example.service.OrderProcessor.process(OrderProcessor.java:87)\n'
                  else
                    printf 'namespace=${ns} level=%s burst=%04d seq=%03d msg=audit-event user=svc@example.com source_ip=10.0.%d.%d status=success\n' \
                      "\$level" "\$burst" "\$seq" "\$((RANDOM % 256))" "\$((RANDOM % 256))"
                  fi
                  seq=\$((seq + 1))
                done
                sleep 3
              done
EOF

  echo "  Applied: ${ns}"
done

echo ""
echo "All ${NS_COUNT} namespaces and log-generator Deployments applied."

if [[ "${WAIT_ROLLOUTS}" == "true" ]]; then
  echo "Waiting for rollouts (WAIT_ROLLOUTS=true)..."
  for i in $(seq 1 "${NS_COUNT}"); do
    ns=$(printf '%s-%03d' "${NS_PREFIX}" "${i}")
    "${OC_KC[@]}" rollout status deployment/log-generator -n "${ns}" --timeout="${ROLLOUT_TIMEOUT}s" \
      || echo "Warning: rollout not complete for ${ns} (continuing)"
  done
  echo "Rollout wait done."
fi

echo "Done."
