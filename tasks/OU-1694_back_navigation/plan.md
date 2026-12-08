@chai-bot I’ve received this ticket to analyze and try to reproduce https://redhat.atlassian.net/browse/OU-1694. From my investigation, I could see it happening on Chrome, but not in Firefox with the steps described in the ticket. However, I observed that Logout piece is not working properly, which would not be directly related to Observe functionalities.  Could you help me troubleshoot and fix it?

Chrome:
I could rep going to Observe > Alerting > on Alerts page > Clicking on the first alert “rule” (that in fact goes to the alerting rule detail page) then hit browser Back > Back then login / Authentication error page appears

Firefox:
I could not reproduce it, however from alerting rule details page to Alerts list page, even hitting Back again, it does not go back to “Overview” page anymore, it is stuck there. But at least it does not end in Authentication error page

When trying to record a video to send here, I noticed that this navigation Browser’s back exercise just highlighted other potential problem, not really related to the Observe features…

Let me know if you want me to explore more than this.
:jira: OU-1694 [New] : Running a query on the Metrics or Alerting page breaks browser Back navigation and triggers a login redirect loop3 replieschai-bot  [9:34 AM]
Great investigation! Your observations are spot-on. Here's a full breakdown of what's happening and how to fix it.

Root Cause: Two layered problems

This is actually the same underlying problem manifesting differently on each browser. It's caused by the React Router 5 → 7 migration in OCP 4.22, and there's already a known open bug tracking it:

• OU-1342 — "Browser back/fwd buttons are not working on Observe pages" (New, Minor, affects 4.22). Filed in April, confirming that Back is stuck between Alerting tabs and cross-Observe pages — exactly what you see on Firefox.

• OU-1396 — "Not able to return to previous page after clicking inspect in Dashboards" (Verified). This was the same class of bug on the Dashboards page, and it was already fixed via PR #1013.

How the problem works

The monitoring plugin's ReactRouter7Adapter defaults to push when updating URL query params:

ts
const adaptedNavigate = React.useCallback(
  (newLocation, navigateType) => {
    navigate(newLocation, { replace: navigateType === 'replace' });
  },
  [navigate],
);


When in-page state changes (column sorting, aggregate toggling, filter updates) call setSearchParams(newParams) without { replace: true }, each change pushes a new browser history entry. The user's history stack fills with intermediate URL states.

Then when they hit Back:
- Firefox: Gets trapped cycling through these intermediate param states instead of going to the previous page — Back is "stuck" on the same view.
- Chrome: Some of these stale URL states can trigger the console's OAuth flow. The console's handle401 in auth.ts counts auth redirects in sessionStorage — after 3, it navigates to /auth/error?error=redirect_loop_detected, which is the login/auth error page you see.

The proven fix pattern (from PR #1013)

The fix for OU-1396 on the Dashboards page was a one-line change:

diff
- setQueryParams(newParams);
+ setQueryParams(newParams, { replace: true });


For in-page URL state changes (sorting, filtering, toggling) that shouldn't create navigable history entries, replace: true overwrites the current history entry instead of pushing a new one.

Where the same fix needs to be applied

The MetricsPage query sync was already fixed (it uses { replace: true } at line ~1058). But several places in the alert-management-api feature still push history entries for in-page state changes:

1. web/src/features/alert-management-api/pages/alerts-page/AlertsResults.tsx
   - Line ~95: setSearchParams for column changes — no replace: true
   - Line ~135: setSearchParams for aggregate toggle — no replace: true

2. Various navigate() calls across the alerting pages (alert rules, silences) that push history for in-page actions3. The HorizontalNav tabs for Alerting (Alerts / Silences / Alert Rules) — tab switching may not be creating proper pushable history entries after the RR7 migration, which is why Back gets stuck between tabs (the OU-1342 symptom)

The fix approach is to audit every setSearchParams() and navigate() call in the alerting pages and add { replace: true } wherever the action is an in-page state change that the user wouldn't expect to create a navigable history entry.

About the logout issue

You're right that the logout/auth error behaviour is not directly an Observe feature problem. It's a consequence of the console's redirect-loop detection in openshift/console's auth module. The monitoring plugin's history pollution triggers it, but the auth error page itself is a console-side safety mechanism. Fixing the history pollution on the plugin side will prevent the auth error from appearing.

The logout issue you noticed while recording may be a separate console OAuth concern — worth filing separately if it's reproducible outside the Back-button flow.

Suggested next steps

1. Link OU-1694 to OU-1342 — they share the same root cause (broken Back navigation after the RR7 migration). OU-1694 adds the Chrome-specific auth error symptom.
2. Audit all setSearchParams / navigate calls in web/src/features/alert-management-api/ and web/src/features/alerts/ for missing { replace: true }.
3. Apply the PR #1013 pattern — add { replace: true } to every in-page state change. That should fix both the "stuck" behaviour on Firefox and the auth error on Chrome.
4. Test tab navigation — verify that the HorizontalNav tabs for Alerting push proper history entries so Back correctly traverses them.

Would you like me to spin up a workspace to identify and fix all the offending setSearchParams/navigate calls, or would you prefer to work through the audit yourself? I can also link OU-1694 to OU-1342 in Jira if you'd like.

[Observability UI](Opus 4.6:High) AI Generated - Check for accuracy.Quick actions — or @-mention me with your own instructions.Evelyn Tanigawa Murasaki  [10:38 AM]
could you please analyze main, release-5.2, release-5.1, release-4.23 and release-4.22 branches to check if they are all in the same situation?chai-bot  [10:41 AM]
Here's the full cross-branch analysis. Short answer: all five branches have the same core problem — plus the newer ones have an additional layer of it.

Branch structure differences

The project layout differs across branches:4.22:  web/src/components/alerting/AlertsPage.tsx      (old flat layout)
       web/src/components/MetricsPage.tsx
       web/src/react-router-7-adapter.ts

4.23:  web/src/features/alerts/pages/.../AlertsPage.tsx (feature-based layout)
       web/src/features/metrics/pages/MetricsPage.tsx
       web/src/shared/utils/react-router-7-adapter.ts

main/5.2/5.1:  Same as 4.23 PLUS:
       web/src/features/alert-management-api/...        (new alerting feature)


The alert-management-api feature (with AlertsResults.tsx) only exists on main, release-5.2, and release-5.1. It does not exist on release-4.23 or release-4.22.

The systemic issue: shared hooks (ALL branches)

The real root cause is deeper than I initially reported — it's in two shared hooks that are used across every Observe page on every branch:

1. useTableFilters — the useEffect that syncs filter state to the URL calls setSearchParams(...) without { replace: true }. Every filter change pushes a new history entry:

ts
// Identical on ALL 5 branches — no { replace: true }
useEffect(() => {
  setSearchParams?.((prev) => {
    const params = new URLSearchParams(prev);
    Object.entries(filters).forEach(([key, value]) => {
      params.delete(key);
      (Array.isArray(value) ? value : [value])
        .forEach((val) => val && params.append(key, val));
    });
    return params;
  });
}, [filters, setSearchParams]);


2. useTablePagination — updateSearchParams calls setSearchParams(...) without { replace: true }. Every page change pushes a history entry:

ts
// release-4.22 / 4.23 — no options parameter at all
setSearchParams?.((prev) => { ... });

// main / 5.2 / 5.1 — accepts options but callers don't pass replace
updateSearchParams(1, newPerPage);  // onPerPageSelect — no { replace: true }


These two hooks are used by the Alerts, Silences, Alert Rules, and Metrics targets pages on every branch. They are the core cause of the "Back gets stuck" behaviour.

Additional issues on main / release-5.2 / release-5.1 only

The AlertsResults.tsx in the alert-management-api feature has two more setSearchParams calls without { replace: true }:
- saveColumns(...) — column changes push history
- Aggregate toggle onAggregateChange — toggling pushes history

These are on top of the shared hook problem.

What IS already fixed (all branches)

The MetricsPage query sync at line ~1145 (4.22) / ~1058 (main) already uses { replace: true } — this was the PR #1013 fix that was backported to all branches. So the "run a PromQL query" scenario on the Metrics page doesn't push extra history.The ReactRouter7Adapter is identical across main, 5.2, 5.1, and 4.23 (and functionally identical on 4.22 at a different path).

Summary table

                        useTableFilters  useTablePagination  AlertsResults   MetricsPage
                        (no replace)     (no replace)        (no replace)    query sync
main                       ❌               ❌                  ❌            ✅ Fixed
release-5.2                ❌               ❌                  ❌            ✅ Fixed
release-5.1                ❌               ❌                  ❌            ✅ Fixed
release-4.23               ❌               ❌                  N/A           ✅ Fixed
release-4.22               ❌               ❌                  N/A           ✅ Fixed
:x: = missing { replace: true }, needs fix
N/A = feature doesn't exist on that branch

Fix plan

The fix is surgical — add { replace: true } to setSearchParams calls that represent in-page state changes:

1. useTableFilters (all branches) — add { replace: true } to the useEffect:diff
-   setSearchParams?.((prev) => { ... });
+   setSearchParams?.((prev) => { ... }, { replace: true });


2. useTablePagination (all branches) — add { replace: true } to updateSearchParams:diff
-   setSearchParams?.((prev) => { ... });
+   setSearchParams?.((prev) => { ... }, { replace: true });


3. AlertsResults.tsx (main/5.2/5.1 only) — add { replace: true } to saveColumns and aggregate toggle setSearchParams calls.

Fixing the two shared hooks is the high-impact change — it fixes the Back button across every Observe page in one shot.

Would you like me to spin up a workspace to implement and test this fix across all five branches?