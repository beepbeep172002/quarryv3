# Dashboard date range and charts

Apply `supabase/migrations/20261019130000_add_dashboard_date_range.sql` after the existing application migrations, then deploy the frontend. This adds/replaces one read-only function, grants authenticated callers execution, and refreshes the API schema cache. It does not change tables, balances, or records. No new activity permission is needed: the function checks `DASHBOARD_VIEW` (or manager access) and preserves source-table row-level security.

The dashboard defaults to Today. Presets and custom From/To inputs control every card, insight, chart, and recent-sales row. Open bounds include available dates on that side; reversed dates normalize automatically. Future dates are excluded. Dates use Philippine time.

Sales, volumes, chart series, and recent sales consistently exclude donations. Sales total includes all fees; net sales includes material amount plus DR fees, excluding delivery, Passway, and Kulot fees. GCash, bank, and payment-mix totals separate split-payment portions. Payment allocations are not a collections report: credit use is not new cash, and later receivable collections are excluded. Pending receivables reflect current pending P.O/OFFSET portions from transactions dated in the selected range, not an outstanding balance reconstructed as of the historical end date.

Operational Sales Insights is collapsible and replaces the insight section on Daily Reconciliation. Completed bounded ranges compare net sales against the immediately preceding range of equal calendar length. In-progress ranges and all-dates views do not report growth percentages. A zero/negative reference amount does not produce a growth percentage. Insights describe recorded facts rather than forecasts or causes.

Trend buckets include zero-record periods. Up to 62 calendar days uses daily buckets; longer ranges use monthly buckets, or yearly buckets beyond ten years. Partial first/last buckets cover selected dates only. Product bars show six products plus remaining products combined. The payment donut shows positive allocation shares, with exact values in its legend. Allocation discrepancies are shown above insights. All aggregates and the six recent rows come from one snapshot; obsolete requests are aborted after filter changes.

Check Today, This week, This month, Last month, All dates, and a custom historical range. Confirm the displayed effective dates and partial-period label, expand/collapse insights, review the trend values table, and test an empty range. Product reports, today's ledger, and accounts receivable are separate modules with their own filters.

Validation: `npm test`, `npm run typecheck`, `npm run build`, and `npm run lint`. `scripts/test-data-rpcs.mjs` exercises the SQL in a local in-memory PostgreSQL runtime, including RLS, permissions, reversed/future dates, donation exclusion, split allocations, empty days, and monthly buckets; it never connects to the live database.
