from rest_framework import mixins, permissions, status, viewsets
from rest_framework.decorators import action
from rest_framework.generics import get_object_or_404
from rest_framework.response import Response

from accounts.permissions import IsPatient
from cases.scoping import scope_by_case, scoped_cases
from config.drf import AtomicSaveMixin, int_query_param
from .models import TreatmentSession
from .serializers import (
    MissedSessionAnswerSerializer,
    TreatmentSessionSerializer,
    ask_about_yesterday,
    yesterday,
)


class TreatmentSessionViewSet(AtomicSaveMixin, mixins.CreateModelMixin, viewsets.ReadOnlyModelViewSet):
    """
    الجلسات عبر الـ API للقراءة فقط، والإنشاء للمريض وحده:
    - المريض: يرى جلسات حالاته، ويسجّل جلسته اليومية (زر "تم إنهاء
      الجلسة") — جلسة واحدة في اليوم، لليوم أو ليوم أمس (for_date).
    - الطبيب: يرى جلسات حالاته فقط.
    - المهندس: يرى جلسات كل الحالات.
    - أي دور آخر: لا شيء.
    لا تعديل ولا حذف عبر الـ API لأي دور (لا توجد مسارات PUT/PATCH/DELETE)؛
    التصحيحات تتم من لوحة Django admin.

    فلترة اختيارية: ?case=<id> — جلسات حالة معيّنة فقط.
    """

    serializer_class = TreatmentSessionSerializer
    permission_classes = [permissions.IsAuthenticated]

    def get_permissions(self):
        # الإنشاء للمريض فقط؛ أن الحالة حالته يُتحقق منه في الـ Serializer.
        if self.action in ("create", "about_yesterday"):
            return [permissions.IsAuthenticated(), IsPatient()]
        return [permissions.IsAuthenticated()]

    def get_queryset(self):
        queryset = scope_by_case(
            TreatmentSession.objects.select_related("performed_by"), self.request.user
        )

        case_id = int_query_param(self.request, "case")
        if case_id is not None:
            queryset = queryset.filter(case_id=case_id)

        return queryset

    @action(detail=False, methods=["get", "post"], url_path="yesterday")
    def about_yesterday(self, request):
        """
        GET ?case=<id>: {"day": yesterday, "ask": whether to ask the patient
        about a session they did not record}.
        POST {"case", "day"}: "No, I had no session yesterday". "Yes" is a
        normal session with for_date.
        """
        if request.method == "POST":
            serializer = MissedSessionAnswerSerializer(data=request.data, context={"request": request})
            serializer.is_valid(raise_exception=True)
            answer = serializer.save()
            return Response({"case": answer.case_id, "day": answer.day}, status=status.HTTP_201_CREATED)
        case = get_object_or_404(scoped_cases(request.user), pk=int_query_param(request, "case"))
        return Response({"day": yesterday(), "ask": ask_about_yesterday(case)})

    def get_serializer_context(self):
        context = super().get_serializer_context()
        context["request"] = self.request
        return context
