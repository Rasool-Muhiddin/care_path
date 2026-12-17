from django.contrib import admin, messages

from axon_admin.actions import ExportActionsMixin

from .models import AppVersion


@admin.register(AppVersion)
class AppVersionAdmin(ExportActionsMixin, admin.ModelAdmin):
    list_display = (
        "platform",
        "version_name",
        "version_code",
        "is_mandatory",
        "is_published",
        "has_apk",
        "created_at",
    )
    list_filter = ("platform", "is_published", "is_mandatory")
    search_fields = ("version_name", "release_notes")
    ordering = ("-version_code",)
    date_hierarchy = "created_at"
    actions = ("publish", "unpublish")

    fieldsets = (
        (None, {"fields": ("platform", "version_name", "version_code", "release_notes")}),
        ("مصدر التحديث", {"fields": ("apk_file", "download_url")}),
        ("النشر", {"fields": ("is_mandatory", "is_published")}),
        ("Timestamps", {"fields": ("created_at",)}),
    )

    readonly_fields = ("created_at",)

    @admin.display(description="APK", boolean=True)
    def has_apk(self, obj):
        return bool(obj.apk_file)

    @admin.action(description="Publish selected versions")
    def publish(self, request, queryset):
        count = queryset.filter(is_published=False).update(is_published=True)
        self.message_user(request, f"{count} version(s) published.", messages.SUCCESS)

    @admin.action(description="Unpublish selected versions")
    def unpublish(self, request, queryset):
        count = queryset.filter(is_published=True).update(is_published=False)
        self.message_user(request, f"{count} version(s) unpublished.", messages.SUCCESS)
