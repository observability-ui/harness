#!/usr/bin/env bash
# Removes all test resources created by deploy-test-metrics.sh.
# Deletes the entire "sort-test" namespace (which contains the deployment,
# service, and service monitor).
# Does NOT reverse the user workload monitoring enablement — that is a
# cluster-level setting and may be used by other workloads.

set -euo pipefail

NAMESPACE="sort-test"

echo ""
echo "=== Remove test metrics resources ==="
echo ""

command -v oc &>/dev/null || { echo "  ✗  'oc' CLI not found."; exit 1; }
oc whoami &>/dev/null 2>&1 || { echo "  ✗  Not logged in. Run: oc login <cluster-url>"; exit 1; }

if oc get namespace "$NAMESPACE" &>/dev/null 2>&1; then
  echo "  →  Deleting namespace '$NAMESPACE' (and all resources in it)..."
  oc delete namespace "$NAMESPACE"
  echo "  ✓  Namespace deleted."
else
  echo "  ⚠  Namespace '$NAMESPACE' does not exist — nothing to remove."
fi

echo ""
echo "  Note: User workload monitoring was NOT disabled."
echo "  If you want to disable it, run as cluster-admin:"
echo "    oc patch configmap cluster-monitoring-config -n openshift-monitoring \\"
echo "      --type=merge -p '{\"data\":{\"config.yaml\":\"enableUserWorkload: false\\n\"}}'"
echo ""
