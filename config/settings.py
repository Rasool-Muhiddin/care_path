"""
Django settings for axon (care_path) project.

كل ما يختلف بين جهازك المحلي والسيرفر يُقرأ من متغيرات البيئة (.env محلياً،
وملف /etc/axon/axon.env عبر systemd على السيرفر). القيم الافتراضية آمنة
للإنتاج: إن لم تضبط شيئاً يعمل المشروع بوضع DEBUG=False.

للتطوير المحلي ضع في .env:  DEBUG=True
"""

from datetime import timedelta
from pathlib import Path
import os

from corsheaders.defaults import default_headers
from django.core.exceptions import ImproperlyConfigured
from dotenv import load_dotenv

BASE_DIR = Path(__file__).resolve().parent.parent

# تحميل .env من جذر المشروع (إن وُجد). على السيرفر تأتي القيم من systemd.
load_dotenv(BASE_DIR / '.env')


# ---------------------------------------------------------------------------
# دوال مساعدة لقراءة المتغيرات
# ---------------------------------------------------------------------------
def env_bool(name, default=False):
    value = os.environ.get(name)
    if value is None:
        return default
    return value.strip().lower() in ('1', 'true', 'yes', 'on')


def env_list(name, default=''):
    raw = os.environ.get(name, default)
    return [item.strip() for item in raw.split(',') if item.strip()]


def env_int(name, default):
    return int(os.environ.get(name, default))


# ---------------------------------------------------------------------------
# الأمان الأساسي
# ---------------------------------------------------------------------------
# الافتراضي False: لو نسيت ضبط المتغير على السيرفر لن يعمل DEBUG بالخطأ.
DEBUG = env_bool('DEBUG', False)

SECRET_KEY = os.environ.get('SECRET_KEY', '')
if not SECRET_KEY:
    if DEBUG:
        # مفتاح تطوير محلي فقط — لا يُستعمل أبداً مع DEBUG=False
        SECRET_KEY = 'dev-only-insecure-key-do-not-use-in-production'
    else:
        raise ImproperlyConfigured(
            'SECRET_KEY غير مضبوط. ولّد مفتاحاً جديداً وضعه في ملف البيئة: '
            'python -c "from django.core.management.utils import '
            'get_random_secret_key as g; print(g())"'
        )

# أسماء النطاقات المسموحة مفصولة بفاصلة، مثال: api.example.com,example.com
ALLOWED_HOSTS = env_list('ALLOWED_HOSTS')
if not ALLOWED_HOSTS:
    if DEBUG:
        ALLOWED_HOSTS = ['*']  # تطوير محلي عبر IP الشبكة
    else:
        raise ImproperlyConfigured(
            'ALLOWED_HOSTS غير مضبوط (مثال: ALLOWED_HOSTS=api.example.com).'
        )

# مطلوب لدخول لوحة الأدمن عبر HTTPS (نفس النطاق مع https://)
CSRF_TRUSTED_ORIGINS = env_list('CSRF_TRUSTED_ORIGINS')


# ---------------------------------------------------------------------------
# التطبيقات والـ Middleware
# ---------------------------------------------------------------------------
INSTALLED_APPS = [
    'django.contrib.admin',
    'django.contrib.auth',
    'django.contrib.contenttypes',
    'django.contrib.sessions',
    'django.contrib.messages',
    'django.contrib.staticfiles',
    "rest_framework",
    "rest_framework_simplejwt",
    # جدول refresh tokens المُبطلة (بعد التدوير أو تسجيل الخروج)
    "rest_framework_simplejwt.token_blacklist",
    "corsheaders",
    "accounts",
    "devices",
    'cases',
    'treatments',
    # One app per diagnosis with its own fields (cases/diagnoses.py)
    'pnp',
    'chat',
    'app_updates',
    'notifications',
    # Django admin dashboard, export actions, confirmation pages
    'axon_admin',
]

MIDDLEWARE = [
    "corsheaders.middleware.CorsMiddleware",
    'django.middleware.security.SecurityMiddleware',
    'django.contrib.sessions.middleware.SessionMiddleware',
    'django.middleware.common.CommonMiddleware',
    'django.middleware.csrf.CsrfViewMiddleware',
    'django.contrib.auth.middleware.AuthenticationMiddleware',
    'django.contrib.messages.middleware.MessageMiddleware',
    'django.middleware.clickjacking.XFrameOptionsMiddleware',
    # Cache-Control: no-store على ردود /api/ (بيانات طبية؛ نسخة الويب)
    'config.middleware.ApiNoStoreMiddleware',
]

AUTH_USER_MODEL = "accounts.User"
ROOT_URLCONF = 'config.urls'


# ---------------------------------------------------------------------------
# Django REST Framework + JWT
# ---------------------------------------------------------------------------
REST_FRAMEWORK = {
    "DEFAULT_AUTHENTICATION_CLASSES": (
        # JWT + تحديث last_seen_at (لتذكير تسجيل النوبات)
        "accounts.authentication.TrackingJWTAuthentication",
    ),
    "DEFAULT_PERMISSION_CLASSES": (
        "rest_framework.permissions.IsAuthenticated",
    ),
    # خرق قيود قاعدة البيانات (طلبات متزامنة مثلاً) يرجع 400 وليس 500
    "EXCEPTION_HANDLER": "config.drf.api_exception_handler",
    # كل القوائم مرقّمة (50 افتراضياً، حتى 200 بـ ?page_size=)
    "DEFAULT_PAGINATION_CLASS": "config.drf.DefaultPagination",
    # تحديد المعدّل: يحمي تسجيل الدخول من تخمين كلمات المرور. الطلبات غير
    # المسجّلة (login / فحص التحديث) محدودة لكل IP، والمسجّلة لكل مستخدم.
    # الدردشة تعمل بالـ polling فالحد المسجّل مرتفع عمداً.
    "DEFAULT_THROTTLE_CLASSES": (
        "rest_framework.throttling.AnonRateThrottle",
        "rest_framework.throttling.UserRateThrottle",
    ),
    "DEFAULT_THROTTLE_RATES": {
        "anon": os.environ.get('THROTTLE_ANON', '60/min'),
        "user": os.environ.get('THROTTLE_USER', '1200/min'),
        # تسجيل النوبات (AttackEventViewSet.create) — يسمح بتسجيل عدة نوبات
        # فائتة متتالية، ويمنع الإغراق.
        "attack_create": os.environ.get('THROTTLE_ATTACK_CREATE', '30/hour'),
        # محاولات كلمة المرور عند حذف الحساب (DeleteAccountView)
        "delete_account": os.environ.get('THROTTLE_DELETE_ACCOUNT', '10/hour'),
    },
    # عدد الـ proxies أمام Django (nginx = 1) ليُقرأ IP العميل الحقيقي
    # من X-Forwarded-For بدل IP الـ proxy نفسه. Cloudflare لا يُحتسب هنا:
    # nginx يستعيد IP العميل من CF-Connecting-IP (deploy/nginx-cloudflare-realip.conf)
    # ثم يضعه وحده في X-Forwarded-For (deploy/axon-proxy.conf).
    "NUM_PROXIES": env_int('NUM_PROXIES', 1 if not DEBUG else 0) or None,
}

SIMPLE_JWT = {
    "ACCESS_TOKEN_LIFETIME": timedelta(minutes=30),
    # 30 days: users who don't open the app for a week or two stay logged in.
    # Each refresh (ROTATE) issues a new token with a fresh 30-day exp, so only
    # 30 days without opening the app logs the user out. The web refresh cookie
    # max_age follows this value (accounts/web_auth.set_refresh_cookie).
    "REFRESH_TOKEN_LIFETIME": timedelta(days=30),
    # كل تجديد يعطي refresh جديداً ويُبطل القديم؛ وتسجيل الخروج يُبطل
    # الحالي (POST /api/auth/logout/) — refresh مسروق لا يعيش بعد ذلك.
    "ROTATE_REFRESH_TOKENS": True,
    "BLACKLIST_AFTER_ROTATION": True,
}


# ---------------------------------------------------------------------------
# CORS
# ---------------------------------------------------------------------------
# تطبيقات Flutter على أندرويد/iOS لا تحتاج CORS إطلاقاً (هو قيد متصفحات فقط).
# مسموح للجميع في التطوير فقط؛ في الإنتاج تُحدَّد أصول بعينها إن وُجدت واجهة ويب.
CORS_ALLOW_ALL_ORIGINS = DEBUG
CORS_ALLOWED_ORIGINS = env_list('CORS_ALLOWED_ORIGINS')
# نسخة الويب ترسل X-Axon-Client: web (accounts/web_auth.py). الإنتاج نفس
# الأصل (/app/) فلا CORS؛ هذا للتطوير (flutter run -d chrome على منفذ آخر).
# X-Axon-Diagnoses: cases/app_support.py
CORS_ALLOW_HEADERS = (*default_headers, 'x-axon-client', 'x-axon-diagnoses')

# كوكي الـ refresh لنسخة الويب فقط (التطبيقات تبقى على الجسم)
AUTH_REFRESH_COOKIE_NAME = 'axon_refresh'
AUTH_REFRESH_COOKIE_PATH = '/api/auth/'
AUTH_REFRESH_COOKIE_SAMESITE = 'Strict'
AUTH_REFRESH_COOKIE_SECURE = env_bool('AUTH_REFRESH_COOKIE_SECURE', not DEBUG)


TEMPLATES = [
    {
        'BACKEND': 'django.template.backends.django.DjangoTemplates',
        'DIRS': [],
        'APP_DIRS': True,
        'OPTIONS': {
            'context_processors': [
                'django.template.context_processors.request',
                'django.contrib.auth.context_processors.auth',
                'django.contrib.messages.context_processors.messages',
            ],
        },
    },
]

WSGI_APPLICATION = 'config.wsgi.application'


# ---------------------------------------------------------------------------
# قاعدة البيانات
# ---------------------------------------------------------------------------
# DB_ENGINE=sqlite (الافتراضي) -> تطوير محلي بدون أي إعداد إضافي.
# DB_ENGINE=postgres            -> PostgreSQL، والقيم تُقرأ من البيئة.
DB_ENGINE = os.environ.get('DB_ENGINE', 'sqlite').lower()

if DB_ENGINE in ('postgres', 'postgresql'):
    DATABASES = {
        'default': {
            'ENGINE': 'django.db.backends.postgresql',
            'NAME': os.environ['DB_NAME'],
            'USER': os.environ['DB_USER'],
            'PASSWORD': os.environ['DB_PASSWORD'],
            'HOST': os.environ.get('DB_HOST', '127.0.0.1'),
            'PORT': os.environ.get('DB_PORT', '5432'),
            'CONN_MAX_AGE': env_int('DB_CONN_MAX_AGE', 60),
            'CONN_HEALTH_CHECKS': True,
        }
    }
else:
    if not DEBUG:
        raise ImproperlyConfigured(
            'الإنتاج يتطلب PostgreSQL: اضبط DB_ENGINE=postgres وبيانات DB_*.'
        )
    DATABASES = {
        'default': {
            'ENGINE': 'django.db.backends.sqlite3',
            'NAME': BASE_DIR / 'db.sqlite3',
        }
    }


AUTH_PASSWORD_VALIDATORS = [
    {'NAME': 'django.contrib.auth.password_validation.UserAttributeSimilarityValidator'},
    {'NAME': 'django.contrib.auth.password_validation.MinimumLengthValidator'},
    {'NAME': 'django.contrib.auth.password_validation.CommonPasswordValidator'},
    {'NAME': 'django.contrib.auth.password_validation.NumericPasswordValidator'},
]


LANGUAGE_CODE = 'en-us'
# "اليوم" في قواعد العمل (جلسة واحدة يومياً، الأسبوع في التقارير الأسبوعية)
# هو يوم بغداد. التخزين يبقى UTC (USE_TZ=True)، والتحويل عند حساب التاريخ.
TIME_ZONE = 'Asia/Baghdad'
USE_I18N = True
USE_TZ = True


# ---------------------------------------------------------------------------
# الملفات الثابتة والمرفوعة
# ---------------------------------------------------------------------------
STATIC_URL = '/static/'
# وجهة أمر collectstatic — يقدّمها nginx مباشرة على السيرفر
STATIC_ROOT = Path(os.environ.get('STATIC_ROOT', BASE_DIR / 'staticfiles'))

# ملفات مرفوعة من الأدمن (مثل APK تحديثات التطبيق). على السيرفر يقدّمها nginx.
MEDIA_URL = '/media/'
MEDIA_ROOT = Path(os.environ.get('MEDIA_ROOT', BASE_DIR / 'media'))

# الرسائل الصوتية في المحادثة: مراسلات طبية خاصة، فتُخزَّن خارج MEDIA_ROOT
# (لا يصلها /media/) ولا تُقدَّم إلا عبر chat-voice-note بعد فحص الصلاحية.
VOICE_NOTES_ROOT = Path(os.environ.get('VOICE_NOTES_ROOT', BASE_DIR / 'private_media' / 'voice'))
# على السيرفر: Django يفحص الصلاحية ثم يسلّم الملف لـ nginx عبر X-Accel-Redirect
# إلى location داخلية (internal) بهذا المسار. فارغ = Django يقرأ الملف بنفسه.
VOICE_NOTES_X_ACCEL_PREFIX = os.environ.get('VOICE_NOTES_X_ACCEL_PREFIX', '')
# حدود الرسالة الصوتية (التطبيق يوقف التسجيل عند الحد نفسه)
VOICE_NOTE_MAX_SECONDS = 120
# AAC أحادي بـ 64kbps: دقيقتان ≈ 1MB. الحد أعلى بهامش لأي معدّل ترميز أعلى.
VOICE_NOTE_MAX_BYTES = 5 * 1024 * 1024
# كل رسالة صوتية تُحوَّل بـ ffmpeg إلى AAC m4a واحد الصيغة (chat/voice.py) —
# يقبل بذلك تسجيلات Safari (MP4 مجزّأ) و Chrome (WebM/Opus) من نسخة الويب.
# اسم/مسار البرنامج؛ فارغ = بلا تحويل (يُقبل AAC m4a العادي فقط، كما قبل).
FFMPEG_BINARY = os.environ.get('FFMPEG_BINARY', 'ffmpeg')
VOICE_TRANSCODE_TIMEOUT_SECONDS = 30

# مسار ملف Firebase Admin SDK (Service Account JSON) — خارج Git دائماً.
# إشعارات FCM تُعطَّل بصمت طالما هذا المتغيّر غير مضبوط.
FIREBASE_CREDENTIALS_PATH = os.environ.get('FIREBASE_CREDENTIALS_PATH')


# ---------------------------------------------------------------------------
# HTTPS وأمان الإنتاج (تُفعَّل فقط عند DEBUG=False)
# ---------------------------------------------------------------------------
if not DEBUG:
    # nginx ينهي TLS ويمرّر البروتوكول الأصلي في هذا الـ header
    SECURE_PROXY_SSL_HEADER = ('HTTP_X_FORWARDED_PROTO', 'https')
    USE_X_FORWARDED_HOST = False

    # nginx يحوّل 80 -> 443 أصلاً؛ هذا خط دفاع ثانٍ. عطّله بـ SECURE_SSL_REDIRECT=False
    # فقط أثناء أول اختبار قبل تفعيل الشهادة.
    SECURE_SSL_REDIRECT = env_bool('SECURE_SSL_REDIRECT', True)
    SESSION_COOKIE_SECURE = True
    CSRF_COOKIE_SECURE = True

    # HSTS: ابدأ بساعة، وارفعها (31536000 = سنة) بعد التأكد أن كل شيء يعمل.
    SECURE_HSTS_SECONDS = env_int('SECURE_HSTS_SECONDS', 3600)
    SECURE_HSTS_INCLUDE_SUBDOMAINS = env_bool('SECURE_HSTS_INCLUDE_SUBDOMAINS', False)
    SECURE_HSTS_PRELOAD = False

    SECURE_CONTENT_TYPE_NOSNIFF = True
    SECURE_REFERRER_POLICY = 'same-origin'
    X_FRAME_OPTIONS = 'DENY'


# ---------------------------------------------------------------------------
# البريد الإلكتروني
# ---------------------------------------------------------------------------
# المشروع لا يرسل بريداً حالياً. في Django 6.1 إعداد MAILERS هو الإعداد
# الرسمي، وفحص النشر يرفض backend التطوير (console) في الإنتاج.
#   - EMAIL_HOST مضبوط  -> SMTP حقيقي
#   - DEBUG=True         -> console للتطوير
#   - غير ذلك            -> لا يُعرَّف MAILERS (لا بريد)
if os.environ.get('EMAIL_HOST'):
    MAILERS = {
        'default': {
            'BACKEND': 'django.core.mail.backends.smtp.EmailBackend',
            'OPTIONS': {
                'host': os.environ['EMAIL_HOST'],
                'port': env_int('EMAIL_PORT', 587),
                'username': os.environ.get('EMAIL_HOST_USER', ''),
                'password': os.environ.get('EMAIL_HOST_PASSWORD', ''),
                'use_tls': env_bool('EMAIL_USE_TLS', True),
            },
        },
    }
    DEFAULT_FROM_EMAIL = os.environ.get('DEFAULT_FROM_EMAIL', 'no-reply@localhost')
elif DEBUG:
    MAILERS = {
        'default': {
            'BACKEND': 'django.core.mail.backends.console.EmailBackend',
        },
    }


# ---------------------------------------------------------------------------
# Logging: يذهب إلى stdout ليجمعه systemd (journalctl -u axon)
# ---------------------------------------------------------------------------
LOGGING = {
    'version': 1,
    'disable_existing_loggers': False,
    'formatters': {
        'default': {'format': '%(asctime)s %(levelname)s %(name)s: %(message)s'},
    },
    'handlers': {
        'console': {'class': 'logging.StreamHandler', 'formatter': 'default'},
    },
    'root': {
        'handlers': ['console'],
        'level': os.environ.get('LOG_LEVEL', 'INFO'),
    },
    'loggers': {
        # Some 40 INFO lines per PDF export (font subsetting)
        'fontTools': {'level': 'WARNING'},
    },
}