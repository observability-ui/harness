# Test Plan: COO-2667 — Perses Datasource Conversion Webhook Fix

**Jira**: [COO-2667](https://redhat.atlassian.net/browse/COO-2667)  
**Fix version**: COO 1.6.0 RC  
**Priority**: Critical  
**Components**: operator, perses  

---

## Background

### The Bug

The file `deploy/perses/crds/patches/webhook_in_persesdatasource.yaml` contained the wrong
CRD name in its `metadata.name` field:

```yaml
# BEFORE (buggy)
metadata:
  name: persesdashboards.perses.dev   # ← wrong CRD — points at PersesDashboard
```

Because the patch targets the wrong CRD, the `PersesDatasource` CRD is installed **without**
a conversion webhook. This breaks v1alpha1 → v1alpha2 field conversion for the `password_path`
field, which is JSON-serialized differently between API versions:

| Version    | Go struct tag              | JSON key        |
|------------|----------------------------|-----------------|
| v1alpha1   | `json:"password_path"`     | `password_path` |
| v1alpha2   | `json:"passwordPath,omitempty"` | `passwordPath` |

Without the webhook, any client requesting the resource via v1alpha2 receives a payload where
`passwordPath` is **empty** (the field is simply not converted). The Perses operator controller
then fails to authenticate when connecting to the Perses server.

Additionally, the OLM bundle CSV (`observability-operator.clusterserviceversion.yaml`) was
missing `persesdatasources.perses.dev` in its `conversionCRDs` list, so OLM would not wire up
the conversion webhook for the datasource CRD even on fresh installs.

### The Fix (PRs merged)

| PR | Description | Branch |
|----|-------------|--------|
| [#1343](https://github.com/rhobs/observability-operator/pull/1343) | Patch CRD YAML and bundle manifests | main (closed, superseded) |
| [#1344](https://github.com/rhobs/observability-operator/pull/1344) | Fix operator code + dependency bump | main |
| [#1375](https://github.com/rhobs/observability-operator/pull/1375) | Cherry-pick of #1344 | release-coo-1.6 |

Three files were changed:

1. **`deploy/perses/crds/patches/webhook_in_persesdatasource.yaml`** — target CRD name corrected  
   to `persesdatasources.perses.dev`
2. **`bundle/manifests/perses.dev_persesdatasources.yaml`** — conversion webhook section added
3. **`bundle/manifests/observability-operator.clusterserviceversion.yaml`** — `persesdatasources.perses.dev`
   added to `conversionCRDs`; `generateName` updated accordingly

---

## Test Environment Prerequisites

- OpenShift cluster ≥ 4.14 (or plain Kubernetes cluster with cert-manager)
- Observability Operator (COO) **1.6** installed with the fix
- `kubectl` / `oc` CLI configured with cluster-admin
- Perses Operator running and healthy (deployed by COO)

Verify before starting:

```bash
# Confirm the operator is running
oc get pod -n observability-operator -l app=observability-operator

# Confirm perses-operator pods are running
oc get pod -n openshift-perses -l app.kubernetes.io/name=perses-operator

# Confirm COO version
oc get csv -A | grep observability-operator
```

---

## Test 1 — CRD Conversion Webhook Is Correctly Wired

**Goal**: Verify that `PersesDatasource` CRD has a conversion webhook configured (and that it
points to the right service), not `PersesDashboard`.

### Steps

```bash
# 1. Inspect the PersesDatasource CRD
oc get crd persesdatasources.perses.dev -o yaml | grep -A 20 'conversion:'
```

**Expected output** (conversion section present):
```yaml
conversion:
  strategy: Webhook
  webhook:
    clientConfig:
      service:
        name: perses-operator-conversion-webhook
        namespace: <perses-operator-namespace>
        path: /convert
    conversionReviewVersions:
    - v1
```

```bash
# 2. Confirm PersesDashboard also still has its conversion webhook (regression check)
oc get crd persesdashboards.perses.dev -o yaml | grep -A 10 'conversion:'
```

**Expected**: Similar webhook block present for the dashboard CRD.

```bash
# 3. Confirm PersesDatasource is included in the operator's CSV conversionCRDs
oc get csv -n observability-operator \
  -o jsonpath='{.items[?(@.spec.displayName=="Observability Operator")].spec.webhookdefinitions[*]}' \
  | python3 -m json.tool | grep -A 10 'conversionCRDs'
```

**Expected**: `persesdatasources.perses.dev` appears in the list alongside
`persesdashboards.perses.dev` and `persesglobaldatasources.perses.dev`.

---

## Test 2 — v1alpha1 PersesDatasource with basicAuth Is Correctly Converted to v1alpha2

**Goal**: The core bug scenario. Create a `PersesDatasource` via v1alpha1 API (which uses the
`password_path` JSON key). Retrieve it through the v1alpha2 API and confirm `passwordPath`
(camelCase) is populated correctly.

### Setup script

```bash
#!/usr/bin/env bash
# create-test-datasource.sh
# Creates test namespace, secret, and v1alpha1 PersesDatasource.

set -euo pipefail

NAMESPACE="${TEST_NS:-coo-2667-test}"

echo "==> Creating test namespace: $NAMESPACE"
oc create namespace "$NAMESPACE" --dry-run=client -o yaml | oc apply -f -

echo "==> Creating basicAuth secret"
oc create secret generic perses-basicauth-secret \
  --from-literal=password="s3cr3t-password" \
  --namespace "$NAMESPACE" \
  --dry-run=client -o yaml | oc apply -f -

echo "==> Creating v1alpha1 PersesDatasource with basicAuth (password_path)"
cat <<EOF | oc apply -f -
apiVersion: perses.dev/v1alpha1
kind: PersesDatasource
metadata:
  name: test-basicauth-datasource
  namespace: $NAMESPACE
spec:
  config:
    default: false
    display:
      name: "Test BasicAuth Datasource"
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
      name: perses-basicauth-secret
      namespace: $NAMESPACE
      username: testuser
      password_path: password
EOF

echo "Done. Resource created in namespace: $NAMESPACE"
```

### Verification steps

```bash
# 1. Confirm the resource exists in v1alpha1
oc get persesdatasource test-basicauth-datasource \
  -n "${TEST_NS:-coo-2667-test}" \
  --api-version perses.dev/v1alpha1 \
  -o yaml | grep -A 5 'basicAuth'
```

**Expected** (v1alpha1 response):
```yaml
basicAuth:
  type: secret
  name: perses-basicauth-secret
  namespace: <namespace>
  username: testuser
  password_path: password   # snake_case in v1alpha1
```

```bash
# 2. Retrieve via v1alpha2 — this exercises the conversion webhook
oc get persesdatasource test-basicauth-datasource \
  -n "${TEST_NS:-coo-2667-test}" \
  --api-version perses.dev/v1alpha2 \
  -o yaml | grep -A 5 'basicAuth'
```

**Expected** (v1alpha2 response — conversion must happen):
```yaml
basicAuth:
  type: secret
  name: perses-basicauth-secret
  namespace: <namespace>
  username: testuser
  passwordPath: password   # camelCase in v1alpha2 — MUST be present
```

**Bug symptom (before fix)**: `passwordPath` field is **absent** or the request returns
a conversion error.

```bash
# 3. Confirm passwordPath value is correct (not empty)
PASSWORD_PATH=$(oc get persesdatasource test-basicauth-datasource \
  -n "${TEST_NS:-coo-2667-test}" \
  --api-version perses.dev/v1alpha2 \
  -o jsonpath='{.spec.client.basicAuth.passwordPath}')

echo "passwordPath value: '$PASSWORD_PATH'"
[[ "$PASSWORD_PATH" == "password" ]] && echo "PASS" || echo "FAIL — expected 'password', got '$PASSWORD_PATH'"
```

---

## Test 3 — Upgrade Scenario: Pre-existing v1alpha1 Resources Are Converted After Operator Update

**Goal**: Simulate an upgrade from COO 1.5 (buggy) → COO 1.6 (fixed). Pre-existing
`PersesDatasource` objects stored as v1alpha1 should be accessible via v1alpha2 after the
upgrade.

> **Note**: This test is most relevant on a cluster where you can observe the difference
> between unpatched and patched versions. On a fresh COO 1.6 install, this test validates
> that the resources are readable immediately.

### Steps

1. **Apply the setup script from Test 2** to create the v1alpha1 resource.

2. **Simulate the fixed controller reading the resource** (or wait for the perses-operator
   reconciliation loop to run):

```bash
# Force reconciliation by touching the resource
oc annotate persesdatasource test-basicauth-datasource \
  -n "${TEST_NS:-coo-2667-test}" \
  test-reconcile="$(date +%s)" --overwrite
```

3. **Check the perses-operator logs** for successful reconciliation:

```bash
oc logs -n openshift-perses \
  -l app.kubernetes.io/name=perses-operator \
  --since=2m | grep -i "datasource\|basicauth\|password\|error" | tail -30
```

**Expected**: No authentication errors in the logs. Logs show the datasource was reconciled
successfully.

4. **Verify the resource status conditions**:

```bash
oc get persesdatasource test-basicauth-datasource \
  -n "${TEST_NS:-coo-2667-test}" \
  -o jsonpath='{.status.conditions}' | python3 -m json.tool
```

**Expected**: `type: Ready` condition with `status: "True"`.

---

## Test 4 — Regression: PersesDashboard Conversion Webhook Still Works

**Goal**: Ensure the fix did not break the existing `PersesDashboard` conversion webhook,
which was (incorrectly) receiving the `PersesDatasource` patch before the fix.

### Setup script

```bash
#!/usr/bin/env bash
# create-test-dashboard.sh

set -euo pipefail

NAMESPACE="${TEST_NS:-coo-2667-test}"

cat <<EOF | oc apply -f -
apiVersion: perses.dev/v1alpha1
kind: PersesDashboard
metadata:
  name: test-dashboard-webhook-regression
  namespace: $NAMESPACE
spec:
  config:
    display:
      name: "Regression Test Dashboard"
    panels: {}
    layouts: []
    variables: []
EOF

echo "Dashboard created."
```

### Verification steps

```bash
# Retrieve via v1alpha2 — webhook must convert successfully
oc get persesdashboard test-dashboard-webhook-regression \
  -n "${TEST_NS:-coo-2667-test}" \
  --api-version perses.dev/v1alpha2 \
  -o yaml | grep 'apiVersion\|kind\|name'
```

**Expected**: Returns the resource with `apiVersion: perses.dev/v1alpha2`. No errors.

---

## Test 5 — Negative Test: Before-Fix State (Optional, for Comparison)

If you have access to a COO 1.5 cluster (or the unpatched operator image), you can run
the following to observe the broken behavior:

```bash
# On the UNPATCHED cluster:
oc get persesdatasource test-basicauth-datasource \
  -n "${TEST_NS:-coo-2667-test}" \
  --api-version perses.dev/v1alpha2 \
  -o yaml | grep -A 5 'basicAuth'
```

**Expected on unpatched cluster**: `passwordPath` is missing/empty, or the API server returns:
```
Error from server: conversion webhook failed
```

---

## Cleanup

```bash
#!/usr/bin/env bash
# cleanup.sh

NAMESPACE="${TEST_NS:-coo-2667-test}"

oc delete persesdatasource test-basicauth-datasource -n "$NAMESPACE" --ignore-not-found
oc delete persesdashboard test-dashboard-webhook-regression -n "$NAMESPACE" --ignore-not-found
oc delete secret perses-basicauth-secret -n "$NAMESPACE" --ignore-not-found
oc delete namespace "$NAMESPACE" --ignore-not-found

echo "Cleanup complete."
```

---

## Pass/Fail Criteria Summary

| # | Test | Pass Condition |
|---|------|----------------|
| 1 | CRD webhook config | `persesdatasources.perses.dev` CRD has `conversion.strategy: Webhook` wired to the perses-operator service |
| 1b | CSV conversionCRDs | `persesdatasources.perses.dev` appears in `conversionCRDs` list |
| 2a | v1alpha1 field present | v1alpha1 GET returns `password_path` (snake_case) |
| 2b | **Core bug scenario** | v1alpha2 GET returns `passwordPath: password` (non-empty, camelCase) |
| 3 | Reconciliation loop | No auth errors in operator logs; resource has `Ready: True` condition |
| 4 | Dashboard regression | v1alpha1 `PersesDashboard` still readable via v1alpha2 |
