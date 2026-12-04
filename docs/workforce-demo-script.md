# Workforce Demo Script (para kay Sir Javi)

Mga **10 minuto** ito. Simple lang ang daloy:
**Upload ng PDF → Tingnan ang attendance → Ayusin ang kulang → Gawin ang payroll → Lock**

> 💬 = sasabihin mo · 🖱️ = gagawin mo

---

## Bago magsimula (5 mins before)

- [ ] Naka-login bilang **manager**
- [ ] May rate na si **DAVID, ALBERT**: **610**, effective **2026-04-01**
- [ ] Hawak mo ang `ATTENDANCE Apr10-Apr14.pdf`
- [ ] **Huwag munang gawin** ang override at payroll. Live natin 'yan gagawin.

---

## 1. Panimula (30 sec)

💬 *"Sir, ngayon po ang attendance galing sa biometrics ay pina-print, tapos tina-type sa Excel, tapos kinocompute ang sahod. Dito po, i-upload lang ang PDF galing sa Time Master. Ang system na ang bibilang ng days, OT, at night diff, gagawa ng payroll at payslip, at ilalagay sa Expenses."*

---

## 2. Employees (1 min)

🖱️ **Workforce › Employees**

💬 *"Ito po ang listahan ng empleyado. Ang basehan ay ang **ID sa biometrics**, hindi ang pangalan, para hindi magkagulo kahit iba ang spelling."*

🖱️ Ituro ang badges:
- **No rate** (pula): wala pang sahod na naka-set
- **Below minimum wage** (amber): paalala lang

💬 *"Ang sahod ay may history. Kapag tumaas, magdadagdag lang ng bagong rate na may petsa. Hindi nawawala ang luma."*

---

## 3. Upload ng attendance (1–2 min)

🖱️ **Attendance › Import → Choose PDF**

💬 *"Ito po yung PDF na pina-print galing sa Time Master. Babasahin muna ng system bago i-save."*

🖱️ Ituro ang preview: **59 employees, 358 punches, 0 unparsed pages**

💬 *"Kung may page na hindi nabasa, lalabas po dito bago pa i-save. Kung na-upload na dati ang parehong file, tatanggihan ng system, kaya walang doble."*

🖱️ **Confirm Import**. *(Kung na-import mo na dati, ipakita na lang na tinatanggihan ito.)*

---

## 4. Timecards: ang attendance sheet (3 min) ⭐

🖱️ Tab **Timecards** → i-search ang `DAVID`

💬 *"Ito po ang kapalit ng Attendance.xlsx. Ang **1** ay isang araw na pasok. Ang **+3** ay 3 oras na OT."*

Ituro ang 3 halimbawa:

| Cell | 💬 Sabihin |
| --- | --- |
| Apr 10: **1 +3** | *"Dumating 6:47 pero 7AM pa rin ang simula. Umuwi 7:11PM, kaya 3 oras OT."* |
| Apr 14: **1 +4** | *"Dalawang beses nag-tap pauwi. Isa lang ang binilang ng system."* |
| Apr 13: **⚠ 0** | *"Tatlo ang punch, kaya hindi sigurado ang system. Hindi ito nanghuhula. Si HR ang magko-confirm."* |

🖱️ I-click ang **Apr 13** → **Credit full day** → OT `5` → Reason: `Confirmed ni foreman` → **Save**

💬 *"Kailangan po ng reason, at naka-record kung sino ang nag-ayos. Ang orihinal na punch ay hindi nabubura."*

✅ Magiging **3 days, 12 OT** si David.

🖱️ I-check ang **Exceptions only**

💬 *"Ito lang po ang kailangang tingnan ni HR bawat linggo. Hindi na isa-isa."*

---

## 5. Vale (30 sec)

🖱️ **Cash Advances → Add Advance** → DAVID, `1000`, `Vale` → Save
🖱️ **Employees** → ✏️ DAVID → **C.A Deduction per Payroll** `500` → Save

💬 *"Automatic na ibabawas ang 500 kada sahod hanggang maubos ang vale."*

---

## 6. Payroll (2–3 min) ⭐

🖱️ **Payroll → New Period** → `2026-04-10` hanggang `2026-04-16` → **Create** → **Compute from Timecards**

💬 *"Kinuha po lahat galing sa timecards. Pareho ang formula sa Salary.xlsx."*

✅ Si DAVID: **3 days, 12 OT, Gross 2,745, C.A 500, Net 2,245**

🖱️ Sa SSS ni David, i-type ang `100` → ✅ magiging **2,145** ang Net

🖱️ **Save Draft** → **Payslips** (ipakita) → **Close**

🖱️ **Lock & Post**

💬 *"Pag-lock po, hindi na mababago ang payroll, nababawas ang vale, at kusang napupunta sa **Expenses** ang sahod."*

🖱️ Ipakita sa **Expenses** ang bagong entry na *Salary/Advances*.

🖱️ *(Pagkatapos ng demo)* Balik sa payroll → **Unlock**, para mabura ang demo expense.

---

## 7. Settings (30 sec)

🖱️ **Pay Rules & Holidays**

💬 *"Lahat po ng rules ay naka-set sa kasalukuyang practice ninyo: OT ×1, night diff 10% mula 9PM, special holiday 30%. Pwede pong palitan dito kahit kailan, at dito rin ilalagay ang mga holiday bawat taon."*

---

## 8. Pagtatapos (30 sec)

💬 *"Sa madaling salita po: **upload, check exceptions, compute, lock**. Ang dating ilang oras na pagta-type, ilang minuto na lang."*

💬 *"Pwede pa pong idagdag sa susunod: automatic na SSS/PhilHealth/Pag-IBIG, at employee records gaya ng IDs, birthday, at requirements."*

---

# Edit Employee: ano ang bawat field

🖱️ **Workforce › Employees** → ✏️ sa empleyado

| Field | Ibig sabihin |
| --- | --- |
| **Biometric ID** | Ang number niya sa Time Master. **Ito ang basehan** ng pagtugma ng attendance, hindi ang pangalan. Hindi mahalaga ang "0" sa unahan: pareho ang `00000019` at `19`. |
| **Full Name** | Pangalan na ipapakita sa system. Pwedeng baguhin anumang oras, at hindi nito magugulo ang attendance. |
| **Department** | Saan siya naka-assign, hal. Stone Crusher, Office, Security. Pinipili sa dropdown. Ang listahan ay nasa **Workforce › Departments & Positions**. |
| **Position** | Trabaho niya, hal. Crusher Operator, Welder, Checker. Ang lumalabas lang ay ang positions ng napiling department, kasama ang mga "Any department". |
| **Shift** | Oras ng pasok. Dito binabatay ang bilang: 7AM ang simula, 4PM ang tapos, 12–1 ang break. Kapag walang shift, ⚠ "No shift" ang lalabas sa Timecards. |
| **Pay Type** | **Daily**: bayad lang sa araw na pumasok, may OT. **Fixed**: bayad lahat ng araw sa period kahit ano ang punches, walang OT. Pang-guard o office staff ang Fixed. |
| **C.A Deduction per Payroll** | Magkano ang ibabawas sa vale kada sahod. Hal. `500` kung ₱1,000 ang vale: tig-₱500 sa dalawang sahod. Hindi ito lalampas sa natitirang balance. **Kapag blangko, buong balance ang ibabawas** (pero hindi lalampas sa sahod). |
| **Status** | **Active** o **Inactive**. Ilagay sa Inactive ang umalis na. Hindi siya nabubura, kaya buo pa rin ang history niya. |
| **Eligible for overtime pay** | Kung naka-check, may bayad ang OT. Kung hindi, kahit nag-overtime, walang OT pay. Naka-check ito by default. |
| **Notes** | Kahit anong paalala tungkol sa empleyado. |

### Daily Rate (ibabang bahagi ng form)

| Field | Ibig sabihin |
| --- | --- |
| **New Daily Rate** | Ang bagong sahod kada araw. **Iwanang blangko** kung walang babaguhin. |
| **Effective From** | Kailan magsisimula ang bagong rate. |
| **Current** | Ang rate na ginagamit ngayon. |
| **History table** | Lahat ng naging rate niya at kailan. Hindi nawawala ang luma, kaya makikita kung kailan siya na-increase-an. |

**Halimbawa, kung tataas ang sahod sa ₱600 simula Dec 1:** i-type ang `600` sa New Daily Rate at `2026-12-01` sa Effective From. Ang mga payroll bago ang Dec 1 ay gagamit pa rin ng lumang rate, at ₱600 na ang mula Dec 1.

### ⚠️ Mga karaniwang mali

| Mali | Epekto | Ayos |
| --- | --- | --- |
| **Effective From ay mas huli sa payroll period** (hal. Nov 7 ang petsa, pero April ang payroll) | Lalabas siyang **"No rate"** at ₱0 sa payroll. Ang ginagamit kasi ay ang rate na effective sa **huling araw ng period**. | I-type ulit ang rate at gawing mas maaga ang Effective From, hal. `2026-04-01`. |
| **Naka-uncheck ang "Eligible for overtime pay"** | Walang OT pay kahit nag-overtime. | I-check, maliban kung sinadya. |
| **Walang Shift** | ⚠ 0 lahat sa Timecards. | Piliin ang *Day 7AM-4PM* o ang tamang shift. |
| **Naka-Fixed ang dapat Daily** | Bayad lahat ng araw kahit hindi pumasok, at walang OT. | Gawing **Daily**. |

---

# Mga Posibleng Tanong

## Tungkol sa pag-upload

| Tanong | Sagot |
| --- | --- |
| **Araw-araw ba mag-a-upload, o lingguhan?** | Kahit alin po. Ang pinakasimple ay **isang beses kada linggo, bago mag-payroll**. Pero kung gusto ninyong araw-araw para nakikita agad ang attendance, pwede rin. Hindi nagdodoble ang punches. |
| **Kung magkapatong ang petsa ng dalawang PDF (hal. Apr 10–14, tapos Apr 10–16)?** | Okay lang po. Ang mga **bagong** punch lang ang idinadagdag. Ang dati nang nandoon, hindi na ulit papasok. |
| **Kung ma-upload ulit ang parehong file?** | Tatanggihan po ng system. Lalabas ang "already imported." |
| **Kung nag-upload nang tanghali at hindi pa nakaka-out ang iba?** | Lalabas muna silang ⚠ (isang punch lang). Pag na-upload ang susunod na PDF na may out nila, kusa itong maaayos. Kaya mas maganda pong mag-upload **pagkatapos ng araw o ng linggo**. |
| **Paano kung may page na hindi nabasa?** | Ipapakita po iyon sa preview **bago** i-save, kasama kung bakit. Kadalasan dahil scanned o picture ang page. |
| **Pwede bang scanned o picture ng printout?** | Hindi po. Kailangan ang PDF na **galing mismo sa Time Master** (Print → Save as PDF), kasi binabasa ang text. |
| **Paano kung may bagong empleyado sa PDF?** | Kusa po siyang idadagdag, may default na shift pero **walang rate**. Lalagyan lang ng sahod bago mag-payroll. Lalabas siyang "No rate" kaya hindi makakalimutan. |
| **Paano kung binago ang pangalan sa biometrics?** | Hindi po magugulo. ID ang basehan, hindi pangalan, at hindi pinapalitan ng import ang pangalan sa system. |
| **Pwede bang burahin ang maling punch o maling upload?** | Hindi po sa app, para may audit trail. Override ang gamit sa pagtatama ng araw. Kung maling file talaga ang na-upload, sa admin/developer ipapaayos. |
| **Gaano katagal mag-upload?** | Ilang segundo lang po. Medyo matagal lang sa unang beses kasi dina-download pa ang PDF reader. |
| **Kailangan bang i-reuse ang biometric ID ng umalis na empleyado?** | Huwag po sana. Ang ID ang basehan, kaya kung ibibigay ito sa bago, mapupunta sa luma ang attendance niya. Bigyan po ng bagong ID ang bagong empleyado. |

## Tungkol sa attendance at bilang

| Tanong | Sagot |
| --- | --- |
| **Paano kung nakalimutang mag-punch?** | Lalabas po siyang ⚠. I-click, i-override, at lagyan ng reason. |
| **Binabawas ba ang late?** | Hindi po. Pero dahil 8 oras ang basehan, mas late din magsisimula ang OT niya. |
| **Bayad ba ang maagang dating?** | Hindi po. Sa simula ng shift (7AM) nagsisimula ang bilang. |
| **Paano kung 3 ang punch sa isang araw?** | Naka-set po sa **review muna**: 0 muna at may ⚠ hanggang i-confirm ni HR. Pwedeng palitan sa Settings para bilangin na lang ang unang pasok hanggang huling labas. |
| **Paano binibilang ang OT?** | Pagkatapos ng 8 oras na trabaho, naka-round sa pinakamalapit na oras. Pwedeng gawing kada 30 minuto sa Settings. |
| **Paano ang night diff?** | Mula 9PM, buong oras lang. Ang 10PM ang unang oras. |
| **Paano ang night shift?** | Gagawa lang ng shift na "crosses midnight." Ang punch sa madaling-araw ay mapupunta sa tamang araw. |
| **Paano ang guards o office staff na fixed?** | Gawing **Fixed** ang pay type. Bayad lahat ng araw sa period, at walang OT. |

## Tungkol sa payroll

| Tanong | Sagot |
| --- | --- |
| **Paano kung tumaas ang sahod ng empleyado?** | Magdagdag lang po ng bagong rate na may Effective From. Ang mga lumang payroll ay hindi nagbabago, at ang bagong rate ay gagamitin mula sa petsang iyon. |
| **Bakit "No rate" kahit may rate na?** | Malamang mas huli ang Effective From kaysa sa payroll period. Gawing mas maaga ang petsa. |
| **Paano ang utang sa cafeteria (pagkain, inumin)?** | Nasa **Cash Advances & Charges → Charges (Cafeteria)** po. I-record ang utang (petsa, halaga, ano ang kinuha). Sa payroll, automatic na ibabawas ang buong balance, pero hindi lalampas sa natitirang sahod; ang sobra ay sa susunod na sahod na. |
| **May night shift po kami, at nagpapalit-palit ng shift ang iba.** | Gumawa po ng night shift sa Settings (naka-check ang **Crosses midnight**). Sa **Employees → Change Shift**, piliin ang mga empleyado (pwede buong department), ang shift, at kung kailan magsisimula. Hindi nagbabago ang bilang ng mga lumang araw. |
| **Pareho ba sa Salary.xlsx ang compute?** | Opo. Rate ÷ 8 = per hour. OT = oras × per hour. Night diff = oras × per hour × 10%. |
| **Bakit ×1 ang OT at hindi 1.25 gaya sa batas?** | Iyon po ang practice ninyo ngayon. Isang palit lang sa Settings kung gusto nang sundin ang batas. |
| **SSS, PhilHealth, Pag-IBIG?** | Mano-mano muna sa payroll. Automatic na computation ang susunod na phase. |
| **Holiday pay?** | Regular holiday: bayad sa pumasok kahit isang araw sa linggo. Kung pumasok sa mismong holiday, 200%. Special holiday: +30% kung pumasok. |
| **Nagkamali sa payroll na naka-lock na?** | Manager lang po ang pwedeng mag-**Unlock**. Kusa ring nababawi ang expense at vale. Ayusin, tapos i-lock ulit. |
| **Nakikita ba ng encoder ang sahod?** | Hindi po. Ang may payroll access lang ang nakakakita ng rate at payroll. |
| **Pwede bang i-print ang payslip?** | Opo, 4 kada row gaya ng sa Excel. |
