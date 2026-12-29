"""Shared Django admin actions and helpers.

- ExportActionsMixin: "Export selected to CSV" and "... to Excel" for any
  ModelAdmin (every concrete field; passwords and push tokens never).
- CaseFilter: a list of records limited to one case (?case=<id>).
- confirm_action(): a confirmation page before an action that changes or
  removes data; the action runs only after the admin presses the button.
"""

import csv
import io
import json
from datetime import date, datetime
from decimal import Decimal

from django.apps import apps
from django.contrib import admin, messages
from django.contrib.admin import helpers
from django.db import IntegrityError, models
from django.http import HttpResponse, HttpResponseRedirect
from django.template.response import TemplateResponse
from django.utils import timezone
from openpyxl import Workbook
from openpyxl.styles import Font, PatternFill
from openpyxl.utils import get_column_letter

XLSX_CONTENT_TYPE = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"

# Never exported, whatever the model
ALWAYS_EXCLUDED = frozenset({"password", "token", "moderation_backup"})


def _export_fields(model, exclude=(), m2m=()):
    fields = [
        f for f in model._meta.concrete_fields
        if f.name not in ALWAYS_EXCLUDED and f.name not in exclude
    ]
    return fields + [f for f in model._meta.many_to_many if f.name in m2m]


def _cell_value(obj, field):
    if isinstance(field, models.ManyToManyField):
        return ", ".join(str(related) for related in getattr(obj, field.name).all()) or None
    if isinstance(field, models.ForeignKey):
        related = getattr(obj, field.name)
        return str(related) if related is not None else None
    value = getattr(obj, field.attname)
    if field.choices and value not in (None, ""):
        return getattr(obj, f"get_{field.name}_display")()
    if isinstance(value, datetime):
        return timezone.localtime(value).replace(tzinfo=None) if timezone.is_aware(value) else value
    if isinstance(value, Decimal):
        return float(value)
    if isinstance(value, (dict, list)):
        return json.dumps(value, ensure_ascii=False)
    if isinstance(value, models.fields.files.FieldFile):
        return value.name or None
    if hasattr(value, "hex") and not isinstance(value, (str, bytes, float, int)):  # UUID
        return str(value)
    return value


def _stamp():
    return timezone.localtime().strftime("%Y-%m-%d_%H%M")


def export_queryset_csv(queryset, exclude=(), m2m=()):
    model = queryset.model
    fields = _export_fields(model, exclude, m2m)
    buffer = io.StringIO()
    buffer.write("\ufeff")  # BOM: Excel opens Arabic text correctly
    writer = csv.writer(buffer)
    writer.writerow([str(f.verbose_name) for f in fields])
    for obj in queryset.iterator(chunk_size=2000):
        row = []
        for f in fields:
            value = _cell_value(obj, f)
            if isinstance(value, datetime):
                value = value.strftime("%Y-%m-%d %H:%M:%S")
            elif isinstance(value, date):
                value = value.isoformat()
            row.append("" if value is None else value)
        writer.writerow(row)
    response = HttpResponse(buffer.getvalue(), content_type="text/csv; charset=utf-8")
    response["Content-Disposition"] = f'attachment; filename="axon_{model._meta.model_name}_{_stamp()}.csv"'
    return response


def export_queryset_xlsx(queryset, exclude=(), m2m=()):
    model = queryset.model
    fields = _export_fields(model, exclude, m2m)
    wb = Workbook()
    ws = wb.active
    ws.title = str(model._meta.verbose_name_plural)[:31]
    for col, f in enumerate(fields, start=1):
        cell = ws.cell(row=1, column=col, value=str(f.verbose_name))
        cell.font = Font(bold=True, color="FFFFFF")
        cell.fill = PatternFill("solid", fgColor="1F3A5F")
        ws.column_dimensions[get_column_letter(col)].width = max(12, min(40, len(str(f.verbose_name)) + 4))
    ws.freeze_panes = "A2"
    for r, obj in enumerate(queryset.iterator(chunk_size=2000), start=2):
        for c, f in enumerate(fields, start=1):
            value = _cell_value(obj, f)
            cell = ws.cell(row=r, column=c, value=value)
            if isinstance(value, datetime):
                cell.number_format = "yyyy-mm-dd hh:mm"
            elif isinstance(value, date):
                cell.number_format = "yyyy-mm-dd"
    buffer = io.BytesIO()
    wb.save(buffer)
    response = HttpResponse(buffer.getvalue(), content_type=XLSX_CONTENT_TYPE)
    response["Content-Disposition"] = f'attachment; filename="axon_{model._meta.model_name}_{_stamp()}.xlsx"'
    return response


class ExportActionsMixin:
    """Adds CSV / Excel export of the selected rows. export_exclude: more
    field names to leave out for this model. export_m2m: many-to-many fields
    to include (comma-separated)."""

    export_exclude = ()
    export_m2m = ()

    def get_actions(self, request):
        actions = super().get_actions(request)
        for name in ("export_selected_csv", "export_selected_xlsx"):
            func = getattr(type(self), name)
            actions[name] = (func, name, func.short_description)
        return actions

    def export_selected_csv(self, request, queryset):
        return export_queryset_csv(queryset, self.export_exclude, self.export_m2m)

    export_selected_csv.short_description = "Export selected to CSV"

    def export_selected_xlsx(self, request, queryset):
        return export_queryset_xlsx(queryset, self.export_exclude, self.export_m2m)

    export_selected_xlsx.short_description = "Export selected to Excel"


def integrity_message(exc):
    """Readable text for a database constraint hit in the admin (the same
    constraints config.drf maps for the API)."""
    text = str(exc)
    if "one_active_case_per_patient" in text or "cases_case.patient_id" in text:
        return "This patient already has an active case. Close it first."
    if "one_case_per_device" in text or "cases_case.device_id" in text:
        return "This device is linked to another active case."
    if "manager_must_be_engineer" in text:
        return "Only engineers can be managers."
    if "UNIQUE" in text.upper():
        return "A record with the same unique value already exists."
    return "The change conflicts with existing data; nothing was saved. Reload and try again."


class CaseFilter(admin.SimpleListFilter):
    """?case=<id>: the records of one case, as linked from the case page. In the
    sidebar only while it is on (a list of every case would be endless); to
    pick a case by hand, search its number."""

    title = "case"
    parameter_name = "case"

    def lookups(self, request, model_admin):
        value = self.value()
        case = apps.get_model("cases", "Case").objects.filter(pk=value).first() if _is_id(value) else None
        return [(value, str(case))] if case else []

    def has_output(self):
        return self.value() is not None

    def queryset(self, request, queryset):
        if self.value() is None:
            return queryset
        return queryset.filter(case=self.value()) if _is_id(self.value()) else queryset.none()


def _is_id(value) -> bool:
    return bool(value) and value.isascii() and value.isdigit() and len(value) < 19


class SafeSaveMixin:
    """The models' clean() checks the business rules on the form; if two
    edits race past it, the database constraint fails. Show an admin error
    and reload the form instead of a server error (500)."""

    def changeform_view(self, request, object_id=None, form_url="", extra_context=None):
        try:
            return super().changeform_view(request, object_id, form_url, extra_context)
        except IntegrityError as exc:
            self.message_user(request, integrity_message(exc), messages.ERROR)
            return HttpResponseRedirect(request.get_full_path())


def confirm_action(modeladmin, request, queryset, *, action, title, message, button, danger=False):
    """None once the admin confirmed (the action then runs); otherwise the
    confirmation page listing the selected objects."""
    if request.POST.get("confirmed") == "yes":
        return None
    opts = modeladmin.model._meta
    context = {
        **modeladmin.admin_site.each_context(request),
        "title": title,
        "message": message,
        "button": button,
        "danger": danger,
        "objects": list(queryset[:200]),
        "count": queryset.count(),
        "action": action,
        "opts": opts,
        "app_label": opts.app_label,
        "action_checkbox_name": helpers.ACTION_CHECKBOX_NAME,
        "selected": request.POST.getlist(helpers.ACTION_CHECKBOX_NAME),
        "select_across": request.POST.get("select_across", "0"),
    }
    return TemplateResponse(request, "admin/axon_confirm_action.html", context)
