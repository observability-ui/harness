#!/bin/bash
# Grants user1 logging view access in all NS_COUNT log-sim namespaces,
# using a RoleBinding per namespace (not ClusterRoleBinding).
#
# Reproduces: sequential per-namespace SAR checks that scale linearly with
# total namespace count when a user has only per-namespace (not cluster-wide)
# cluster-logging-application-view access.
#
# Env (optional):
#   KUBECONFIG_PATH
#   NS_COUNT   — must match what z_logging_namespaces.sh used (default 200)
#   NS_PREFIX  — must match what z_logging_namespaces.sh used (default log-sim)

set -euo pipefail

if [[ -n "${KUBECONFIG_PATH:-}" ]]; then
  OC_KC=(oc --kubeconfig "${KUBECONFIG_PATH}")
else
  OC_KC=(oc)
fi

NS_COUNT="${NS_COUNT:-200}"
NS_PREFIX="${NS_PREFIX:-log-sim}"

echo "Granting user1 cluster-logging-application-view RoleBinding in ${NS_COUNT} namespaces (no ClusterRoleBinding)"

for i in $(seq 1 "${NS_COUNT}"); do
  ns=$(printf '%s-%03d' "${NS_PREFIX}" "${i}")

  # Give user1 basic namespace view so the console can list the namespace
  "${OC_KC[@]}" adm policy add-role-to-user view user1 -n "${ns}"

  # Grant cluster-logging-application-view as a namespaced RoleBinding only —
  # intentionally NOT a ClusterRoleBinding to trigger the per-namespace SAR loop
  "${OC_KC[@]}" apply -f - <<EOF
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: user1-logging-application-view
  namespace: ${ns}
subjects:
  - kind: User
    apiGroup: rbac.authorization.k8s.io
    name: user1
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: ClusterRole
  name: cluster-logging-application-view
EOF

  echo "  Applied: ${ns}"
done

echo ""
echo "Done. user1 has cluster-logging-application-view RoleBinding in all ${NS_COUNT} ${NS_PREFIX}-* namespaces."
echo ""
echo "To reproduce the slow namespace filter:"
echo "  1. Log in to the web console as user1"
echo "  2. Navigate to Observe -> Logs"
echo "  3. Open the 'Filter by namespace' dropdown"
echo "  4. Observe ~38s load time vs ~0.2s for cluster-admin"
echo "     (endpoint: /api/proxy/plugin/logging-view-plugin/backend/api/logs/v1/application/loki/api/v1/label/k8s_namespace_name/values)"
