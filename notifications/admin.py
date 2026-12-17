from django.contrib import admin

from axon_admin.actions import ExportActionsMixin

from .models import DeviceToken


@admin.register(DeviceToken)
class DeviceTokenAdmin(ExportActionsMixin, admin.ModelAdmin):
    """FCM push tokens (the token itself is never exported)."""

    list_display = ("user", "platform", "created_at", "updated_at")
    list_filter = ("platform", "user__role")
    search_fields = ("user__username", "token")
    date_hierarchy = "updated_at"
    ordering = ("-updated_at",)
    autocomplete_fields = ("user",)
    readonly_fields = ("created_at", "updated_at")
    list_select_related = ("user",)
