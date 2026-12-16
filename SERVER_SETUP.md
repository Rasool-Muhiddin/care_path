# نشر axon (care_path) على السيرفر المشترك — بالترتيب

الدومين: `axon.tera-software1.com`
مبدأ العزل: كل شيء يخص هذا المشروع باسم `axon` (مستخدم، مجلد، خدمة، socket، قاعدة، ملف nginx).
لا يوجد أي أمر هنا يعدّل مشاريع `gunicorn.service` أو `pharmacy-backend.service` أو قواعد `clinic_db` و`pharmacy_backend_db`،
ولا يحذف موقع nginx الافتراضي، ولا يفعّل جداراً نارياً، ولا يعمل `apt upgrade`.

المشاريع الموجودة (للتذكير): /var/www/pharmacy (gunicorn.sock)، /var/www/pharmacy-backend (/run/pharmacy-backend/pharmacy-backend.sock).
مشروعنا: /var/www/axon  و  /run/axon/gunicorn.sock  و  axon.service  و  axon_db / axon_user.

## 0) فحص قبل أي تغيير (قراءة فقط) — يجب أن تكون كل النتائج "غير موجود"
    id axon 2>&1 | head -1
    ls -d /var/www/axon /etc/axon /run/axon 2>&1
    systemctl list-unit-files | grep -i axon
    sudo -u postgres psql -Atc "select datname from pg_database where datname='axon_db'" -c "select rolname from pg_roles where rolname='axon_user'"
    sudo grep -rn "axon" /etc/nginx/ 2>/dev/null
    python3 --version            # Django 6.1 يحتاج Python 3.12 أو أحدث
    free -h                      # ذاكرة كافية لعمّالين إضافيين؟
    sudo ufw status verbose
لو ظهر أي شيء يحمل اسم axon قبل أن تبدأ، أوقف وأخبرني.

## 1) الحزم اللازمة فقط (بدون upgrade)
    sudo apt update
    sudo apt -y install python3-venv python3-dev git certbot python3-certbot-nginx
(nginx وPostgreSQL موجودان أصلاً ولا نعيد تثبيتهما. أضف `libpq-dev` فقط إن فشل تثبيت الحزم لاحقاً.)
الجدار الناري: لا تنفذ شيئاً إن كان `ufw` غير مفعّل. وإن كان مفعّلاً فتأكد أن 80 و443 مسموحان (`sudo ufw status`).

## 2) مستخدم ومجلدات المشروع (جديدة كلياً)
    sudo adduser --system --group --home /var/www/axon axon
    sudo usermod -aG www-data axon
    sudo mkdir -p /var/www/axon/{app,static,media} /etc/axon /var/backups/axon
    sudo chown -R axon:www-data /var/www/axon
    sudo chmod 755 /var/www/axon /var/www/axon/static
    sudo chmod 2775 /var/www/axon/media
    sudo chown axon:axon /var/backups/axon
    # الرسائل الصوتية: خارج media، يقرؤها nginx (www-data) عبر X-Accel-Redirect فقط
    sudo mkdir -p /var/www/axon/private/voice
    sudo chown -R axon:www-data /var/www/axon/private
    sudo chmod 2750 /var/www/axon/private /var/www/axon/private/voice
(مستخدم مخصص بدل `ubuntu` يعني أن اختراق هذا المشروع لا يعطي وصولاً لملفات المشاريع الأخرى.)

## 3) قاعدة PostgreSQL جديدة (نفس خادم PostgreSQL الموجود، بأسماء جديدة)
ولّد كلمة مرور وسجّلها: `openssl rand -hex 24`
    sudo -u postgres psql -c "CREATE USER axon_user WITH PASSWORD 'ضع_كلمة_المرور_هنا';"
    sudo -u postgres psql -c "CREATE DATABASE axon_db OWNER axon_user ENCODING 'UTF8';"
لا صلاحيات إضافية للمستخدم الجديد، ولا وصول له لقواعد المشاريع الأخرى.

## 4) الكود من GitHub
    sudo -u axon git clone https://github.com/Rasool-Muhiddin/care_path.git /var/www/axon/app
    sudo -u axon python3 -m venv /var/www/axon/venv
    sudo -u axon /var/www/axon/venv/bin/pip install -r /var/www/axon/app/requirements.txt
(بيئة افتراضية خاصة بالمشروع، لا تشارك حزم المشاريع الأخرى.)
إن كان المستودع خاصاً: أنشئ deploy key للسيرفر (`sudo -u axon ssh-keygen -t ed25519`)، وأضف المفتاح العام في GitHub → Settings → Deploy keys،
واستنسخ بعنوان SSH: `git@github.com:Rasool-Muhiddin/care_path.git`.

## 5) ملف البيئة وFirebase
    sudo cp /var/www/axon/app/.env.example /etc/axon/axon.env
    sudo nano /etc/axon/axon.env        # املأ SECRET_KEY و DB_PASSWORD (باقي القيم جاهزة)
    sudo chown root:axon /etc/axon/axon.env && sudo chmod 640 /etc/axon/axon.env
ولّد SECRET_KEY جديداً (لا تستعمل القديم المرفوع على GitHub):
    /var/www/axon/venv/bin/python -c "from django.core.management.utils import get_random_secret_key as g; print(g())"
ارفع ملف Firebase من جهازك (خارج Git):
    scp axon-f7a96-firebase-adminsdk-*.json USER@SERVER:/tmp/fb.json
    sudo mv /tmp/fb.json /etc/axon/firebase-service-account.json
    sudo chown root:axon /etc/axon/firebase-service-account.json && sudo chmod 640 /etc/axon/firebase-service-account.json

## 6) تهيئة Django
    cd /var/www/axon/app
    sudo -u axon bash -c 'set -a; source /etc/axon/axon.env; set +a; /var/www/axon/venv/bin/python manage.py migrate'
    sudo -u axon bash -c 'set -a; source /etc/axon/axon.env; set +a; /var/www/axon/venv/bin/python manage.py collectstatic --noinput'
    sudo -u axon bash -c 'set -a; source /etc/axon/axon.env; set +a; /var/www/axon/venv/bin/python manage.py createsuperuser'
    sudo -u axon bash -c 'set -a; source /etc/axon/axon.env; set +a; /var/www/axon/venv/bin/python manage.py check --deploy'

## 7) gunicorn عبر systemd (خدمة جديدة باسم axon)
    sudo cp /var/www/axon/app/deploy/axon.service /etc/systemd/system/axon.service
    sudo systemctl daemon-reload && sudo systemctl enable --now axon
    sudo systemctl status axon --no-pager
    sudo journalctl -u axon -n 50 --no-pager
تحقق أن socket المشروعين الآخرين لم يتأثرا: `sudo systemctl is-active gunicorn pharmacy-backend` (يجب: active active).

## 8) nginx (ملف مستقل، دون لمس الملفات الموجودة)
احتفظ بنسخة احتياطية أولاً:
    sudo cp -a /etc/nginx /etc/nginx.bak-$(date +%F)
    sudo cp /var/www/axon/app/deploy/axon-proxy.conf /etc/nginx/snippets/axon-proxy.conf
    sudo cp /var/www/axon/app/deploy/nginx-cloudflare-realip.conf /etc/nginx/snippets/axon-cloudflare-realip.conf
    sudo cp /var/www/axon/app/deploy/nginx-cloudflare-geo.conf /etc/nginx/snippets/axon-cloudflare-geo.conf
    sudo cp /var/www/axon/app/deploy/nginx-cloudflare-only.conf /etc/nginx/snippets/axon-cloudflare-only.conf
    sudo cp /var/www/axon/app/deploy/nginx-axon.conf /etc/nginx/sites-available/axon
    sudo apt -y install apache2-utils && sudo htpasswd -c /etc/nginx/axon-admin.htpasswd ADMIN_NAME
    sudo ln -s /etc/nginx/sites-available/axon /etc/nginx/sites-enabled/axon
    sudo nginx -t
إن نجح `nginx -t` فقط:
    sudo systemctl reload nginx        # reload وليس restart: لا يقطع المشاريع الأخرى
إن فشل، احذف الرابط وتراجع فوراً: `sudo rm /etc/nginx/sites-enabled/axon && sudo nginx -t`.
لا تحذف `sites-enabled/default` ولا أي ملف آخر.

ملاحظة Cloudflare: الملف axon-cloudflare-realip.conf يستعيد IP المستخدم الحقيقي من CF-Connecting-IP (للطلبات القادمة من نطاقات Cloudflare فقط)،
فيعمل حد المعدّل في nginx وDjango على IP المستخدم الحقيقي.
اجعل SSL/TLS في Cloudflare على وضع Full (strict) بعد إصدار الشهادة، وإلا ستحدث حلقة إعادة توجيه.

> **⚠️ مهم قبل النشر: سجل DNS الخاص بـ axon يجب أن يكون Proxied (السحابة البرتقالية) في Cloudflare.**
> كتلة 443 تقبل فقط الطلبات القادمة من خوادم Cloudflare (axon-cloudflare-only.conf، الخطوة 9).
> لو كان السجل DNS only (سحابة رمادية)، تصل كل الطلبات مباشرة إلى السيرفر فيُغلق nginx **كل** الاتصالات بـ 444 (بلا رد)، ويتوقف التطبيق بالكامل.
> تحقّق: `dig +short axon.tera-software1.com` يجب أن يرجع عناوين Cloudflare (مثل 104.x أو 172.6x) وليس IP السيرفر.
> القفل على axon فقط: مواقع السيرفر الأخرى غير متأثرة، والمنفذ 80 غير مقفل (يبقى تحويل HTTP وتجديد certbot يعملان).

## 9) شهادة HTTPS (للدومين الجديد فقط)
    sudo certbot --nginx -d axon.tera-software1.com -m YOUR_EMAIL --agree-tos --redirect
certbot يعدّل كتلة هذا الدومين فقط. التجديد التلقائي موجود؛ تحقق: `sudo certbot renew --dry-run`.

بعد certbot، اقفل كتلة 443 على Cloudflare فقط (وليس كتلة المنفذ 80). افتح `/etc/nginx/sites-available/axon`،
وداخل كتلة `server { ... listen 443 ssl ... }` الخاصة بـ axon أضف هذا السطر بجانب سطر include الخاص بـ realip:
    include /etc/nginx/snippets/axon-cloudflare-only.conf;
ثم (بعد التأكد أن سجل DNS على Proxied):
    sudo nginx -t && sudo systemctl reload nginx
تحقّق: عبر الدومين يعمل (`curl -sI https://axon.tera-software1.com/api/app-version/latest/`)،
والاتصال المباشر بـ IP السيرفر يُغلق بلا رد:
    curl -skI --resolve axon.tera-software1.com:443:SERVER_IP https://axon.tera-software1.com/   # يجب: Empty reply from server
للتراجع فوراً: احذف سطر include هذا ثم `sudo nginx -t && sudo systemctl reload nginx`.

## 10) النسخ الاحتياطي اليومي (لقاعدة axon_db فقط)
    sudo cp /var/www/axon/app/deploy/backup_db.sh /usr/local/bin/axon-backup.sh
    sudo cp /var/www/axon/app/deploy/restore_db.sh /usr/local/bin/axon-restore.sh
    sudo chmod 755 /usr/local/bin/axon-backup.sh /usr/local/bin/axon-restore.sh
    sudo cp /var/www/axon/app/deploy/axon-backup.service /var/www/axon/app/deploy/axon-backup.timer /etc/systemd/system/
    sudo systemctl daemon-reload && sudo systemctl enable --now axon-backup.timer
النسخة الخارجية (Cloudflare R2): bucket باسم axon-backups، و API token بصلاحية Object Read & Write على هذا الـ bucket فقط،
و lifecycle rule يحذف البادئة axon/ بعد 30 يوماً. ثم ملف المفاتيح (خارج Git):
    sudo install -o root -g axon -m 640 /var/www/axon/app/deploy/axon-backup.env.example /etc/axon/axon-backup.env
    sudo nano /etc/axon/axon-backup.env     # R2_ACCOUNT_ID و AWS_ACCESS_KEY_ID و AWS_SECRET_ACCESS_KEY
    sudo systemctl start axon-backup.service && ls -lh /var/backups/axon
    journalctl -u axon-backup -n 10 --no-pager   # يجب أن يظهر "r2 upload ok" للقاعدة وللرسائل الصوتية
بدون /etc/axon/axon-backup.env تبقى النسخة محلية فقط (تحذير في السجل). فشل الرفع يجعل الخدمة failed.
الاسترجاع (يستبدل axon_db كلها ولا يمس غيرها):
    sudo /usr/local/bin/axon-restore.sh /var/backups/axon/axon-YYYYMMDD-HHMMSS.sql.gz
نسخة من R2 (إن ضاعت النسخ المحلية): نزّلها إلى /var/backups/axon بـ aws s3 cp (نفس المفاتيح و endpoint
https://<R2_ACCOUNT_ID>.r2.cloudflarestorage.com) ثم استعمل axon-restore.sh. جرّب الاسترجاع مرة على قاعدة تجريبية قبل الاعتماد عليه.

### تنظيف التوكنات المنتهية يومياً
كل تجديد للجلسة وكل تسجيل خروج يضيف سطراً إلى جداول token_blacklist. هذا المؤقّت يحذف المنتهي منها يومياً (03:30):
    sudo cp /var/www/axon/app/deploy/axon-flush-tokens.service /var/www/axon/app/deploy/axon-flush-tokens.timer /etc/systemd/system/
    sudo systemctl daemon-reload && sudo systemctl enable --now axon-flush-tokens.timer
    sudo systemctl start axon-flush-tokens.service && sudo journalctl -u axon-flush-tokens -n 5 --no-pager
تحقّق من موعد التشغيل التالي: `systemctl list-timers axon-flush-tokens.timer`

### تذكير المرضى بتسجيل النوبات يومياً
يرسل يومياً (18:00 بتوقيت بغداد) إشعاراً عاماً بلا تفاصيل طبية للمرضى الذين لهم حالة مفتوحة ولم يفتحوا التطبيق أو يسجّلوا نوبة منذ 3 أيام — تذكير واحد كل 3 أيام على الأكثر. يحتاج Firebase مضبوطاً (FIREBASE_SETUP.md):
    cd /var/www/axon/app && sudo -u axon bash -c 'set -a; source /etc/axon/axon.env; set +a; /var/www/axon/venv/bin/python manage.py send_attack_reminders --dry-run'
    sudo cp /var/www/axon/app/deploy/axon-attack-reminders.service /var/www/axon/app/deploy/axon-attack-reminders.timer /etc/systemd/system/
    sudo systemctl daemon-reload && sudo systemctl enable --now axon-attack-reminders.timer
تحقّق من موعد التشغيل التالي: `systemctl list-timers axon-attack-reminders.timer`، والسجل: `sudo journalctl -u axon-attack-reminders -n 5 --no-pager`

## 11) التحقق
    curl -i https://axon.tera-software1.com/api/app-version/latest/?platform=android    # 404 مقبول
    curl -i http://axon.tera-software1.com/api/auth/me/                                  # يحوّل إلى https
    curl -sI https://pharmacy-api.tera-software1.com | head -1                           # المشروع الآخر ما زال يعمل
    curl -sI https://tera-software1.com | head -1
افتح `https://axon.tera-software1.com/admin/`.

## 12) تحديث الكود لاحقاً
    cd /var/www/axon/app && sudo -u axon git pull
    sudo -u axon /var/www/axon/venv/bin/pip install -r requirements.txt
    (ثم migrate و collectstatic كما في الخطوة 6)
    sudo systemctl restart axon

## 13) بعد نجاح الاختبار
ارفع `SECURE_HSTS_SECONDS` في axon.env إلى 31536000 ثم `sudo systemctl restart axon`.