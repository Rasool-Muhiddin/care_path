from django.urls import path
from rest_framework.routers import DefaultRouter

from .views import (
    AttackEventViewSet,
    AttackLogConfirmationViewSet,
    CaseExportView,
    CaseViewSet,
)

router = DefaultRouter()
router.register("cases", CaseViewSet, basename="case")
router.register("attack-events", AttackEventViewSet, basename="attack-event")
router.register(
    "attack-log-confirmations",
    AttackLogConfirmationViewSet,
    basename="attack-log-confirmation",
)

urlpatterns = [
    # Before the router: Excel export of one case (doctor / engineer)
    path("cases/<int:pk>/export.xlsx", CaseExportView.as_view(), name="case-export"),
    *router.urls,
]
