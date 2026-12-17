from django.contrib import admin, messages
from django.contrib.auth.admin import UserAdmin
from django.db import transaction
from django.db.models import Q
from django.urls import reverse
from django.utils.html import format_html
from rest_framework_simplejwt.token_blacklist.models import BlacklistedToken, OutstandingToken

from axon_admin.actions import ExportActionsMixin, SafeSaveMixin, confirm_action
from cases.models import Case

from .models import User, UserRole


class _CaseInline(admin.TabularInline):
    model = Case
    extra = 0
    fields = ("case_link", "status", "diagnosis_type", "device", "created_at")
    readonly_fields = fields
    can_delete = False
    ordering = ("-created_at",)

    def has_add_permission(self, request, obj=None):
        return False

    @admin.display(description="case")
    def case_link(self, obj):
        return format_html('<a href="{}">#{}</a>', reverse("admin:cases_case_change", args=[obj.pk]), obj.pk)


class PatientCasesInline(_CaseInline):
    fk_name = "patient"
    fields = ("case_link", "status", "diagnosis_type", "doctor", "device", "created_at")
    readonly_fields = fields
    verbose_name_plural = "cases (as patient)"


class DoctorCasesInline(_CaseInline):
    fk_name = "doctor"
    fields = ("case_link", "status", "diagnosis_type", "patient", "device", "created_at")
    readonly_fields = fields
    verbose_name_plural = "cases (as doctor)"


@admin.register(User)
class CustomUserAdmin(SafeSaveMixin, ExportActionsMixin, UserAdmin):
    """Standard Django user admin (with its "change password" form; the
    password itself is never shown) plus role, manager flag and cases."""

    list_display = (
        "username", "full_name", "role", "is_manager", "phone_number", "is_active",
        "is_staff", "last_seen_at", "date_joined",
    )
    list_filter = ("role", "is_manager", "is_active", "is_staff", "is_superuser")
    search_fields = ("username", "first_name", "last_name", "email", "phone_number")
    ordering = ("-date_joined",)
    date_hierarchy = "date_joined"
    readonly_fields = ("last_login", "date_joined", "last_seen_at", "attack_reminder_sent_at")
    fieldsets = UserAdmin.fieldsets + (
        ("Axon", {"fields": ("role", "is_manager", "phone_number", "specialty")}),
        ("Activity", {"fields": ("last_seen_at", "attack_reminder_sent_at")}),
    )
    add_fieldsets = UserAdmin.add_fieldsets + (
        ("Axon", {"fields": ("role", "is_manager", "phone_number", "specialty")}),
    )
    actions = ("activate_users", "deactivate_users", "set_manager", "unset_manager")

    def get_inlines(self, request, obj):
        if obj is None:
            return ()
        if obj.role == UserRole.PATIENT:
            return (PatientCasesInline,)
        if obj.role == UserRole.DOCTOR:
            return (DoctorCasesInline,)
        return ()

    @admin.display(description="name", ordering="first_name")
    def full_name(self, obj):
        return obj.get_full_name() or "—"

    @admin.action(description="Activate selected users")
    def activate_users(self, request, queryset):
        count = queryset.filter(is_active=False).update(is_active=True)
        self.message_user(request, f"{count} user(s) activated.", messages.SUCCESS)

    @admin.action(description="Deactivate selected users (they can no longer sign in)")
    def deactivate_users(self, request, queryset):
        page = confirm_action(
            self, request, queryset, action="deactivate_users",
            title="Deactivate users",
            message=(
                "The selected users will be signed out of the app and cannot sign in again until "
                "they are activated. Their data stays. You and superusers are skipped."
            ),
            button="Yes, deactivate", danger=True,
        )
        if page is not None:
            return page
        targets = list(queryset.filter(is_active=True).exclude(Q(pk=request.user.pk) | Q(is_superuser=True)))
        with transaction.atomic():
            User.objects.filter(pk__in=[u.pk for u in targets]).update(is_active=False)
            # Revoke refresh tokens too, so the app cannot renew its session
            for token in OutstandingToken.objects.filter(user__in=targets):
                BlacklistedToken.objects.get_or_create(token=token)
        count = len(targets)
        self.message_user(request, f"{count} user(s) deactivated.", messages.SUCCESS)
        return None

    @admin.action(description="Make selected engineers managers")
    def set_manager(self, request, queryset):
        engineers = queryset.filter(role=UserRole.ENGINEER)
        skipped = queryset.count() - engineers.count()
        page = confirm_action(
            self, request, engineers, action="set_manager",
            title="Give manager rights",
            message=(
                "Managers can delete devices, clinics and device types, edit every case and register "
                "accounts in the app." + (f" {skipped} non-engineer(s) will be skipped." if skipped else "")
            ),
            button="Yes, make them managers",
        )
        if page is not None:
            return page
        count = engineers.filter(is_manager=False).update(is_manager=True)
        msg = f"{count} engineer(s) are now managers."
        if skipped:
            msg += f" {skipped} non-engineer(s) skipped (managers must be engineers)."
        self.message_user(request, msg, messages.SUCCESS)
        return None

    @admin.action(description="Remove manager rights")
    def unset_manager(self, request, queryset):
        count = queryset.filter(is_manager=True).update(is_manager=False)
        self.message_user(request, f"Manager rights removed from {count} user(s).", messages.SUCCESS)
