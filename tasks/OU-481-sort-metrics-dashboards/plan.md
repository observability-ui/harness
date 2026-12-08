# Plan: Sort naturally when possible in the metrics dashboard

## Problem

The metrics query browser results table currently sorts columns lexicographically (alphabetically), which produces incorrect ordering for columns containing numeric values. For example, values like "1", "2", "10", "20" are sorted as "1", "10", "2", "20" instead of the expected natural order "1", "2", "10", "20".

This affects user experience when working with metric labels that contain numbers, memory values, CPU counts, port numbers, or any other numeric data in the query results table.

This issue exists in **two** locations:
- **monitoring-plugin** (main branch) - the dynamic plugin for OCP 4.14+
- **console** (release-4.14 branch) - the built-in console metrics UI for OCP 4.14

Related upstream issue: https://github.com/openshift/console/issues/13543

## Current State

| Component | File / Location | Current Behavior |
| --------- | --------------- | ---------------- |
| monitoring-plugin QueryTable sorting | `projects/monitoring-plugin/web/src/features/metrics/pages/MetricsPage.tsx:769-780` | Value column sorted numerically; all other columns sorted alphabetically using lodash `orderBy` with string index |
| monitoring-plugin sort utilities | `projects/monitoring-plugin/web/src/shared/components/table/sort-utils.ts:1-11` | `localeCompareSort` uses `localeCompare` with `{ sensitivity: 'base' }` but not `{ numeric: true }` |
| console QueryTable sorting | `projects/console/frontend/public/components/monitoring/metrics.tsx:434-445` (release-4.14) | Value column sorted numerically; all other columns sorted alphabetically using lodash `orderBy` with string index |
| console utilities | `projects/console/frontend/public/components/monitoring/utils.ts` (release-4.14) | No natural sorting utility function exists |

**Note:** On console main branch, the metrics QueryTable has been removed (moved to monitoring-plugin), so console only needs the fix on release-4.14.

## Changes

### Phase 1: Add natural sorting utility to monitoring-plugin

**Dependency:** None
**Parallel with:** Phase 3 (different repo)

#### Files Modified

| File | Change |
| ---- | ------ |
| `projects/monitoring-plugin/web/src/shared/components/table/sort-utils.ts` | Add `naturalSort` function for natural/alphanumeric sorting |
| `projects/monitoring-plugin/web/src/shared/components/table/sort-utils.spec.ts` | Add comprehensive unit tests for `naturalSort` function |

#### Details

Add a new `naturalSort` function to the sort utilities that uses `localeCompare` with the `numeric: true` option to enable natural sorting. This follows the same pattern as the existing `alphanumericCompare` in perses-dashboards but adds direction support and null/undefined handling consistent with `localeCompareSort`.

**New function signature:**
```typescript
export const naturalSort = (
  a: string | undefined | null,
  b: string | undefined | null,
  direction: 'asc' | 'desc',
): number
```

**Implementation approach:**
```typescript
export const naturalSort = (
  a: string | undefined | null,
  b: string | undefined | null,
  direction: 'asc' | 'desc',
): number =>
  (a ?? '').localeCompare(b ?? '', undefined, { 
    sensitivity: 'base', 
    numeric: true 
  }) * (direction === 'asc' ? 1 : -1) || 0;
```

**Test cases to add:**
- Numeric strings: `['1', '2', '10', '20']` should sort as `['1', '2', '10', '20']` not `['1', '10', '2', '20']`
- Mixed alphanumeric: `['file1', 'file10', 'file2']` should sort as `['file1', 'file2', 'file10']`
- Direction: verify both `asc` and `desc` work correctly with numeric sorting
- Null/undefined handling: consistent with `localeCompareSort`
- Case insensitivity: `'File1'` and `'file1'` should be treated as equal
- Pure alphabetic: `['apple', 'banana', 'cherry']` should still sort correctly

#### Phase 1 Verification

```bash
cd projects/monitoring-plugin/web
npm run test:unit -- sort-utils.spec.ts
```

Expected: All new tests pass, including natural sorting test cases.

### Phase 2: Update monitoring-plugin QueryTable to use natural sorting

**Dependency:** Phase 1
**Parallel with:** Phase 4 (different repo)

#### Files Modified

| File | Change |
| ---- | ------ |
| `projects/monitoring-plugin/web/src/features/metrics/pages/MetricsPage.tsx` | Update QueryTable sorting logic to use natural sort for all columns |

#### Details

Update the sorting logic in the `QueryTable` component's `tableData` useMemo hook (lines 769-780) to apply natural sorting to all columns, not just the Value column.

**Current implementation (lines 769-780):**
```typescript
if (sortBy) {
  // Sort Values column numerically and sort all the other columns alphabetically
  const valuesColIndex = allLabelKeys.length + 1;
  const sort =
    sortBy.index === valuesColIndex
      ? (cells) => {
          const v = Number(cells[valuesColIndex]);
          return Number.isNaN(v) ? 0 : v;
        }
      : `${sortBy.index}`;
  rows = _.orderBy(rows, [sort], [sortBy.direction]);
}
```

**New implementation:**
```typescript
if (sortBy) {
  const valuesColIndex = allLabelKeys.length + 1;
  
  if (sortBy.index === valuesColIndex) {
    // Sort Values column numerically
    rows = rows.sort((a, b) => {
      const aVal = Number(a[valuesColIndex]);
      const bVal = Number(b[valuesColIndex]);
      const aNum = Number.isNaN(aVal) ? 0 : aVal;
      const bNum = Number.isNaN(bVal) ? 0 : bVal;
      return (aNum - bNum) * (sortBy.direction === 'asc' ? 1 : -1);
    });
  } else {
    // Sort all other columns naturally (handles numeric strings correctly)
    rows = rows.sort((a, b) => {
      const aVal = String(a[sortBy.index] ?? '');
      const bVal = String(b[sortBy.index] ?? '');
      return naturalSort(aVal, bVal, sortBy.direction);
    });
  }
}
```

**Required import addition (around line 48):**
```typescript
import { naturalSort } from '@/shared/components/table/sort-utils';
```

**Comment update:**
Update the existing comment from "Sort Values column numerically and sort all the other columns alphabetically" to "Sort all columns naturally (alphanumeric)"

#### Phase 2 Verification

```bash
cd projects/monitoring-plugin/web
npm run lint:tsc
npm run lint
npm run test:unit
```

Expected: TypeScript compiles, linting passes, all tests pass.

---

### Phase 3: Add natural sorting utility to console

**Dependency:** None
**Parallel with:** Phase 1 (different repo)

#### Files Modified

| File | Change |
| ---- | ------ |
| `projects/console/frontend/public/components/monitoring/utils.ts` | Add `naturalSort` function for natural/alphanumeric sorting |

#### Details

Add a `naturalSort` utility function to the console monitoring utils. Since console release-4.14 doesn't have a dedicated sort-utils file, we'll add it to the existing utils.ts file.

**Function to add (at the end of utils.ts):**
```typescript
/**
 * Natural/alphanumeric sort comparison function.
 * Sorts strings containing numbers in their numeric order rather than lexicographic order.
 * E.g., ['1', '2', '10', '20'] sorts as ['1', '2', '10', '20'] not ['1', '10', '2', '20']
 */
export const naturalSort = (
  a: string | undefined | null,
  b: string | undefined | null,
  direction: 'asc' | 'desc',
): number =>
  (a ?? '').localeCompare(b ?? '', undefined, { 
    sensitivity: 'base', 
    numeric: true 
  }) * (direction === 'asc' ? 1 : -1) || 0;
```

**No unit tests required for console** - console release-4.14 uses a different testing setup and doesn't have Jest tests for utilities. The function is simple and will be tested via the monitoring-plugin tests (same implementation).

#### Phase 3 Verification

```bash
cd projects/console/frontend
yarn build:dev
```

Expected: Build completes without errors.

### Phase 4: Update console QueryTable to use natural sorting

**Dependency:** Phase 3
**Parallel with:** Phase 2 (different repo)

#### Files Modified

| File | Change |
| ---- | ------ |
| `projects/console/frontend/public/components/monitoring/metrics.tsx` | Update QueryTable sorting logic to use natural sort for all columns |

#### Details

Update the sorting logic in the `QueryTable` component (lines 434-445) to apply natural sorting to all columns, not just the Value column.

**Current implementation (lines 434-445):**
```typescript
if (sortBy) {
  // Sort Values column numerically and sort all the other columns alphabetically
  const valuesColIndex = allLabelKeys.length + 1;
  const sort =
    sortBy.index === valuesColIndex
      ? (cells) => {
          const v = Number(cells[valuesColIndex]);
          return Number.isNaN(v) ? 0 : v;
        }
      : `${sortBy.index}`;
  rows = _.orderBy(rows, [sort], [sortBy.direction]);
}
```

**New implementation:**
```typescript
if (sortBy) {
  const valuesColIndex = allLabelKeys.length + 1;
  
  if (sortBy.index === valuesColIndex) {
    // Sort Values column numerically
    rows = rows.sort((a, b) => {
      const aVal = Number(a[valuesColIndex]);
      const bVal = Number(b[valuesColIndex]);
      const aNum = Number.isNaN(aVal) ? 0 : aVal;
      const bNum = Number.isNaN(bVal) ? 0 : bVal;
      return (aNum - bNum) * (sortBy.direction === 'asc' ? 1 : -1);
    });
  } else {
    // Sort all other columns naturally (handles numeric strings correctly)
    rows = rows.sort((a, b) => {
      const aVal = String(a[sortBy.index] ?? '');
      const bVal = String(b[sortBy.index] ?? '');
      return naturalSort(aVal, bVal, sortBy.direction);
    });
  }
}
```

**Required import addition (around line 72):**
```typescript
import { naturalSort } from './utils';
```

**Comment update:**
Update the existing comment from "Sort Values column numerically and sort all the other columns alphabetically" to "Sort all columns naturally (alphanumeric)"

#### Phase 4 Verification

```bash
cd projects/console/frontend
yarn build:dev
yarn lint public/components/monitoring/metrics.tsx
yarn test public/components/monitoring/metrics.tsx
```

Expected: Build completes, linting passes, tests pass (if any).

## PR Strategy

| PR | Repository | Branch | Description | Dependencies |
| -- | ---------- | ------ | ----------- | ------------ |
| 1  | monitoring-plugin | main | Add natural sorting to metrics query table columns | None |
| 2  | console | release-4.14 | Add natural sorting to metrics query table columns | None |

**PR 1 (monitoring-plugin main):**
- New `naturalSort` utility function with comprehensive tests
- Updated QueryTable sorting logic in MetricsPage.tsx
- Updated comment describing the sorting behavior

**PR 2 (console release-4.14):**
- New `naturalSort` utility function in utils.ts
- Updated QueryTable sorting logic in metrics.tsx
- Updated comment describing the sorting behavior

**Note:** Both PRs can be developed and reviewed in parallel since they touch different repositories. They are functionally identical changes but in different codebases.

## Verification

End-to-end verification mapped to acceptance criteria:

- **Acceptance criterion: The metrics table columns that have numeric values can be sorted naturally**
  
  **For monitoring-plugin (OCP 4.14+ with COO/CMO):**
  - Navigate to Observe → Metrics
  - Execute query: `up` (returns many series with numeric labels like `instance` with port numbers)
  - Click on any label column header to sort ascending
  - Verify numeric values appear in natural order (e.g., ports: 9090, 9091, 9100 not 9090, 9100, 9091)
  - Click column header again to sort descending
  - Verify reverse natural order is maintained
  - Test with different queries that have various numeric label patterns
  - Verify alphabetic labels still sort correctly (e.g., job names, namespaces)
  
  **For console release-4.14 (OCP 4.14 built-in console):**
  - Same verification steps as above
  - Verify in OCP 4.14 cluster without COO/CMO (built-in console metrics)
  - Confirm natural sorting works for both admin and developer perspectives

## Risks

| Risk | Impact | Mitigation |
| ---- | ------ | ---------- |
| Performance degradation for large result sets | Slower table rendering for queries with many results | The `localeCompare` with `numeric: true` has minimal performance impact. If issues arise, can add memoization or virtualization |
| Breaking change to existing user expectations | Users accustomed to alphabetical sort might be confused | This is actually a bug fix - natural sorting is the expected behavior. Document in PR description |
| Browser compatibility with `localeCompare` options | Older browsers might not support `numeric` option | The `numeric` option is widely supported (Chrome 24+, Firefox 29+, Safari 10+), and OpenShift Console already requires modern browsers |
| Different sorting behavior between Value column and label columns | Inconsistent UX if Value column uses different numeric conversion | Both will produce correct numeric ordering - Value column converts to Number, label columns use natural sort. End result is consistent for users |
| Console release-4.14 branch divergence | Changes to release branch might conflict with future backports | Release-4.14 is a stable branch, so conflicts are unlikely. Document the change clearly in commit message |
| Maintaining two implementations | Bug fixes need to be applied to both repos | The implementations are intentionally identical, making it easy to port fixes. Monitoring-plugin is the primary implementation going forward |
