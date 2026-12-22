from django.urls import path
from rest_framework.routers import DefaultRouter

from .views import (
    AttackEventViewSet,
    AttackLogConfirmationViewSet,
    CaseExportView,
    CasePdfExportView,
    CaseViewSet,
    CaseVisitViewSet,
)

router = DefaultRouter()
router.register("cases", CaseViewSet, basename="case")
router.register("attack-events", AttackEventViewSet, basename="attack-event")
router.register(
    "attack-log-confirmations",
    AttackLogConfirmationViewSet,
    basename="attack-log-confirmation",
)
router.register("case-visits", CaseVisitViewSet, basename="case-visit")

urlpatterns = [
    # Before the router: exports of one case (doctor / engineer)
    path("cases/<int:pk>/export.xlsx", CaseExportView.as_view(), name="case-export"),
    path("cases/<int:pk>/export.pdf", CasePdfExportView.as_view(), name="case-export-pdf"),
    *router.urls,
]
