from rest_framework.routers import DefaultRouter

from .views import SymptomCheckInViewSet

router = DefaultRouter()
router.register("pnp/check-ins", SymptomCheckInViewSet, basename="pnp-check-in")

urlpatterns = router.urls
