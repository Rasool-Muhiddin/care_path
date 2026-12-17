from django.apps import AppConfig


class AxonAdminConfig(AppConfig):
    """Django admin additions: dashboard on the index page, CSV / Excel
    export actions and confirmation pages (axon_admin.actions). The admin
    itself stays the standard site, staff/superuser only, behind nginx
    basic auth on /admin/."""

    name = "axon_admin"
    verbose_name = "Axon admin"

    def ready(self):
        from django.contrib import admin

        admin.site.site_header = "Axon administration"
        admin.site.site_title = "Axon admin"
        admin.site.index_title = "Dashboard"
        admin.site.index_template = "admin/axon_index.html"
