"""Offline owner review. python3 -m pip install openpyxl
python3 scripts/retail_review.py current.json review.xlsx [prior.xlsx]
Use the JSON row array from db/reports/retail_review.sql. Keep all exports private.
"""
import json
import sys
from datetime import date, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo
from datetime import datetime

from openpyxl import Workbook, load_workbook
from openpyxl.styles import Alignment, Font, PatternFill
from openpyxl.worksheet.datavalidation import DataValidation
from openpyxl.utils import get_column_letter

DEPTS = {"Grocer": "Grocer", "Garden": "Garden", "Gift Store": "Gifts"}
CHOICES = ("Review", "Shortlist", "Later", "Exclude")
HEADERS = ["Product", "Range", "Decision", "Draft line", "Review notes", "Media lead", "Variants", "Last receipt", "Last sale", "Orders", "Square parent"]
GREEN = "20483E"


def build(rows, prior=None, today=None):
    today = today or datetime.now(ZoneInfo("Australia/Melbourne")).date()
    if not rows or {r["as_of"] for r in rows} != {today.isoformat()}:
        raise ValueError("No fresh results. Check the sync and rerun before review.")
    wb = Workbook()
    wb.remove(wb.active)
    old = {}
    if prior:
        prev = load_workbook(prior, read_only=True)
        for tab in DEPTS.values():
            for row in prev[tab].iter_rows(min_row=5, values_only=True):
                if row[10]:
                    old[row[10]] = (tab, row)
        prev.close()
    seen = set()
    for dept, tab in DEPTS.items():
        ws = wb.create_sheet(tab)
        ws.sheet_view.showGridLines = False
        ws.freeze_panes = "B5"
        group = [r for r in rows if r["dept"] == dept]
        if len(group) > 6:
            raise ValueError("Unexpected shortlist size")
        for i, width in enumerate([34, 21, 17, 42, 32, 19, 12, 17, 17, 11, 32], 1):
            ws.column_dimensions[get_column_letter(i)].width = width
        for idx, msg in enumerate([
            "POPPIE’S    /    " + tab + "    •    " + today.strftime("%d %b %Y"),
            "Private review only. Check the exact pack, current range, photo rights and wording before considering a feature.",
            "90 days  ·  Orders count qualifying purchases, not units. Blank dates mean no qualifying record. No stock guarantee.",
        ], 1):
            ws.merge_cells(start_row=idx, end_row=idx, start_column=1, end_column=7)
            ws.cell(idx, 1, msg)
        ws.append(HEADERS)
        dv = DataValidation(type="list", formula1='"' + ",".join(CHOICES) + '"', showErrorMessage=True)
        ws.add_data_validation(dv)
        dv.add("C5:C10")
        for r in group:
            key = r["item_id"]
            dates = [date.fromisoformat(r[k]) if r[k] else None for k in ("received", "sold")]
            if (not key or key in seen or not r["product"] or r["variants"] < 1
                    or any(d and not today-timedelta(days=89) <= d <= today for d in dates)
                    or (not dates[0] and (r["orders"] < 3 or not dates[1]))):
                raise ValueError("Invalid identity or evidence")
            seen.add(key)
            media = "Check internal" if r["internal_media"] else "Source photo"
            decision, line, notes = "Review", r.get("draft", ""), ""
            if key in old:
                prev_tab, p = old[key]
                if (prev_tab, p[0], p[1], p[5], p[6]) == (tab, r["product"], r["family"], media, r["variants"]):
                    if p[2] in CHOICES:
                        decision, line, notes = p[2], p[3] or line, p[4]
                else:
                    notes = "Details changed. Review again."
            ws.append([r["product"], r["family"], decision, line, notes, media, r["variants"], *dates, r["orders"], key])
        ws.auto_filter.ref = "A4:K" + str(ws.max_row)
        for i, row in enumerate(ws.rows, 1):
            ws.row_dimensions[i].height = 38 if i == 1 else 26 if i <= 4 else 76
            for c in row:
                if isinstance(c.value, str):
                    c.data_type = "s"
                edit = i > 4 and 3 <= c.column <= 5
                bg = GREEN if i in (1, 4) else "FFF0D9" if edit else "F0F5F1" if i % 2 else "FFFFFF"
                c.fill = PatternFill("solid", fgColor=bg)
                c.font = Font(name="Calibri", size=18 if i == 1 else 11, bold=i in (1, 4) or c.column == 1 and i > 4,
                              color="FFFFFF" if i in (1, 4) else GREEN)
                c.alignment = Alignment(vertical="center", wrap_text=True, indent=1)
                if isinstance(c.value, date):
                    c.number_format = "dd mmm yy"
    if len(seen) != len(rows):
        raise ValueError("Unexpected department")
    return wb


if __name__ == "__main__":
    src, dst, *previous = sys.argv[1:]
    book = build(json.loads(Path(src).read_text()), *previous)
    with open(dst, "xb") as output:
        book.save(output)
