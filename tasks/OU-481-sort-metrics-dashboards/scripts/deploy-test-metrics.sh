#!/usr/bin/env bash
# Deploys a small metrics server to your OpenShift cluster with numeric labels
# that make the natural-sort bug (and fix) clearly visible.
#
# Creates in namespace "sort-test":
#   - A Python HTTP server pod serving /metrics with three test metrics
#   - A Service pointing to it
#   - A ServiceMonitor so Prometheus scrapes it every 15 seconds
#
# Requires: oc (logged in), cluster-admin or at least namespace-admin rights

set -euo pipefail

NAMESPACE="sort-test"
APP_NAME="sort-test-metrics-server"
MAX_WAIT=120   # seconds to wait for the metric to appear in Prometheus

# ── Helpers ────────────────────────────────────────────────────────────────────

info()  { echo "  →  $*"; }
ok()    { echo "  ✓  $*"; }
fail()  { echo "  ✗  $*" >&2; exit 1; }
warn()  { echo "  ⚠  $*"; }

# ── Preflight ──────────────────────────────────────────────────────────────────

echo ""
echo "=== Deploy test metrics for PR #1462 sort testing ==="
echo ""

command -v oc &>/dev/null || fail "'oc' CLI not found. Install it and try again."
oc whoami &>/dev/null 2>&1 || fail "Not logged in. Run: oc login <cluster-url>"

CLUSTER=$(oc whoami --show-server)
USER=$(oc whoami)
info "Cluster : $CLUSTER"
info "User    : $USER"
echo ""

# ── Enable user workload monitoring ───────────────────────────────────────────
# ServiceMonitors in user namespaces are only picked up by Prometheus when
# "enableUserWorkload: true" is set in the cluster monitoring configuration.

echo "[ Step 1/5 ] Checking user workload monitoring..."

UWM_ENABLED=$(oc get configmap cluster-monitoring-config \
  -n openshift-monitoring \
  -o jsonpath='{.data.config\.yaml}' 2>/dev/null \
  | grep -c 'enableUserWorkload.*true' || true)

if [ "$UWM_ENABLED" -gt 0 ]; then
  ok "User workload monitoring is already enabled."
else
  warn "User workload monitoring is not enabled. Attempting to enable it..."
  warn "This requires cluster-admin. If it fails, ask your admin to run:"
  warn "  oc patch configmap cluster-monitoring-config -n openshift-monitoring \\"
  warn "    --type=merge -p '{\"data\":{\"config.yaml\":\"enableUserWorkload: true\\n\"}}'"
  echo ""

  # Create or patch the configmap
  if oc get configmap cluster-monitoring-config -n openshift-monitoring &>/dev/null 2>&1; then
    # Configmap exists — patch it
    CURRENT=$(oc get configmap cluster-monitoring-config -n openshift-monitoring -o jsonpath='{.data.config\.yaml}' 2>/dev/null || echo "")
    if echo "$CURRENT" | grep -q 'enableUserWorkload'; then
      # Already has the key but set to false — replace it
      PATCHED=$(echo "$CURRENT" | sed 's/enableUserWorkload.*/enableUserWorkload: true/')
    else
      PATCHED="${CURRENT}"$'\nenableUserWorkload: true'
    fi
    oc patch configmap cluster-monitoring-config \
      -n openshift-monitoring \
      --type=merge \
      -p "{\"data\":{\"config.yaml\":$(echo "$PATCHED" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')}}" \
      2>/dev/null && ok "Patched cluster-monitoring-config." || fail "Could not patch configmap. See warning above."
  else
    # Configmap does not exist — create it
    oc apply -f - <<EOF 2>/dev/null && ok "Created cluster-monitoring-config." || fail "Could not create configmap. See warning above."
apiVersion: v1
kind: ConfigMap
metadata:
  name: cluster-monitoring-config
  namespace: openshift-monitoring
data:
  config.yaml: |
    enableUserWorkload: true
EOF
  fi

  info "Waiting 30 seconds for the user workload monitoring stack to start..."
  sleep 30
fi

# ── Create namespace ───────────────────────────────────────────────────────────

echo ""
echo "[ Step 2/5 ] Creating namespace '$NAMESPACE'..."

if oc get namespace "$NAMESPACE" &>/dev/null 2>&1; then
  ok "Namespace '$NAMESPACE' already exists."
else
  oc create namespace "$NAMESPACE"
  ok "Namespace '$NAMESPACE' created."
fi

# ── Deploy the metrics server ──────────────────────────────────────────────────

echo ""
echo "[ Step 3/5 ] Deploying metrics server..."

# Write metrics content to a temp file, then load into a ConfigMap.
# Keeping the content out of the YAML heredoc avoids quoting/escaping issues
# with Prometheus label syntax ({ } ").
METRICS_TMP=$(mktemp /tmp/sort-test-metrics.XXXXXX)
trap "rm -f '$METRICS_TMP'" EXIT

cat > "$METRICS_TMP" <<'METRICS'
# HELP sort_test_replica_count Gauge for testing natural sort of numeric replica labels
# TYPE sort_test_replica_count gauge
sort_test_replica_count{replica="1",app="nginx"} 1
sort_test_replica_count{replica="2",app="nginx"} 1
sort_test_replica_count{replica="3",app="nginx"} 1
sort_test_replica_count{replica="4",app="nginx"} 1
sort_test_replica_count{replica="10",app="nginx"} 1
sort_test_replica_count{replica="11",app="nginx"} 1
sort_test_replica_count{replica="20",app="nginx"} 1
sort_test_replica_count{replica="100",app="nginx"} 1
# HELP sort_test_port_up Gauge for testing natural sort of numeric port labels
# TYPE sort_test_port_up gauge
sort_test_port_up{port="80",protocol="http"} 1
sort_test_port_up{port="443",protocol="https"} 1
sort_test_port_up{port="8080",protocol="http-alt"} 1
sort_test_port_up{port="8443",protocol="https-alt"} 1
sort_test_port_up{port="9090",protocol="prometheus"} 1
sort_test_port_up{port="9091",protocol="pushgateway"} 1
sort_test_port_up{port="9100",protocol="node-exporter"} 1
sort_test_port_up{port="10250",protocol="kubelet"} 1
sort_test_port_up{port="10255",protocol="kubelet-ro"} 1
# HELP sort_test_version_info Gauge for testing natural sort of version strings
# TYPE sort_test_version_info gauge
sort_test_version_info{version="v1.0.0",component="api"} 1
sort_test_version_info{version="v1.9.0",component="api"} 1
sort_test_version_info{version="v1.10.0",component="api"} 1
sort_test_version_info{version="v1.11.0",component="api"} 1
sort_test_version_info{version="v2.0.0",component="api"} 1
sort_test_version_info{version="v10.0.0",component="api"} 1
sort_test_version_info{version="v20.0.0",component="api"} 1
# HELP sort_test_decimal_buckets Fake histogram buckets for testing decimal le label sort and +Inf placement
# TYPE sort_test_decimal_buckets gauge
sort_test_decimal_buckets{le="0.001"} 5
sort_test_decimal_buckets{le="0.01"} 20
sort_test_decimal_buckets{le="0.1"} 80
sort_test_decimal_buckets{le="1.0"} 95
sort_test_decimal_buckets{le="10.0"} 99
sort_test_decimal_buckets{le="30.0"} 100
sort_test_decimal_buckets{le="60.0"} 100
sort_test_decimal_buckets{le="120.0"} 100
sort_test_decimal_buckets{le="+Inf"} 100
# HELP sort_test_special_values Gauge exposing NaN, +Inf, and -Inf as metric values for sort testing
# TYPE sort_test_special_values gauge
sort_test_special_values{type="normal_low"} 0.5
sort_test_special_values{type="normal_mid"} 42
sort_test_special_values{type="normal_high"} 1000
sort_test_special_values{type="neg_infinity"} -Inf
sort_test_special_values{type="pos_infinity"} +Inf
sort_test_special_values{type="undefined"} NaN
# HELP sort_test_mixed_labels Gauge whose 'severity' label mixes numeric and non-numeric values
# TYPE sort_test_mixed_labels gauge
sort_test_mixed_labels{severity="1"} 1
sort_test_mixed_labels{severity="2"} 1
sort_test_mixed_labels{severity="10"} 1
sort_test_mixed_labels{severity="critical"} 1
sort_test_mixed_labels{severity="high"} 1
sort_test_mixed_labels{severity="low"} 1
# HELP sort_test_nan_value_column Constellation gauge where one M-word row (Mimosa) has a NaN value.
# Sorting by Value column puts Mimosa last in both asc and desc, despite M coming before O alphabetically.
# Expected asc:  Mizar(-Inf) → Mercury(0.42) → Orion(12.5) → Ophiuchus(+Inf) → Mimosa(NaN)
# Expected desc: Ophiuchus(+Inf) → Orion(12.5) → Mercury(0.42) → Mizar(-Inf) → Mimosa(NaN)
# TYPE sort_test_nan_value_column gauge
sort_test_nan_value_column{constellation="Mercury"} 0.42
sort_test_nan_value_column{constellation="Mimosa"} NaN
sort_test_nan_value_column{constellation="Mizar"} -Inf
sort_test_nan_value_column{constellation="Orion"} 12.5
sort_test_nan_value_column{constellation="Ophiuchus"} +Inf
# HELP sort_test_nan_label_column Gauge where the 'category' label contains numeric strings, the
# literal string "NaN", and constellation names starting with M (before NaN) and O (after NaN).
# Sorting by the 'category' label column:
#   asc:  0.5 → 1.5 → 10 → Mercury → Mimosa → NaN → Ophiuchus → Orion
#   desc: 10 → 1.5 → 0.5 → Orion → Ophiuchus → NaN → Mimosa → Mercury
# TYPE sort_test_nan_label_column gauge
sort_test_nan_label_column{category="Mercury"} 1
sort_test_nan_label_column{category="Mimosa"} 1
sort_test_nan_label_column{category="NaN"} 1
sort_test_nan_label_column{category="Ophiuchus"} 1
sort_test_nan_label_column{category="Orion"} 1
sort_test_nan_label_column{category="0.5"} 1
sort_test_nan_label_column{category="1.5"} 1
sort_test_nan_label_column{category="10"} 1
METRICS

# Create (or replace) the ConfigMap from the temp file
oc delete configmap sort-test-metrics-data -n "$NAMESPACE" &>/dev/null || true
oc create configmap sort-test-metrics-data \
  --from-file=metrics="$METRICS_TMP" \
  -n "$NAMESPACE"
ok "ConfigMap with metrics content created."

# The Python server reads the file once at startup; restart the pod so it
# picks up any ConfigMap changes when re-running this script.
oc rollout restart deployment/"$APP_NAME" -n "$NAMESPACE" &>/dev/null || true

# Deployment mounts the ConfigMap and runs a minimal Python HTTP server
# that serves /metrics-data/metrics at both / and /metrics.
oc apply -n "$NAMESPACE" -f - <<EOF
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: $APP_NAME
  labels:
    app: $APP_NAME
spec:
  replicas: 1
  selector:
    matchLabels:
      app: $APP_NAME
  template:
    metadata:
      labels:
        app: $APP_NAME
    spec:
      securityContext:
        seccompProfile:
          type: RuntimeDefault
      volumes:
        - name: metrics-data
          configMap:
            name: sort-test-metrics-data
      containers:
        - name: metrics-server
          image: python:3.11-slim
          securityContext:
            allowPrivilegeEscalation: false
            capabilities:
              drop: [ALL]
          ports:
            - name: metrics
              containerPort: 8080
              protocol: TCP
          volumeMounts:
            - name: metrics-data
              mountPath: /metrics-data
              readOnly: true
          command:
            - python3
            - -c
            - |
              import http.server, socketserver, pathlib
              DATA = pathlib.Path('/metrics-data/metrics').read_bytes()
              class H(http.server.BaseHTTPRequestHandler):
                def do_GET(self):
                  if self.path in ('/', '/metrics'):
                    self.send_response(200)
                    self.send_header('Content-Type', 'text/plain; charset=utf-8')
                    self.send_header('Content-Length', str(len(DATA)))
                    self.end_headers()
                    self.wfile.write(DATA)
                  else:
                    self.send_response(404); self.end_headers()
                def log_message(self, *a): pass
              print('listening :8080', flush=True)
              with socketserver.TCPServer(('', 8080), H) as s: s.serve_forever()
          readinessProbe:
            httpGet:
              path: /metrics
              port: 8080
            initialDelaySeconds: 5
            periodSeconds: 5
          livenessProbe:
            httpGet:
              path: /metrics
              port: 8080
            initialDelaySeconds: 10
            periodSeconds: 10
---
apiVersion: v1
kind: Service
metadata:
  name: $APP_NAME
  labels:
    app: $APP_NAME
spec:
  selector:
    app: $APP_NAME
  ports:
    - name: metrics
      port: 8080
      targetPort: 8080
      protocol: TCP
---
apiVersion: monitoring.coreos.com/v1
kind: ServiceMonitor
metadata:
  name: $APP_NAME
  labels:
    app: $APP_NAME
spec:
  selector:
    matchLabels:
      app: $APP_NAME
  endpoints:
    - port: metrics
      interval: 15s
      path: /metrics
EOF

ok "Deployment, Service, and ServiceMonitor created."

# ── Wait for pod to be ready ───────────────────────────────────────────────────

echo ""
echo "[ Step 4/5 ] Waiting for pod to be ready..."

DEADLINE=$((SECONDS + 90))
while [ $SECONDS -lt $DEADLINE ]; do
  READY=$(oc get deployment "$APP_NAME" -n "$NAMESPACE" \
    -o jsonpath='{.status.readyReplicas}' 2>/dev/null || echo "0")
  if [ "${READY:-0}" -ge 1 ]; then
    ok "Pod is ready."
    break
  fi
  printf "    waiting... (%ds elapsed)\r" "$SECONDS"
  sleep 5
done

if [ "${READY:-0}" -lt 1 ]; then
  warn "Pod did not become ready within 90 seconds."
  warn "Check logs: oc logs -n $NAMESPACE deployment/$APP_NAME"
  warn "If you see SCC errors, run as cluster-admin:"
  warn "  oc adm policy add-scc-to-user anyuid -z default -n $NAMESPACE"
  warn "Then re-run this script."
  exit 1
fi

# ── Wait for Prometheus to scrape ─────────────────────────────────────────────

echo ""
echo "[ Step 5/5 ] Waiting for Prometheus to scrape the metrics..."
echo "    (Prometheus scrapes every 15s. This may take up to ${MAX_WAIT}s.)"

# Try to reach the user workload Prometheus directly via port-forward
PROM_NS="openshift-user-workload-monitoring"
PROM_SVC="prometheus-user-workload"

# Port-forward Prometheus in background (port 9091 to avoid conflict)
oc port-forward -n "$PROM_NS" "svc/$PROM_SVC" 9091:9090 &>/dev/null &
PF_PID=$!
trap "kill $PF_PID 2>/dev/null; true" EXIT
sleep 3  # give port-forward time to establish

DEADLINE=$((SECONDS + MAX_WAIT))
FOUND=false
while [ $SECONDS -lt $DEADLINE ]; do
  COUNT=$(curl -s --max-time 3 \
    "http://localhost:9091/api/v1/query?query=sort_test_replica_count" \
    2>/dev/null \
    | python3 -c "import json,sys; d=json.load(sys.stdin); print(len(d.get('data',{}).get('result',[])))" \
    2>/dev/null || echo "0")
  if [ "${COUNT:-0}" -gt 0 ]; then
    FOUND=true
    break
  fi
  printf "    waiting for scrape... (%ds elapsed)\r" "$SECONDS"
  sleep 5
done

kill $PF_PID 2>/dev/null || true
trap - EXIT

if $FOUND; then
  ok "Metrics are live in Prometheus!"
else
  warn "Could not confirm metrics via port-forward (port-forward may have failed)."
  warn "The metrics are likely being scraped — wait 60 more seconds then check the UI."
fi

# ── Summary ───────────────────────────────────────────────────────────────────

echo ""
echo "============================================================"
echo "  Test metrics deployed to namespace: $NAMESPACE"
echo ""
echo "  Queries to use in Observe → Metrics:"
echo "    sort_test_replica_count      (sort by 'replica' column — integer labels)"
echo "    sort_test_port_up            (sort by 'port' column — multi-magnitude integers)"
echo "    sort_test_version_info       (sort by 'version' column — alphanumeric)"
echo "    sort_test_decimal_buckets    (sort by 'le' column — decimals + +Inf in label)"
echo "    sort_test_special_values     (sort by Value column — NaN, +Inf, -Inf as values)"
echo "    sort_test_mixed_labels       (sort by 'severity' — numeric and string values in same column)"
echo ""
echo "  NaN-specific scenarios:"
echo "    sort_test_nan_value_column   (sort by Value — Mimosa has NaN, stays last despite M < O alphabetically)"
echo "    sort_test_nan_label_column   (sort by 'category' — 'NaN' string sits between M and O words)"
echo ""
echo "  To remove all test resources when done:"
echo "    bash tasks/OU-481-sort-metrics-dashboards/scripts/undeploy-test-metrics.sh"
echo "============================================================"
echo ""
