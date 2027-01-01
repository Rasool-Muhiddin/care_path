from rest_framework import mixins, permissions, viewsets

from accounts.permissions import IsPatient
from cases.scoping import scope_by_case
from config.drf import AtomicSaveMixin, int_query_param

from .models import SymptomCheckIn
from .serializers import SymptomCheckInSerializer


class SymptomCheckInViewSet(AtomicSaveMixin, mixins.CreateModelMixin, viewsets.ReadOnlyModelViewSet):
    """The symptom ratings after the sessions of PNP cases. The patient creates
    them for their own sessions; doctor (own cases) and engineer read them.
    Nobody changes them from the API (Django admin). Filter: ?case=<id>."""

    serializer_class = SymptomCheckInSerializer

    def get_permissions(self):
        if self.action == "create":
            return [permissions.IsAuthenticated(), IsPatient()]
        return [permissions.IsAuthenticated()]

    def get_queryset(self):
        queryset = scope_by_case(
            SymptomCheckIn.objects.select_related("session"), self.request.user, case_path="session__case",
        )
        case_id = int_query_param(self.request, "case")
        return queryset if case_id is None else queryset.filter(session__case_id=case_id)
