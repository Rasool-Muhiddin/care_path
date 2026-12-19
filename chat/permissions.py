from rest_framework.exceptions import PermissionDenied
from rest_framework.permissions import BasePermission

from accounts.models import STAFF_ROLES, UserRole
from accounts.permissions import is_engineer_manager
from cases.models import Case, CaseStatus
from devices.models import engineers_of_device

from .models import ChatMessage, InquiryType


def responsible_engineers_of(case) -> list:
    """المهندسون المسؤولون عن الحالة: حالة ← جهاز ← عيادة ← مهندسوها.

    يُشتق وقت الطلب ولا يُخزَّن على الحالة أو الجهاز، فتغيير مهندسي العيادة
    ينقل حق الرد في كل أجهزتها فوراً. [] إن لم يكن للجهاز عيادة أو
    لم يُحدَّد لعيادته مهندس.
    """
    return engineers_of_device(case.device)


def engineer_owns_chat(user, case) -> bool:
    """المحادثة التقنية "تخص" كل مهندس مسؤول عن عيادة الجهاز.

    إن لم يوجد مهندس مسؤول (جهاز بلا عيادة أو عيادة بلا مهندس) تخص كل
    المهندسين كي لا تضيع رسالة المريض. أصحاب المحادثة وحدهم يعلّمونها مقروءة.
    """
    if getattr(user, 'role', None) != UserRole.ENGINEER:
        return False
    responsible = responsible_engineers_of(case)
    return not responsible or user.id in {e.id for e in responsible}


def engineer_can_reply(user, case) -> bool:
    """حق الرد في القناة التقنية: صاحب المحادثة (engineer_owns_chat)، أو
    مدير المهندسين في أي محادثة."""
    return engineer_owns_chat(user, case) or is_engineer_manager(user)


def engineer_can_send(user, case) -> bool:
    """engineer_can_reply, plus who may START a technical conversation: only a
    supervising engineer of the device's clinic, or the manager. A case without
    a supervising engineer stays open to every engineer for replies, once its
    conversation exists, so that a patient's message is never left unanswered."""
    if not engineer_can_reply(user, case):
        return False
    if is_engineer_manager(user) or responsible_engineers_of(case):
        return True
    return ChatMessage.objects.filter(case=case, inquiry_type=InquiryType.TECHNICAL).exists()


def patients_linked_to(user):
    """Active cases whose patient the engineer can start a conversation with:
    the device belongs to a clinic they supervise; every active case for the
    manager."""
    cases = Case.objects.exclude(status=CaseStatus.CLOSED)
    if is_engineer_manager(user):
        return cases
    return cases.filter(device__clinic__responsible_engineers=user)


def engineer_can_read_medical(user) -> bool:
    """القناة الطبية (مريض ↔ طبيب): للاطلاع فقط، ولمدير المهندسين وحده."""
    return is_engineer_manager(user)


def messages_visible_to(user, case):
    """رسائل الحالة التي يحق للمستخدم قراءتها — المصدر الوحيد لقاعدة القراءة،
    يستعمله عرض المحادثة وتنزيل ملف الرسالة الصوتية (بعد IsCaseParticipant).

    الطبيب لا يرى القناة التقنية. كل المهندسين يقرؤون القناة التقنية، أما
    القناة الطبية (مريض ↔ طبيب) فلمدير المهندسين وحده.
    """
    queryset = ChatMessage.objects.filter(case=case)
    role = getattr(user, 'role', None)
    if role == UserRole.DOCTOR:
        queryset = queryset.filter(inquiry_type=InquiryType.MEDICAL)
    if role == UserRole.ENGINEER and not engineer_can_read_medical(user):
        queryset = queryset.filter(inquiry_type=InquiryType.TECHNICAL)
    return queryset


def check_can_send(user, case) -> None:
    """قواعد الإرسال على مستوى الحالة، للنص والصوت معاً. يرفع PermissionDenied.

    - لا إرسال في حالة مغلقة.
    - في القناة التقنية يبدأ المحادثة ويرد أي مهندس مسؤول عن عيادة الجهاز،
      والمدير في أي محادثة (engineer_can_send). (القناة الطبية يرفضها ChatMessageSerializer للمهندس أصلاً.)
    """
    if case.status == CaseStatus.CLOSED:
        raise PermissionDenied('هذه الحالة مغلقة، لا يمكن إرسال رسائل جديدة فيها.')
    if getattr(user, 'role', None) == UserRole.ENGINEER and not engineer_can_send(user, case):
        names = '، '.join(e.get_full_name() or e.username for e in responsible_engineers_of(case))
        if not names:
            raise PermissionDenied('لا يمكنك بدء محادثة مع هذا المريض: جهازه ليس في عيادة أنت مسؤول عنها.')
        raise PermissionDenied(
            f'لا يمكنك الرد في هذه المحادثة. الرد مخصص للمهندس المسؤول عن عيادة الجهاز: {names}.'
        )


class IsCaseParticipant(BasePermission):
    """يسمح لمريض الحالة وطبيبها ولكل المهندسين بالوصول للمحادثة.

    كل المهندسين يقرؤون القناة التقنية (تخص الجهاز). تصفية الرسائل نفسها
    تتم في الـ view: الطبيب لا يرى القناة التقنية، والقناة الطبية لا يراها
    من المهندسين إلا المدير. حق الرد يُفحص عند الإرسال.
    """

    def has_permission(self, request, view):
        case = view.get_case()
        user = request.user
        if case.patient_id == user.id or case.doctor_id == user.id:
            return True
        return getattr(user, 'role', None) == UserRole.ENGINEER


# ---------------------------------------------------------------------------
# Discussion room (doctors + engineers)
# ---------------------------------------------------------------------------
def is_room_member(user) -> bool:
    """All doctors and all engineers; also a superuser (role usually empty),
    who moderates. Patients never, whatever other flag they carry."""
    if not (user and user.is_authenticated):
        return False
    role = getattr(user, 'role', None)
    if role == UserRole.PATIENT:
        return False
    return role in STAFF_ROLES or bool(getattr(user, 'is_superuser', False))


def can_delete_room_message(user, message) -> bool:
    """The sender deletes their own message; the engineers' manager
    (is_manager) and a superuser delete any message."""
    if not is_room_member(user):
        return False
    return (
        (message.sender_id is not None and message.sender_id == user.id)
        or is_engineer_manager(user)
        or bool(getattr(user, 'is_superuser', False))
    )


class IsRoomMember(BasePermission):
    message = 'The discussion room is for doctors and engineers only.'

    def has_permission(self, request, view):
        return is_room_member(request.user)
