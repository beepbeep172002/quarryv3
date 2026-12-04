from __future__ import annotations

from pathlib import Path

from PIL import Image, ImageDraw, ImageFont
from docx import Document
from docx.enum.section import WD_ORIENTATION
from docx.enum.table import WD_TABLE_ALIGNMENT, WD_CELL_VERTICAL_ALIGNMENT
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from docx.shared import Inches, Pt, RGBColor


ROOT = Path(__file__).resolve().parents[1]
DOCS_DIR = ROOT / "docs"
ASSET_DIR = DOCS_DIR / "user-manual-assets"
OUT = DOCS_DIR / "JAFCOR_Management_System_User_Manual.docx"

W, H = 1220, 760
INK = "#1e293b"
MUTED = "#64748b"
LIGHT = "#f8fafc"
BORDER = "#e2e8f0"
GREEN = "#10b981"
NAVY = "#020617"


def font(size: int, bold: bool = False) -> ImageFont.FreeTypeFont:
    candidates = [
        Path("C:/Windows/Fonts/arialbd.ttf" if bold else "C:/Windows/Fonts/arial.ttf"),
        Path("C:/Windows/Fonts/calibrib.ttf" if bold else "C:/Windows/Fonts/calibri.ttf"),
    ]
    for candidate in candidates:
        if candidate.exists():
            return ImageFont.truetype(str(candidate), size=size)
    return ImageFont.load_default()


F = {name: font(size, bold) for name, size, bold in [
    ("h1", 28, True), ("h2", 17, True), ("body", 13, False),
    ("small", 11, False), ("tiny", 10, True), ("value", 24, True),
    ("nav", 14, False), ("nav_bold", 14, True),
]}


def rounded(draw: ImageDraw.ImageDraw, box, fill, outline=None, radius=12, width=1):
    draw.rounded_rectangle(box, radius=radius, fill=fill, outline=outline, width=width)


def text(draw, xy, value, fill=INK, f="body", anchor=None):
    draw.text(xy, str(value), fill=fill, font=F[f], anchor=anchor)


def sidebar(draw, active: str):
    draw.rectangle([0, 0, 230, H], fill=NAVY)
    rounded(draw, [22, 22, 64, 64], "#ffffff", radius=21)
    text(draw, (43, 43), "J", GREEN, "h2", anchor="mm")
    text(draw, (76, 26), "JAFCOR", "#ffffff", "h2")
    text(draw, (76, 48), "Management System", "#94a3b8", "small")
    items = [
        "Dashboard", "Daily Transactions", "Customers", "Logistics", "Expenses",
        "Fuel Management", "Accounts Ledger", "Reports", "Access Control"
    ]
    y = 96
    for item in items:
        is_active = item == active
        if is_active:
            rounded(draw, [14, y, 216, y + 38], "#063525", radius=10)
        text(draw, (30, y + 11), item, "#34d399" if is_active else "#94a3b8", "nav_bold" if is_active else "nav")
        y += 45
    text(draw, (30, 716), "v1.0.0 (c) 2026", "#64748b", "small")


def base(active: str):
    img = Image.new("RGB", (W, H), "#f1f5f9")
    d = ImageDraw.Draw(img)
    sidebar(d, active)
    return img, d


def header(draw, title, subtitle, button=None):
    text(draw, (260, 28), title, INK, "h1")
    text(draw, (260, 64), subtitle, MUTED, "body")
    if button:
        rounded(draw, [1030, 28, 1180, 68], GREEN if button.startswith("Add") or button.startswith("Save") else "#ffffff", BORDER, 10)
        text(draw, (1050, 40), button, "#ffffff" if button.startswith("Add") or button.startswith("Save") else INK, "body")


def card(draw, x, y, w, h, title=None):
    rounded(draw, [x, y, x + w, y + h], "#ffffff", BORDER, 12)
    if title:
        text(draw, (x + 18, y + 16), title, INK, "h2")
        draw.line([x, y + 48, x + w, y + 48], fill="#eef2f7")


def stat(draw, x, y, w, label, value, sub, color=GREEN):
    card(draw, x, y, w, 112)
    text(draw, (x + 16, y + 16), label, MUTED, "small")
    text(draw, (x + 16, y + 43), value, color, "value")
    text(draw, (x + 16, y + 82), sub, "#94a3b8", "small")


def table(draw, x, y, w, headers, data, col_widths=None, row_h=42):
    col_widths = col_widths or [w // len(headers)] * len(headers)
    draw.rectangle([x, y, x + w, y + row_h], fill="#f8fafc", outline=BORDER)
    cx = x
    for i, htext in enumerate(headers):
        text(draw, (cx + 10, y + 14), htext.upper(), MUTED, "tiny")
        cx += col_widths[i]
    cy = y + row_h
    for row in data:
        draw.rectangle([x, cy, x + w, cy + row_h], fill="#ffffff", outline="#eef2f7")
        cx = x
        for i, cell in enumerate(row):
            text(draw, (cx + 10, cy + 13), cell, INK if i < 2 else "#334155", "small")
            cx += col_widths[i]
        cy += row_h


def pill(draw, x, y, label, fill="#d1fae5", fg="#047857"):
    tw = draw.textlength(label, font=F["tiny"])
    rounded(draw, [x, y, x + tw + 16, y + 22], fill, None, 11)
    text(draw, (x + 8, y + 6), label, fg, "tiny")


def field(draw, x, y, w, label, value):
    text(draw, (x, y), label.upper(), MUTED, "tiny")
    rounded(draw, [x, y + 18, x + w, y + 58], "#ffffff", "#dbe3ee", 9)
    text(draw, (x + 10, y + 31), value, "#334155", "small")


def save(img: Image.Image, name: str):
    ASSET_DIR.mkdir(parents=True, exist_ok=True)
    img.save(ASSET_DIR / name)


def make_dashboard():
    img, d = base("Dashboard")
    header(d, "Dashboard", "Tuesday, August 11, 2026", "Refresh")
    xs = [260, 493, 726, 959]
    for x, args in zip(xs, [
        ("Total Sales Today", "PHP 128,450", "18 transactions", "#047857"),
        ("Total Volume", "142.35 m3", "Extracted today", "#0369a1"),
        ("Pending P.O (AR)", "PHP 64,300", "Accounts receivable", "#b45309"),
        ("Bank Transfer Today", "PHP 25,000", "Bank transfers", "#7c3aed"),
    ]):
        stat(d, x, 100, 205, *args)
    card(d, 260, 240, 410, 455, "Product Sales Performance")
    rounded(d, [385, 330, 545, 490], "#d1fae5", "#a7f3d0", 80)
    text(d, (465, 392), "Product", "#047857", "h2", "mm")
    text(d, (465, 418), "distribution", "#047857", "body", "mm")
    for y, label, val in [(535, "Crushed Stone", "8"), (565, "Base Course", "6"), (595, "Sand", "4")]:
        pill(d, 306, y, label)
        text(d, (588, y + 5), val, INK, "small")
    card(d, 695, 240, 485, 455, "Today's Transactions")
    table(d, 715, 305, 445, ["DR #", "Customer", "Truck", "Total", "Mode"], [
        ["DR-001", "ABC Construction", "TAB-1234", "PHP 18,500", "CASH"],
        ["DR-002", "North Builders", "JAF-1188", "PHP 22,400", "P.O"],
        ["DR-003", "City Works", "TRK-2101", "PHP 15,250", "BANK"],
    ], [78, 128, 84, 92, 63])
    save(img, "02-dashboard.png")


def make_daily_entry():
    img = Image.new("RGB", (W, H), "#94a3b8")
    d = ImageDraw.Draw(img)
    rounded(d, [205, 28, 1015, 725], "#ffffff", None, 18)
    text(d, (235, 55), "Add Daily Entry", INK, "h1")
    text(d, (235, 90), "Record customer, truck, payment mode, product dimensions, fees, notes, and attachments.", MUTED, "body")
    field(d, 235, 125, 360, "Customer", "ABC Construction Inc.")
    field(d, 625, 125, 360, "Truck Plate #", "TAB-1234")
    field(d, 235, 200, 360, "Mode of Payment", "SPLIT")
    field(d, 625, 200, 360, "Customer Credit Balance", "PHP 12,500.00")
    rounded(d, [235, 280, 985, 338], "#f0fdf4", "#bbf7d0", 12)
    text(d, (255, 298), "Split Payment: select exactly two payment modes and make sure the amounts match the computed total.", "#047857", "body")
    field(d, 235, 365, 225, "DR Number", "DR-2026-001")
    field(d, 480, 365, 225, "Dimensions (cm)", "400 x 220 x 95")
    field(d, 725, 365, 260, "Unit Price", "Crushed Stone - PHP 850")
    rounded(d, [235, 445, 985, 515], "#ecfdf5", "#bbf7d0", 12)
    text(d, (255, 462), "Auto-Computed Values", "#047857", "h2")
    text(d, (255, 492), "Volume: 8.36 m3    Amount: PHP 7,106.00    Total: PHP 7,356.00", INK, "body")
    field(d, 235, 540, 360, "Fees", "DR Capitol, Delivery Fee, Passway, Kulot")
    field(d, 625, 540, 360, "Attachments", "0/5 images - Add Image")
    field(d, 235, 615, 750, "Notes (optional)", "Delivery received by site guard.")
    rounded(d, [735, 675, 875, 712], "#ffffff", BORDER, 10)
    text(d, (775, 685), "Cancel", INK, "body")
    rounded(d, [885, 675, 985, 712], GREEN, GREEN, 10)
    text(d, (906, 685), "Save Entry", "#ffffff", "body")
    save(img, "03-add-daily-entry.png")


def make_daily_ledger():
    img, d = base("Daily Transactions")
    header(d, "Today's Ledger", "Review, filter, edit, and validate daily transactions.", "Add Entry")
    rounded(d, [260, 100, 555, 140], "#ffffff", BORDER, 10)
    text(d, (276, 112), "Search DR#, customer, truck...", "#94a3b8", "body")
    x = 575
    for label in ["ALL", "CASH", "P.O", "OFFSET", "GCASH", "BANK", "CREDIT", "SPLIT"]:
        pill(d, x, 109, label, "#f1f5f9" if label == "ALL" else "#d1fae5", "#475569" if label == "ALL" else "#047857")
        x += int(d.textlength(label, font=F["tiny"])) + 30
    card(d, 260, 170, 920, 485)
    table(d, 278, 188, 884, ["#", "DR #", "Customer", "Product", "Volume", "Total", "Mode", "Status", "Attachments"], [
        ["1", "DR-001", "ABC Construction", "Crushed Stone", "8.36", "PHP 7,356", "SPLIT", "PAID", "View (2)"],
        ["2", "DR-002", "North Builders", "Base Course", "12.20", "PHP 10,370", "P.O", "PENDING", "-"],
        ["3", "DR-003", "City Works", "Sand", "6.80", "PHP 4,760", "CASH", "PAID", "View (1)"],
    ], [38, 78, 145, 110, 78, 105, 78, 90, 95])
    d.rectangle([260, 620, 1180, 655], fill="#0f172a")
    text(d, (280, 630), "3 entries", "#cbd5e1", "small")
    text(d, (880, 630), "Total Volume 27.36 m3     Total Amount PHP 22,486.00", "#ffffff", "small")
    save(img, "04-daily-ledger.png")


def make_customers_logistics():
    img, d = base("Customers")
    header(d, "Customers and Logistics", "Maintain customer records, trucks, haulers, and material prices.", "Add Customer")
    card(d, 260, 105, 430, 250, "Customer Masterlist")
    for i, (name, sub) in enumerate([("ABC Construction Inc.", "+63 912 345 6789"), ("North Builders", "Procurement Office"), ("City Works", "Cagayan de Oro")]):
        y = 170 + i * 55
        rounded(d, [285, y, 660, y + 42], "#f8fafc", BORDER, 10)
        text(d, (300, y + 10), name, INK, "body")
        text(d, (500, y + 12), sub, MUTED, "small")
    card(d, 720, 105, 460, 250, "Truck List")
    table(d, 740, 165, 420, ["Plate", "Driver", "Customer", "Capacity", "Hauler"], [
        ["TAB-1234", "R. Santos", "ABC", "8.36", "YES"],
        ["JAF-1188", "M. Cruz", "North", "12.20", "NO"],
        ["TRK-2101", "A. Lim", "City", "6.80", "YES"],
    ], [85, 90, 80, 80, 75], row_h=35)
    card(d, 260, 385, 920, 250, "Pricing")
    table(d, 280, 445, 880, ["Material", "Unit Price", "Effective Date"], [
        ["Crushed Stone", "PHP 850.00 / m3", "Aug 01, 2026"],
        ["Base Course", "PHP 780.00 / m3", "Aug 01, 2026"],
        ["Sand", "PHP 700.00 / m3", "Aug 01, 2026"],
    ], [350, 260, 270], row_h=40)
    save(img, "05-customers-logistics.png")


def make_expenses_ar():
    img, d = base("Expenses")
    header(d, "Expenses and Accounts Receivable", "Track operating expenses and settle pending customer balances.", "Save Expense")
    card(d, 260, 105, 350, 525, "Add New Expense")
    y = 170
    for label, value in [("Amount", "PHP 5,250.00"), ("Category", "Diesel"), ("Liters Counter", "75.00"), ("Payee / Supplier", "RTM Gas Station"), ("Description", "Diesel for loader operations"), ("Date", "2026-08-11")]:
        field(d, 285, y, 300, label, value)
        y += 72
    stat(d, 640, 105, 170, "Weekly Expenses", "PHP 42,800", "12 transactions", "#dc2626")
    stat(d, 825, 105, 170, "Pending AR", "PHP 64,300", "P.O, OFFSET, and Split", "#b45309")
    stat(d, 1010, 105, 170, "Credit Settled", "PHP 18,500", "Customer credit", "#047857")
    card(d, 640, 250, 540, 380, "Accounts Receivable")
    table(d, 660, 310, 500, ["Customer", "DR #", "Total", "Mode", "Action"], [
        ["North Builders", "DR-002", "PHP 10,370", "P.O", "Record Payment"],
        ["City Works", "DR-004", "PHP 8,130", "OFFSET", "Use Credit"],
        ["ABC Construction", "DR-006", "PHP 6,500", "SPLIT / P.O", "Record Payment"],
    ], [140, 80, 95, 75, 110], row_h=44)
    save(img, "06-expenses-ar.png")


def make_fuel():
    img, d = base("Fuel Management")
    header(d, "Fuel Management", "Monitor inventory, purchases, issuances, and adjustments.", "Refresh")
    x = 260
    for label, active in [("Overview", True), ("Fuel Purchases", False), ("Fuel Issuances", False), ("Inventory History", False)]:
        rounded(d, [x, 95, x + 150, 132], "#0f172a" if active else "#ffffff", BORDER, 10)
        text(d, (x + 14, 106), label, "#ffffff" if active else MUTED, "small")
        x += 160
    for x, args in zip([260, 493, 726, 959], [
        ("Current Fuel Inventory", "3,250 L", "Value: PHP 211,250", "#047857"),
        ("Purchased This Month", "5,000 L", "Total cost: PHP 325,000", "#0369a1"),
        ("Issued This Month", "1,750 L", "Total value: PHP 113,750", "#b45309"),
        ("Average Cost", "PHP 65 / L", "Weighted average", "#7c3aed"),
    ]):
        stat(d, x, 165, 205, *args)
    card(d, 260, 320, 300, 260, "Quick Actions")
    for y, label in [(385, "Add Fuel Purchase"), (435, "Issue Fuel"), (485, "Post Unposted Purchase")]:
        rounded(d, [285, y, 535, y + 36], GREEN if "Add" in label else "#f8fafc", BORDER, 10)
        text(d, (330, y + 10), label, "#ffffff" if "Add" in label else INK, "body")
    card(d, 590, 320, 590, 260, "Inventory Adjustment")
    field(d, 615, 380, 170, "Date", "2026-08-11")
    field(d, 805, 380, 170, "Liters Delta", "-25.00")
    field(d, 995, 380, 160, "Unit Cost", "65.00")
    field(d, 615, 460, 250, "Reference", "ADJ-2026-001")
    field(d, 885, 460, 270, "Description", "Calibration correction")
    text(d, (615, 545), "New purchases post to Expenses by default; opening balance is only for beginning inventory.", MUTED, "small")
    save(img, "07-fuel-management.png")


def make_offset():
    img, d = base("Accounts Ledger")
    header(d, "Accounts Ledger", "Manage hauler payable balances and customer credit activity.", "Export Excel")
    rounded(d, [260, 95, 395, 132], "#0f172a", BORDER, 10)
    text(d, (277, 106), "Hauler Ledger", "#ffffff", "small")
    rounded(d, [405, 95, 540, 132], "#ffffff", BORDER, 10)
    text(d, (422, 106), "Customer Ledger", MUTED, "small")
    for x, args in zip([260, 493, 726, 959], [
        ("Hauling Earnings", "PHP 84,000", "Credit this period", "#047857"),
        ("Product Offsets", "PHP 18,500", "Debit this period", "#b45309"),
        ("Diesel Offsets", "PHP 12,450", "Debit this period", "#0369a1"),
        ("Net Payable", "PHP 53,050", "Closing balance", "#047857"),
    ]):
        stat(d, x, 155, 205, *args)
    rounded(d, [260, 288, 1180, 335], "#f0fdf4", "#bbf7d0", 12)
    text(d, (280, 303), "Net Payable = Opening Balance + Hauling Earnings - Product Offsets - Diesel Offsets - Cash Payments, plus/minus manual adjustments.", "#047857", "body")
    card(d, 260, 365, 545, 300, "Running Ledger")
    table(d, 280, 425, 505, ["Date", "Type", "Description", "Debit", "Credit", "Balance"], [
        ["Aug 01", "Opening", "Beginning balance", "", "PHP 10,000", "PHP 10,000"],
        ["Aug 05", "Hauling", "4 trips x PHP 5,000", "", "PHP 20,000", "PHP 30,000"],
        ["Aug 08", "Adjustment", "Correction", "PHP 1,500", "", "PHP 28,500"],
    ], [65, 75, 130, 80, 80, 75], row_h=39)
    card(d, 835, 365, 345, 300, "Add Hauler Transaction")
    y = 425
    for label, value in [("Transaction Type", "Opening Balance / Adjustment"), ("Entry Side", "Credit adds; Debit reduces"), ("Amount", "PHP 10,000.00"), ("Reason", "Required for manual balance changes")]:
        field(d, 860, y, 295, label, value)
        y += 58
    save(img, "08-accounts-ledger.png")


def make_reports():
    img, d = base("Reports")
    header(d, "Reports", "Sales, customer performance, expenses, net income, and product views.", "CSV")
    x = 260
    for label, active in [("Sales Summary", True), ("Customer Sales History", False), ("Expense Summary", False), ("Expense vs Revenue", False), ("Product Sales Report", False)]:
        rounded(d, [x, 95, x + 155, 132], "#0f172a" if active else "#ffffff", BORDER, 10)
        text(d, (x + 10, 106), label, "#ffffff" if active else MUTED, "small")
        x += 165
    for x, args in zip([260, 493, 726, 959], [
        ("Net Sales", "PHP 912,450", "Selected period", "#047857"),
        ("Extra Fees", "PHP 21,300", "Fees included", "#b45309"),
        ("Total Volume", "1,064.42 m3", "Material moved", "#0369a1"),
        ("Customer Credit", "PHP 42,750", "Credit usage", "#7c3aed"),
    ]):
        stat(d, x, 165, 205, *args)
    card(d, 260, 320, 920, 335, "Monthly Breakdown")
    table(d, 280, 385, 880, ["Period", "Transactions", "Volume", "Cash", "P.O", "Bank", "Net Sales"], [
        ["Aug 2026", "132", "1,064.42", "PHP 284,000", "PHP 188,500", "PHP 96,000", "PHP 912,450"],
        ["Totals", "132", "1,064.42", "PHP 284,000", "PHP 188,500", "PHP 96,000", "PHP 912,450"],
    ], [145, 110, 110, 130, 130, 120, 135], row_h=48)
    save(img, "09-reports.png")


def make_access():
    img, d = base("Access Control")
    header(d, "Access Control", "Manage user accounts, group permissions, and audit activity.", "Save Access")
    card(d, 260, 105, 405, 500, "User Group Access")
    field(d, 285, 170, 350, "Group", "Encoder")
    field(d, 285, 245, 350, "Search Permissions", "daily ledger, add, export...")
    rounded(d, [285, 330, 635, 405], "#f0fdf4", "#bbf7d0", 12)
    text(d, (305, 348), "Selected permissions", "#047857", "h2")
    text(d, (305, 378), "Dashboard View, Daily Ledger View, Daily Ledger Add, Customers View", INK, "small")
    pill(d, 305, 440, "Dashboard View")
    pill(d, 430, 440, "Daily Ledger Add")
    pill(d, 305, 475, "Reports Export", "#f1f5f9", "#475569")
    pill(d, 430, 475, "Fuel Adjust", "#fef3c7", "#92400e")
    card(d, 700, 105, 480, 220, "Create User Account")
    field(d, 725, 170, 205, "Email Address", "user@example.com")
    field(d, 950, 170, 205, "Password", "Generated password")
    rounded(d, [725, 255, 1155, 292], GREEN, GREEN, 10)
    text(d, (890, 265), "Create Account", "#ffffff", "body")
    card(d, 700, 355, 480, 250, "User Roles and Audit Log")
    table(d, 720, 415, 440, ["User", "Role", "Action", "Table"], [
        ["encoder@jafcor", "Encoder", "Created record", "Transactions"],
        ["manager@jafcor", "Manager", "Updated access", "User Group"],
    ], [135, 80, 115, 110], row_h=42)
    save(img, "10-access-control.png")


def set_cell_shading(cell, fill: str):
    tc_pr = cell._tc.get_or_add_tcPr()
    shd = OxmlElement("w:shd")
    shd.set(qn("w:fill"), fill.replace("#", ""))
    tc_pr.append(shd)


def set_cell_border(cell, color="DADCE0"):
    tc_pr = cell._tc.get_or_add_tcPr()
    borders = tc_pr.first_child_found_in("w:tcBorders")
    if borders is None:
        borders = OxmlElement("w:tcBorders")
        tc_pr.append(borders)
    for edge in ("top", "left", "bottom", "right", "insideH", "insideV"):
        tag = "w:" + edge
        element = borders.find(qn(tag))
        if element is None:
            element = OxmlElement(tag)
            borders.append(element)
        element.set(qn("w:val"), "single")
        element.set(qn("w:sz"), "4")
        element.set(qn("w:space"), "0")
        element.set(qn("w:color"), color)


def table_style(table_obj, header_fill="E8EEF5"):
    table_obj.alignment = WD_TABLE_ALIGNMENT.CENTER
    for r_idx, row in enumerate(table_obj.rows):
        for cell in row.cells:
            set_cell_border(cell)
            cell.vertical_alignment = WD_CELL_VERTICAL_ALIGNMENT.CENTER
            for p in cell.paragraphs:
                p.paragraph_format.space_after = Pt(0)
                for run in p.runs:
                    run.font.name = "Calibri"
                    run.font.size = Pt(9.5)
            if r_idx == 0:
                set_cell_shading(cell, header_fill)
                for p in cell.paragraphs:
                    for run in p.runs:
                        run.bold = True
                        run.font.color.rgb = RGBColor(31, 77, 120)


def add_caption(doc: Document, label: str):
    p = doc.add_paragraph()
    p.alignment = WD_ALIGN_PARAGRAPH.CENTER
    p.paragraph_format.space_before = Pt(2)
    p.paragraph_format.space_after = Pt(8)
    r = p.add_run(label)
    r.italic = True
    r.font.size = Pt(9)
    r.font.color.rgb = RGBColor(100, 116, 139)


def add_image(doc: Document, name: str, caption: str):
    path = ASSET_DIR / name
    if path.exists():
        p = doc.add_paragraph()
        p.alignment = WD_ALIGN_PARAGRAPH.CENTER
        p.paragraph_format.keep_with_next = True
        p.add_run().add_picture(str(path), width=Inches(6.25))
        add_caption(doc, caption)


def add_callout(doc: Document, text_value: str):
    table_obj = doc.add_table(rows=1, cols=1)
    cell = table_obj.cell(0, 0)
    set_cell_shading(cell, "F0FDF4")
    set_cell_border(cell, "BBF7D0")
    p = cell.paragraphs[0]
    p.paragraph_format.space_after = Pt(0)
    r = p.add_run(text_value)
    r.font.color.rgb = RGBColor(4, 120, 87)
    r.font.size = Pt(10)
    doc.add_paragraph()


def add_bullets(doc: Document, items):
    for item in items:
        p = doc.add_paragraph(style="List Bullet")
        p.add_run(item)


def add_steps(doc: Document, items):
    for index, item in enumerate(items, start=1):
        p = doc.add_paragraph()
        p.paragraph_format.left_indent = Inches(0.22)
        p.paragraph_format.first_line_indent = Inches(-0.22)
        p.paragraph_format.space_after = Pt(4)
        label = p.add_run(f"Step {index}: ")
        label.bold = True
        label.font.color.rgb = RGBColor(31, 77, 120)
        p.add_run(item)


def add_summary_table(doc: Document, headers, rows):
    t = doc.add_table(rows=1, cols=len(headers))
    for i, h in enumerate(headers):
        t.rows[0].cells[i].text = h
    for row in rows:
        cells = t.add_row().cells
        for i, value in enumerate(row):
            cells[i].text = value
    table_style(t)
    return t


def style_doc(doc: Document):
    section = doc.sections[0]
    section.page_width = Inches(8.5)
    section.page_height = Inches(11)
    section.orientation = WD_ORIENTATION.PORTRAIT
    for margin in ("top_margin", "right_margin", "bottom_margin", "left_margin"):
        setattr(section, margin, Inches(1))
    styles = doc.styles
    styles["Normal"].font.name = "Calibri"
    styles["Normal"].font.size = Pt(11)
    styles["Normal"].paragraph_format.space_after = Pt(6)
    styles["Normal"].paragraph_format.line_spacing = 1.25
    for name, size, color, before, after in [
        ("Heading 1", 16, RGBColor(46, 116, 181), 18, 10),
        ("Heading 2", 13, RGBColor(46, 116, 181), 14, 7),
        ("Heading 3", 12, RGBColor(31, 77, 120), 10, 5),
    ]:
        style = styles[name]
        style.font.name = "Calibri"
        style.font.size = Pt(size)
        style.font.color.rgb = color
        style.paragraph_format.space_before = Pt(before)
        style.paragraph_format.space_after = Pt(after)
        style.paragraph_format.keep_with_next = True
    footer = section.footer.paragraphs[0]
    footer.alignment = WD_ALIGN_PARAGRAPH.CENTER
    run = footer.add_run("JAFCOR Management System User Manual")
    run.font.size = Pt(8)
    run.font.color.rgb = RGBColor(100, 116, 139)


def build_manual():
    doc = Document()
    style_doc(doc)

    title = doc.add_paragraph()
    title.alignment = WD_ALIGN_PARAGRAPH.CENTER
    title.paragraph_format.space_after = Pt(4)
    r = title.add_run("JAFCOR Management System")
    r.bold = True
    r.font.size = Pt(26)
    r.font.color.rgb = RGBColor(15, 23, 42)
    subtitle = doc.add_paragraph()
    subtitle.alignment = WD_ALIGN_PARAGRAPH.CENTER
    sr = subtitle.add_run("Friendly User Manual")
    sr.font.size = Pt(14)
    sr.font.color.rgb = RGBColor(71, 85, 105)
    meta = doc.add_paragraph()
    meta.alignment = WD_ALIGN_PARAGRAPH.CENTER
    mr = meta.add_run("Prepared for operations, accounting, logistics, and administrative users")
    mr.font.size = Pt(10)
    mr.font.color.rgb = RGBColor(100, 116, 139)
    doc.add_paragraph()
    add_callout(doc, "This guide uses sample data in screenshots for training and orientation. Available buttons and modules may vary depending on the user's assigned access permissions.")
    add_image(doc, "01-login.png", "Figure 1. Actual login screen.")

    doc.add_heading("Contents", level=1)
    add_bullets(doc, [
        "Getting Started",
        "Dashboard",
        "Daily Transactions",
        "Customers and Accounts Receivable",
        "Logistics: Trucks and Pricing",
        "Expenses",
        "Fuel Management",
        "Accounts Ledger",
        "Reports",
        "Access Control",
        "Quick Reference and FAQ",
    ])

    doc.add_page_break()
    doc.add_heading("Getting Started", level=1)
    doc.add_heading("Signing In", level=2)
    add_steps(doc, [
        "Open the JAFCOR Management System in your browser.",
        "Enter your email address and password.",
        "Click Sign In.",
        "If your account is new or unavailable, contact a manager or administrator for access.",
    ])
    doc.add_heading("Navigation and Access", level=2)
    add_bullets(doc, [
        "Use the left sidebar to move between modules.",
        "Menu groups such as Daily Transactions, Customers, and Logistics can expand to show submodules.",
        "The sidebar can be collapsed using the panel button near the top.",
        "If a module or button is missing, your user group may not have permission for that action.",
        "Read-only users can review records but cannot add, edit, delete, upload, or export unless granted access.",
        "The database enforces the same module permissions used by the interface, including transaction attachments.",
    ])
    add_summary_table(doc, ["Common Control", "Purpose"], [
        ["Refresh", "Reloads the latest data from the system."],
        ["Search", "Filters records by customer, DR number, truck, material, payee, or reference."],
        ["Add", "Opens a form or modal for creating a new record."],
        ["Edit", "Updates an existing record, usually shown as a pencil icon or by double-clicking a row."],
        ["Delete", "Removes a record after confirmation. Use carefully."],
        ["Export", "Downloads a CSV, Excel-compatible file, or PDF/print view when allowed."],
    ])

    doc.add_heading("Dashboard", level=1)
    add_image(doc, "02-dashboard.png", "Figure 2. Dashboard overview with summary cards and recent transactions.")
    add_bullets(doc, [
        "Shows the current day's total sales, volume, transaction count, GCash, bank transfer, and pending receivables.",
        "The Product Sales Performance section summarizes product movement and can open the product report.",
        "Today's Transactions lists the latest daily entries for quick review.",
        "Clicking summary cards or View All takes the user to the related ledger or report.",
    ])

    doc.add_heading("Daily Transactions", level=1)
    add_image(doc, "03-add-daily-entry.png", "Figure 3. Add Daily Entry form with product, payment, and attachment areas.")
    doc.add_heading("Add a Daily Entry", level=2)
    add_steps(doc, [
        "Go to Daily Transactions, then click Add Entry.",
        "Select the customer and truck plate number.",
        "Choose the mode of payment: Cash, P.O, Offset, GCash, Bank Transfer, Customer Credit, Donation, or Split.",
        "Enter the DR number and product dimensions in centimeters.",
        "Select the product price. The unit price follows the Pricing module.",
        "Review the auto-computed volume, amount, fees, and total.",
        "Add optional images, up to five attachments, if your group has upload access.",
        "Add notes when helpful, then click Save Entry.",
    ])
    add_callout(doc, "For Split payment, select exactly two payment modes and make sure the split amounts equal the computed total. Customer Credit can be used only when the selected customer has enough available credit. DR numbers cannot be reused.")
    add_image(doc, "04-daily-ledger.png", "Figure 4. Daily ledger with filters, totals, status, and attachment indicators.")
    doc.add_heading("Review the Daily Ledger", level=2)
    add_bullets(doc, [
        "Use search to find entries by DR number, customer, or truck.",
        "Use payment filters such as Cash, P.O, Offset, GCash, Bank, Credit, Donate, and Split.",
        "Use Product filtering when product values are available.",
        "Hover over a row to reveal edit/delete controls if your access allows it.",
        "Click View on the Attachments column to preview uploaded images.",
        "The bottom bar shows filtered entry count, total volume, and total amount.",
    ])

    doc.add_heading("Customers and Accounts Receivable", level=1)
    add_image(doc, "05-customers-logistics.png", "Figure 5. Customer, truck, and pricing areas shown with sample data.")
    doc.add_heading("Customer Masterlist", level=2)
    add_bullets(doc, [
        "Stores customer name, contact details, and address.",
        "Use Add Customer to create a record.",
        "Use search to find customers quickly.",
        "Edit or delete controls appear only for users with the proper permissions.",
    ])
    doc.add_heading("Accounts Receivable", level=2)
    add_bullets(doc, [
        "Tracks the outstanding P.O and Offset amount from direct payments and Split transactions.",
        "Search by customer or DR number.",
        "Use Record Payment for an external settlement and enter the payment date, method, official receipt or reference, and remarks.",
        "Use Customer Credit only when the customer has enough available credit; only the receivable portion is settled.",
        "Review Recent Settlements for a traceable payment history. Void an incorrect settlement with a required reason to reopen the receivable.",
        "Use the download buttons to export receivable reports or a statement of account.",
    ])

    doc.add_heading("Logistics: Trucks and Pricing", level=1)
    doc.add_heading("Truck List", level=2)
    add_bullets(doc, [
        "Stores plate number, driver, assigned customer, truck dimensions, capacity, and hauler status.",
        "The Hauler checkbox identifies trucks that can be used in hauler and fuel workflows.",
        "Truck capacity is calculated from length, width, and height when dimensions are supplied.",
    ])
    doc.add_heading("Pricing", level=2)
    add_bullets(doc, [
        "Stores material type, unit price per cubic meter, and effective date.",
        "Daily Entry uses this pricing list when selecting product price.",
        "Keep pricing records updated before users encode sales transactions.",
    ])

    doc.add_heading("Expenses", level=1)
    add_image(doc, "06-expenses-ar.png", "Figure 6. Expense form and Accounts Receivable workflow overview.")
    add_bullets(doc, [
        "Use Expenses Management to record operating expenses such as diesel, salary/advances, repairs, and miscellaneous costs.",
        "Enter Amount, Category, Payee/Supplier, Description/Remarks, and Date.",
        "If Diesel is selected, enter the Liters Counter.",
        "New categories can be added from the category area when needed.",
        "The expense ledger can be searched by category, payee, or description.",
        "Users with edit access can double-click an expense row to edit it.",
        "Expenses posted from Fuel Management are marked Fuel Linked and must be corrected from the source fuel movement.",
    ])

    doc.add_heading("Fuel Management", level=1)
    add_image(doc, "07-fuel-management.png", "Figure 7. Fuel overview, quick actions, and inventory adjustment form.")
    doc.add_heading("Fuel Tabs", level=2)
    add_summary_table(doc, ["Tab", "Use"], [
        ["Overview", "Reviews current fuel inventory, monthly purchases, monthly issuances, and weighted average cost."],
        ["Fuel Purchases", "Records fuel bought from suppliers with date, supplier, reference, liters, price per liter, and remarks."],
        ["Fuel Issuances", "Records fuel issued to a category, person/equipment, or hauler truck."],
        ["Inventory History", "Shows inventory movement history and allows adjustments or reversals when permitted."],
    ])
    doc.add_heading("Important Fuel Notes", level=2)
    add_bullets(doc, [
        "Use Add Fuel Purchase when fuel inventory increases because of a supplier purchase. Post to Expenses is selected by default.",
        "A posted purchase creates a linked Diesel expense using the supplier, amount, date, and reference from the fuel record.",
        "Use Post on an older Unposted purchase when it should also appear in Expenses.",
        "Use Issue Fuel when fuel leaves inventory for operations, equipment, haulers, or other categories.",
        "Use Inventory Adjustment for corrections, physical count differences, or setup movements.",
        "Check Opening balance only when setting the beginning inventory balance.",
        "Use Reverse to cancel a movement through a reversal entry instead of manually deleting history. Reversing a purchase also removes its linked expense.",
        "CSV and PDF export options appear only for users with export access.",
    ])

    doc.add_heading("Accounts Ledger", level=1)
    add_image(doc, "08-accounts-ledger.png", "Figure 8. Accounts Ledger with hauler statement formula and transaction type guidance.")
    doc.add_heading("Hauler Ledger", level=2)
    add_bullets(doc, [
        "Tracks the amount payable to a selected hauler within a selected date range.",
        "Quick Filter supports This Month, Last Month, This Quarter, and Custom range.",
        "Running Ledger shows the date, transaction type, description, debit, credit, and running balance.",
        "Hauler Statement summarizes opening balance, hauling earnings, product offsets, diesel offsets, cash payments, adjustments, and closing balance.",
    ])
    add_callout(doc, "Net Payable = Opening Balance + Hauling Earnings - Product Offsets - Diesel Offsets - Cash Payments, plus/minus manual adjustments.")
    doc.add_heading("Transaction Types", level=2)
    add_summary_table(doc, ["Type", "Meaning", "Typical Effect"], [
        ["Hauling Service", "Records hauler work. Users add truck rows, trips, and rate per trip.", "Credit; increases amount payable to hauler."],
        ["Cash Payment", "Records cash/check/bank payment made to the hauler.", "Debit; reduces amount payable."],
        ["Opening Balance", "Starting or carry-over balance before the selected period or before system use.", "Credit or debit depending on entry side."],
        ["Adjustment", "Manual correction after opening balance and transactions, usually for reconciliation.", "Credit or debit depending on entry side."],
    ])
    doc.add_heading("Customer Ledger", level=2)
    add_bullets(doc, [
        "Separates customer receivable activity from customer advance credits.",
        "Pending P.O/OFFSET amounts, including the receivable portion of Split transactions, can be settled using Customer Credit only when the selected customer has enough credit balance.",
        "Customer Credit Ledger shows advance payments, purchases used, manual adjustments, opening balance, and closing balance.",
    ])

    doc.add_heading("Reports", level=1)
    add_image(doc, "09-reports.png", "Figure 9. Reports module with tabs, filters, totals, and export controls.")
    add_summary_table(doc, ["Report Tab", "Use"], [
        ["Sales Summary", "Summarizes net sales, volume, payment modes, extra fees, and totals by period."],
        ["Customer Sales History", "Filters sales by customer, payment mode, and product with transaction drill-down."],
        ["Expense Summary", "Shows expenses by day/week/month and category."],
        ["Expense vs Revenue", "Compares revenue line items and expense line items to compute net income."],
        ["Product Sales Report", "Shows quantity sold, volume, and revenue by material type."],
    ])
    add_bullets(doc, [
        "Set the date range before exporting.",
        "Use customer, payment mode, material, and grouping filters depending on the active tab.",
        "Use CSV for spreadsheet review and PDF/Print for presentation or filing. Each export control follows its assigned permission.",
        "Report queries load all matching records across result pages, including periods with more than 1,000 rows.",
        "Double-click report drill-down rows when transaction editing is allowed.",
    ])

    doc.add_heading("Access Control", level=1)
    add_image(doc, "10-access-control.png", "Figure 10. Access Control for user groups, accounts, roles, and audit activity.")
    doc.add_heading("User Group Access", level=2)
    add_steps(doc, [
        "Select the user group.",
        "Search for the module or action if needed.",
        "Check or uncheck the permissions that group should have.",
        "Click Save Access.",
        "Ask affected users to refresh or sign in again if their permissions do not update immediately.",
    ])
    doc.add_heading("Create User Account", level=2)
    add_bullets(doc, [
        "Enter the user's email address.",
        "Use the generated password or enter a password with at least six characters.",
        "Copy the credentials after creation and share them through an approved internal channel.",
        "Assign the correct role or user group in User Roles.",
    ])
    doc.add_heading("Audit Log", level=2)
    add_bullets(doc, [
        "Shows user activity such as created, updated, and deleted records.",
        "Use it for operational traceability and troubleshooting.",
        "Audit visibility depends on the user's access permissions.",
    ])

    doc.add_heading("Quick Reference and FAQ", level=1)
    add_summary_table(doc, ["Question", "Answer"], [
        ["Why do I not see a module?", "Your user group may not have view access for that module."],
        ["Why is a button missing?", "Your group may have view-only access without add/edit/delete/export permissions."],
        ["What is Opening Balance?", "The starting or carry-over balance before normal ledger transactions."],
        ["What is Adjustment?", "A manual correction made after opening balance and transactions, usually for reconciliation."],
        ["When should I use Split payment?", "Use it when a daily transaction is paid through exactly two payment modes."],
        ["Why can't I use Customer Credit?", "The selected customer may not have enough available credit balance."],
        ["Why does Diesel expense ask for liters?", "The Diesel category tracks liters counter for operational monitoring."],
        ["Why can I not mark an AR row as paid directly?", "Use Record Payment or Customer Credit so the settlement has an auditable date, method, reference, and history."],
        ["Why is a DR number rejected?", "A new daily transaction cannot reuse an existing DR number; review the existing entry first."],
        ["Should records be deleted?", "Delete only when the entry is truly wrong and deletion is allowed by company procedure."],
    ])
    doc.add_heading("Recommended Daily Routine", level=2)
    add_steps(doc, [
        "Check Pricing and customer/truck records before encoding sales.",
        "Record Daily Transactions as soon as DR details are available.",
        "Attach supporting images when required.",
        "Review Today's Ledger totals before end of day.",
        "Record expenses and fuel movements on the same day whenever possible.",
        "Review Accounts Receivable, Accounts Ledger, and Reports regularly for reconciliation.",
    ])

    doc.save(OUT)


def main():
    ASSET_DIR.mkdir(parents=True, exist_ok=True)
    make_dashboard()
    make_daily_entry()
    make_daily_ledger()
    make_customers_logistics()
    make_expenses_ar()
    make_fuel()
    make_offset()
    make_reports()
    make_access()
    build_manual()
    print(OUT)


if __name__ == "__main__":
    main()
