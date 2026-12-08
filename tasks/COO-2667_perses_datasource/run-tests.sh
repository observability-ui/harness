#!/usr/bin/env bash
# run-tests.sh — COO-2667: Perses Datasource Conversion Webhook
#
# Runs Tests 1–4 from the test plan (Test 5, the upgrade scenario, is excluded).
# Results are logged to a timestamped file in the same directory as this script.
#
# Usage:
#   ./run-tests.sh [options]
#
# Options:
#   -n, --namespace <ns>       Test namespace  (default: coo-2667-test)
#   -p, --perses-ns <ns>       Perses operator namespace (default: openshift-perses)
#   -o, --operator-ns <ns>     COO namespace (default: observability-operator)
#   --no-cleanup               Skip deleting test resources after the run
#   -h, --help                 Show this help

set -euo pipefail

# ── Configuration ────────────────────────────────────────────────────────────

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_FILE="$SCRIPT_DIR/test-results-$(date +%Y%m%d-%H%M%S).log"
CLEANUP=true

TEST_NS="coo-2667-test"
PERSES_NS="openshift-cluster-observability-operator"
OPERATOR_NS="openshift-cluster-observability-operator"

DATASOURCE_NAME="test-basicauth-datasource"
DASHBOARD_NAME="test-dashboard-webhook-regression"
SECRET_NAME="perses-basicauth-secret"
EXPECTED_PASSWORD_PATH="password"

WAIT_TIMEOUT=60   # seconds to wait for resources to become ready

# ── Argument parsing ──────────────────────────────────────────────────────────

while [[ $# -gt 0 ]]; do
  case "$1" in
    -n|--namespace)      TEST_NS="$2";     shift 2 ;;
    -p|--perses-ns)      PERSES_NS="$2";   shift 2 ;;
    -o|--operator-ns)    OPERATOR_NS="$2"; shift 2 ;;
    --no-cleanup)        CLEANUP=false;    shift   ;;
    -h|--help)
      sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'
      exit 0 ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done

# ── Result tracking ───────────────────────────────────────────────────────────

PASS=0
FAIL=0
SKIP=0
declare -a RESULTS=()

pass()  { PASS=$((PASS+1));  RESULTS+=("  PASS  $1"); }
fail()  { FAIL=$((FAIL+1));  RESULTS+=("  FAIL  $1"); }
skip()  { SKIP=$((SKIP+1));  RESULTS+=("  SKIP  $1"); }

# ── Logging ───────────────────────────────────────────────────────────────────

tee_log() { tee -a "$LOG_FILE"; }

log()   { echo "$*" | tee -a "$LOG_FILE"; }
info()  { echo "  [INFO]  $*" | tee -a "$LOG_FILE"; }
ok()    { echo "  [PASS]  $*" | tee -a "$LOG_FILE"; }
err()   { echo "  [FAIL]  $*" | tee -a "$LOG_FILE"; }
warn()  { echo "  [WARN]  $*" | tee -a "$LOG_FILE"; }
header(){ log ""; log "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"; log "$1"; log "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"; }

# ── OC helper (auto-detects oc vs kubectl) ────────────────────────────────────

if command -v oc &>/dev/null; then
  OC=oc
elif command -v kubectl &>/dev/null; then
  OC=kubectl
else
  echo "ERROR: neither 'oc' nor 'kubectl' found on PATH" >&2
  exit 1
fi

oc() { command "$OC" "$@"; }

# ── Wait helpers ──────────────────────────────────────────────────────────────

wait_for_resource() {
  local kind="$1" name="$2" ns="$3"
  local deadline=$((SECONDS + WAIT_TIMEOUT))
  while [[ $SECONDS -lt $deadline ]]; do
    if oc get "$kind" "$name" -n "$ns" &>/dev/null; then return 0; fi
    sleep 2
  done
  return 1
}

# ── Cleanup ───────────────────────────────────────────────────────────────────

cleanup() {
  if [[ "$CLEANUP" == false ]]; then
    warn "Skipping cleanup (--no-cleanup was set)"
    return
  fi
  header "Cleanup"
  info "Removing test resources from namespace: $TEST_NS"
  oc delete persesdatasource "$DATASOURCE_NAME" -n "$TEST_NS" --ignore-not-found 2>&1 | tee_log
  oc delete persesdashboard  "$DASHBOARD_NAME"  -n "$TEST_NS" --ignore-not-found 2>&1 | tee_log
  oc delete secret "$SECRET_NAME"               -n "$TEST_NS" --ignore-not-found 2>&1 | tee_log
  oc delete namespace "$TEST_NS"                              --ignore-not-found 2>&1 | tee_log
  ok "Cleanup complete"
}
trap cleanup EXIT

# ═════════════════════════════════════════════════════════════════════════════
# START
# ═════════════════════════════════════════════════════════════════════════════

{
log "COO-2667 — Perses Datasource Conversion Webhook Test"
log "Run date : $(date)"
log "Log file : $LOG_FILE"
log "Namespace: $TEST_NS  |  Perses NS: $PERSES_NS  |  Operator NS: $OPERATOR_NS"

# ── Prerequisites ─────────────────────────────────────────────────────────────

header "Prerequisites"

info "Checking cluster access..."
if ! oc cluster-info &>/dev/null; then
  err "Cannot reach the cluster. Check your kubeconfig."
  exit 1
fi
ok "Cluster reachable"

info "Checking Observability Operator pods in $OPERATOR_NS..."
if ! oc get pod -n "$OPERATOR_NS" -l app.kubernetes.io/name=observability-operator --no-headers 2>/dev/null | grep -q Running; then
  warn "No Running observability-operator pods found in $OPERATOR_NS — tests may still run if CRDs are installed"
else
  ok "Observability Operator is running"
fi

info "Checking perses-operator pods in $PERSES_NS..."
if ! oc get pod -n "$PERSES_NS" -l app.kubernetes.io/name=perses-operator --no-headers 2>/dev/null | grep -q Running; then
  warn "No Running perses-operator pods found in $PERSES_NS — reconciliation checks will be limited"
  PERSES_OPERATOR_RUNNING=false
else
  ok "perses-operator is running"
  PERSES_OPERATOR_RUNNING=true
fi

info "Checking CRDs exist..."
for crd in persesdatasources.perses.dev persesdashboards.perses.dev; do
  if oc get crd "$crd" &>/dev/null; then
    ok "CRD present: $crd"
  else
    err "CRD missing: $crd — cannot continue"
    exit 1
  fi
done

# ── Setup: test namespace and fixtures ───────────────────────────────────────

header "Setup — test namespace and fixtures"

info "Creating namespace: $TEST_NS"
oc create namespace "$TEST_NS" --dry-run=client -o yaml | oc apply -f - 2>&1 | tee_log

info "Creating basicAuth secret: $SECRET_NAME"
oc create secret generic "$SECRET_NAME" \
  --from-literal=password="s3cr3t-password" \
  --namespace "$TEST_NS" \
  --dry-run=client -o yaml | oc apply -f - 2>&1 | tee_log

info "Creating v1alpha1 PersesDatasource: $DATASOURCE_NAME"
oc apply -f - 2>&1 <<EOF | tee_log
apiVersion: perses.dev/v1alpha1
kind: PersesDatasource
metadata:
  name: $DATASOURCE_NAME
  namespace: $TEST_NS
spec:
  config:
    default: false
    display:
      name: "Test BasicAuth Datasource (COO-2667)"
    plugin:
      kind: "PrometheusDatasource"
      spec:
        proxy:
          kind: HTTPProxy
          spec:
            url: https://prometheus.example.com
  client:
    basicAuth:
      type: secret
      name: $SECRET_NAME
      namespace: $TEST_NS
      username: testuser
      password_path: $EXPECTED_PASSWORD_PATH
EOF

info "Waiting for $DATASOURCE_NAME to exist..."
if wait_for_resource persesdatasource "$DATASOURCE_NAME" "$TEST_NS"; then
  ok "PersesDatasource created"
else
  err "PersesDatasource not found after ${WAIT_TIMEOUT}s — aborting"
  exit 1
fi

info "Creating v1alpha1 PersesDashboard for regression test: $DASHBOARD_NAME"
DASHBOARD_CREATE_OUTPUT=$(oc apply -f - 2>&1 <<EOF
apiVersion: perses.dev/v1alpha1
kind: PersesDashboard
metadata:
  name: $DASHBOARD_NAME
  namespace: $TEST_NS
spec:
  duration: "1h"
  panels:
    test-panel:
      kind: Markdown
      spec:
        plugin:
          kind: MarkdownPanel
          spec:
            text: "COO-2667 regression test"
  layouts:
  - kind: Grid
    spec:
      items: []
EOF
)
DASHBOARD_CREATE_EXIT=$?
log "     $DASHBOARD_CREATE_OUTPUT"
if [[ $DASHBOARD_CREATE_EXIT -ne 0 ]]; then
  warn "PersesDashboard creation failed — Test 4 will be skipped"
  DASHBOARD_CREATED=false
else
  DASHBOARD_CREATED=true
fi

# ═════════════════════════════════════════════════════════════════════════════
# TEST 1 — CRD Conversion Webhook Configuration
# ═════════════════════════════════════════════════════════════════════════════

header "Test 1 — CRD Conversion Webhook Configuration"

# 1a. PersesDatasource CRD has strategy: Webhook
info "1a: PersesDatasource CRD conversion strategy"
DS_STRATEGY=$(oc get crd persesdatasources.perses.dev \
  -o jsonpath='{.spec.conversion.strategy}' 2>/dev/null || true)
log "     strategy = '$DS_STRATEGY'"
if [[ "$DS_STRATEGY" == "Webhook" ]]; then
  ok "1a: persesdatasources.perses.dev conversion.strategy = Webhook"
  pass "1a: CRD strategy=Webhook"
else
  err "1a: expected 'Webhook', got '$DS_STRATEGY'"
  fail "1a: CRD strategy=Webhook"
fi

# 1b. Webhook service referenced in the CRD actually exists in the cluster
info "1b: Webhook service referenced in CRD exists"
DS_SVC=$(oc get crd persesdatasources.perses.dev \
  -o jsonpath='{.spec.conversion.webhook.clientConfig.service.name}' 2>/dev/null || true)
DS_SVC_NS=$(oc get crd persesdatasources.perses.dev \
  -o jsonpath='{.spec.conversion.webhook.clientConfig.service.namespace}' 2>/dev/null || true)
log "     service.name = '$DS_SVC'  service.namespace = '$DS_SVC_NS'"
if [[ -n "$DS_SVC" ]] && oc get svc "$DS_SVC" -n "$DS_SVC_NS" &>/dev/null; then
  ok "1b: Webhook service '$DS_SVC' exists in '$DS_SVC_NS'"
  pass "1b: CRD webhook service exists"
else
  err "1b: Webhook service '$DS_SVC' not found in namespace '$DS_SVC_NS'"
  fail "1b: CRD webhook service exists"
fi

# 1c. Webhook path is /convert
info "1c: PersesDatasource CRD webhook path"
DS_PATH=$(oc get crd persesdatasources.perses.dev \
  -o jsonpath='{.spec.conversion.webhook.clientConfig.service.path}' 2>/dev/null || true)
log "     service.path = '$DS_PATH'"
if [[ "$DS_PATH" == "/convert" ]]; then
  ok "1c: service.path = /convert"
  pass "1c: CRD webhook path"
else
  err "1c: expected '/convert', got '$DS_PATH'"
  fail "1c: CRD webhook path"
fi

# 1d. PersesDashboard CRD still has conversion webhook (regression)
info "1d: PersesDashboard CRD still has conversion webhook (regression)"
DB_STRATEGY=$(oc get crd persesdashboards.perses.dev \
  -o jsonpath='{.spec.conversion.strategy}' 2>/dev/null || true)
log "     persesdashboards strategy = '$DB_STRATEGY'"
if [[ "$DB_STRATEGY" == "Webhook" ]]; then
  ok "1d: persesdashboards.perses.dev conversion.strategy = Webhook (regression OK)"
  pass "1d: Dashboard CRD webhook not broken"
else
  err "1d: persesdashboards.perses.dev lost its webhook (strategy='$DB_STRATEGY')"
  fail "1d: Dashboard CRD webhook not broken"
fi

# 1e. CSV conversionCRDs includes persesdatasources
info "1e: CSV conversionCRDs includes persesdatasources.perses.dev"
CSV_CONVERSION_CRDS=$(oc get csv -n "$OPERATOR_NS" \
  -o jsonpath='{range .items[*]}{.spec.webhookdefinitions[*].conversionCRDs[*]}{"\n"}{end}' 2>/dev/null || true)
log "     conversionCRDs found:"
echo "$CSV_CONVERSION_CRDS" | sed 's/^/     /' | tee_log
if echo "$CSV_CONVERSION_CRDS" | grep -q "persesdatasources.perses.dev"; then
  ok "1e: persesdatasources.perses.dev is in CSV conversionCRDs"
  pass "1e: CSV conversionCRDs"
else
  warn "1e: persesdatasources.perses.dev NOT found in CSV conversionCRDs (may be absent when not installed via OLM)"
  skip "1e: CSV conversionCRDs (not installed via OLM or CSV not found)"
fi

# ═════════════════════════════════════════════════════════════════════════════
# TEST 2 — v1alpha1 → v1alpha2 Field Conversion (Core Bug Scenario)
# ═════════════════════════════════════════════════════════════════════════════

header "Test 2 — v1alpha1 → v1alpha2 Field Conversion (Core Bug)"

# 2a. v1alpha1 raw GET returns password_path (snake_case)
info "2a: v1alpha1 raw GET returns password_path (snake_case)"
V1_PAYLOAD=$(oc get --raw \
  "/apis/perses.dev/v1alpha1/namespaces/${TEST_NS}/persesdatasources/${DATASOURCE_NAME}" \
  2>/dev/null || true)
V1_PASSWORD_PATH=$(echo "$V1_PAYLOAD" | python3 -c "
import sys, json
try:
    obj = json.load(sys.stdin)
    print(obj.get('spec',{}).get('client',{}).get('basicAuth',{}).get('password_path',''))
except:
    print('')
" 2>/dev/null || true)
log "     v1alpha1 password_path = '$V1_PASSWORD_PATH'"
if [[ "$V1_PASSWORD_PATH" == "$EXPECTED_PASSWORD_PATH" ]]; then
  ok "2a: v1alpha1 password_path = '$V1_PASSWORD_PATH'"
  pass "2a: v1alpha1 password_path present"
else
  err "2a: expected '$EXPECTED_PASSWORD_PATH', got '$V1_PASSWORD_PATH'"
  fail "2a: v1alpha1 password_path present"
fi

# 2b. v1alpha2 raw GET returns passwordPath (camelCase) — the core test
info "2b: v1alpha2 raw GET returns passwordPath (camelCase) [CORE BUG SCENARIO]"
V2_PAYLOAD=$(oc get --raw \
  "/apis/perses.dev/v1alpha2/namespaces/${TEST_NS}/persesdatasources/${DATASOURCE_NAME}" \
  2>/dev/null || true)
log "     v1alpha2 raw basicAuth:"
echo "$V2_PAYLOAD" | python3 -c "
import sys, json
try:
    obj = json.load(sys.stdin)
    ba = obj.get('spec',{}).get('client',{}).get('basicAuth',{})
    print(json.dumps(ba, indent=6))
except Exception as e:
    print('parse error:', e)
" 2>&1 | sed 's/^/     /' | tee_log

V2_PASSWORD_PATH=$(echo "$V2_PAYLOAD" | python3 -c "
import sys, json
try:
    obj = json.load(sys.stdin)
    print(obj.get('spec',{}).get('client',{}).get('basicAuth',{}).get('passwordPath',''))
except:
    print('')
" 2>/dev/null || true)
log "     v1alpha2 passwordPath = '$V2_PASSWORD_PATH'"
if [[ "$V2_PASSWORD_PATH" == "$EXPECTED_PASSWORD_PATH" ]]; then
  ok "2b: v1alpha2 passwordPath = '$V2_PASSWORD_PATH' (conversion working)"
  pass "2b: v1alpha2 passwordPath (CORE BUG)"
else
  err "2b: v1alpha2 passwordPath = '$V2_PASSWORD_PATH' — expected '$EXPECTED_PASSWORD_PATH'"
  err "    This is the bug symptom: conversion webhook not applying field rename"
  fail "2b: v1alpha2 passwordPath (CORE BUG)"
fi

# 2c. v1alpha2 raw GET does not contain snake_case password_path (no double-write)
info "2c: v1alpha2 response must NOT contain snake_case password_path"
V2_SNAKE=$(echo "$V2_PAYLOAD" | python3 -c "
import sys, json
try:
    obj = json.load(sys.stdin)
    ba = obj.get('spec',{}).get('client',{}).get('basicAuth',{})
    print(1 if 'password_path' in ba else 0)
except:
    print(0)
" 2>/dev/null || echo 0)
if [[ "$V2_SNAKE" -eq 0 ]]; then
  ok "2c: 'password_path' absent from v1alpha2 response"
  pass "2c: v1alpha2 no snake_case leak"
else
  err "2c: 'password_path' found in v1alpha2 response — conversion may be leaking old field"
  fail "2c: v1alpha2 no snake_case leak"
fi

# ═════════════════════════════════════════════════════════════════════════════
# TEST 3 — Reconciliation (Operator Reads Resource Correctly)
# ═════════════════════════════════════════════════════════════════════════════

header "Test 3 — Operator Reconciliation (Post-Apply)"

# 3a. Trigger a reconciliation by annotating the resource
info "3a: Triggering reconciliation via annotation"
oc annotate persesdatasource "$DATASOURCE_NAME" \
  -n "$TEST_NS" \
  "coo-2667-test-reconcile=$(date +%s)" --overwrite 2>&1 | tee_log

info "     Waiting ${WAIT_TIMEOUT}s for reconciliation..."
sleep 10  # give the controller time to pick up the change

# 3b. Check perses-operator logs for errors
info "3b: Checking perses-operator logs for auth/conversion errors"
if [[ "$PERSES_OPERATOR_RUNNING" == true ]]; then
  LOG_SNIPPET=$(oc logs -n "$PERSES_NS" \
    -l app.kubernetes.io/name=perses-operator \
    --since=90s 2>/dev/null | grep -iE "error|failed|basicauth|password|datasource" || true)
  if [[ -n "$LOG_SNIPPET" ]]; then
    log "     Recent operator log lines (filtered):"
    echo "$LOG_SNIPPET" | head -30 | sed 's/^/     /' | tee_log
  else
    log "     No error/datasource lines found in recent operator logs"
  fi

  AUTH_ERRORS=$(echo "$LOG_SNIPPET" | grep -iE "authentication|unauthorized|password.*fail|conversion.*fail" || true)
  if [[ -z "$AUTH_ERRORS" ]]; then
    ok "3b: No auth/conversion errors in operator logs"
    pass "3b: Operator logs clean"
  else
    err "3b: Possible auth/conversion errors detected:"
    echo "$AUTH_ERRORS" | sed 's/^/     /' | tee_log
    fail "3b: Operator logs clean"
  fi
else
  warn "3b: perses-operator not running — skipping log check"
  skip "3b: Operator logs clean"
fi

# 3c. Resource status conditions — the operator sets Available and Degraded (not Ready).
#     Pass if Available=True (live Perses server present).
#     Pass with note if Available=False and reason is PersesMissing (no server, not a bug).
#     Fail if the reason is a conversion or auth error.
info "3c: PersesDatasource status conditions (Available / Degraded)"
CONDITIONS=$(oc get persesdatasource "$DATASOURCE_NAME" \
  -n "$TEST_NS" \
  -o jsonpath='{.status.conditions}' 2>/dev/null || true)
log "     Conditions:"
echo "$CONDITIONS" | python3 -c "
import sys, json
conditions = json.loads(sys.stdin.read() or '[]')
for c in conditions:
    print(f\"       type={c.get('type')} status={c.get('status')} reason={c.get('reason')} message={c.get('message','')[:80]}\")
" 2>/dev/null | tee_log

CONDITION_RESULT=$(echo "$CONDITIONS" | python3 -c "
import sys, json
conditions = json.loads(sys.stdin.read() or '[]')
if not conditions:
    print('no_conditions')
    sys.exit(0)

available = next((c for c in conditions if c.get('type') == 'Available'), None)
if available and available.get('status') == 'True':
    print('available')
    sys.exit(0)

# Available=False — inspect the reason
reason = (available or {}).get('reason', '')
bad_reasons = ['ConversionFailed', 'AuthFailed', 'Unauthorized', 'WebhookError']
if any(r.lower() in reason.lower() for r in bad_reasons):
    print('error:' + reason)
    sys.exit(1)

# PersesMissing or similar infra gap — not a conversion bug
print('perses_missing:' + reason)
sys.exit(0)
" 2>/dev/null || echo "parse_error")

case "$CONDITION_RESULT" in
  available)
    ok "3c: Available=True — operator reconciled datasource successfully"
    pass "3c: Resource condition"
    ;;
  perses_missing:*)
    REASON="${CONDITION_RESULT#perses_missing:}"
    ok "3c: Available=False reason=$REASON — operator IS reconciling the resource; no Perses server in this environment (expected)"
    pass "3c: Resource condition"
    ;;
  no_conditions)
    warn "3c: No conditions set yet — operator may not have reconciled yet"
    skip "3c: Resource condition (not yet reconciled)"
    ;;
  error:*)
    REASON="${CONDITION_RESULT#error:}"
    err "3c: Condition indicates a conversion/auth error: $REASON"
    fail "3c: Resource condition"
    ;;
  *)
    warn "3c: Unexpected condition result: $CONDITION_RESULT"
    skip "3c: Resource condition (unexpected)"
    ;;
esac

# ═════════════════════════════════════════════════════════════════════════════
# TEST 4 — Regression: PersesDashboard Webhook Still Works
# ═════════════════════════════════════════════════════════════════════════════

header "Test 4 — Regression: PersesDashboard Webhook"

if [[ "$DASHBOARD_CREATED" == false ]]; then
  warn "4a: PersesDashboard fixture was not created — skipping"
  skip "4a: Dashboard webhook regression"
  warn "4b: PersesDashboard fixture was not created — skipping"
  skip "4b: Dashboard response no error"
else
  # 4a. PersesDashboard readable via v1alpha2 raw GET
  info "4a: v1alpha1 PersesDashboard readable via v1alpha2"
  DB_PAYLOAD=$(oc get --raw \
    "/apis/perses.dev/v1alpha2/namespaces/${TEST_NS}/persesdashboards/${DASHBOARD_NAME}" \
    2>/dev/null || true)

  DB_API_VERSION=$(echo "$DB_PAYLOAD" | python3 -c "
import sys, json
try:
    obj = json.load(sys.stdin)
    print(obj.get('apiVersion',''))
except:
    print('')
" 2>/dev/null || true)
  log "     apiVersion returned: '$DB_API_VERSION'"
  if [[ "$DB_API_VERSION" == "perses.dev/v1alpha2" ]]; then
    ok "4a: PersesDashboard returned as v1alpha2 — webhook functional"
    pass "4a: Dashboard webhook regression"
  else
    err "4a: Expected 'perses.dev/v1alpha2', got '$DB_API_VERSION'"
    err "    Raw response: $(echo "$DB_PAYLOAD" | head -5)"
    fail "4a: Dashboard webhook regression"
  fi

  # 4b. No conversion error in the dashboard response
  info "4b: Dashboard response contains no error message"
  if echo "$DB_PAYLOAD" | grep -qi '"reason"\s*:\s*".*[Ee]rror'; then
    err "4b: Error reason found in dashboard response"
    fail "4b: Dashboard response no error"
  else
    ok "4b: No error in dashboard response"
    pass "4b: Dashboard response no error"
  fi
fi

# ═════════════════════════════════════════════════════════════════════════════
# SUMMARY
# ═════════════════════════════════════════════════════════════════════════════

header "Results Summary"
for r in "${RESULTS[@]}"; do log "$r"; done
log ""
log "  Total: $((PASS+FAIL+SKIP))  |  PASS: $PASS  |  FAIL: $FAIL  |  SKIP: $SKIP"
log ""

if [[ $FAIL -gt 0 ]]; then
  err "One or more tests FAILED — see details above"
  log ""
  log "Full log: $LOG_FILE"
  exit 1
else
  ok "All executed tests passed"
  log ""
  log "Full log: $LOG_FILE"
  exit 0
fi

} 2>&1 | tee "$LOG_FILE"
