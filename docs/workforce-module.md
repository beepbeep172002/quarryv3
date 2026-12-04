# Workforce module (attendance + payroll)

Phase 3 adds a **Workforce** group to the sidebar with five pages: Employees, Attendance, Payroll,
Cash Advances, and Pay Rules & Holidays. Every rule defaults to the client's current manual process
and can be changed in **Pay Rules & Holidays** or per shift.

- Migration: `supabase/migrations/20261029100000_add_workforce_module.sql`
- Pure logic (unit tested): `src/lib/workforce/biometricParser.ts`, `timecard.ts`, `payroll.ts`
- Screens: `src/components/workforce/*`
- SQL tests: `scripts/test-data-rpcs.mjs` (workforce section)

## Permissions (module WORKFORCE)

| Sub-module | Activities |
| --- | --- |
| Employees | `WF_EMPLOYEES_VIEW`, `WF_EMPLOYEES_MANAGE` |
| Attendance | `WF_ATTENDANCE_VIEW`, `WF_ATTENDANCE_IMPORT`, `WF_ATTENDANCE_ADJUST` |
| Payroll | `WF_PAYROLL_VIEW`, `WF_PAYROLL_MANAGE`, `WF_PAYROLL_LOCK` |
| Cash Advances | `WF_CASH_ADVANCE_VIEW`, `WF_CASH_ADVANCE_MANAGE` |
| Settings | `WF_SETTINGS_MANAGE` |

The `manager` group gets all of them. Notes:

- **Daily rates** live in `wf_employee_rates`, readable only by payroll users (`WF_PAYROLL_*`),
  `WF_EMPLOYEES_MANAGE` and managers. Attendance-only users can see names and punches but never rates.
  `wf_employee_current_rates` is a `security_invoker` view, so the same rule applies to it.
- Payroll periods and lines are readable only with `WF_PAYROLL_*` or manager.
- Punches are written only by `wf_import_punches`, and a trigger blocks every update.
- Payroll lines and payroll C.A deductions are written only by the RPCs.
- Unlocking a payroll needs a manager (`is_manager()`).
- **Departments & Positions** uses the Employees activities: `WF_EMPLOYEES_VIEW` to see the page,
  `WF_EMPLOYEES_MANAGE` (or manager) to change the lists.

## How the biometric import works

Source: the **Time Master Timekeeping System** PDF, one employee per page:

```
ID No. : 00000002   Dept. : NONE
Name : DAVID, ALBERT
2026-10-01  07:05  12:01  12:58  16:10
```

1. The user picks the PDF in **Attendance › Import**. Nothing leaves the browser yet.
2. pdf.js (`pdfjs-dist`, loaded on demand only in this flow) extracts the text of every page.
   Text items are grouped into lines by their y position (±2) and sorted left to right.
3. `parseTimeMasterPages` reads each page:
   - `ID No.`, `Dept.` and `Name` from the header. The ID loses its leading zeros (`00000002` → `2`).
   - Every line after the header that starts with a `YYYY-MM-DD` date becomes a day; all `HH:MM`
     values after the date are that day's punches, **in order**. The am IN / am OUT / pm IN / pm OUT /
     OT IN / OT OUT column headers are ignored because the device fills punches left to right.
   - Dates printed above the header (print date, report range) are never read as punches.
   - A page with no `ID No.` is reported as unparsed. Lines with a date plus unexpected words, and
     days with more than 6 punches, are listed as warnings.
   - Pages with the same ID are merged.
4. The preview shows the period, employees found, **new** employees (IDs not in the masterlist),
   punch count, unparsed pages, warnings, and whether the exact file was imported before.
5. **Confirm** calls `wf_import_punches`, which in one transaction:
   - rejects the file if its SHA-256 was imported before;
   - creates missing employees by biometric ID with no rate and **never renames existing ones**
     (the device spells names differently from the Excel sheets, e.g. "SARMIENTO, ORLANDO");
   - inserts punches with `ON CONFLICT DO NOTHING`, so overlapping files only add new punches;
   - records the import (period, counts, who imported it) and returns a summary.

The biometric ID is always the matching key.

## Timecard rules (per employee, per day)

Implemented in `src/lib/workforce/timecard.ts`. Setting names are in brackets.

| # | Rule | Setting |
| - | --- | --- |
| 1 | Punches within N minutes of the previous kept punch are one tap. First punch = in, last punch = out. | Duplicate tap window, default 5 min (`punch_dedupe_minutes`) |
| 2 | Night shifts: punches before the midpoint of the off-duty gap belong to the previous work date (19:00–04:00 → cutoff 11:30). After a night shift followed by a day shift, the cutoff is halfway between the night's end and the day's start (04:00 / 07:00 → 05:30). | Shift: crosses midnight (`crosses_midnight`) |
| 3 | Effective start = later of first punch and shift start. Early arrival earns nothing. | Shift start (`start_time`, default 07:00) |
| 4 | Worked = last punch − effective start − the part of the break window that was covered. | Shift break start and minutes (`break_start` 12:00, `break_minutes` 60) |
| 5 | Day credit: 1 if worked ≥ threshold, 0.5 if worked > 0, else 0. | Shift full-day threshold (`half_day_min_hours`, default 5) |
| 6 | OT (OT-eligible daily employees only): OT start = later of shift end and effective start + 8 h + break. OT = last punch − OT start, rounded. Late arrival pushes OT later (OT = work beyond 8 hours). | Shift OT rounding (`ot_rounding`: nearest hour (default), whole hours, half hours, exact); employee `ot_eligible` |
| 7 | ND hours = overlap of [effective start, last punch] with the ND window, counted in whole hours only (21:00 start, first hour credited at 22:00, per the client's Employee Information sheet). | ND window (`nd_start` 21:00, `nd_end` 06:00) |
| 8 | **Late / early out** (client note, Nov 27): first punch N minutes or more after the shift start, or last punch N minutes or more before the shift end, takes **1 hour** off (each hour started when it is over an hour: 1h 20m late = 2 h; at most 8 h a day). Full days of daily-pay employees only; a half day is already paid as half. A timecard override of the day clears it. Shown as a red dot on Timecards and as **Late hrs** in the payroll register. | `late_grace_minutes`, `early_out_grace_minutes`, default **10**; empty = off |
| 9 | Exceptions credit 0 until someone overrides them: single punch, odd punch count ("missing out-punch"), punches but no shift. Employees with no rate are flagged on Employees, Timecards (for users who may see rates) and the payroll register. | 3 or 5 punches in a day (`odd_punch_mode`): **Review first** (default) or **Count first in to last out**. A single punch is always reviewed. |
| 10 | An override replaces any of days / OT / ND for that date. A reason is required. Overrides are blocked inside locked payroll periods. | `wf_timecard_overrides` |
| 11 | Fixed-pay employees (guards, office staff): days = calendar days in the period, no OT. ND is still computed. | Employee `pay_type = 'fixed'` |
| 12 | Each date uses the shift in effect that day: the latest shift-schedule row starting on or before it, else the employee's current shift. | `wf_employee_shifts` (see Shift schedule) |

Synthetic cases verified by tests (Day 7AM–4PM, nearest-hour OT):

| Punches | Days | OT | ND |
| --- | --- | --- | --- |
| 06:47 → 19:11 | 1 | 3 | 0 |
| 07:37 → 16:56 | 1 | 0 (OT starts 16:37) | 0 |
| 07:01 → 11:59 | 0.5 | 0 | 0 |
| 07:59 → 17:33 | 1 | 1 | 0 |
| 15:41 → 23:56 | 1 | 0 | 2 (from 21:00, whole hours) |
| 07:37 → 23:54 | 1 | 7 | 2 |
| 07:05, 07:06, 17:24 | two punches after dedupe | | |
| 06:56 only | exception, 0 | | |

**Period summary** (the Attendance.xlsx totals): NO. OF DAYS, NO. OT, NIGHT DIFF, REG HOLIDAY,
SPECIAL HOLIDAY.

- Regular holidays: every regular holiday in the period counts for **daily** employees who have at least
  one credited day in the period. Working on the holiday also credits the day, so it pays 200%.
- Special days: only the days actually worked count (sum of day credits on special days).

## Payroll rules

Implemented in `src/lib/workforce/payroll.ts`, mirroring Salary.xlsx.

| Column | Formula | Setting |
| --- | --- | --- |
| RATE PER HR | rate ÷ 8 | — |
| WEEKLY PAY | days × rate | — |
| O.T PAY | OT hrs × rate per hr × OT multiplier | `ot_multiplier`, default **1.00** |
| NIGHT DIF PAY | ND hrs × rate per hr × ND rate | `nd_rate`, default 10% |
| HOLIDAY PAY | reg holidays × rate + special worked × rate × premium | `special_holiday_premium`, default 30% |
| LATE/EARLY OUT | late hrs × rate per hr (taken off) | timecard rule 8; editable in the register |
| TOTAL SALARY | weekly + O.T + night dif + holiday − late/early out | — |
| C.A deduction | prefilled: min(C.A balance, employee's per-payroll amount); blank per-payroll = whole balance up to what is left of the pay | employee `ca_deduction_per_payroll` |
| Charges | prefilled: min(open charges balance as of the period end, pay left after C.A and kept deductions); the rest carries over | `wf_charge_entries` |
| NET SALARY | total − C.A − charges − SSS − PhilHealth − Pag-IBIG − other | — |

Every amount is rounded to 2 decimals; gross is the sum of the rounded parts. The rate used is the one
in effect on the last day of the period, and each payroll line keeps a copy of it.

**Law vs. current practice.** Settings shows an amber note when a rule is below the Labor Code:
OT ×1.00 (law ×1.25), ND rate under 10%, ND window starting after 22:00 or ending before 06:00,
special-day premium under 30%. The client's 21:00 ND start is more generous than the law, so it does not
warn. The minimum daily wage (default ₱600, Tarlac non-agriculture, Wage Order RBIII-26) only produces
"Below minimum wage" badges.

### Payroll workflow

1. **New Period** defaults to the day after the last period, 7 days long (max 31 days, no overlaps).
2. **Compute from Timecards** fills the register from timecards, the shift schedule, rate history,
   C.A balances and charges balances.
   SSS / PhilHealth / Pag-IBIG / other deductions and remarks typed earlier are kept.
3. Edit days, hours, holidays and deductions; amounts recompute as you type. Warnings: no rate, below
   minimum wage, C.A or charges larger than the balance, negative net.
4. **Save Draft** (`wf_save_payroll_lines`): draft periods only, replaces all lines atomically, and the
   server checks that gross and net add up. The current pay rules are stored on the period.
5. **Lock & Post** (`wf_lock_payroll`): marks the period locked, writes a C.A `deduction` entry for each
   line with a C.A deduction and a charges `deduction` entry for each line with charges, and posts total net pay to Expenses under **Salary/Advances**
   (`source_table = 'wf_payroll_periods'`, same pattern as fuel purchases).
6. **Unlock** (`wf_unlock_payroll`, managers only) removes those C.A and charges entries and the expense and
   returns the period to draft.
7. **Payslips** prints 4 per row like Salary.xlsx. **CSV** exports the register.

## Cash advances and charges

Both are on **Workforce › Cash Advances & Charges**, one tab each, with the same permissions
(`WF_CASH_ADVANCE_VIEW` / `WF_CASH_ADVANCE_MANAGE`).

- `wf_cash_advance_entries` (vale) is a signed ledger: advances are positive, payroll deductions negative,
  adjustments either way (reason required). Payroll takes the employee's per-payroll amount, or the whole balance (up to the pay) when it is blank.
- `wf_charge_entries` (cafeteria tab and other site charges) works the same way with type `charge`
  instead of `advance`, plus `charge_type` (default "Cafeteria"). Payroll takes the **whole open
  balance** (charges dated up to the period end), capped at what is left of the pay; the rest carries
  over to the next payroll.

Balances are always the sum of entries (`wf_cash_advance_balances`, `wf_charge_balances`), never typed.
Users add advances, charges and adjustments; deductions only come from locking payroll. Entries are not
edited or deleted; corrections are adjustments.

## Shift schedule (night and rotating shifts)

Add as many shifts as needed in **Pay Rules & Holidays** (e.g. *Night 7PM-4AM* with **Crosses midnight**).
`wf_employee_shifts` keeps each employee's shift changes with a start date:

- **Employees › Edit** — changing the shift asks for **New Shift Starts On**; the form lists the schedule
  and can remove a change.
- **Employees › Change Shift** — moves many employees at once (filter by department, select all).
- The first change also stores the old shift as "before the first change", so earlier days are computed
  exactly as before. `wf_employees.shift_id` stays the shift in effect today.
- Changes go only through `wf_set_employee_shift` / `wf_remove_employee_shift` (`WF_EMPLOYEES_MANAGE`
  or manager), which refuse start dates on or before the last locked payroll date.
- Timecards show a **Night** badge when a night shift is used in the range and **Shift change** when
  the shift changes inside it; the side panel shows the shift of the selected day.

## Cash payroll breakdown

**Payroll › (period) › Cash Breakdown** shows the fewest bills and coins for each envelope (net pay above
zero), grouped by department, and the total pieces to withdraw. Bills and coins the cashier does not
have can be turned off (remembered per browser); what cannot be made, including centavos, is shown as
**Loose change**. Print and CSV are available. Nothing is saved.

## Departments and positions

**Workforce › Departments & Positions** keeps the choices for the Department and Position dropdowns in
Edit Employee (`wf_departments`, `wf_positions`).

- A position belongs to one department, or to **Any department** (for example *Driver*). The same name
  can exist in two departments (*Welder* in Stone Crusher and in Sand Washing).
- Names are unique ignoring case and extra spaces (`wf_name_key`).
- `wf_employees.department` / `position` stay text, so payroll, payslips and exports are unchanged.
  **Renaming** a department or position renames it on every employee that has it (trigger).
- **Deactivate** hides it from the dropdown; employees keep it. **Delete** is allowed only when no
  employee (active or inactive) uses it; deleting a department deletes its positions.
- The migration fills both lists from what employees already have. If employees later get a value that
  is not in the lists (for example from a SQL script), the page shows **Add Them to the List**.
- Before the migration is run, Edit Employee falls back to free-text Department and Position.

## Known gaps

- **Rest-day premium** is not computed. Work on a rest day is paid like any other day.
- **SSS, PhilHealth and Pag-IBIG** are typed per line. Contribution tables are not automated.
- **Real-time device push (ADMS)** is not supported. Attendance comes only from PDF imports.
- **Rates import from Salary.xlsx** is not built. Rates are entered per employee in Employees
  (new employees from an import start with no rate).
- Day-shift work that continues past midnight splits into two dates (both flagged); fix it with
  overrides, or use a crosses-midnight shift.
- Regular-holiday pay for fixed-pay staff and leave types (SIL, maternity, etc.) are not modelled.
- The 12:00 break window is per shift; split or flexible breaks are not detected from punches.
- Scanned (image-only) PDFs cannot be read; the import reports them as unparsed pages.

## Running the tests

```bash
npm test
```

The SQL test needs PGlite, which is not a project dependency. Install it anywhere and point the script
at its module entry:

```bash
QUARRY_SQL_TEST_MODULE=/path/to/node_modules/@electric-sql/pglite/dist/index.js node scripts/test-data-rpcs.mjs
```
