# OU-1694 Test Plan — Back Navigation Fix (Items 1 & 2)

## What was changed

Two shared hooks used by all Observe table pages were updated to prevent
in-page URL state changes from pushing new browser history entries:

- **`useTableFilters`** — filter changes now call `setSearchParams` with
  `{ replace: true }`, so filtering does not add a new Back-button step.
- **`useTablePagination`** — page and per-page changes now default to
  `{ replace: true }` as well.

**Expected result after fix:** Hitting the browser Back button from any
Observe page correctly returns you to wherever you came from, rather than
cycling through intermediate filter/pagination states or landing on an
authentication error page.

---

## Prerequisites

- Access to an OpenShift cluster (4.22 or newer) with the monitoring plugin
  loaded. Ask a teammate for the cluster URL and credentials if you do not
  have them.
- A web browser. **Run the Chrome steps in Chrome and the Firefox steps in
  Firefox** — the symptoms differ between browsers.
- No special cluster permissions are needed beyond being able to log in.

---

## How to reach the Observe section

1. Log in to the OpenShift web console (the URL looks like
   `https://console-openshift-console.apps.<cluster-name>/`).
2. In the left-hand navigation sidebar, click **Observe**. A sub-menu
   expands showing: Overview, Alerting, Metrics, Targets, Logs, etc.

---

## Part A — Chrome: verify the auth-error redirect loop is gone

This was the most severe symptom: clicking Back several times after
interacting with an Observe page would eventually land on an
"Authentication error" or "Redirect loop detected" page.

### A1 — Alerts page filters

1. In the left nav, click **Observe → Alerting**. The Alerting page opens,
   defaulting to the **Alerts** tab.
2. Apply a filter: find the **Severity** (or any other) filter control and
   select one or more values (e.g. "Critical").
3. Clear the filter, then apply a different one (e.g. "Warning"). Do this
   **5–6 times** to build up URL state changes.
4. Now click your browser's **Back button** repeatedly.

   **Before fix:** After 2–3 Back presses you land on a page that says
   something like "Authentication error" or "redirect\_loop\_detected".

   **After fix:** Each Back press goes to a genuinely different page in your
   browser history (e.g. the previous OpenShift page you visited before
   navigating to Observe). You never see an authentication error.

### A2 — Alerts page pagination

1. Navigate to **Observe → Alerting → Alerts**.
2. If a **per-page** selector is visible (e.g. "20 per page"), change it to
   a different value (e.g. 50), then back (e.g. 20), then again. Repeat
   4–5 times.
3. If a page number control is visible and there are multiple pages, click
   to page 2, then page 3, then page 1.
4. Hit **Back** repeatedly.

   **After fix:** Back correctly leaves the Alerts page rather than cycling
   through the pagination states.

### A3 — Alert detail → Back → Alerts list

This reproduces the exact scenario from the ticket.

1. Navigate to **Observe → Alerting → Alerts**.
2. Click on any alert name in the **Rule** column. You are taken to the
   alert rule detail page.
3. Click the browser **Back button** once.

   **Before fix:** You may land on an authentication error page (Chrome) or
   stay on the Alerts page instead of going back further (Firefox).

   **After fix:** You are returned to the Alerts list. Pressing Back again
   takes you to whatever page you were on before Observe.

---

## Part B — Firefox: verify "stuck" Back button is resolved

In Firefox the symptom was different: pressing Back would stay on the same
Observe page (cycling through filter/pagination URL states) instead of
leaving.

### B1 — Filters do not create extra Back steps

1. Open Firefox. Navigate to **Observe → Alerting → Alerts**.
2. Apply a filter (e.g. Severity = Critical). The list updates.
3. Apply another filter (e.g. Severity = Warning). The list updates again.
4. Press **Back** once.

   **Before fix:** You remain on the Alerts page (URL param changed, but
   same page visible).

   **After fix:** You leave the Alerts page entirely and go to whichever
   page you were on before navigating to Observe. It should take exactly
   **one** Back press to leave.

### B2 — Pagination does not create extra Back steps

1. Navigate to **Observe → Alerting → Alerts**.
2. Change the per-page count or navigate to a different page number.
3. Press **Back** once.

   **After fix:** You leave the Alerts page, not just undo the page change.

---

## Part C — Silences page (same fix applies)

Repeat steps A1, A2, B1, B2 on the **Silences** tab:

1. Click **Observe → Alerting**, then select the **Silences** tab.
2. Apply and change filters, change pagination.
3. Verify pressing Back takes you out of the Silences page, not just undoes
   a filter change.

---

## Part D — Alert Rules page (same fix applies)

Repeat on the **Alert Rules** tab:

1. Click **Observe → Alerting**, then select the **Alert Rules** tab.
2. Apply filters, change pagination.
3. Verify Back exits the page correctly.

---

## Part E — Targets page (same fix applies)

1. Click **Observe → Targets** in the left nav.
2. Apply a filter (e.g. by endpoint or state).
3. Press **Back**.

   **After fix:** You leave the Targets page; you are not stuck cycling
   through filter states.

---

## Part F — Metrics page (regression check — was already fixed)

1. Click **Observe → Metrics**.
2. Run a PromQL query (type anything into the query box and press Enter).
3. Press **Back**.

   This was fixed in a prior PR. Verify it still works — you should leave
   the Metrics page on the first Back press.

---

## Pass / Fail criteria

| Scenario | Pass |
|---|---|
| A1 Chrome: filtering 5× + Back never shows auth error | ✓ |
| A2 Chrome: pagination changes + Back exits Alerts | ✓ |
| A3 Chrome: Alert detail → Back returns to Alerts list | ✓ |
| B1 Firefox: filtering + one Back exits page | ✓ |
| B2 Firefox: pagination + one Back exits page | ✓ |
| C Silences: same as A1/A2/B1/B2 | ✓ |
| D Alert Rules: same as A1/A2/B1/B2 | ✓ |
| E Targets: filter + Back exits page | ✓ |
| F Metrics: query + Back exits page (regression) | ✓ |

---

## Unit tests

See the companion spec files:

- `web/src/shared/components/table/hooks/useTableFilters.spec.ts`
- `web/src/shared/components/table/hooks/useTablePagination.spec.ts`

Run them with:

```
cd projects/monitoring-plugin
make test-frontend
```

Or to run just the hook specs:

```
cd projects/monitoring-plugin/web
npm run test:unit -- src/shared/components/table/hooks
```
