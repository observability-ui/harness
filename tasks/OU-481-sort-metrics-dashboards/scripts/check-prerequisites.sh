#!/usr/bin/env bash
# Checks that all tools required to test PR #1462 locally are installed.

set -euo pipefail

PASS="✓"
FAIL="✗"
WARN="⚠"
MISSING=()

check_cmd() {
  local label="$1"
  local cmd="$2"
  local version_expr="${3:-}"
  local min_note="${4:-}"

  if command -v "$cmd" &>/dev/null; then
    if [ -n "$version_expr" ]; then
      local version
      version=$(eval "$version_expr" 2>/dev/null || echo "unknown")
      printf "  %s %-18s %s" "$PASS" "$label" "$version"
      [ -n "$min_note" ] && printf "  (need %s)" "$min_note"
      echo
    else
      printf "  %s %s\n" "$PASS" "$label"
    fi
  else
    printf "  %s %-18s NOT FOUND\n" "$FAIL" "$label"
    MISSING+=("$cmd")
  fi
}

echo ""
echo "=== Prerequisite check for PR #1462 testing ==="
echo ""

echo "[ Core tools ]"
check_cmd "node"   node   "node --version"            "v22+"
check_cmd "npm"    npm    "npm --version"
check_cmd "go"     go     "go version | awk '{print \$3}'"  "1.24+"
check_cmd "git"    git    "git --version | awk '{print \$3}'"
check_cmd "make"   make   "make --version | head -1"

echo ""
echo "[ OpenShift / cluster ]"
check_cmd "oc (OpenShift CLI)" oc "oc version --client 2>/dev/null | grep 'Client Version' | awk '{print \$3}'"

if command -v oc &>/dev/null; then
  if oc whoami &>/dev/null 2>&1; then
    printf "  %s Logged in as: %s\n" "$PASS" "$(oc whoami)"
    printf "  %s Cluster:      %s\n" "$PASS" "$(oc whoami --show-server)"
  else
    printf "  %s Not logged in to any cluster (run: oc login <server>)\n" "$WARN"
  fi
fi

echo ""
echo "[ Container runtime ]"
if command -v podman &>/dev/null; then
  check_cmd "podman" podman "podman --version | awk '{print \$3}'"
elif command -v docker &>/dev/null; then
  check_cmd "docker" docker "docker --version | awk '{print \$3}'"
else
  printf "  %s %-18s NOT FOUND (need podman or docker for make start-console)\n" "$FAIL" "podman/docker"
  MISSING+=("podman")
fi

echo ""
echo "[ Optional: Devspace (only needed for Option B) ]"
if command -v devspace &>/dev/null; then
  check_cmd "devspace" devspace "devspace version 2>/dev/null | head -1"
else
  printf "  %s %-18s not installed (optional — only needed for devspace mode)\n" "$WARN" "devspace"
  printf "       Install: brew install devspace   OR   https://devspace.sh/cli/docs/getting-started/installation\n"
fi

echo ""
if [ ${#MISSING[@]} -eq 0 ]; then
  echo "==> All required tools are present. You are ready to proceed."
else
  echo "==> Missing required tools: ${MISSING[*]}"
  echo "    Fix these before continuing."
fi
echo ""
