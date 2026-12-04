import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { isAbsolute } from 'node:path';
import { pathToFileURL } from 'node:url';

// Isolated PostgreSQL tests. Install PGlite separately or set
// QUARRY_SQL_TEST_MODULE to its local module entry. Never connects to live data.
const runtime = process.env.QUARRY_SQL_TEST_MODULE || '@electric-sql/pglite';
const { PGlite } = await import(isAbsolute(runtime) ? pathToFileURL(runtime).href : runtime);
const db = new PGlite();
const root = new URL('../', import.meta.url);
const read = name => readFile(new URL(name, root), 'utf8');
const id = n => `00000000-0000-0000-0000-${String(n).padStart(12, '0')}`;
let assertions = 0;
const equal = (actual, expected) => { assert.deepEqual(actual, expected); assertions++; };
const reject = async (fn, pattern) => { await assert.rejects(fn, pattern); assertions++; };
const scalar = async (sql, params = []) => (await db.query(sql, params)).rows[0].result;

try {
  await db.exec(`
    CREATE SCHEMA auth;
    CREATE ROLE authenticated;
    CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
      SELECT NULLIF(current_setting('test.user_id', true), '')::uuid;
    $$;
    CREATE FUNCTION public.is_manager() RETURNS boolean LANGUAGE sql STABLE AS $$
      SELECT COALESCE(current_setting('test.manager', true) = 'yes', false);
    $$;
    CREATE FUNCTION public.has_activity(code text) RETURNS boolean LANGUAGE sql STABLE AS $$
      SELECT code = 'RECONCILIATION_VIEW' AND COALESCE(current_setting('test.reconciliation', true) = 'yes', false);
    $$;
    CREATE TABLE sys_module (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), code text, name text, sort_order int, is_active boolean);
    CREATE TABLE sys_sub_module (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), module_id uuid, code text, name text, nav_section text, sort_order int, is_active boolean);
    CREATE TABLE sys_activity (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), sub_module_id uuid, code text, name text, action text, sort_order int, is_active boolean);
    CREATE TABLE sys_user_group (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), code text);
    CREATE TABLE sys_map_user_group_activity (user_group_id uuid, activity_id uuid, is_active boolean);
    INSERT INTO sys_user_group(code) VALUES ('manager'), ('encoder');
    CREATE TABLE customers (id uuid PRIMARY KEY, name text, contact text, address text, visible_user uuid);
    CREATE TABLE trucks (id uuid PRIMARY KEY, customer_id uuid, plate_number text);
    CREATE TABLE transactions (
      id uuid PRIMARY KEY, customer_id uuid, truck_id uuid, transaction_date date,
      transaction_time time, created_at timestamptz DEFAULT now(), dr_number text,
      material_type text, payment_mode text, split_payment_details jsonb DEFAULT '[]',
      total_amount numeric, amount numeric, dr_capitol numeric DEFAULT 0, volume_m3 numeric,
      visible_user uuid
    );
    CREATE TABLE customer_credit_entries (
      id uuid PRIMARY KEY DEFAULT gen_random_uuid(), customer_id uuid,
      transaction_date date, transaction_type text, credit_amount numeric DEFAULT 0,
      debit_amount numeric DEFAULT 0, status text DEFAULT 'ACTIVE', source_table text, source_id uuid
    );
    CREATE TABLE customer_credit_settlements (id uuid PRIMARY KEY, customer_id uuid, settlement_date date, amount numeric, status text);
    CREATE TABLE receivable_settlements (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), settlement_date date, amount numeric, status text);
    CREATE TABLE expenses (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), expense_date date, amount numeric);
    CREATE TABLE fuel_branches (id uuid PRIMARY KEY, company_name text, name text, is_active boolean);
    CREATE TABLE fuel_inventory_state (branch_id uuid PRIMARY KEY, current_liters numeric, inventory_value numeric);
    CREATE TABLE fuel_purchases (id uuid PRIMARY KEY, branch_id uuid, purchase_date date, liters numeric, total_amount numeric);
    CREATE TABLE fuel_issuances (id uuid PRIMARY KEY, branch_id uuid, issuance_date date, liters numeric, total_value numeric);
    CREATE TABLE fuel_inventory_ledger (
      id uuid PRIMARY KEY DEFAULT gen_random_uuid(), branch_id uuid, movement_date date,
      source_table text, source_id uuid, liters_delta numeric, value_delta numeric
    );
    ALTER TABLE customers ENABLE ROW LEVEL SECURITY;
    ALTER TABLE transactions ENABLE ROW LEVEL SECURITY;
    CREATE POLICY customer_visibility ON customers FOR SELECT TO authenticated USING (visible_user = auth.uid());
    CREATE POLICY transaction_visibility ON transactions FOR SELECT TO authenticated USING (visible_user = auth.uid());
    GRANT USAGE ON SCHEMA public, auth TO authenticated;
    GRANT SELECT ON customers, trucks, transactions TO authenticated;
  `);
  for (const [file, name] of [
    ['supabase/migrations/20260724090000_add_customer_credit_ledger.sql', 'get_transaction_customer_credit_amount'],
    ['supabase/migrations/20260826090000_harden_phase_two_workflows.sql', 'get_transaction_receivable_amount'],
  ]) {
    const sql = await read(file);
    const fn = sql.match(new RegExp(`CREATE OR REPLACE FUNCTION public\\.${name}\\([\\s\\S]*?\\n\\$\\$;`))?.[0];
    assert(fn, `Missing helper ${name}`);
    await db.exec(fn);
  }
  const migration = await read('supabase/migrations/20261019110000_add_paged_ledgers_and_reconciliation.sql');
  await db.exec(migration);
  await db.exec(await read('supabase/migrations/20261019120000_add_daily_sales_insights.sql'));
  await db.exec(migration); // Permission setup and indexes must be safe to rerun.
  equal((await db.query(`SELECT COUNT(*)::int AS result FROM sys_map_user_group_activity`)).rows[0].result, 1);
  const day = (await db.query(`SELECT (now() AT TIME ZONE 'Asia/Manila')::date::text AS day`)).rows[0].day;
  await db.exec(`SET test.user_id = '${id(1)}'`);
  await db.query(`INSERT INTO customers VALUES ($1, 'ACME 100%', '0917', '', $2), ($3, 'Hidden customer', '0922', '', $4)`, [id(10), id(1), id(11), id(2)]);
  await db.query(`INSERT INTO trucks VALUES ($1, $2, 'ABC-123')`, [id(20), id(10)]);
  await db.query(`INSERT INTO transactions
    SELECT md5('page-' || i)::uuid, $1::uuid, $2::uuid, $3::date, '10:00'::time + i * interval '1 second', now(),
      'DR-' || i, CASE WHEN i % 2 = 0 THEN 'G1' ELSE '3/4' END, 'CASH', '[]'::jsonb, 100, 100, 0, 1, $4::uuid
    FROM generate_series(1, 250) i`, [id(10), id(20), day, id(1)]);
  await db.query(`INSERT INTO transactions VALUES ($1,$2,$3,$4,'23:00',now(),'HIDDEN','G1','CASH','[]',999,999,0,1,$5)`, [id(90), id(11), id(20), day, id(2)]);
  await db.exec('SET ROLE authenticated');
  let page = await scalar(`SELECT get_daily_ledger_page($1, '', 'ALL', 'ALL', 2, 10) AS result`, [day]);
  equal(page.rows.length, 10);
  equal(page.total_count, 250);
  equal(page.total_amount, 25000);
  equal(page.total_volume, 250);
  equal(page.rows[0].dr_number, 'DR-240');
  equal(page.products, ['3/4', 'G1']);
  page = await scalar(`SELECT get_daily_ledger_page($1, 'acme 100%', 'CASH', 'G1', 1, 10) AS result`, [day]);
  equal(page.total_count, 125);
  equal(page.total_amount, 12500);
  equal(page.rows[0].customers.name, 'ACME 100%');
  equal((await scalar(`SELECT get_daily_ledger_page($1, 'ABC-123', 'ALL', 'ALL', 1, 1000) AS result`, [day])).rows.length, 100);
  equal((await scalar(`SELECT get_daily_ledger_page($1, '', 'ALL', 'ALL', 999, 10) AS result`, [day])).page, 25);
  equal((await scalar(`SELECT get_daily_ledger_page($1, 'nothing', 'ALL', 'ALL', 999, 10) AS result`, [day])).page, 1);
  equal((await scalar(`SELECT get_customer_page('%', 1, 12) AS result`)).total_count, 1);
  equal((await scalar(`SELECT get_customer_page('', 1, 12) AS result`)).registered_count, 1);
  equal((await scalar(`SELECT get_customer_page($1, 1, 12) AS result`, ["' OR true --"])).total_count, 0);
  await db.exec('RESET ROLE');
  await reject(() => scalar(`SELECT get_daily_reconciliation($1) AS result`, [day]), /Not authorized/);
  await reject(() => scalar(`SELECT get_daily_sales_insights($1) AS result`, [day]), /Not authorized/);
  await db.exec(`SET test.reconciliation = 'yes'`);
  await reject(() => scalar(`SELECT get_daily_reconciliation(($1::date + 1)) AS result`, [day]), /valid business date/);
  await reject(() => scalar(`SELECT get_daily_sales_insights(($1::date + 1)) AS result`, [day]), /valid business date/);
  await db.exec('TRUNCATE transactions');
  await db.query(`INSERT INTO transactions VALUES
    ($1,$4,$5,$6,'10:00',now(),'CASH','G1','CASH','[]',1000,1000,0,1,$7),
    ($2,$4,$5,$6,'11:00',now(),'SPLIT','G1','SPLIT','[{"mode":"CASH","amount":200},{"mode":"CUSTOMER_CREDIT","amount":800}]',1000,1000,0,1,$7),
    ($3,$4,$5,$6,'12:00',now(),'PO','G1','P.O','[]',500,500,0,1,$7)`, [id(101),id(102),id(103),id(10),id(20),day,id(1)]);
  await db.query(`INSERT INTO customer_credit_settlements VALUES ($1,$2,$3,200,'ACTIVE')`, [id(200),id(10),day]);
  await db.query(`INSERT INTO customer_credit_entries(customer_id,transaction_date,transaction_type,credit_amount,debit_amount,source_table,source_id) VALUES
    ($1,$2::date - 1,'ADVANCE_PAYMENT',500,0,NULL,NULL),
    ($1,$2,'PURCHASE_DEDUCTION',0,800,'transactions',$3),
    ($1,$2,'PURCHASE_DEDUCTION',0,200,'customer_credit_settlements',$4)`, [id(10),day,id(102),id(200)]);
  await db.query(`INSERT INTO receivable_settlements(settlement_date,amount,status) VALUES ($1,150,'ACTIVE'),($1,999,'VOIDED')`, [day]);
  await db.query(`INSERT INTO expenses(expense_date,amount) VALUES ($1,70)`, [day]);
  await db.query(`INSERT INTO fuel_branches VALUES ($1,'JAFCOR','Main',true)`, [id(300)]);
  await db.query(`INSERT INTO fuel_purchases VALUES ($1,$2,$3,100,10000)`, [id(301),id(300),day]);
  await db.query(`INSERT INTO fuel_issuances VALUES ($1,$2,$3,20,2000)`, [id(302),id(300),day]);
  await db.query(`INSERT INTO fuel_inventory_state VALUES ($1,100,10000)`, [id(300)]);
  await db.query(`INSERT INTO fuel_inventory_ledger(branch_id,movement_date,source_table,source_id,liters_delta,value_delta) VALUES
    ($1,$2,'fuel_purchases',$3,80,8000),($1,$2,'fuel_purchase_edits',$3,20,2000),
    ($1,$2,'fuel_issuances',$4,-10,-1000),($1,$2,'fuel_issuance_edits',$4,-10,-1000),
    ($1,$2,'fuel_inventory_ledger',$4,20,2000)`, [id(300),day,id(301),id(302)]);
  let report = await scalar(`SELECT get_daily_reconciliation($1) AS result`, [day]);
  equal(report.sales.total, 2500);
  equal(report.sales.direct_collections, 1200);
  equal(report.sales.receivable_collections, 150);
  equal(report.sales.receivables_created, 500);
  equal(report.sales.allocation_mismatches, 0);
  equal(report.credit.closing, -500);
  equal(report.credit.negative_customers, 1);
  equal(report.credit.deduction_mismatches, 0);
  equal(report.fuel.source_mismatches, 0);
  equal(report.fuel.branches[0].liters_difference, 0);
  equal(report.fuel.branches[0].closing_liters, 100);
  report = await scalar(`SELECT get_daily_reconciliation(($1::date - 1)) AS result`, [day]);
  equal(report.is_today, false);
  equal(report.fuel.branches[0].state_liters, null);
  equal(report.fuel.branches[0].liters_difference, null);
  await db.query(`UPDATE customer_credit_entries SET customer_id = $1 WHERE source_id = $2`, [id(11),id(102)]);
  await db.exec('UPDATE fuel_inventory_state SET current_liters=99,inventory_value=9999');
  report = await scalar(`SELECT get_daily_reconciliation($1) AS result`, [day]);
  equal(report.credit.deduction_mismatches, 1); // Wrong customer, even when amounts match.
  equal(report.fuel.branches[0].liters_difference, 1);
  await db.query(`DELETE FROM fuel_inventory_ledger WHERE source_table='fuel_purchase_edits'`);
  equal((await scalar(`SELECT get_daily_reconciliation($1) AS result`, [day])).fuel.source_mismatches, 1);
  await db.query(`UPDATE transactions SET split_payment_details='[{"mode":"CASH","amount":200},{"mode":"CASH","amount":800}]' WHERE id=$1`, [id(102)]);
  equal((await scalar(`SELECT get_daily_reconciliation($1) AS result`, [day])).sales.allocation_mismatches, 1);
  // Sales insights use source payment portions, excluding settlement cash and donations.
  await db.query(`UPDATE transactions SET split_payment_details='[{"mode":"CASH","amount":200},{"mode":"CUSTOMER_CREDIT","amount":800}]' WHERE id=$1`, [id(102)]);
  let insights = await scalar(`SELECT get_daily_sales_insights($1) AS result`, [day]);
  equal(insights.current.transactions, 3);
  equal(insights.current.net_sales, 2500);
  equal(insights.current.direct_payments, 1200);
  equal(insights.current.deferred_payments, 500);
  equal(insights.current.credit_used, 800);
  equal(insights.partial_day, true);
  equal(typeof insights.comparison_cutoff, 'string');
  equal(insights.top_products[0].product, 'G1');
  equal(insights.leading_product_count, 1);
  equal(insights.peak_hours.length, 3); // One transaction in each of three hours: preserve ties.
  await db.query(`INSERT INTO transactions VALUES
    ($1,$7,$8,$9::date - 1,'09:00',now(),'HIST-G1','G1','CASH','[]',1000,1000,0,5,$10),
    ($2,$7,$8,$9::date - 1,'09:30',now(),'HIST-SAND','Sand','SPLIT','[{"mode":"CASH","amount":200},{"mode":"CUSTOMER_CREDIT","amount":450}]',650,500,50,10,$10),
    ($3,$7,$8,$9::date - 1,'09:45',now(),'DONATION','Sand','DONATION','[]',0,9999,0,50,$10),
    ($4,$7,$8,$9::date - 2,'09:00',now(),'PREV','G1','CASH','[]',1000,1000,0,5,$10),
    ($5,$7,$8,$9::date - 3,'09:00',now(),'PREV2','G1','CASH','[]',100,100,0,5,$10),
    ($6,$7,$8,$9::date - 4,'09:00',now(),'PREV3','G1','CASH','[]',400,400,0,5,$10)`, [id(501),id(502),id(503),id(504),id(505),id(506),id(10),id(20),day,id(1)]);
  insights = await scalar(`SELECT get_daily_sales_insights(($1::date - 1)) AS result`, [day]);
  equal(insights.partial_day, false);
  equal(insights.comparison_cutoff, null);
  equal(insights.current.transactions, 2);
  equal(insights.current.net_sales, 1550); // DR fees included, other gross fees excluded.
  equal(insights.current.total_sales, 1650);
  equal(insights.current.volume, 15); // Donation volume is excluded too.
  equal(insights.current.direct_payments, 1200);
  equal(insights.current.credit_used, 450);
  equal(insights.previous.net_sales, 1000);
  equal(insights.comparable_current.net_sales, 1550);
  equal(insights.baseline.active_days, 3);
  equal(Math.round(insights.baseline.average_net_sales * 7), 1500);
  equal(insights.top_products[0].product, 'G1');
  equal(insights.peak_hours, [{ hour: 9, transactions: 2, net_sales: 1550 }]);
  await db.query(`UPDATE transactions SET amount=1000,dr_capitol=0 WHERE id=$1`, [id(502)]);
  equal((await scalar(`SELECT get_daily_sales_insights(($1::date - 1)) AS result`, [day])).leading_product_count, 2);
  // Untimed legacy rows remain in totals but are excluded from today's aligned comparisons.
  await db.query(`INSERT INTO transactions VALUES ($1,$2,$3,$4,NULL,now(),'UNTIMED','G1','CASH','[]',25,25,0,1,$5)`, [id(507),id(10),id(20),day,id(1)]);
  insights = await scalar(`SELECT get_daily_sales_insights($1) AS result`, [day]);
  equal(insights.current.missing_times, 1);
  equal(insights.current.net_sales, 2525);
  const alignedExpected = await scalar(`SELECT COALESCE(SUM(amount+dr_capitol),0)::float AS result FROM transactions WHERE transaction_date=$1 AND transaction_time <= (now() AT TIME ZONE 'Asia/Manila')::time AND payment_mode <> 'DONATION'`, [day]);
  equal(insights.comparable_current.net_sales, alignedExpected);
  insights = await scalar(`SELECT get_daily_sales_insights(($1::date - 20)) AS result`, [day]);
  equal(insights.current.transactions, 0);
  equal(insights.top_products, []);
  equal(insights.peak_hours, []);
  equal(insights.baseline.average_net_sales, 0);
  // Dashboard keeps source RLS, has its own existing permission, and returns aggregates only.
  await db.exec(`ALTER TABLE transactions ADD COLUMN status text DEFAULT 'PAID';
    CREATE OR REPLACE FUNCTION public.has_activity(code text) RETURNS boolean LANGUAGE sql STABLE AS $$
      SELECT (code = 'RECONCILIATION_VIEW' AND COALESCE(current_setting('test.reconciliation', true) = 'yes', false))
        OR (code = 'DASHBOARD_VIEW' AND COALESCE(current_setting('test.dashboard', true) = 'yes', false));
    $$;`);
  const dashboardMigration = await read('supabase/migrations/20261019130000_add_dashboard_date_range.sql');
  await db.exec(dashboardMigration);
  await db.exec(dashboardMigration);
  await reject(() => scalar('SELECT get_sales_dashboard() AS result'), /Not authorized/);
  await db.exec(`SET test.dashboard = 'yes'; SET ROLE authenticated;`);
  let dashboard = await scalar('SELECT get_sales_dashboard($1,$1) AS result', [day]);
  equal(dashboard.totals.net_sales, 2525);
  equal(dashboard.totals.transactions, 4);
  equal(dashboard.partial, true);
  equal(dashboard.has_previous, false);
  equal(dashboard.trend.length, 1);
  equal(dashboard.payments.find(p => p.label === 'CUSTOMER_CREDIT').value, 800);
  equal(dashboard.recent.length, 4);
  dashboard = await scalar('SELECT get_sales_dashboard($1::date - 1,$1::date - 1) AS result', [day]);
  equal(dashboard.totals.net_sales, 2000);
  equal(dashboard.totals.volume, 15); // Donation is excluded everywhere.
  equal(dashboard.totals.transactions, 2);
  equal(dashboard.previous_net_sales, 1000);
  equal(dashboard.has_previous, true);
  equal(dashboard.products.length, 2);
  dashboard = await scalar('SELECT get_sales_dashboard($1::date - 1,$1::date - 4) AS result', [day]);
  equal(dashboard.days, 4); // Reversed dates normalize server-side as well.
  equal(dashboard.trend.length, 4);
  equal(dashboard.totals.net_sales, 3500);
  dashboard = await scalar('SELECT get_sales_dashboard($1::date - 70,$1) AS result', [day]);
  equal(dashboard.bucket, 'month');
  equal(dashboard.trend.reduce((sum, row) => sum + row.value, 0), dashboard.totals.net_sales);
  dashboard = await scalar('SELECT get_sales_dashboard($1::date - 20,$1::date - 18) AS result', [day]);
  equal(dashboard.totals.sales, 0);
  equal(dashboard.trend.map(row => row.value), [0,0,0]);
  equal(dashboard.recent, []);
  await reject(() => scalar('SELECT get_sales_dashboard($1::date + 1,$1::date + 2) AS result', [day]), /valid date range/);
  await db.exec('RESET ROLE');
  await db.query(`UPDATE transactions SET status='PENDING' WHERE id = $1`, [id(102)]);
  // Add a split receivable and a hidden sale; only the visible receivable can affect results.
  await db.query(`UPDATE transactions SET split_payment_details='[{"mode":"P.O","amount":200},{"mode":"BANK_TRANSFER","amount":800}]' WHERE id=$1`, [id(102)]);
  await db.query(`INSERT INTO transactions(id,transaction_date,payment_mode,total_amount,amount,volume_m3,visible_user,status)
    VALUES($1,$2,'CASH',9000,9000,9000,$3,'PENDING')`, [id(999),day,id(2)]);
  await db.exec('SET ROLE authenticated');
  dashboard = await scalar('SELECT get_sales_dashboard($1,$1) AS result', [day]);
  equal(dashboard.totals.net_sales, 2525); // Hidden rows do not enter definer aggregates accidentally.
  equal(dashboard.totals.pending_ar, 200);
  equal(dashboard.payments.find(p => p.label === 'BANK_TRANSFER').value, 800);
  dashboard = await scalar('SELECT get_sales_dashboard(NULL,$1) AS result', [day]);
  equal(dashboard.days, 5);
  equal(dashboard.totals.net_sales, 6025);
  equal(dashboard.has_previous, false);
  equal(dashboard.recent.length, 6);
  await db.exec('RESET ROLE');
  // More than six products must remain bounded without dropping totals.
  await db.query(`INSERT INTO transactions(id,transaction_date,payment_mode,total_amount,amount,volume_m3,visible_user,material_type)
    SELECT md5('chart-product-' || n)::uuid,$1::date,'GCASH',n,n,1,$2::uuid,'Product ' || n FROM generate_series(1,10) n`, [day,id(1)]);
  await db.exec('SET ROLE authenticated');
  dashboard = await scalar('SELECT get_sales_dashboard($1,$1) AS result', [day]);
  equal(dashboard.products.length, 7);
  equal(dashboard.products[6].label, 'Other products');
  equal(dashboard.products.reduce((sum, row) => sum + row.value, 0), dashboard.totals.net_sales);
  equal(dashboard.products.reduce((sum, row) => sum + row.transactions, 0), dashboard.totals.transactions);
  equal(dashboard.recent.length, 6);
  dashboard = await scalar('SELECT get_sales_dashboard($1::date - 4000,$1) AS result', [day]);
  equal(dashboard.bucket, 'year');
  equal(dashboard.trend.reduce((sum, row) => sum + row.value, 0), dashboard.totals.net_sales);
  await db.exec(`SET test.dashboard = ''; SET test.manager = 'yes'`);
  equal((await scalar('SELECT get_sales_dashboard($1,$1) AS result', [day])).totals.transactions, 14);
  await db.exec(`SET test.user_id = ''`);
  await reject(() => scalar('SELECT get_sales_dashboard() AS result'), /Not authorized/);
  // Workforce: imports, permissions, payroll lock/unlock and Expenses posting.
  await db.exec(`
    RESET ROLE;
    CREATE TABLE IF NOT EXISTS auth.users (id uuid PRIMARY KEY);
    INSERT INTO auth.users VALUES ('${id(1)}'), ('${id(2)}') ON CONFLICT DO NOTHING;
    ALTER TABLE sys_module ADD COLUMN IF NOT EXISTS updated_at timestamptz;
    ALTER TABLE sys_sub_module ADD COLUMN IF NOT EXISTS updated_at timestamptz;
    ALTER TABLE sys_activity ADD COLUMN IF NOT EXISTS updated_at timestamptz;
    CREATE OR REPLACE FUNCTION public.set_updated_at() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN NEW.updated_at = now(); RETURN NEW; END; $$;
    CREATE OR REPLACE FUNCTION public.record_audit_log() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RETURN NULL; END; $$;
    CREATE TABLE IF NOT EXISTS expense_categories (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), name text, is_default boolean, "order" int);
    INSERT INTO expense_categories(name, is_default, "order") VALUES ('Salary/Advances', true, 2);
    ALTER TABLE expenses ADD COLUMN IF NOT EXISTS category_id uuid, ADD COLUMN IF NOT EXISTS payee_supplier text,
      ADD COLUMN IF NOT EXISTS description text, ADD COLUMN IF NOT EXISTS source_table text, ADD COLUMN IF NOT EXISTS source_id uuid;
    CREATE UNIQUE INDEX IF NOT EXISTS uq_expenses_source ON expenses(source_table, source_id)
      WHERE source_table IS NOT NULL AND source_id IS NOT NULL;
    CREATE OR REPLACE FUNCTION public.has_activity(code text) RETURNS boolean LANGUAGE sql STABLE AS $$
      SELECT code = ANY(string_to_array(COALESCE(current_setting('test.activities', true), ''), ','));
    $$;
  `);
  const workforce = await read('supabase/migrations/20261029100000_add_workforce_module.sql');
  await db.exec(workforce);
  await db.exec(workforce); // Safe to rerun.
  await db.exec('GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO authenticated');
  const actAs = (activities = [], manager = false) => db.exec(
    `RESET ROLE; SET test.activities = '${activities.join(',')}'; SET test.manager = '${manager ? 'yes' : ''}'; SET test.user_id = '${id(1)}';`,
  );
  const count = async (sql, params = []) => scalar(`SELECT COUNT(*)::int AS result FROM ${sql}`, params);
  await actAs();
  equal(await count(`sys_activity WHERE left(code, 3) = 'WF_'`), 11);
  equal(await count(`sys_sub_module WHERE nav_section LIKE 'workforce-%'`), 5);
  equal(await count(`sys_map_user_group_activity m JOIN sys_activity a ON a.id = m.activity_id
    JOIN sys_user_group g ON g.id = m.user_group_id WHERE g.code = 'manager' AND left(a.code, 3) = 'WF_'`), 11);
  equal((await db.query(`SELECT ot_multiplier::float AS ot, nd_start::text AS nd, punch_dedupe_minutes AS dedupe FROM wf_settings`)).rows,
    [{ ot: 1, nd: '21:00:00', dedupe: 5 }]);
  equal(await count(`wf_shifts WHERE name = 'Day 7AM-4PM'`), 1);
  equal(await count('wf_holidays'), 0); // Never seeded from memory.

  const sha = n => String(n).repeat(64);
  const records = [
    { biometric_id: '00000007', name: 'TESTER, ALPHA', dept: 'NONE', days: [
      { date: '2026-10-01', punches: ['06:47', '19:11'] },
      { date: '2026-10-02', punches: ['07:37', '16:56'] },
    ] },
    { biometric_id: '8', name: 'SAMPLE, BETA', dept: 'QUARRY', days: [{ date: '2026-10-01', punches: ['07:05'] }] },
  ];
  const importFile = (hash, payload) => scalar(`SELECT wf_import_punches('time-master.pdf', $1, $2::jsonb, 3, 1) AS result`, [hash, JSON.stringify(payload)]);
  await db.query(`INSERT INTO wf_employees (biometric_id, full_name) VALUES ('8', 'EXISTING NAME')`);
  await reject(() => importFile(sha(1), records), /Not authorized/);
  await actAs(['WF_ATTENDANCE_IMPORT']);
  let imported = await importFile(sha(1), records);
  equal([imported.employees, imported.employees_created, imported.punches, imported.punches_inserted], [2, 1, 5, 5]);
  equal([imported.date_from, imported.date_to], ['2026-10-01', '2026-10-02']);
  equal((await db.query(`SELECT biometric_id, full_name, department FROM wf_employees ORDER BY biometric_id`)).rows, [
    { biometric_id: '7', full_name: 'TESTER, ALPHA', department: '' },
    { biometric_id: '8', full_name: 'EXISTING NAME', department: '' }, // Existing names are never overwritten.
  ]);
  await reject(() => importFile(sha(1), records), /already imported/);
  imported = await importFile(sha(2), [{ biometric_id: '7', name: 'OTHER SPELLING', dept: '', days: [{ date: '2026-10-02', punches: ['07:37', '16:59'] }] }]);
  equal([imported.employees_created, imported.punches_inserted, imported.punches_skipped], [0, 1, 1]);
  await reject(() => importFile(sha(3), [{ biometric_id: '7', name: '', dept: '', days: [{ date: '2026-10-03', punches: ['25:00'] }] }]), /Invalid punch time/);
  equal(await count('wf_attendance_imports'), 2); // A rejected file leaves nothing behind.
  await reject(() => db.query(`UPDATE wf_punches SET punched_at = punched_at + interval '1 minute'`), /cannot be edited/);

  // Rates and payroll are hidden from attendance-only users.
  await db.query(`INSERT INTO wf_employee_rates (employee_id, daily_rate, effective_from) SELECT id, 610, '2026-01-01' FROM wf_employees`);
  const employeeIds = Object.fromEntries((await db.query(`SELECT biometric_id, id FROM wf_employees`)).rows.map(row => [row.biometric_id, row.id]));
  const period = (await db.query(`INSERT INTO wf_payroll_periods (date_from, date_to) VALUES ('2026-10-01', '2026-10-07') RETURNING id`)).rows[0].id;
  await actAs(['WF_ATTENDANCE_VIEW']);
  await db.exec('SET ROLE authenticated');
  equal([await count('wf_employees'), await count('wf_punches')], [2, 6]);
  equal([await count('wf_employee_rates'), await count('wf_employee_current_rates'), await count('wf_payroll_periods')], [0, 0, 0]);
  await reject(() => db.query(`INSERT INTO wf_punches (employee_id, punched_at) VALUES ($1, '2026-10-05 07:00')`, [employeeIds['7']]), /row-level security/);
  await actAs(['WF_PAYROLL_VIEW']);
  await db.exec('SET ROLE authenticated');
  equal([await count('wf_employee_current_rates'), await count('wf_payroll_periods')], [2, 1]);

  const payLine = (employee, name, basic, ca) => ({
    employee_id: employeeIds[employee], employee_name: name, daily_rate: 610, days: basic / 610, ot_hours: 0, nd_hours: 0,
    reg_holidays: 0, special_holidays_worked: 0, basic_pay: basic, ot_pay: 0, nd_pay: 0, holiday_pay: 0, gross_pay: basic,
    ca_deduction: ca, sss: 0, philhealth: 0, pagibig: 0, other_deductions: 0, net_pay: basic - ca, remarks: '',
  });
  const lines = [payLine('7', 'TESTER, ALPHA', 3660, 500), payLine('8', 'EXISTING NAME', 1220, 0)];
  const save = payload => scalar(`SELECT wf_save_payroll_lines($1, $2::jsonb) AS result`, [period, JSON.stringify(payload)]);
  const lock = () => db.query(`SELECT (wf_lock_payroll($1)).status AS result`, [period]).then(result => result.rows[0].result);
  const unlock = () => db.query(`SELECT (wf_unlock_payroll($1)).status AS result`, [period]).then(result => result.rows[0].result);
  await reject(() => save(lines), /Not authorized/);
  await actAs(['WF_PAYROLL_MANAGE']);
  await reject(() => save([{ ...lines[0], net_pay: 9999 }]), /do not add up/);
  await reject(() => save([{ ...lines[0], employee_id: id(404) }]), /unknown employees/);
  equal(await save(lines), 2);
  equal(await save(lines), 2); // Atomic replace, not append.
  equal(await count('wf_payroll_lines'), 2);
  await db.query(`INSERT INTO wf_cash_advance_entries (employee_id, entry_date, type, amount) VALUES ($1, '2026-09-30', 'advance', 1000)`, [employeeIds['7']]);
  await reject(() => lock(), /Not authorized/);
  await actAs(['WF_PAYROLL_LOCK']);
  equal(await lock(), 'locked');
  equal(await lock(), 'locked'); // Locking twice changes nothing.
  const postedExpense = () => db.query(`SELECT e.amount::float AS amount, c.name AS category, e.source_table
    FROM expenses e JOIN expense_categories c ON c.id = e.category_id WHERE e.source_id = $1`, [period]).then(result => result.rows);
  equal(await postedExpense(), [{ amount: 4380, category: 'Salary/Advances', source_table: 'wf_payroll_periods' }]);
  equal(await scalar(`SELECT expense_id IS NOT NULL AS result FROM wf_payroll_periods WHERE id = $1`, [period]), true);
  const caBalance = () => scalar(`SELECT balance::float AS result FROM wf_cash_advance_balances WHERE employee_id = $1`, [employeeIds['7']]);
  equal(await caBalance(), 500);
  equal(await count(`wf_cash_advance_entries WHERE type = 'deduction'`), 1);
  await actAs(['WF_PAYROLL_MANAGE']);
  await reject(() => save(lines), /locked/);
  await reject(() => db.query(`INSERT INTO wf_timecard_overrides (employee_id, work_date, days_credit, reason) VALUES ($1, '2026-10-03', 1, 'Late fix')`, [employeeIds['7']]), /locked payroll period/);
  await db.query(`INSERT INTO wf_timecard_overrides (employee_id, work_date, days_credit, reason) VALUES ($1, '2026-10-09', 1, 'Forgot out-punch')`, [employeeIds['7']]);
  await reject(() => db.query(`INSERT INTO wf_payroll_periods (date_from, date_to) VALUES ('2026-10-07', '2026-10-13')`), /overlaps/);
  await actAs(['WF_PAYROLL_LOCK']);
  await reject(() => unlock(), /only managers/);
  await actAs([], true);
  equal(await unlock(), 'draft');
  equal(await postedExpense(), []);
  equal(await caBalance(), 1000);
  equal(await count(`wf_cash_advance_entries WHERE type = 'deduction'`), 0);
  equal(await lock(), 'locked');
  equal((await postedExpense()).length, 1);
  await db.exec('RESET ROLE');
  // Default shift: imported employees get it, and existing shiftless employees are backfilled once.
  equal(await count('wf_employees WHERE shift_id IS NULL'), 2);
  const defaultShiftMigration = await read('supabase/migrations/20261030100000_workforce_default_shift.sql');
  await db.exec(defaultShiftMigration);
  await db.exec(defaultShiftMigration);
  const dayShift = await scalar(`SELECT id AS result FROM wf_shifts WHERE name = 'Day 7AM-4PM'`);
  equal(await scalar('SELECT default_shift_id AS result FROM wf_settings'), dayShift);
  equal(await count('wf_employees WHERE shift_id IS NULL'), 0);
  await actAs(['WF_ATTENDANCE_IMPORT']);
  imported = await importFile(sha(4), [{ biometric_id: '00000010', name: 'EXAMPLE, NEW', dept: 'NONE', days: [{ date: '2026-10-15', punches: ['07:00', '16:00'] }] }]);
  equal(imported.employees_created, 1);
  equal(await scalar(`SELECT shift_id AS result FROM wf_employees WHERE biometric_id = '10'`), dayShift);
  await db.exec('RESET ROLE');
  // Charges (cafeteria tab) and the shift schedule.
  const chargesMigration = await read('supabase/migrations/20261115100000_workforce_charges_and_shift_schedule.sql');
  await db.exec(chargesMigration);
  await db.exec(chargesMigration); // Safe to rerun.
  equal(await scalar(`SELECT odd_punch_mode AS result FROM wf_settings`), 'review'); // Odd punches are reviewed by default.
  await reject(() => db.query(`UPDATE wf_settings SET odd_punch_mode = 'guess'`), /check constraint/);
  await db.exec('GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO authenticated');
  const addCharge = (employee, amount, type = 'charge') => db.query(
    `INSERT INTO wf_charge_entries (employee_id, entry_date, type, amount) VALUES ($1, '2026-10-10', $2, $3)`, [employeeIds[employee], type, amount]);
  await actAs(['WF_ATTENDANCE_VIEW']);
  await db.exec('SET ROLE authenticated');
  await reject(() => addCharge('7', 800), /row-level security/);
  await actAs(['WF_CASH_ADVANCE_MANAGE']);
  await db.exec('SET ROLE authenticated');
  await addCharge('7', 800);
  await reject(() => addCharge('7', -800, 'deduction'), /row-level security|violates check/);
  equal(await scalar(`SELECT charge_type AS result FROM wf_charge_entries`), 'Cafeteria');
  const chargeBalance = () => scalar(`SELECT COALESCE((SELECT balance::float FROM wf_charge_balances WHERE employee_id = $1), 0) AS result`, [employeeIds['7']]);
  equal(await chargeBalance(), 800);

  await actAs([], true);
  const period2 = (await db.query(`INSERT INTO wf_payroll_periods (date_from, date_to) VALUES ('2026-10-08', '2026-10-14') RETURNING id`)).rows[0].id;
  const chargedLine = { ...payLine('7', 'TESTER, ALPHA', 1220, 0), charge_deduction: 800, net_pay: 420 };
  const save2 = payload => scalar(`SELECT wf_save_payroll_lines($1, $2::jsonb) AS result`, [period2, JSON.stringify(payload)]);
  const lock2 = () => db.query(`SELECT (wf_lock_payroll($1)).status AS result`, [period2]).then(result => result.rows[0].result);
  const unlock2 = () => db.query(`SELECT (wf_unlock_payroll($1)).status AS result`, [period2]).then(result => result.rows[0].result);
  await reject(() => save2([{ ...chargedLine, net_pay: 1220 }]), /do not add up/);
  equal(await save2([chargedLine]), 1);
  equal(await scalar(`SELECT charge_deduction::float AS result FROM wf_payroll_lines WHERE period_id = $1`, [period2]), 800);
  equal(await lock2(), 'locked');
  equal(await chargeBalance(), 0);
  equal(await scalar(`SELECT amount::float AS result FROM expenses WHERE source_id = $1`, [period2]), 420);
  equal(await unlock2(), 'draft');
  equal(await chargeBalance(), 800);
  equal(await save2([payLine('7', 'TESTER, ALPHA', 1220, 0)]), 1); // Payloads without charges still save.
  equal(await save2([chargedLine]), 1);
  equal(await lock2(), 'locked');

  // Shift schedule: dated changes through RPCs only, never inside a locked payroll.
  await db.exec('RESET ROLE');
  const nightShift = await scalar(`INSERT INTO wf_shifts (name, start_time, end_time, break_start, crosses_midnight)
    VALUES ('Night 7PM-4AM', '19:00', '04:00', '00:00', true) RETURNING id AS result`);
  const setShift = (employees, shift, from) => scalar(`SELECT wf_set_employee_shift($1::uuid[], $2, $3) AS result`, [employees.map(key => employeeIds[key]), shift, from]);
  const scheduleOf = employee => db.query(`SELECT effective_from::text AS starts, shift_id FROM wf_employee_shifts WHERE employee_id = $1 ORDER BY effective_from`, [employeeIds[employee]])
    .then(result => result.rows.map(row => [row.starts, row.shift_id === nightShift ? 'night' : row.shift_id === dayShift ? 'day' : row.shift_id]));
  await actAs(['WF_ATTENDANCE_VIEW']);
  await reject(() => setShift(['7'], nightShift, '2026-10-20'), /Not authorized/);
  await db.exec('SET ROLE authenticated');
  await reject(() => db.query(`INSERT INTO wf_employee_shifts (employee_id, shift_id, effective_from) VALUES ($1, $2, '2026-10-20')`, [employeeIds['7'], nightShift]), /row-level security/);
  equal(await count('wf_employee_shifts'), 0);
  await actAs(['WF_EMPLOYEES_MANAGE']);
  await reject(() => setShift(['7'], nightShift, '2026-10-14'), /locked up to Oct 14, 2026/);
  equal(await setShift(['7', '8'], nightShift, '2026-10-20'), 2);
  equal(await scheduleOf('7'), [['2000-01-01', 'day'], ['2026-10-20', 'night']]); // Earlier days keep the old shift.
  equal(await setShift(['7'], dayShift, '2099-01-05'), 1);
  equal(await setShift(['7'], nightShift, '2099-01-05'), 1); // Same start date replaces, never duplicates.
  equal(await scheduleOf('7'), [['2000-01-01', 'day'], ['2026-10-20', 'night'], ['2099-01-05', 'night']]);
  equal(await scalar(`SELECT shift_id = CASE WHEN (now() AT TIME ZONE 'Asia/Manila')::date >= DATE '2026-10-20' THEN $2::uuid ELSE $3::uuid END AS result
    FROM wf_employees WHERE id = $1`, [employeeIds['7'], nightShift, dayShift]), true); // Current shift follows the schedule.
  const futureRow = await scalar(`SELECT id AS result FROM wf_employee_shifts WHERE employee_id = $1 AND effective_from = '2099-01-05'`, [employeeIds['7']]);
  const baselineRow = await scalar(`SELECT id AS result FROM wf_employee_shifts WHERE employee_id = $1 AND effective_from = '2000-01-01'`, [employeeIds['7']]);
  await db.query(`SELECT wf_remove_employee_shift($1)`, [futureRow]);
  await reject(() => db.query(`SELECT wf_remove_employee_shift($1)`, [baselineRow]), /inside a locked payroll/);
  equal((await scheduleOf('7')).length, 2);
  await db.exec('RESET ROLE');
  await reject(() => db.query(`DELETE FROM wf_shifts WHERE id = $1`, [nightShift]), /foreign key/); // A scheduled shift cannot be deleted.

  // Departments and positions ----------------------------------------------------
  await db.query(`UPDATE wf_employees SET department = 'Stone Crusher', position = 'Welder' WHERE biometric_id = '7'`);
  await db.query(`UPDATE wf_employees SET department = ' stone  crusher', position = 'Helper' WHERE biometric_id = '8'`);
  const departmentsMigration = await read('supabase/migrations/20261120100000_workforce_departments_positions.sql');
  await db.exec(departmentsMigration);
  await db.exec(departmentsMigration); // Safe to rerun.
  await db.exec('GRANT SELECT, INSERT, UPDATE, DELETE ON wf_departments, wf_positions TO authenticated');
  equal(await count('wf_departments'), 1); // Spelling differences count as one department.
  equal((await db.query(`SELECT p.name FROM wf_positions p JOIN wf_departments d ON d.id = p.department_id ORDER BY p.name`)).rows.map(row => row.name), ['Helper', 'Welder']);
  await actAs(['WF_ATTENDANCE_VIEW']);
  await db.exec('SET ROLE authenticated');
  equal(await count('wf_departments'), 1); // Anyone in Workforce can see the list.
  await reject(() => db.query(`INSERT INTO wf_departments (name) VALUES ('Office')`), /row-level security/);
  await actAs(['WF_EMPLOYEES_MANAGE']);
  await db.exec('SET ROLE authenticated');
  const officeId = await scalar(`INSERT INTO wf_departments (name) VALUES ('Office') RETURNING id AS result`);
  await reject(() => db.query(`INSERT INTO wf_departments (name) VALUES (' OFFICE ')`), /unique|duplicate/);
  await db.query(`INSERT INTO wf_positions (department_id, name) VALUES ($1, 'Welder')`, [officeId]); // Same name, other department.
  await reject(() => db.query(`INSERT INTO wf_positions (department_id, name) VALUES ($1, 'welder')`, [officeId]), /unique|duplicate/);
  await db.query(`INSERT INTO wf_positions (department_id, name) VALUES (NULL, 'Driver')`);
  await reject(() => db.query(`INSERT INTO wf_positions (department_id, name) VALUES (NULL, 'DRIVER')`), /unique|duplicate/);
  await db.query(`UPDATE wf_departments SET name = 'Crushing Plant' WHERE name ILIKE 'stone crusher'`);
  equal((await db.query(`SELECT department FROM wf_employees WHERE biometric_id IN ('7', '8') ORDER BY biometric_id`)).rows.map(row => row.department), ['Crushing Plant', 'Crushing Plant']); // Rename reaches employees.
  await db.query(`UPDATE wf_positions SET name = 'Welder Fabricator' WHERE name = 'Welder' AND department_id <> $1`, [officeId]);
  equal(await scalar(`SELECT position AS result FROM wf_employees WHERE biometric_id = '7'`), 'Welder Fabricator');
  await db.query(`UPDATE wf_positions SET name = 'Office Welder' WHERE department_id = $1`, [officeId]);
  equal(await scalar(`SELECT position AS result FROM wf_employees WHERE biometric_id = '7'`), 'Welder Fabricator'); // Other departments are not touched.
  await db.query(`DELETE FROM wf_departments WHERE id = $1`, [officeId]);
  equal(await count('wf_positions WHERE department_id IS NOT NULL'), 2); // Its positions go with it.
  await db.exec('RESET ROLE');

  // Late / early-out deduction -------------------------------------------------------
  const lateMigration = await read('supabase/migrations/20261204100000_workforce_late_early_out.sql');
  await db.exec(lateMigration);
  await db.exec(lateMigration); // Safe to rerun.
  equal((await db.query(`SELECT late_grace_minutes AS late, early_out_grace_minutes AS early FROM wf_settings`)).rows, [{ late: 10, early: 10 }]);
  await reject(() => db.query(`UPDATE wf_settings SET late_grace_minutes = 0`), /check constraint/);
  await db.query(`UPDATE wf_settings SET late_grace_minutes = NULL`); // Rule off.
  await db.query(`UPDATE wf_settings SET late_grace_minutes = 10`);
  await actAs([], true);
  const period3 = (await db.query(`INSERT INTO wf_payroll_periods (date_from, date_to) VALUES ('2026-11-01', '2026-11-07') RETURNING id`)).rows[0].id;
  const save3 = payload => scalar(`SELECT wf_save_payroll_lines($1, $2::jsonb) AS result`, [period3, JSON.stringify(payload)]);
  const lateLine = { ...payLine('7', 'TESTER, ALPHA', 1220, 0), late_hours: 1, late_deduction: 76.25, gross_pay: 1143.75, net_pay: 1143.75 };
  await reject(() => save3([{ ...lateLine, gross_pay: 1220, net_pay: 1220 }]), /do not add up/); // Late must come off the gross.
  await reject(() => save3([{ ...lateLine, late_deduction: -76.25, gross_pay: 1296.25, net_pay: 1296.25 }]), /do not add up/);
  equal(await save3([lateLine]), 1);
  equal((await db.query(`SELECT late_hours::float AS hours, late_deduction::float AS amount, gross_pay::float AS gross FROM wf_payroll_lines WHERE period_id = $1`, [period3])).rows,
    [{ hours: 1, amount: 76.25, gross: 1143.75 }]);
  equal(await save3([payLine('7', 'TESTER, ALPHA', 1220, 0)]), 1); // Payloads without late hours still save.
  equal(await scalar(`SELECT late_hours::float AS result FROM wf_payroll_lines WHERE period_id = $1`, [period3]), 0);
  await db.exec('RESET ROLE');
  console.log(`Passed ${assertions} isolated PostgreSQL assertions (paging, permissions, reconciliation, sales insights, dashboard ranges, workforce payroll, default shifts, charges, shift schedules, departments, and late / early-out).`);
} finally {
  await db.close();
}
