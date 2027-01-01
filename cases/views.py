from django.db.models import Count, Q
from django.http import Http404, HttpResponse
from django.utils import timezone
from rest_framework import viewsets, permissions
from rest_framework.exceptions import PermissionDenied, ValidationError
from rest_framework.views import APIView
from rest_framework.throttling import ScopedRateThrottle

from accounts.models import UserRole
from accounts.permissions import (
    IsDoctor,
    IsDoctorOrEngineer,
    IsDoctorOrEngineerManager,
    IsEngineerManager,
    IsPatient,
    IsPatientOrEngineerManager,
)
from config.drf import AtomicSaveMixin, date_query_param, int_query_param, uuid_query_param
from devices.models import engineers_prefetch
from .app_support import require_support
from .diagnoses import registered
from .export import build_case_workbook_bytes, export_filename, parse_export_date
from .models import (
    ATTACK_DELETE_WINDOW,
    AttackEvent,
    AttackLogConfirmation,
    Case,
    CaseStatus,
    CaseVisit,
)
from .pdf_export import build_case_pdf_bytes
from .scoping import scope_by_case, scoped_cases
from .serializers import (
    AttackEventSerializer,
    AttackLogConfirmationSerializer,
    CaseSerializer,
    CaseVisitSerializer,
)


class CaseViewSet(AtomicSaveMixin, viewsets.ModelViewSet):
    """
    - المريض: قراءة حالاته الخاصة فقط — لا تعديل ولا حذف.
    - الطبيب: يرى الحالات المسندة إليه، ينشئ حالات لنفسه ويعدّلها، ولا يحذف.
    - المهندس: يرى كل الحالات (لمتابعة الأجهزة والاستخدام) — قراءة فقط.
    - مدير المهندسين: ينشئ ويعدّل كل الحالات، وهو الوحيد الذي يحذف — الحذف
      يمسح بالتسلسل كل الجلسات والنوبات والمحادثات المرتبطة.
    - أي دور آخر: لا شيء (راجع cases/scoping.py).

    فلترة اختيارية: ?device=<uuid> — تُستخدم من شاشة تفاصيل الجهاز عند
    المهندس لعرض الحالات المرتبطة بجهاز معيّن فقط.

    بحث اختياري: ?search=<text> — باسم المريض (الاسم الأول/الأخير/اسم
    المستخدم)، جزئي وبلا حساسية لحالة الأحرف. كل كلمة يجب أن تطابق أحد
    الحقول، فـ "ali hassan" يجد first_name=Ali و last_name=Hassan. يُطبَّق
    بعد scoped_cases، فالطبيب لا يجد إلا مرضاه.
    """

    # حد لطول نص البحث وعدد كلماته (طلب طويل جداً = استعلام بعشرات الشروط)
    SEARCH_MAX_LENGTH = 100
    SEARCH_MAX_TERMS = 5

    serializer_class = CaseSerializer
    permission_classes = [permissions.IsAuthenticated]

    def get_permissions(self):
        if self.action == "destroy":
            return [permissions.IsAuthenticated(), IsEngineerManager()]
        if self.action in ["create", "update", "partial_update"]:
            return [permissions.IsAuthenticated(), IsDoctorOrEngineerManager()]
        return [permissions.IsAuthenticated()]

    def get_queryset(self):
        # كل ما يحتاجه CaseSerializer في عدد ثابت من الاستعلامات مهما كثرت
        # الحالات: الأسماء ونوع الجهاز بـ JOIN، وعدد الجلسات بـ annotate،
        # ومهندسو العيادات باستعلام واحد (prefetch).
        queryset = (
            scoped_cases(self.request.user)
            .select_related(
                "patient", "doctor", "device__device_type", "device__clinic",
                *(d.details_relation for d in registered().values()),
            )
            .prefetch_related(engineers_prefetch("device__clinic__responsible_engineers"))
            .annotate(sessions_count=Count("sessions", distinct=True))
            # صريحاً: Django يتجاهل Meta.ordering في استعلامات GROUP BY (annotate
            # Count)، فكانت القائمة المرقّمة بلا ترتيب ثابت
            .order_by(*Case._meta.ordering)
        )

        device_id = uuid_query_param(self.request, "device")
        if device_id:
            queryset = queryset.filter(device_id=device_id)

        search = (self.request.query_params.get("search") or "").strip()[: self.SEARCH_MAX_LENGTH]
        for term in search.split()[: self.SEARCH_MAX_TERMS]:
            queryset = queryset.filter(
                Q(patient__first_name__icontains=term)
                | Q(patient__last_name__icontains=term)
                | Q(patient__username__icontains=term)
            )

        return queryset

    def list(self, request, *args, **kwargs):
        """A patient's app shows their active case, else the latest one. If it
        does not know that diagnosis, it gets the request to update instead."""
        if request.user.role == UserRole.PATIENT:
            cases = list(scoped_cases(request.user).order_by(*Case._meta.ordering))
            shown = next((c for c in cases if c.status != CaseStatus.CLOSED), cases[0] if cases else None)
            if shown is not None:
                require_support(request, shown.diagnosis_type)
        return super().list(request, *args, **kwargs)

    def get_serializer_context(self):
        context = super().get_serializer_context()
        context["request"] = self.request
        return context


class AttackEventViewSet(AtomicSaveMixin, viewsets.ModelViewSet):
    """
    نوبات المريض المسجّلة عند حدوثها.
    - المريض: ينشئ نوبات لحالته فقط، ويحذف نوبة سجّلها خلال 24 ساعة من
      تسجيلها (للأخطاء). لا تعديل — الخطأ يُحذف ويُسجَّل من جديد.
    - الطبيب: قراءة نوبات حالاته فقط.
    - المهندس: قراءة الكل.
    - مدير المهندسين: قراءة الكل، وحذف أي نوبة (للدعم الفني).

    إنشاء النوبات له حد خاص (throttle_scope="attack_create").
    فلترة اختيارية: ?case=<id>.
    """

    serializer_class = AttackEventSerializer
    http_method_names = ["get", "post", "delete", "head", "options"]
    permission_classes = [permissions.IsAuthenticated]

    def get_permissions(self):
        if self.action == "create":
            return [permissions.IsAuthenticated(), IsPatient()]
        if self.action == "destroy":
            return [permissions.IsAuthenticated(), IsPatientOrEngineerManager()]
        return [permissions.IsAuthenticated()]

    def get_throttles(self):
        throttles = super().get_throttles()
        if self.action == "create":
            self.throttle_scope = "attack_create"
            throttles.append(ScopedRateThrottle())
        return throttles

    def get_queryset(self):
        queryset = scope_by_case(AttackEvent.objects.all(), self.request.user)
        case_id = int_query_param(self.request, "case")
        if case_id is not None:
            queryset = queryset.filter(case_id=case_id)
        return queryset

    def perform_destroy(self, instance):
        if self.request.user.role == UserRole.PATIENT:
            if timezone.now() - instance.created_at > ATTACK_DELETE_WINDOW:
                raise PermissionDenied("يمكن حذف النوبة خلال 24 ساعة من تسجيلها فقط.")
        instance.delete()


class AttackLogConfirmationViewSet(AtomicSaveMixin, viewsets.ModelViewSet):
    """
    التأكيدات الأسبوعية "لا نوبات غير مسجّلة". المريض ينشئ لحالته فقط
    (لا تعديل ولا حذف)، والطبيب/المهندس يقرؤون حسب نطاقهم.
    فلترة اختيارية: ?case=<id>.
    """

    serializer_class = AttackLogConfirmationSerializer
    http_method_names = ["get", "post", "head", "options"]
    permission_classes = [permissions.IsAuthenticated]

    def get_permissions(self):
        if self.action == "create":
            return [permissions.IsAuthenticated(), IsPatient()]
        return [permissions.IsAuthenticated()]

    def get_queryset(self):
        queryset = scope_by_case(AttackLogConfirmation.objects.all(), self.request.user)
        case_id = int_query_param(self.request, "case")
        if case_id is not None:
            queryset = queryset.filter(case_id=case_id)
        return queryset


class CaseVisitViewSet(viewsets.ModelViewSet):
    """
    Clinic visits (the doctor's update after each visit), newest visit first.
    - Doctor: reads the visits of their own cases, creates visits for them and
      edits the ones they created themselves.
    - Engineer (manager included): reads every visit.
    - Patient and any other role: 403, no access at all.
    - Nobody deletes from the API (superuser: Django admin).

    Optional filters: ?case=<id>, ?visit_number=, ?date=YYYY-MM-DD, and the
    inclusive range ?date_from= / ?date_to=.
    """

    serializer_class = CaseVisitSerializer
    http_method_names = ["get", "post", "put", "patch", "head", "options"]

    def get_permissions(self):
        writing = self.action in ["create", "update", "partial_update"]
        return [permissions.IsAuthenticated(), IsDoctor() if writing else IsDoctorOrEngineer()]

    def get_queryset(self):
        queryset = scope_by_case(CaseVisit.objects.select_related("case", "created_by"), self.request.user)
        filters = {
            "case_id": int_query_param(self.request, "case"),
            "visit_number": int_query_param(self.request, "visit_number"),
            "visit_date": date_query_param(self.request, "date"),
            "visit_date__gte": date_query_param(self.request, "date_from"),
            "visit_date__lte": date_query_param(self.request, "date_to"),
        }
        return queryset.filter(**{k: v for k, v in filters.items() if v is not None})

    def perform_create(self, serializer):
        serializer.save(created_by=self.request.user)

    def perform_update(self, serializer):
        if serializer.instance.created_by_id != self.request.user.pk:
            raise PermissionDenied("You can only edit visits you created.")
        serializer.save()


class CaseFileExportView(APIView):
    """GET /api/cases/<id>/export.<extension>[?from=YYYY-MM-DD&to=YYYY-MM-DD]

    One case as a file. Doctor: own cases only; engineer: every case they can
    see (scoped_cases). Patients get 403, a case outside the user's scope 404.
    from / to are inclusive Baghdad dates; without them the whole history is
    exported. No chat messages.
    """

    permission_classes = [permissions.IsAuthenticated, IsDoctorOrEngineer]
    extension: str
    content_type: str

    def build(self, case, date_from, date_to) -> bytes:
        raise NotImplementedError

    def get(self, request, pk):
        case = (
            scoped_cases(request.user)
            .select_related("patient", "doctor", "device__device_type", "device__clinic")
            .filter(pk=pk)
            .first()
        )
        if case is None:
            raise Http404
        try:
            date_from = parse_export_date(request.query_params.get("from"))
            date_to = parse_export_date(request.query_params.get("to"))
        except ValueError:
            raise ValidationError({"detail": "Invalid date. Use YYYY-MM-DD."})
        if date_from and date_to and date_from > date_to:
            raise ValidationError({"detail": "The start date must be on or before the end date."})

        response = HttpResponse(self.build(case, date_from, date_to), content_type=self.content_type)
        filename = export_filename(case, extension=self.extension)
        response["Content-Disposition"] = f'attachment; filename="{filename}"'
        return response


class CaseExportView(CaseFileExportView):
    """The Excel workbook (cases/export.py)."""

    extension = "xlsx"
    content_type = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"

    def build(self, case, date_from, date_to):
        return build_case_workbook_bytes(case, date_from, date_to)


class CasePdfExportView(CaseFileExportView):
    """The printable report (cases/pdf_export.py)."""

    extension = "pdf"
    content_type = "application/pdf"

    def build(self, case, date_from, date_to):
        return build_case_pdf_bytes(case, date_from, date_to)
