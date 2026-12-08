# Testing Guide — PR #1462: Natural sort for metrics query table

**What this tests:** When you click a column header in the Metrics query results table to sort, columns
containing numbers were previously sorted as text — so `1, 2, 10, 20` became `1, 10, 2, 20`. This PR
fixes that by using a numeric-aware sort. This guide walks you through verifying the fix works correctly.

**Two ways to run this locally:**

| Mode | When to use |
|---|---|
| **Local dev** (make) | You want a quick local loop: browser talks to a live cluster, plugin code runs on your machine |
| **Devspace** | You want to inject your local code *into the cluster itself*, replacing the production pod |

---

## 0. What you need to know

**OpenShift (OCP)** is a Kubernetes distribution. When we say "cluster", we mean a running OpenShift
instance somewhere (a cloud VM, a lab server, or a service like ROSA). You connect to it via the `oc`
command-line tool, the same way you'd `ssh` into a server but for Kubernetes clusters.

**The monitoring plugin** is a JavaScript + Go web application that shows Prometheus metrics in the
OpenShift console. It runs as a plugin inside the console UI.

**Prometheus** is the metrics database. It stores time-series data scraped from your cluster. You can
query it with PromQL (a query language). The Metrics page in the console is a Prometheus query browser.

---

## 1. Prerequisites

### Tools to install

| Tool | Required version | Install |
|---|---|---|
| `node` | 22+ | https://nodejs.org or `brew install node` |
| `npm` | bundled with Node | — |
| `go` | 1.24+ | https://go.dev/dl/ or `brew install go` |
| `oc` | any recent | see below |
| `podman` or `docker` | podman 3.2+ / docker 20+ | `brew install podman` or https://www.docker.com |
| `git` | any | usually pre-installed |
| `devspace` | 6+ | only for Devspace mode — `brew install devspace` |

**Installing the `oc` CLI:**

```bash
# macOS
brew install openshift-cli

# Linux
curl -LO "https://mirror.openshift.com/pub/openshift-v4/clients/ocp/stable/openshift-client-linux.tar.gz"
tar -xzf openshift-client-linux.tar.gz
sudo mv oc /usr/local/bin/

# Verify
oc version --client
```

### Run the prerequisites checker

From inside the task folder:

```bash
bash tasks/OU-481-sort-metrics-dashboards/scripts/check-prerequisites.sh
```

Fix anything marked with `✗` before continuing.

---

## 2. Get the code

If you're working inside the harness monorepo (most likely):

```bash
# From the harness root
git -C projects/monitoring-plugin fetch fork
git -C projects/monitoring-plugin checkout OU-481-sort-metrics-dashboards
```

If you're cloning fresh from the fork:

```bash
git clone https://github.com/etmurasaki/monitoring-plugin
cd monitoring-plugin
git checkout OU-481-sort-metrics-dashboards
```

Then install dependencies:

```bash
# From the monitoring-plugin repo root
make install
```

This installs both Node.js and Go dependencies (takes 1–3 minutes).

---

## 3. Connect to your OpenShift cluster

You need an OpenShift cluster with monitoring enabled. Ask your team for:
- The **API server URL** (looks like `https://api.my-cluster.example.com:6443`)
- Either a **username + password**, or a **login token** (a long random string starting with `sha256~...`)

**Login with username/password:**

```bash
oc login https://api.my-cluster.example.com:6443 -u <your-username> -p <your-password>
```

**Login with token** (copy from the OCP web console → top-right username → "Copy login command"):

```bash
oc login --token=sha256~xxxxx --server=https://api.my-cluster.example.com:6443
```

**Verify you're connected:**

```bash
oc whoami           # prints your username
oc cluster-info     # prints cluster addresses
```

---

## 4. Deploy test metrics to the cluster

This creates a small HTTP server on the cluster that exposes Prometheus metrics with numeric labels —
exactly the kind of data that reveals the sorting bug.

```bash
bash tasks/OU-481-sort-metrics-dashboards/scripts/deploy-test-metrics.sh
```

The script:
1. Checks that you're logged in
2. Enables user workload monitoring on the cluster (if not already on — requires cluster-admin)
3. Creates a namespace `sort-test`
4. Deploys a metrics server pod with three test metrics
5. Creates a `ServiceMonitor` so Prometheus scrapes it
6. Waits until the metrics appear in Prometheus (usually 30–60 seconds)

**If you don't have cluster-admin access**, skip this step and use the built-in `up` metric
described in the test scenarios below.

---

## 5. Start the plugin locally

### Option A — Local dev with `make` (3 terminals)

The plugin runs as three separate processes. Open **three terminal windows** in the
`monitoring-plugin` repo directory.

**Terminal 1 — Frontend (webpack dev server):**
```bash
make start-frontend
# Compiles JS/CSS and watches for changes on port 9001
# Wait until you see: "compiled successfully"
```

**Terminal 2 — Backend (Go server):**
```bash
make start-backend
# Starts the plugin API backend on port 9443
# Wait until you see: "Starting plugin backend"
```

**Terminal 3 — Console (browser bridge):**
```bash
make start-console
# Pulls the OCP console container image (~800 MB on first run — takes a few minutes)
# Connects it to your cluster and loads the plugin
# Wait until you see: "Console URL: http://localhost:9000"
```

Open **http://localhost:9000** in your browser. Log in with the same cluster credentials you used in
step 3.

> **Tip:** `make start-console` reads your `oc` login session automatically. As long as you're
> logged in, it handles authentication.

---

### Option B — Devspace (live-sync into the cluster)

Devspace replaces the monitoring plugin pod inside the cluster with a dev container that syncs your
local changes in real time. The actual cluster console URL shows your changes.

```bash
# From the monitoring-plugin repo root
devspace dev
# Prompts: "Which deployment? mp or mcp"
# Type: mp  (for the CMO-managed plugin, the default)
```

Devspace scales down the production plugin pod, starts a dev pod with live file syncing, and rebuilds
the backend automatically when you change Go files. Changes to the frontend appear after the webpack
build in Terminal 1 (you still need `make start-frontend` running locally for the asset build).

**Get the console URL:**

```bash
oc get route console -n openshift-console -o jsonpath='{.spec.host}'
# Open: https://<that host>
```

Log in with your cluster credentials.

**Clean up after devspace:**

```bash
devspace purge
# This restores the original production plugin pod
```

---

## 6. Test scenarios

Navigate to: **Administration perspective → Observe → Metrics**

> If you don't see "Observe" in the left sidebar: make sure you're in the **Administrator**
> perspective (top-left dropdown, switch from "Developer" to "Administrator").

---

### Scenario 1 — `up` metric (no custom deployment needed)

**Purpose:** The `up` metric exists on every Prometheus cluster. Its `instance` label contains
hostnames with port numbers, which demonstrates the bug without any setup.

**Steps:**

1. In the query input box, type: `up`
2. Click **Run queries**
3. Scroll down to the results table. You'll see columns like `instance`, `job`, `namespace`, etc.
4. Click the **`instance`** column header to sort ascending (▲)
5. Click again to sort descending (▼)
6. Click once more to sort ascending again

**What to expect with the fix (correct behavior):**

The `instance` values containing port numbers (e.g., `10.0.0.1:9090`, `10.0.0.1:9100`,
`10.0.0.1:10250`) should sort so ports increase numerically:

```
Ascending ▲
  10.0.0.1:9090
  10.0.0.1:9091
  10.0.0.1:9100
  10.0.0.1:10250    ← 10250 > 9100, correct
  10.0.0.1:10255
```

**What was broken before the fix (wrong behavior):**

```
Ascending ▲ (lexicographic — WRONG)
  10.0.0.1:10250    ← "1" < "9" alphabetically, so 10250 sorted first
  10.0.0.1:10255
  10.0.0.1:9090
  10.0.0.1:9091
  10.0.0.1:9100
```

---

### Scenario 2 — Replica count labels (requires deploy script)

**Purpose:** Explicit numeric-only label values showing the clearest possible failure case.

**Steps:**

1. In the query input box, type: `sort_test_replica_count`
2. Click **Run queries**
3. Click the **`replica`** column header to sort ascending (▲)

**Expected order (ascending):** `1 → 2 → 3 → 4 → 10 → 11 → 20 → 100`

**Wrong order (before fix):** `1 → 10 → 100 → 11 → 2 → 20 → 3 → 4`

The difference is immediately visible: `2` and `3` jump ahead of `10` in the wrong sort, because
alphabetically `"2"` > `"10"` (the second character `"2"` > `"1"`).

4. Click the column header again to sort descending (▼)

**Expected order (descending):** `100 → 20 → 11 → 10 → 4 → 3 → 2 → 1`

---

### Scenario 3 — Port labels (requires deploy script)

**Purpose:** Port numbers spanning multiple magnitudes (2 digits to 5 digits).

**Steps:**

1. Query: `sort_test_port_up`
2. Click **Run queries**
3. Click the **`port`** column header

**Expected order (ascending):** `80 → 443 → 8080 → 8443 → 9090 → 9091 → 9100 → 10250 → 10255`

**Wrong order (before fix):** `10250 → 10255 → 443 → 80 → 8080 → 8443 → 9090 → 9091 → 9100`

(In text sort, `"1"` < `"4"` < `"8"` < `"9"`, so 10250 and 10255 bubble to the top.)

---

### Scenario 4 — Semantic version strings (requires deploy script)

**Purpose:** Version strings like `v1.9.0` vs `v1.10.0` — a classic real-world pain point.

**Steps:**

1. Query: `sort_test_version_info`
2. Click **Run queries**
3. Click the **`version`** column header

**Expected order (ascending):**
```
v1.0.0
v1.9.0
v1.10.0   ← 10 > 9 numerically, correct
v1.11.0
v2.0.0
v10.0.0
v20.0.0
```

**Wrong order (before fix):**
```
v1.0.0
v1.10.0   ← "10" sorts before "9" alphabetically
v1.11.0
v1.9.0    ← "9" sorts after "10" alphabetically
v10.0.0
v2.0.0    ← "2" sorts after "10" alphabetically
v20.0.0
```

---

### Scenario 5 — Alphabetic labels still sort correctly

**Purpose:** Verify the fix didn't break sorting for labels that are plain text.

**Steps:**

1. Query: `up`
2. Click **Run queries**
3. Click the **`job`** column header to sort ascending

**Expected:** Job names (`alertmanager`, `apiserver`, `coredns`, `etcd`, `kubelet`, `node-exporter`,
etc.) sort A→Z alphabetically, as before.

4. Click again to sort descending — expect Z→A.

---

### Scenario 6 — Values column (numeric, not natural sort)

**Purpose:** The Values column uses a pure numeric sort (not natural sort). Verify it still works.

**Steps:**

1. Query: `node_cpu_seconds_total` (or any metric with numeric values)
2. Click **Run queries**
3. Click the **Value** column header (rightmost column)

**Expected:** Values sort numerically — `0.01, 0.05, 1.3, 42.7, 100, 10000` (ascending).

---

### Scenario 7 — Decimal histogram `le` labels with `+Inf` (requires deploy script)

**Purpose:** Verifies two things fixed by the PR:
- Decimal fractions like `0.001`, `0.01`, `0.1` sort numerically (not as strings, which would mis-sort them)
- `+Inf` in a label column sorts as larger-than-all values — last in ascending, first in descending

**Background:** Prometheus histograms use a special `le` ("less than or equal") label for bucket
boundaries. The last bucket is always `le="+Inf"`. Before the fix, `localeCompare` with
`{numeric:true}` compared `0.001`, `0.01`, and `0.1` as equal (treating `001`, `01`, `1` after the
decimal point as the same integer), producing undefined sort order. `+Inf` was treated as a plain
string and sorted in the wrong position.

**Steps:**

1. Query: `sort_test_decimal_buckets`
2. Click **Run queries**
3. Click the **`le`** column header to sort ascending (▲)

**Expected order (ascending):**
```
0.001
0.01
0.1
1.0
10.0
30.0
60.0
120.0
+Inf    ← always last in ascending
```

**Wrong order (before fix):**
```
0.001   ← 0.001, 0.01, 0.1 all compared as equal → undefined order
0.01
0.1
1.0
10.0
30.0
60.0
120.0
+Inf    ← sorted as a plain string, landing in wrong position
```

4. Click the column header again to sort descending (▼)

**Expected order (descending):**
```
+Inf    ← always first in descending
120.0
60.0
30.0
10.0
1.0
0.1
0.01
0.001   ← always last in descending
```

You can also run this scenario with a real histogram from the cluster, e.g.:

```
cco_controller_reconcile_seconds_bucket{controller="status"}
```

The `le` column will contain the same pattern: decimals and `+Inf`.

---

### Scenario 8 — Values column with `NaN`, `+Inf`, `-Inf` (requires deploy script)

**Purpose:** Verifies that Prometheus special float values in the **Values column** sort correctly:
- `+Inf` — positive infinity, sorts above all finite values (last ascending, first descending)
- `-Inf` — negative infinity, sorts below all finite values (first ascending, last descending)
- `NaN` — "not a number" (undefined metric, e.g. `rate()` with no data) — always sorted last in
  both directions, so it stays out of the way of real data

**Steps:**

1. Query: `sort_test_special_values`
2. Click **Run queries**. You will see 6 rows with a `type` label and varying Values.
3. Click the **Value** column header to sort ascending (▲)

**Expected order (ascending):**
```
type="neg_infinity"   Value = -Inf    ← -Inf is smallest
type="normal_low"     Value = 0.5
type="normal_mid"     Value = 42
type="normal_high"    Value = 1000
type="pos_infinity"   Value = +Inf    ← +Inf is largest finite-or-special
type="undefined"      Value = NaN     ← NaN always last
```

4. Click the **Value** column header again to sort descending (▼)

**Expected order (descending):**
```
type="pos_infinity"   Value = +Inf    ← +Inf is first in descending
type="normal_high"    Value = 1000
type="normal_mid"     Value = 42
type="normal_low"     Value = 0.5
type="neg_infinity"   Value = -Inf    ← -Inf is last (most negative)
type="undefined"      Value = NaN     ← NaN always last regardless of direction
```

**What was broken before the fix:**
- `+Inf` converted to `NaN` via `Number("+Inf")` → sorted as `0` → appeared in the middle
- `NaN` mapped to `0` → appeared mixed in with real numbers

---

### Scenario 9 — Value column NaN: row stays last despite alphabetic label order (requires deploy script)

**Purpose:** Verifies that a row whose **Value is `NaN`** always sorts last regardless of direction,
even when its label would naturally appear earlier in an alphabetical sort. The metric uses
constellation names: `Mercury` and `Mimosa` start with M (before N alphabetically), `Orion` and
`Ophiuchus` start with O (after N). The row for `Mimosa` has a `NaN` value. Without the fix,
Prometheus's `NaN` value could be coerced to `0` and sort among real values; with the fix, it stays
at the bottom in both directions.

**Steps:**

1. Query: `sort_test_nan_value_column`
2. Click **Run queries**. You will see 5 rows with a `constellation` label.
3. Click the **Value** column header to sort ascending (▲)

**Expected order (ascending) — Mimosa last despite M coming before O:**
```
constellation="Mizar"       Value = -Inf
constellation="Mercury"     Value = 0.42
constellation="Orion"       Value = 12.5
constellation="Ophiuchus"   Value = +Inf
constellation="Mimosa"      Value = NaN    ← always last
```

4. Click the **Value** column header again to sort descending (▼)

**Expected order (descending) — Mimosa still last:**
```
constellation="Ophiuchus"   Value = +Inf
constellation="Orion"       Value = 12.5
constellation="Mercury"     Value = 0.42
constellation="Mizar"       Value = -Inf
constellation="Mimosa"      Value = NaN    ← always last regardless of direction
```

---

### Scenario 10 — Mixed numeric and non-numeric label values in the same column (requires deploy script)

**Purpose:** Some columns contain a mix of numeric and string label values (e.g. a `severity`
label where some series use `"1"`, `"2"`, `"10"` and others use `"critical"`, `"high"`, `"low"`).
The PR ensures these two classes are sorted in a **consistent, direction-independent** order:
numerics always cluster at the top, strings always at the bottom, regardless of whether the column
is sorted ascending or descending.

Previously, the mixed case fell through to `localeCompare`, whose cross-class result is
locale-dependent and not guaranteed to be stable.

**Steps:**

1. Query: `sort_test_mixed_labels`
2. Click **Run queries**. You will see 6 rows in the `severity` column: `"1"`, `"2"`, `"10"`,
   `"critical"`, `"high"`, `"low"`.
3. Click the **`severity`** column header to sort ascending (▲)

**Expected order (ascending) — numerics first, then strings A→Z:**
```
1
2
10
critical
high
low
```

4. Click the column header again to sort descending (▼)

**Expected order (descending) — numerics still at top (descending within group), strings at bottom (descending within group):**
```
10
2
1
low
high
critical
```

> The key point: strings do **not** jump above numbers when switching to descending. Each group
> sorts within itself according to direction, but the numeric group always precedes the string group.

---

### Scenario 11 — Label column containing the string `"NaN"` (requires deploy script)

**Purpose:** Verifies that the literal string `"NaN"` appearing as a **label value** is treated as a
plain non-numeric string and sorts alphabetically among other non-numeric labels — sitting between
M-words (Mercury, Mimosa) and O-words (Ophiuchus, Orion). This is different from Scenario 9: here
`NaN` is a label, not a metric value. The sort order differs between asc and desc because `NaN` moves
with the alphabetic group.

**Steps:**

1. Query: `sort_test_nan_label_column`
2. Click **Run queries**. You will see 8 rows with a `category` label containing numeric strings,
   constellation names starting with M, the string `"NaN"`, and constellation names starting with O.
3. Click the **`category`** column header to sort ascending (▲)

**Expected order (ascending) — numerics first, then non-numerics A→Z with NaN between M and O:**
```
0.5
1.5
10
Mercury
Mimosa
NaN         ← between M-words and O-words alphabetically
Ophiuchus
Orion
```

4. Click the **`category`** column header again to sort descending (▼)

**Expected order (descending) — numerics first (descending), then non-numerics Z→A with NaN between O and M:**
```
10
1.5
0.5
Orion
Ophiuchus
NaN         ← still between O-words and M-words, now reversed
Mimosa
Mercury
```

> **Key contrast with Scenario 9:** When `NaN` is a **value**, it always pins to the bottom.
> When `"NaN"` is a **label string**, it sorts alphabetically and moves between asc and desc.

---

## 7. Clean up

**Stop the dev environment:**
- **Local dev mode**: Press `Ctrl+C` in each of the three terminal windows.
- **Devspace mode**: Press `Ctrl+C` in the devspace terminal, then run `devspace purge`.

**Remove test metrics from the cluster:**

```bash
bash tasks/OU-481-sort-metrics-dashboards/scripts/undeploy-test-metrics.sh
```

---

## Troubleshooting

**`make start-console` hangs or fails to pull image**

The console image is ~800 MB. On slow connections it can time out. Try:
```bash
podman pull quay.io/openshift/origin-console:latest
```
Then re-run `make start-console`.

**Browser shows "Plugin failed to load"**

The frontend must be compiled before the console loads it. Wait until Terminal 1 shows
"compiled successfully", then reload the browser.

**Metrics don't appear after `deploy-test-metrics.sh`**

Prometheus scrapes every 30 seconds by default. Wait up to 2 minutes, then:
```bash
# Check if the pod is running
oc get pods -n sort-test

# Check pod logs
oc logs -n sort-test deployment/sort-test-metrics-server

# Check if the ServiceMonitor is being recognized
oc get servicemonitor -n sort-test
```

**`oc login` fails: certificate verify failed**

Add `--insecure-skip-tls-verify` to your login command. Some internal clusters use self-signed certs:
```bash
oc login https://api.my-cluster.example.com:6443 -u admin -p password --insecure-skip-tls-verify
```

**devspace: "deployment not found"**

Make sure you're logged into the right cluster and the monitoring plugin is deployed:
```bash
oc get deployment -n openshift-monitoring | grep monitoring-plugin
```

If nothing is returned, the monitoring plugin may not be installed on this cluster (it requires COO
or CMO integration).

**Sort order looks wrong after applying the fix**

Double-check you're on the right branch:
```bash
git -C projects/monitoring-plugin branch --show-current
# Should print: OU-481-sort-metrics-dashboards
```

Then verify the webpack dev server recompiled after the branch switch (look for "compiled successfully"
in Terminal 1). Force a hard reload in the browser with `Cmd+Shift+R` (macOS) or `Ctrl+Shift+R`.
