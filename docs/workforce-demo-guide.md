# Workforce Module – Demo Guide & Test Script

Gabay ito para i-test at i-present ang bagong **Workforce** module (Attendance + Payroll).
Mga 15–20 minuto ang buong demo. Sundan lang ang pagkakasunod-sunod.

> 💬 = sasabihin mo · 🖱️ = gagawin mo sa screen · ✅ = dapat makita

---

## Part 0 – Bago mag-present (gawin ito 30 mins before)

### 0.1 Setup checklist

- [ ] Na-run na sa Supabase ang **dalawang** migration, in order:
  1. `supabase/migrations/20261029100000_add_workforce_module.sql`
  2. `supabase/migrations/20261030100000_workforce_default_shift.sql`
- [ ] Naka-login ka bilang **manager** (makikita mo dapat ang **Workforce** sa sidebar, may 5 items).
- [ ] Hawak mo ang file: `Music\quarry files\ATTENDANCE Apr10-Apr14.pdf`.
- [ ] Naka-open na sa browser ang app, naka-zoom para makita ng audience (Ctrl + `+`).

### 0.2 Mahalagang paalala (basahin!)

| ⚠️ | Bakit |
| --- | --- |
| **Isang beses lang pwedeng i-import ang isang file.** | Kung i-import mo na during practice, hindi mo na ito ma-import ulit nang live. Okay lang: sa demo, ipapakita natin na **tinatanggihan** ng system ang duplicate (feature 'yon!). |
| **Hindi na mabubura ang punches.** | Sinadya ito. Override ang ginagamit sa corrections. |
| **"Lock & Post" ay gumagawa ng totoong Expense entry.** | Kung demo lang, i-**Unlock** pagkatapos (manager lang). Mabubura ang expense at ang C.A deductions. |

### 0.3 Ihanda ang demo data (rehearsal)

1. **Import ang PDF** (Part 2 sa ibaba). ✅ Dapat **Employees found: 59**.
2. Sa **Employees**, lagyan ng **daily rate** ang ilang empleyado. Halimbawa:
   - DAVID, ALBERT (ID 2) → **610**, effective from **2026-04-01**
   - Dalawa o tatlo pang empleyado → kahit anong rate
   - Isa → **550** (para makita ang badge na *Below minimum wage*)
3. Iwanang **walang rate** ang iba, para makita ang badge na *No rate*.
4. **Huwag** munang gawin ang override at payroll. Gagawin natin 'yon nang live.

---

## Part 1 – Opening (1 min)

💬 *"Ngayon, ang attendance galing sa Time Master biometrics ay pina-print as PDF, tapos mano-manong tina-type sa Attendance.xlsx, tapos sa Salary.xlsx para sa sahod. Matagal, at madaling magkamali sa pag-type."*

💬 *"Ang bagong Workforce module: i-upload lang ang PDF, ang system na ang magbibilang ng days, OT, at night diff. Gagawa pa ng payroll at payslip, at automatic na ipapasok sa Expenses ang sweldo."*

💬 *"Lahat ng rules ay naka-default sa kasalukuyang practice ng client, pero pwedeng baguhin sa Settings."*

---

## Part 2 – Employees (1–2 min)

🖱️ Sidebar → **Workforce › Employees**

💬 *"Ito ang masterlist ng mga empleyado. Ang susi dito ay ang **Biometric ID**, ang number sa Time Master, hindi ang pangalan. Kasi magkaiba ang spelling ng pangalan sa device at sa Excel, halimbawa 'SARMIENTO, ORLANDO' versus 'ORLANDO SARMIENTO'."*

🖱️ Ituro ang mga badge:
- ✅ **No rate** (pula): wala pang sahod na naka-set
- ✅ **Below minimum wage** (amber): mas mababa sa ₱600 (Tarlac minimum), warning lang

🖱️ I-click ang ✏️ ni DAVID para ipakita ang form: shift, pay type, C.A per payroll, daily rate.

💬 *"Ang rate ay may history. Kapag tumaas ang sahod, magdadagdag lang ng bagong rate na may effective date. Hindi nawawala ang luma. At mga payroll at employee manager lang ang nakakakita ng rate. Ang encoder ng attendance, hindi makakakita ng sahod."*

💬 *"Walang delete. Deactivate lang, para buo pa rin ang history."*

---

## Part 3 – Import ng Attendance (2–3 min)

🖱️ **Workforce › Attendance** → tab **Import** → **Choose PDF** → piliin ang `ATTENDANCE Apr10-Apr14.pdf`

💬 *"Binabasa ang PDF dito mismo sa browser. Wala pang nase-save hangga't hindi ko kino-confirm."*

✅ Preview (kung **hindi pa** na-import):
- Period: **Apr 10 – Apr 15, 2026**
- Employees found: **59**
- Punches: **358**
- Unparsed pages: **0 of 59**

✅ Kung **na-import mo na** during rehearsal, may lalabas na amber note: *"This exact file was already imported…"* at naka-disable ang Confirm. **Ipakita mo 'to:**

💬 *"Kung ma-upload ulit ang parehong file, tinatanggihan ng system. Walang doble-dobleng punches."*

🖱️ (Kung hindi pa na-import) **Confirm Import** → **Import**

💬 *"Kung may bagong empleyado sa PDF na wala pa sa masterlist, automatic siyang gagawin. Bibigyan siya ng default na shift, pero walang rate, kaya ise-set pa 'yon bago mag-payroll."*

🖱️ Scroll down sa **Import History**.

---

## Part 4 – Timecards (4–5 min) ⭐ highlight

🖱️ Tab **Timecards**. Automatic na Apr 10–15 ang range (ang huling import).

💬 *"Ito ang katumbas ng Attendance.xlsx. Bawat cell ay isang araw: ang number ay day credit, at ang '+' ay OT hours. Sa dulo ang totals: NO. OF DAYS, NO. OT, NIGHT DIFF, REG HOLIDAY, SPECIAL HOLIDAY."*

🖱️ I-type ang `DAVID` sa search. Ipaliwanag ang row niya:

| Araw | Punches | Cell | 💬 Paliwanag |
| --- | --- | --- | --- |
| Apr 10 | 06:47 → 19:11 | **1 +3** | *"Maagang dumating, 06:47, pero sa 07:00 pa rin magsisimula ang bilang. Walang bayad ang maagang dating. OT mula 16:00 hanggang 19:11, rounded sa 3 hours."* |
| Apr 13 | 06:28, 16:59, 21:07 | **⚠ 0** (amber) | *"Tatlo ang punch, odd number. Hindi alam ng system kung alin ang kulang, kaya 0 muna hanggang may mag-confirm."* |
| Apr 14 | 06:33, 19:59, 20:00 | **1 +4** | *"Dalawang beses siyang nag-tap: 19:59 at 20:00. Isa lang ang binilang. Bale 1 araw at 4 hours OT."* |
| Apr 15 | 06:20 | **⚠ 0** | *"Isang punch lang. Malamang naputol lang ang report, kaya ire-review."* |

🖱️ I-check ang **Exceptions only**.

💬 *"Ito lang ang kailangang tingnan ng HR bago mag-payroll. Hindi na kailangang i-check isa-isa ang lahat."*

### Live na pag-override

🖱️ I-click ang cell ni DAVID sa **Apr 13**. Lalabas ang side panel.

💬 *"Makikita ang raw punches galing sa device, at ang computed: kung tama ang first at last punch, 1 araw at 5 OT."*

🖱️ Pindutin ang **Credit full day** → sa **OT hrs** i-type ang `5` → sa Reason: `Nag-OT hanggang 9PM, confirmed ni foreman` → **Save Override**

✅ Magiging **violet** ang cell (overridden). Totals ni David: **3 days, 12 OT**.

💬 *"Required ang reason, at naka-record kung sino ang nag-override. Ang orihinal na punch, hindi nagagalaw kahit kailan."*

🖱️ Pindutin ang **CSV** para ipakita ang export.

---

## Part 5 – Cash Advance / Vale (1–2 min)

> Gawin ito **bago** ang Payroll para makita ang automatic deduction.

🖱️ **Workforce › Cash Advances** → **Add Advance**
- Employee: DAVID, ALBERT
- Amount: `1000`
- Description: `Vale`
- **Save Entry**

🖱️ **Employees** → ✏️ DAVID → **C.A Deduction per Payroll**: `500` → **Save Employee**

💬 *"May ledger ang vale ng bawat empleyado. Hindi tina-type ang balance, kino-compute ito. Kapag nag-lock ng payroll, automatic na ibabawas ang 500 kada sahod."*

---

## Part 6 – Payroll (4–5 min) ⭐ highlight

🖱️ **Workforce › Payroll** → **New Period**
- From: `2026-04-10`
- To: `2026-04-16`
- **Create Period**

💬 *"Weekly ang payroll. Sa susunod, automatic na ang default: ang araw pagkatapos ng huling period, 7 araw."*

🖱️ **Compute from Timecards**

✅ Lalabas ang register. Hanapin si DAVID (kung **610** ang rate):

| Column | Value |
| --- | --- |
| Days | 3 |
| OT | 12 |
| Weekly | 1,830.00 |
| OT Pay | 915.00 *(12 × 76.25 × 1.00)* |
| Gross | 2,745.00 |
| C.A | 500.00 *(automatic)* |
| Net | **2,245.00** |

💬 *"Pareho ito ng formula sa Salary.xlsx: rate ÷ 8 = rate per hour, OT ay hours × rate per hour. Pwede pang i-edit dito ang days, OT, SSS, PhilHealth, at Pag-IBIG, at mag-a-update agad ang totals."*

🖱️ Sa SSS ni DAVID, i-type ang `100`. ✅ Magiging **2,145.00** ang Net.

🖱️ Ituro ang mga pulang **No rate** badge.

💬 *"Kitang-kita kung sino ang wala pang rate, kaya walang makakalimutan."*

🖱️ **Save Draft**

🖱️ **Payslips** → lalabas ang payslips, 4 kada row, katulad ng Salary.xlsx. Pindutin ang **Print** para sa preview, tapos **Close**.

🖱️ **Lock & Post** → basahin ang confirm box → **Lock & Post**

💬 *"Pag-lock: hindi na mae-edit ang payroll, nababawas ang vale sa ledger, at automatic na naipapasok sa **Expenses** ang total net pay, sa category na Salary/Advances."*

🖱️ Pumunta sa **Expenses**. ✅ May bagong entry: payee **Payroll**, category **Salary/Advances**.

🖱️ Balik sa **Cash Advances**. ✅ Balance ni DAVID: **500** (1000 − 500).

🖱️ (Kung demo lang) Balik sa payroll period → **Unlock** → confirm.

💬 *"Kung may mali, manager lang ang pwedeng mag-unlock. Kapag in-unlock, kusa ring nababawi ang expense at ang vale deduction."*

---

## Part 7 – Settings (1–2 min)

🖱️ **Workforce › Pay Rules & Holidays**

💬 *"Lahat ng rule ay naka-default sa kasalukuyang practice ninyo, pero pwedeng palitan dito."*

🖱️ Ituro ang **amber warning** sa itaas.

💬 *"Ipinapakita rin ng system kung saan naiiba ang practice sa Labor Code. Halimbawa, OT sa ×1.00, samantalang ×1.25 ang nasa batas. Kayo ang magdedesisyon. Paalala lang ito."*

🖱️ Ipakita ang **Shifts** (Day 7AM–4PM) at **Holidays**.

💬 *"Ang holidays, ina-add bawat taon base sa proclamation. Ang regular holiday ay bayad sa daily workers na pumasok kahit isang araw sa linggong 'yon. Kung pumasok sila mismo sa holiday, 200%."*

---

## Part 8 – Closing (1 min)

💬 *"Summary: upload ng PDF, review ng exceptions, compute, lock. Ang dating ilang oras ng pagta-type, ilang minuto na lang."*

💬 *"Next phase na pwede pang idagdag:"*
- Automatic na SSS, PhilHealth, Pag-IBIG tables
- Rest-day premium
- Direct connection sa biometric device (hindi na kailangan ng PDF)
- Pag-import ng rates mula sa Salary.xlsx

---

## Q&A Cheat Sheet

| Tanong | Sagot |
| --- | --- |
| Paano kung nakalimutang mag-punch? | Lalabas siyang **⚠ amber** sa Timecards. I-click, at i-override na may reason. |
| Pwede bang burahin ang maling punch? | Hindi, para may audit trail. Override ang gamit, at naka-record kung sino at bakit. |
| Paano kung ma-upload ulit ang parehong PDF? | Tinatanggihan ng system. Kung magkaibang file na may magkapatong na dates, ang mga bagong punch lang ang idinadagdag. |
| Bakit ×1.00 ang OT at hindi 1.25? | Practice ito ng client. Isang click lang sa Settings kung gusto nang sundin ang batas. |
| Nakikita ba ng encoder ang sahod? | Hindi. Mga payroll at employee manager lang ang nakakakita ng rate at payroll. |
| Late, binabawas ba? | Hindi. Pang-info lang ang late. Pero dahil 8 hours ang batayan, mas late ang simula ng OT ng late na dumating. |
| Paano ang guards / office staff? | Gawing **Fixed** ang pay type: bayad lahat ng araw sa period, walang OT. |
| Paano binibilang ang night diff? | Mula 9 PM, buong oras lang: 10 PM ang unang 1 hour, kaya ang out ng 11:56 PM ay 2 ND hours. Sinusunod nito ang note sa Employee Information sheet. |
| Night shift? | Mag-add ng shift na naka-check ang "Crosses midnight". Ang punch sa madaling-araw ay mapupunta sa tamang araw. |
| SSS / PhilHealth / Pag-IBIG? | Mano-mano muna sa register. Automatic na tables ang susunod na phase. |
| Nagkamali sa payroll na naka-lock na? | Manager → **Unlock**. Nababawi ang expense at vale, tapos i-edit, save, at lock ulit. |

---

## Quick Test Checklist (para sa QA / rehearsal)

| # | Test | Expected | ✔ |
| --- | --- | --- | --- |
| 1 | Import ang PDF | 59 employees, 358 punches, 0 unparsed | ☐ |
| 2 | I-import ulit ang parehong file | Tinatanggihan ("already imported") | ☐ |
| 3 | Timecards ni DAVID, Apr 10 | 1 +3 | ☐ |
| 4 | Timecards ni DAVID, Apr 14 | 1 +4 (double tap = isa) | ☐ |
| 5 | Timecards ni DAVID, Apr 13 at 15 | ⚠ 0 (exceptions) | ☐ |
| 6 | Override Apr 13 nang walang reason | Error: reason required | ☐ |
| 7 | Override Apr 13 (1 day, 5 OT, may reason) | Violet ang cell, 3 days / 12 OT | ☐ |
| 8 | Add Advance ₱1000, C.A per payroll ₱500 | Balance 1000 | ☐ |
| 9 | Payroll Apr 10–16 → Compute | Lumabas si DAVID, C.A = 500 | ☐ |
| 10 | I-edit ang SSS | Mag-update agad ang Net | ☐ |
| 11 | Lock & Post | Status Locked, may Expense na Salary/Advances | ☐ |
| 12 | Cash Advances pagkatapos mag-lock | Balance 500 | ☐ |
| 13 | Override sa date na naka-lock | Error: locked payroll period | ☐ |
| 14 | Unlock (manager) | Draft ulit, wala na ang expense, balance 1000 | ☐ |
| 15 | Login bilang user na may attendance access lang | Walang makikitang rate o payroll | ☐ |

---

## Kapag may problema during demo

| Nakita mo | Gawin |
| --- | --- |
| Walang **Workforce** sa sidebar | Hindi manager ang account, o hindi pa na-run ang migration. Mag-logout at login ulit. |
| Puro **⚠ 0** at may **No shift** | Hindi pa na-run ang 2nd migration (`20261030100000_workforce_default_shift.sql`). |
| Hindi mapindot ang **Lock & Post** | May unsaved changes (i-Save Draft muna), o may negative na Net. |
| "Employees found: 1" sa import | Lumang version ng app. I-refresh nang malakas (Ctrl + Shift + R). |
| Mabagal mag-load sa unang import | Normal lang. Dina-download pa ang PDF reader sa unang beses. |
