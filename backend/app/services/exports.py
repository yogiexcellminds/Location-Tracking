"""Turns report rows into Excel, CSV and PDF files."""

import csv
import io
import json
from collections.abc import Callable, Mapping, Sequence
from dataclasses import dataclass
from datetime import date, datetime
from typing import Any
from xml.sax.saxutils import escape

from openpyxl import Workbook
from openpyxl.cell import WriteOnlyCell
from openpyxl.styles import Font
from openpyxl.utils import get_column_letter
from reportlab.lib import colors
from reportlab.lib.pagesizes import A4, landscape
from reportlab.lib.styles import ParagraphStyle
from reportlab.lib.units import mm
from reportlab.platypus import LongTable, Paragraph, SimpleDocTemplate, Spacer, TableStyle

from app.config import get_settings
from app.services.alerts import LABELS

Row = Mapping[str, Any]
# Laying out a PDF takes far longer per row than the other formats.
MAX_ROWS = {"xlsx": 100_000, "csv": 100_000, "pdf": 5_000}
MEDIA_TYPES = {
    "xlsx": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
    "csv": "text/csv; charset=utf-8",
    "pdf": "application/pdf",
}


@dataclass(frozen=True)
class Column:
    heading: str
    value: Callable[[Row], Any]
    width: int = 14  # characters in Excel, share of the page width in PDF


def _field(name: str) -> Callable[[Row], Any]:
    return lambda row: row[name]


def _label(name: str) -> Callable[[Row], str]:
    return lambda row: (row[name] or "").replace("_", " ").capitalize()


def _event(name: str) -> Callable[[Row], str]:
    return lambda row: LABELS.get(row[name], row[name])


def _km(row: Row) -> float:
    return round(row["distance_m"] / 1000, 2)


def _hours(name: str) -> Callable[[Row], float | None]:
    return lambda row: None if row[name] is None else round(row[name] / 3600, 2)


def _highlights(row: Row) -> str:
    shown = {
        "long_stop": "Long stop",
        "repeated_route": "Repeated route",
        "low_coverage": "Low coverage",
    }
    return ", ".join(text for key, text in shown.items() if row[key])


def _rate(row: Row) -> float | None:
    return None if row["success_rate"] is None else round(float(row["success_rate"]), 1)


def _details(row: Row) -> str:
    extra = json.dumps(row["details"], ensure_ascii=False) if row["details"] else ""
    return " ".join(filter(None, [row["message"], extra]))


_PERSON = (
    Column("Engineer", _field("engineer"), 22),
    Column("Employee code", _field("employee_code"), 14),
    Column("Region", _field("region"), 14),
)
_DISTANCE = Column("Distance (km)", _km, 14)

_COMPARED = (
    _DISTANCE,
    Column("Travel (hours)", _hours("travel_seconds"), 12),
    Column("Stopped (hours)", _hours("stopped_seconds"), 14),
    Column("Stops", _field("stop_count"), 11),
    Column("Gaps", _field("gap_count"), 10),
    Column("Gaps (hours)", _hours("gap_seconds"), 14),
    Column("Coverage (%)", _rate, 15),
    Column("Days with long stop", _field("long_stop_days"), 13),
    Column("Days with repeated route", _field("repeated_route_days"), 14),
    Column("Days with low coverage", _field("low_coverage_days"), 14),
)

COLUMNS: dict[str, tuple[Column, ...]] = {
    "daily-activity": (
        Column("Date", _field("date"), 18),
        *_PERSON,
        Column("Start", _field("started_at"), 19),
        Column("End", _field("ended_at"), 19),
        _DISTANCE,
        Column("Travel (hours)", _hours("travel_seconds"), 12),
        Column("Stopped (hours)", _hours("stopped_seconds"), 14),
        Column("Stops", _field("stop_count"), 11),
        Column("Longest stop (hours)", _hours("longest_stop_seconds"), 13),
        Column("Gaps", _field("gap_count"), 10),
        Column("Gaps (hours)", _hours("gap_seconds"), 14),
        Column("Coverage (%)", _rate, 15),
        Column("Highlights", _highlights, 20),
    ),
    "engineer-activity": (
        Column("Period from", _field("period"), 18),
        *_PERSON,
        Column("Days", _field("days"), 10),
        *_COMPARED,
    ),
    "region-activity": (
        Column("Period from", _field("period"), 18),
        Column("Region", _field("region"), 20),
        Column("Engineers", _field("engineers"), 15),
        Column("Engineer days", _field("days"), 14),
        *_COMPARED,
    ),
    "daily-distance": (Column("Date", _field("date"), 12), *_PERSON, _DISTANCE),
    "monthly-engineer-distance": (
        *_PERSON,
        Column("Days with tracking", _field("days"), 18),
        _DISTANCE,
    ),
    "monthly-region-distance": (
        Column("Region", _field("region"), 24),
        Column("Engineers", _field("engineers"), 12),
        _DISTANCE,
    ),
    "devices": (
        *_PERSON,
        Column("Status", _label("status"), 13),
        Column("Manufacturer", _field("manufacturer"), 14),
        Column("Model", _field("model"), 14),
        Column("Android", _field("android_version"), 9),
        Column("App version", _field("app_version"), 11),
        Column("Battery (%)", _field("battery_percent"), 11),
        Column("Last sync", _field("last_sync_at"), 19),
    ),
    "tracking-health": (
        Column("Date", _field("date"), 12),
        *_PERSON,
        Column("Device", _field("device"), 20),
        Column("Success rate (%)", _rate, 15),
        Column("Battery used (%)", _field("battery_used_percent"), 15),
        Column("Points used", _field("valid_points"), 12),
        Column("Points not used", _field("rejected_points"), 14),
    ),
    "alerts": (
        Column("Occurred", _field("occurred_at"), 19),
        *_PERSON,
        Column("Alert", _event("alert_type"), 28),
        Column("Severity", _label("severity"), 10),
        Column("Source", _label("source_type"), 11),
        Column("Received", _field("received_at"), 19),
        Column("Status", _label("status"), 13),
        Column("Acknowledged by", _field("acknowledged_by"), 18),
    ),
    "logs": (
        Column("Occurred", _field("occurred_at"), 19),
        Column("Received", _field("received_at"), 19),
        Column("Engineer", _field("engineer"), 20),
        Column("Device", _field("device"), 18),
        Column("Type", _label("kind"), 12),
        Column("Event", _event("code"), 26),
        Column("Severity", _label("severity"), 10),
        Column("Source", _label("source"), 11),
        Column("Details", _details, 40),
    ),
}

_INDICATORS = (
    "Based on phone locations. These are indicators, not proof that a customer was visited."
)
# Printed with every copy of the report.
NOTES = {
    "daily-activity": _INDICATORS,
    "engineer-activity": _INDICATORS,
    "region-activity": _INDICATORS,
}


def _local(value: Any) -> Any:
    """Organisation time without an offset, which Excel cannot store."""
    if isinstance(value, datetime):
        return value.astimezone(get_settings().tz).replace(tzinfo=None, microsecond=0)
    return value


def _text(value: Any) -> str:
    if value is None:
        return ""
    if isinstance(value, datetime):
        return value.strftime("%Y-%m-%d %H:%M:%S")
    return value.isoformat() if isinstance(value, date) else str(value)


def _csv(title: str, note: str, columns: Sequence[Column], rows: Sequence[Row]) -> bytes:
    def safe(value: Any) -> str:
        # Spreadsheets run text starting with these characters as a formula.
        text = _text(value)
        risky = isinstance(value, str) and text.startswith(("=", "+", "-", "@", "\t", "\r"))
        return "'" + text if risky else text

    out = io.StringIO()
    writer = csv.writer(out)
    writer.writerow([c.heading for c in columns])
    writer.writerows([safe(_local(c.value(row))) for c in columns] for row in rows)
    if note:
        writer.writerow([note])
    # The byte order mark makes Excel read names in other scripts correctly.
    return out.getvalue().encode("utf-8-sig")


def _xlsx(title: str, note: str, columns: Sequence[Column], rows: Sequence[Row]) -> bytes:
    book = Workbook(write_only=True)
    sheet = book.create_sheet("Report")
    sheet.freeze_panes = "A2"
    for index, column in enumerate(columns, 1):
        sheet.column_dimensions[get_column_letter(index)].width = column.width

    def cell(value: Any, bold: bool = False) -> WriteOnlyCell:
        value = _local(value)
        if isinstance(value, str):
            # Excel refuses control characters and cells above 32,767 characters.
            value = "".join(ch for ch in value if ch >= " " or ch in "\n\t")[:32_000]
        result = WriteOnlyCell(sheet, value)
        if isinstance(value, str):
            result.data_type = "s"  # never a formula, even if the text starts with "="
        if isinstance(value, datetime):
            result.number_format = "yyyy-mm-dd hh:mm:ss"
        elif isinstance(value, float):
            result.number_format = "0.00"
        if bold:
            result.font = Font(bold=True)
        return result

    sheet.append([cell(c.heading, bold=True) for c in columns])
    for row in rows:
        sheet.append([cell(c.value(row)) for c in columns])
    if total := _total(columns, rows):
        sheet.append([cell(value, bold=True) for value in total])
    if note:
        sheet.append([cell(note)])
    out = io.BytesIO()
    book.save(out)
    return out.getvalue()


def _total(columns: Sequence[Column], rows: Sequence[Row]) -> list[Any] | None:
    if _DISTANCE not in columns or not rows:
        return None
    total = round(sum(row["distance_m"] for row in rows) / 1000, 2)
    line = [total if column is _DISTANCE else None for column in columns]
    return ["Total", *line[1:]]


def _pdf(title: str, note: str, columns: Sequence[Column], rows: Sequence[Row]) -> bytes:
    body = ParagraphStyle("body", fontName="Helvetica", fontSize=7.5, leading=9.5)
    head = ParagraphStyle("head", parent=body, fontName="Helvetica-Bold")
    heading = ParagraphStyle("title", fontName="Helvetica-Bold", fontSize=14, leading=18)

    def paragraph(value: Any, style: ParagraphStyle = body) -> Paragraph:
        # A cell cannot be taller than a page.
        return Paragraph(escape(_text(_local(value))[:1000]), style)

    lines = [[paragraph(c.heading, head) for c in columns]]
    lines += [[paragraph(c.value(row)) for c in columns] for row in rows]
    if total := _total(columns, rows):
        lines.append([paragraph(value, head) for value in total])

    out = io.BytesIO()
    document = SimpleDocTemplate(
        out,
        pagesize=landscape(A4) if len(columns) > 6 else A4,
        leftMargin=12 * mm,
        rightMargin=12 * mm,
        topMargin=14 * mm,
        bottomMargin=16 * mm,
        title=title,
    )
    share = document.width / sum(c.width for c in columns)
    table = LongTable(lines, colWidths=[c.width * share for c in columns], repeatRows=1)
    table.setStyle(
        TableStyle(
            [
                ("BACKGROUND", (0, 0), (-1, 0), colors.HexColor("#eef2f6")),
                ("LINEBELOW", (0, 0), (-1, -1), 0.4, colors.HexColor("#d5dbe1")),
                ("VALIGN", (0, 0), (-1, -1), "TOP"),
            ]
        )
    )
    created = datetime.now(get_settings().tz).strftime("%Y-%m-%d %H:%M")
    printed = f"Created {created}. Times are in {get_settings().org_timezone}."

    def footer(canvas, doc) -> None:
        canvas.setFont("Helvetica", 7.5)
        canvas.drawString(doc.leftMargin, 9 * mm, printed)
        canvas.drawRightString(doc.pagesize[0] - doc.rightMargin, 9 * mm, f"Page {doc.page}")

    story = [Paragraph(escape(title), heading), Spacer(1, 4 * mm)]
    if note:
        story += [Paragraph(escape(note), body), Spacer(1, 3 * mm)]
    story.append(table)
    if not rows:
        story.append(Paragraph("No records for this selection.", body))
    document.build(story, onFirstPage=footer, onLaterPages=footer)
    return out.getvalue()


_WRITERS = {"csv": _csv, "xlsx": _xlsx, "pdf": _pdf}


def render(report: str, file_format: str, title: str, rows: Sequence[Row]) -> bytes:
    return _WRITERS[file_format](title, NOTES.get(report, ""), COLUMNS[report], rows)
