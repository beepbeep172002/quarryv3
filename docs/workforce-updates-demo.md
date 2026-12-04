# Workforce Updates: Demo Script

Maikling demo ng mga bagong update, ayon sa mga notes natin hanggang ngayon.

---

## 1. Departments & Positions *(bago)*

🖱️ **Workforce › Departments & Positions**

- Dito na ang listahan ng **departments** at **positions**. Hindi na ito tina-type, kaya pare-pareho ang spelling.
- I-click ang isang department, at lalabas ang mga position niya.
- **Edit:** kapag pinalitan ang pangalan, papalitan din ito sa lahat ng empleyado.
- **Deactivate:** hindi na ito lalabas sa dropdown, pero hindi magbabago ang mga empleyadong may ganito na.

💬 *"Kapag may bagong department o trabaho, dito lang po ia-add, tapos pipiliin na lang sa employee."*

---

## 2. Employees: dropdown na, may department, position at rate na

🖱️ **Workforce › Employees** → ✏️

- Ang **Department** at **Position** ay pinipili na lang sa listahan.
- Naka-import na ang mga department at position mula sa *Jafcor Employee Information.xlsx*.
- Naka-import na rin ang **daily rate** mula sa *Salary.xlsx* (Jan 2026).
- **Pay Type** (para sa bawat empleyado):
  - **Daily:** bayad sa araw na pumasok, may OT.
  - **Fixed:** pang-guard o pang-office, bayad bawat araw, walang OT.

💬 *"Pakicheck lang po kung may nagbago na sa rate mula January."*

---

## 3. Night Shift at Palitan ng Shift

🖱️ **Employees › Change Shift** (marami nang sabay), o ✏️ › **Shift** (isa-isa)

- Pwede nang gumawa ng **Night shift** (hal. 7PM–4AM) sa **Pay Rules & Holidays**.
- Kapag pinalitan ang shift, itatanong kung **kailan ito magsisimula**. Hindi nagbabago ang mga naunang araw.
- Pwedeng sabay-sabayin: piliin ang department, i-select lahat, at piliin ang bagong shift.
- Sa Timecards, may badge na **Night** at **Shift change**.

💬 *"Kapag lumipat po ang crew sa night shift ngayong linggo, isang pindot lang."*

---

## 4. Cafeteria Charges

🖱️ **Workforce › Cash Advances & Charges** › tab na **Charges (Cafeteria)**

- Ilista ang utang sa cafeteria o canteen, gaya ng pag-record ng vale.
- Sa Payroll, may column na **Charges**, at awtomatiko itong ibinabawas.
- Lumalabas din ito sa **payslip**.
- Kapag na-lock ang payroll, mababawasan ang balance nila. Kapag na-unlock, ibabalik ito.

💬 *"Hindi na po kailangang ilista sa papel ang tab sa cafeteria."*

---

## 5. Lahat ay Configurable

🖱️ **Workforce › Pay Rules & Holidays**

| Tanong ni Sir | Saan nase-set |
| --- | --- |
| Ang OT ba ay kada 30 minuto o buong oras? | Sa bawat **Shift**: nearest hour, buong oras, kada 30 min, o eksakto |
| Paano kapag 3 o 5 ang punch? | **3 or 5 Punches in a Day**: **Review** (default, lalabas sa Exceptions) o **First in / last out** |
| Sino ang fixed at sino ang daily? | Sa bawat empleyado: **Pay Type** |
| Night differential | **Buong oras** lang ang binibilang (hal. 1h 40m → 1 oras) |

---

## 6. Cash Payroll Breakdown *(wow)*

🖱️ **Payroll** › buksan ang period › **Cash Breakdown**

- **To withdraw:** ilang piraso ng ₱1000, ₱500, ₱200 at iba pa ang kukunin sa bangko, at ang kabuuang halaga.
- **Per envelope:** ang laman ng sobre ng bawat empleyado, nakagrupo bawat department, at may ✓ na checkbox.
- Pwedeng i-off ang wala sa cashier, gaya ng ₱1 coins. Ang hindi mabuo ay mapupunta sa *Loose change*.
- **Print** at **CSV**.

💬 *"Pagdating ng sahod, ito na lang po ang dadalhin sa bangko at gagamitin sa pagsosobre."*

---

## 7. Late at Early Out *(bago, Nov 27 comment)*

🖱️ **Pay Rules & Holidays** › **Late If In After** / **Early Out If Before** (default 10 minuto)

- Kapag na-late nang 10 minuto o higit pa, **1 oras ang ibabawas**. Halimbawa: pumasok si Jeffrey ng 7:15, kaya 7 oras lang ang bayad.
- Kapag lumabas nang 10 minuto o higit pa bago matapos ang shift, **1 oras din ang ibabawas**.
- Kung lampas isang oras ang late, bawat oras na nasimulan ay ibabawas. Halimbawa: 1h 20m late = 2 oras.
- Sa **Timecards**, may **pulang tuldok** ang mga araw na late o maagang umuwi.
- Sa **Payroll**, may column na **Late hrs**, at ang bawas ay makikita sa Pay card at sa payslip.
- Kapag excused, i-override ang araw sa Timecards para matanggal ang bawas.

---

## 7. Fuel Suppliers *(bonus)*

🖱️ **Fuel Management › Suppliers**

- Ilista ang mga supplier ng gasolina.
- Sa **Fuel Purchases**, dropdown na ang supplier at hindi na tina-type.

---

## Pagkatapos ng Demo: Itanong kay Sir

1. Updated pa ba ang mga rate mula January?
2. Fixed ba ang mga **security guard**? Wala sila sa Salary.xlsx. Ano rin ang shift nila (mga 5AM–5PM)?
3. Kumpirmahin ang rate ng mga hindi pa nailalagay: Clarisse, Arbie, Melvin, Joshua Sumera, Rakem, Leopoldo, Gemma.
