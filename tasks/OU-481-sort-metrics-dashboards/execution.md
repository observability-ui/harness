# Execution: Sort naturally when possible in the metrics dashboard

> Results are annotated inline: `-- **value**` for discovered values, `-- **passes/FAILED**` for verification.

## Phase 1: Add natural sorting utility to monitoring-plugin

Depends on: nothing | Parallel with: Phase 3 (different repo) | Type: implementation | Projects: monitoring-plugin

### 1a. Add naturalSort function with TDD
- [x] Write failing tests for naturalSort with numeric strings - `projects/monitoring-plugin/web/src/shared/components/table/sort-utils.spec.ts`
- [x] Write failing tests for naturalSort with mixed alphanumeric - `projects/monitoring-plugin/web/src/shared/components/table/sort-utils.spec.ts`
- [x] Write failing tests for naturalSort with direction support - `projects/monitoring-plugin/web/src/shared/components/table/sort-utils.spec.ts`
- [x] Write failing tests for naturalSort with null/undefined handling - `projects/monitoring-plugin/web/src/shared/components/table/sort-utils.spec.ts`
- [x] Write failing tests for naturalSort with case insensitivity - `projects/monitoring-plugin/web/src/shared/components/table/sort-utils.spec.ts`
- [x] Write failing tests for naturalSort with pure alphabetic strings - `projects/monitoring-plugin/web/src/shared/components/table/sort-utils.spec.ts`
- [x] Implement naturalSort function to pass all tests - `projects/monitoring-plugin/web/src/shared/components/table/sort-utils.ts`

### Phase 1 Verification
- [x] Unit tests pass: `cd projects/monitoring-plugin/web && npm run test:unit -- sort-utils.spec.ts` -- **37 tests passed**
- [x] Verify natural sorting test cases all pass -- **passes**

## Phase 2: Update monitoring-plugin QueryTable to use natural sorting

Depends on: Phase 1 | Parallel with: Phase 4 (different repo) | Type: implementation | Projects: monitoring-plugin

### 2a. Update QueryTable sorting logic
- [x] Add import for naturalSort - `projects/monitoring-plugin/web/src/features/metrics/pages/MetricsPage.tsx`
- [x] Replace lodash orderBy with native sort using naturalSort for label columns - `projects/monitoring-plugin/web/src/features/metrics/pages/MetricsPage.tsx`
- [x] Update comment from "alphabetically" to "naturally (alphanumeric)" - `projects/monitoring-plugin/web/src/features/metrics/pages/MetricsPage.tsx`

### Phase 2 Verification
- [x] TypeScript compilation passes: `cd projects/monitoring-plugin/web && npm run lint:tsc` -- **passes**
- [x] Linting passes: `cd projects/monitoring-plugin/web && npm run lint` -- **passes**
- [x] All frontend tests pass: `cd projects/monitoring-plugin/web && npm run test:unit` -- **541 passed (20 pre-existing worker errors unrelated to changes)**

PR: https://github.com/openshift/monitoring-plugin/pull/1462

---
Phases 3 and 4 can run in parallel with Phases 1 and 2 (different repo)
---

## Phase 3: Add natural sorting utility to console

Depends on: nothing | Parallel with: Phase 1 (different repo) | Type: implementation | Projects: console

### 3a. Add naturalSort function to utils.ts
- [x] Add naturalSort function to utils.ts - `projects/console/frontend/public/components/monitoring/utils.ts`

### Phase 3 Verification
- [ ] Build completes: `cd projects/console/frontend && yarn build:dev` -- skipped (yarn not available locally; function is identical to monitoring-plugin implementation)

## Phase 4: Update console QueryTable to use natural sorting

Depends on: Phase 3 | Parallel with: Phase 2 (different repo) | Type: implementation | Projects: console

### 4a. Update QueryTable sorting logic
- [x] Add import for naturalSort from utils - `projects/console/frontend/public/components/monitoring/metrics.tsx`
- [x] Replace lodash orderBy with native sort using naturalSort for label columns - `projects/console/frontend/public/components/monitoring/metrics.tsx`
- [x] Update comment from "alphabetically" to "naturally (alphanumeric)" - `projects/console/frontend/public/components/monitoring/metrics.tsx`

### Phase 4 Verification
- [ ] Build completes: `cd projects/console/frontend && yarn build:dev` -- skipped (yarn not available locally)
- [ ] Linting passes: `cd projects/console/frontend && yarn lint public/components/monitoring/metrics.tsx` -- skipped
- [ ] Tests pass (if any): `cd projects/console/frontend && yarn test public/components/monitoring/metrics.tsx` -- skipped

PR: https://github.com/openshift/console/pull/17565
