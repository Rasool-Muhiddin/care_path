"""
أدوات DRF مشتركة على مستوى المشروع:
- api_exception_handler: يحوّل IntegrityError (خرق قيد في قاعدة البيانات،
  غالباً بسبب طلبين متزامنين تجاوزا فحص الـ serializer) إلى 400 برسالة
  واضحة بدل 500.
- AtomicSaveMixin: يحفظ داخل transaction.atomic حتى يُلغى الـ savepoint
  عند IntegrityError وتبقى بقية الطلب (والاختبارات) سليمة.
- DefaultPagination: ترقيم صفحات افتراضي لكل القوائم.
- latest_page: صفحة المحادثات (?page_size= مع ?before_id=).
- int_query_param / uuid_query_param / date_query_param: قراءة معاملات
  الفلترة (?case=, ?device=, ?date=, ...) مع إرجاع 400 عند قيمة غير صالحة بدل 500.
"""

import logging
import uuid
from datetime import date

from django.db import IntegrityError, transaction
from django.utils import timezone
from django.utils.dateparse import parse_datetime
from rest_framework import status
from rest_framework.exceptions import ValidationError
from rest_framework.pagination import PageNumberPagination
from rest_framework.response import Response
from rest_framework.views import exception_handler

logger = logging.getLogger(__name__)

# كل قيد معروف: كلمات تظهر في رسالة الخطأ (اسم القيد في PostgreSQL، أو
# اسم العمود في SQLite) والرسالة التي تُرجع للعميل.
_CONSTRAINT_MESSAGES = (
    (
        ("one_active_case_per_patient", "cases_case.patient_id"),
        "هذا المريض لديه حالة نشطة بالفعل. أغلق حالته الحالية أولاً.",
    ),
    (
        ("one_case_per_device", "cases_case.device_id"),
        "هذا الجهاز مرتبط بحالة أخرى بالفعل (جهاز واحد لكل مريض).",
    ),
)


def _integrity_message(exc):
    text = str(exc)
    for needles, message in _CONSTRAINT_MESSAGES:
        if any(needle in text for needle in needles):
            return message
    return "تعارض مع بيانات موجودة. حدّث الصفحة وحاول مرة أخرى."


def api_exception_handler(exc, context):
    if isinstance(exc, IntegrityError):
        logger.warning("IntegrityError حُوّل إلى 400: %s", exc)
        return Response({"detail": _integrity_message(exc)}, status=status.HTTP_400_BAD_REQUEST)
    return exception_handler(exc, context)


class AtomicSaveMixin:
    def perform_create(self, serializer):
        with transaction.atomic():
            serializer.save()

    def perform_update(self, serializer):
        with transaction.atomic():
            serializer.save()


class DefaultPagination(PageNumberPagination):
    """
    50 عنصراً في الصفحة افتراضياً، والعميل يطلب حتى 200 بـ ?page_size=.
    تطبيق Flutter يتبع رابط "next" ليجمع القوائم التي يحتاجها كاملة
    (ApiClient.getAllPages)، فلا يُرجع أي طلب واحد أكثر من 200 عنصر.
    """

    page_size = 50
    page_size_query_param = "page_size"
    max_page_size = 200


def int_query_param(request, name):
    """يرجع قيمة ?name= كعدد صحيح، أو None إن لم تُرسل؛ 400 إن كانت غير صالحة."""
    raw = request.query_params.get(name)
    if raw in (None, ""):
        return None
    try:
        value = int(raw)
    except ValueError:
        raise ValidationError({name: "يجب أن يكون رقماً صحيحاً."})
    if value < 0:
        raise ValidationError({name: "يجب أن يكون رقماً صحيحاً."})
    return value


def latest_page(request, queryset, max_size):
    """(messages oldest to newest, has_older): the newest ?page_size= rows of
    [queryset] (default and at most [max_size]). For chats, which page
    backwards by id (?before_id=). One extra row is read to answer has_older."""
    size = int_query_param(request, "page_size")
    size = max_size if size is None else min(max(size, 1), max_size)
    rows = list(queryset.order_by("-id")[: size + 1])
    return rows[:size][::-1], len(rows) > size


def uuid_query_param(request, name):
    """يرجع قيمة ?name= كـ UUID، أو None إن لم تُرسل؛ 400 إن كانت غير صالحة."""
    raw = request.query_params.get(name)
    if raw in (None, ""):
        return None
    try:
        return uuid.UUID(raw)
    except ValueError:
        raise ValidationError({name: "معرّف غير صالح."})


def since_query_param(request, name):
    """?name=<server_time of an earlier response> as a datetime; None when not
    sent or not readable (the client then only misses this extra)."""
    try:
        value = parse_datetime(request.query_params.get(name) or "")
    except ValueError:  # well formed, but no such date
        return None
    return timezone.make_aware(value) if value is not None and timezone.is_naive(value) else value


def date_query_param(request, name):
    """?name=YYYY-MM-DD as a date, None when not sent; 400 if invalid."""
    raw = request.query_params.get(name)
    if raw in (None, ""):
        return None
    try:
        return date.fromisoformat(raw)
    except ValueError:
        raise ValidationError({name: "Invalid date. Use YYYY-MM-DD."})
