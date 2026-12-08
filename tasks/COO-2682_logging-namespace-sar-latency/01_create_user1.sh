# Script to create user1 for the logging namespace-filter SAR latency repro.
# Logging permissions (cluster-logging-application-view, cluster-logging-audit-view,
# cluster-logging-infrastructure-view) are intentionally NOT granted here —
# apply rbac_logging_user1_namespace_rolebinding.sh after this script to add
# those as a namespaced RoleBinding only (the condition that triggers the bug).
#
# Based on replace-htpssd-test-user.sh (OCP 4.16 htpasswd identity provider docs).

# Terminal output colors
    GREEN='\033[0;32m'
    ENDCOLOR='\033[0m'
    RED='\033[0;31m'

# Constants
    DEFAULT_NAMESPACE="openshift-monitoring"
    USER1="user1"
    DEFAULT_HTPASSWD_FILE="./users.htpasswd"

# Warning about ROSA
    echo "${RED} *** WARNING: This does NOT work with ROSA cluster *** ${ENDCOLOR}\n"

# Confirm user is not using a ROSA cluster
    read -p "$(printf "Are you working with a ROSA cluster? (Y/N): ")" confirm && [[ $confirm == [nN] || $confirm == [nN][oO] ]] || exit 1

# Using default test user
    echo "Using default test user"
    echo "username: ${GREEN} ${USER1} ${ENDCOLOR}"
    echo "password: ${GREEN} password ${ENDCOLOR} \n"

# Create htpasswd file with user1 only
    htpasswd -c -B -b users.htpasswd ${USER1} password

# Create the htpasswd secret
    echo "${GREEN} ** Creating htpasswd secret ** ${ENDCOLOR}"
    oc delete secret htpass-secret -n openshift-config
    oc create secret generic htpass-secret --from-file=htpasswd=$DEFAULT_HTPASSWD_FILE -n openshift-config
    echo "\n"

# Apply the OAuth identity provider
    echo "${GREEN}** Configuring OAuth for user ** ${ENDCOLOR} "
    oc apply -f ./oauth-custom-resource.yaml
    echo "\n"

# Wait for user1 account to be created
    echo " ${GREEN}** Sleeping for 60s to await ${USER1} account creation ** ${ENDCOLOR}"
    sleep 60
    echo "\n"

# Ask which namespace to apply monitoring permissions on
    echo "${GREEN}** Apply permission to user ** ${ENDCOLOR} \n"

    read -p "$(printf "${GREEN}What namespace do you want the user to have permissions on (e.g. openshift-monitoring)?  ${ENDCOLOR}" ) " namespace

    if [[ $namespace == "" ]]; then
        NAMESPACE=$DEFAULT_NAMESPACE
        echo "\nThe default namespace will be used: ${GREEN} $DEFAULT_NAMESPACE ${ENDCOLOR} \n"
    else
        NAMESPACE=$namespace
        echo "\nThe namespace ${GREEN} $NAMESPACE ${ENDCOLOR} will be used \n"
    fi

# Apply monitoring permissions to user1
# NOTE: cluster-logging-* roles are deliberately omitted here.
#       Run rbac_logging_user1_namespace_rolebinding.sh separately to add
#       cluster-logging-application-view as a RoleBinding in log-sim-001 only.
    echo "\n** Granting permission for  \n user: ${GREEN} ${USER1}  ${ENDCOLOR}   \n namespace: ${GREEN} ${NAMESPACE} ${ENDCOLOR}\n "

    oc -n ${NAMESPACE} policy add-role-to-user view ${USER1}
    oc -n ${NAMESPACE} policy add-role-to-user monitoring-rules-edit ${USER1}
    oc -n openshift-monitoring policy add-role-to-user monitoring-alertmanager-edit ${USER1}
    oc -n ${NAMESPACE} policy add-role-to-user cluster-monitoring-view ${USER1}

# Open browser for UI
    echo "** Opening Browser to OCP UI, here are your credentials: ** \n"
    echo "username: ${GREEN} ${USER1} ${ENDCOLOR}"
    echo "password: ${GREEN} password ${ENDCOLOR} \n"

    sleep 3s

    open $(oc whoami --show-console)
