# Database pages and daily reconciliation

Apply pending Supabase migrations in timestamp order before deploying this frontend. The new endpoints live in `20261019110000_add_paged_ledgers_and_reconciliation.sql`; the preceding negative-credit migration remains required for the requested credit behavior.

## Server-side lists

Today's Ledger and Customer Masterlist fetch a bounded page (10 and 12 rows). Search and filters run in PostgreSQL. Searches treat percent signs, quotes, and underscores literally. Counts, ledger amounts, and volumes cover all matching records, including rows outside the current page. Product choices cover all visible products for the chosen business date. Requests for an obsolete last page clamp to the current last page, including after deletions. Search resets the page and is debounced; obsolete requests are aborted. Errors have a retry control instead of presenting a failed request as an empty list.

List RPCs use SECURITY INVOKER and existing row-level security. Page size is capped at 100. Supporting indexes cover date/order, customer order, and reconciliation source lookups.

## Reconciliation

Access requires `RECONCILIATION_VIEW` or the existing database manager role. The migration adds the activity to Access Control and grants it to the manager group. This permission intentionally permits an aggregate review across financial and fuel modules. Other groups require an explicit grant. The read-only SECURITY DEFINER RPC checks the permission before querying source tables, returns one statement snapshot, and never adjusts balances.

Dates use Asia/Manila. Sales include payment-mode allocations; collections combine direct CASH/GCASH/BANK_TRANSFER portions and active receivable payments received on the selected date. Using customer credit is not counted again as cash received. Expenses are recorded amounts, not a physical cash count.

Checks compare individual transaction allocations, expected credit deductions against active source entries (including customer/date), and current fuel purchase/issuance rows against original movements plus edit corrections. Per-record mismatch counts prevent opposite differences from masking one another. Negative customer credit is valid.

Fuel opening and closing totals include every movement, including reversals and corrections. They are grouped by transaction date, so later backdated records can restate historical results. Inventory snapshot comparisons run only for today, since the stored snapshot is current. Fuel source record totals include reversed records; reversal movements are reflected in inventory. The screen clearly distinguishes these quantities. Source issue lists are limited to 50 per category; counts cover all issues.

## Validation and rollout

`npm test`, `npm run typecheck`, and `npm run build` cover frontend changes. `scripts/test-data-rpcs.mjs` contains isolated PostgreSQL assertions for pagination, literal search, row-level visibility, permission rejection, negative credit, edit corrections/reversals, and inventory drift. It creates an in-memory database and does not connect to production.

The SQL test requires the optional `@electric-sql/pglite` runtime. Install it locally without saving a dependency (`npm install --no-save --package-lock=false @electric-sql/pglite`) and run `node scripts/test-data-rpcs.mjs`. Alternatively set `QUARRY_SQL_TEST_MODULE` to an existing local PGlite module entry before running the script. The dependency is not required by the application.

Before rollout, execute the SQL tests, apply migrations to a test Supabase project, check the screen with both a manager and an unprivileged account, and compare a known business date against existing ledgers. No migrations or financial records have been applied to a live database by this change.

## Daily Sales Insights

Dashboard update: the visible insight panel now lives in Dashboard as collapsible **Operational Sales Insights**, driven by the dashboard-wide date range and the new `20261019130000_add_dashboard_date_range.sql` function. See [dashboard-date-range.md](dashboard-date-range.md) for current behavior and rollout. The description below documents the older daily RPC retained for compatibility; it is no longer called by the visible dashboard or reconciliation page.

Apply `20261019120000_add_daily_sales_insights.sql` before using the new insight panel. It adds one read-only aggregate RPC using the existing reconciliation permission; it does not create indexes, change tables, or update records. An insight-loading error does not block the reconciliation screen.

The panel uses deterministic calculations, not an external AI service. Net-sales comparisons and product shares include DR fees but exclude delivery/Passway/Kulot fees. Donation rows are excluded from counts, volume, product rankings, and comparison amounts. Payment shares use gross sales including fees and exclude receivable settlement receipts from other transactions, preventing double counting.

Today is compared with each previous date through the same current Manila posting time. Historical selected dates use full business days. The seven-day average uses all seven calendar days, including zero-record dates, and requires at least three dates with recorded activity before displaying a comparison. Missing posting times are excluded from time-aligned comparisons and disclosed. Zero/negative comparison amounts do not produce growth percentages. Peak posting hours and top products preserve ties. Posting-hour findings describe encoding activity, not actual dispatch times. The insight snapshot time is shown separately from reconciliation because these are separate read requests.
