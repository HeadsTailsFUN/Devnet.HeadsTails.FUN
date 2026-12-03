# قرارداد تحویل گزارش فعالیت سایت به بات تلگرام

## قرارداد تأییدشدهٔ گیرنده در ۳ دسامبر ۲۰۲۶

تحویل باید به گیرندهٔ candidate با سورس `7540881a8736053f429d3dbe5e7957b3a9ee079a` انجام شود. گیرندهٔ baseline از نگهداری فعالیت صفر XP طبق قرارداد candidate پشتیبانی نمی‌کند. بخش‌های قدیمی این سند سابقهٔ طراحی‌اند.

- سایت یک شیء JSON با فیلدهای دقیق `version: "1"`، `event_id`، `event_type`، `occurred_at`، `subjects` و `data` را به `POST https://headstails-runtime.vercel.app/api/ecosystem/events` می‌فرستد. هدر `Content-Length` برابر تعداد بایت UTF‑8 و `Content-Type` برابر `application/json` است. امضا `HMAC-SHA256(ASCII_TIMESTAMP + "." + EXACT_BODY_BYTES)` است. هدرهای کلید، زمان و امضا همان قرارداد گیرنده‌اند. retry زمان و امضای جدید می‌گیرد و همان بدنه و شناسه را حفظ می‌کند.
- `gameplay.flip_completed` برای هر شرکت‌کنندهٔ لینک‌شده یک رویداد دارد. `subjects` یک `member` با `telegram_user_id` و `account_ref` دارد. `data` شامل `game_id` مشترک، `result` و `settled_at` است. شناسهٔ مشترک از `game_` + SHA‑256 رشتهٔ JSON آرایهٔ `[cluster,program_id,onchain_match_id]` ساخته می‌شود. منبع فعلی بازی برد و باخت ثبت می‌کند. زمان تسویه از مشاهدهٔ اصلی می‌آید. worker وضعیت finalized و slot رسید اصلی را قبل از ارسال کنترل می‌کند.
- `referral.qualified` برای رابطهٔ معتبر فقط یک بار ساخته می‌شود. `subjects` شامل `invitee` و `referrer` است. `data` شامل `referral_id`، `settled_games: 3`، `attributed_at` و سه `qualifying_game_ids` به ترتیب تسویه است. زمان رخداد، زمان اصلی سومین بازی است. رابطهٔ زیر آستانه و تعداد کل بازی‌ها در سایت حفظ می‌شود. گیرندهٔ فعلی رویداد جداگانه‌ای برای ثبت رابطه قبل از بازی سوم ندارد.
- JSON و شواهد در صف خصوصی تثبیت می‌شوند. HTTP 200 فقط با ACK سازگار و همان `event_id` پایان موفق تلقی می‌شود. وضعیت پذیرش، پذیرش بدون XP، duplicate، retry، توقف هویت و quarantine جدا ثبت می‌شوند. پاسخ `events_disabled` یا خطای احراز هویت صف ارسال را متوقف می‌کند. 429 تأخیر مجاز گیرنده را اعمال می‌کند. درخواست قبلی با وضع نامشخص فقط با همان بدنه و شناسه تلاش می‌شود.
- مجوز مرورگر به صف داده نشده است. Cron با `CRON_SECRET` درخواست را می‌پذیرد. ارسال مستلزم flag سرور، Secret مشترک، scope مشخص Devnet و رفع توقف در گیت دیتابیس است. هیچ زمان شروع یا watermark هنگام نصب مقداردهی نمی‌شود. فعال‌سازی با تاریخ UTC توافق‌شده انجام می‌شود. برای qualification، پوشش کامل ایندکس تا slot و زمان ثبت‌شده باید مستند باشد. آخرین slot دیده‌شده یا خالی‌بودن صف recovery به‌تنهایی مدرک کامل‌بودن ایندکس نیست.
- اعتبارسنجی تسویه، ثبت بازی، ارجاع سایت، لینک، Earn Points و سیاست‌های جایزه در مسیرهای موجود می‌مانند. تولیدکنندهٔ تازه به تسویهٔ بازی وابستگی همگام اضافه نمی‌کند. قرارداد موجود از `website_task.verified` پشتیبانی می‌کند و تولیدکنندهٔ جدید رویداد task اضافه نمی‌کند.

```json
{"version":"1","event_id":"fixture_game_0001","event_type":"gameplay.flip_completed","occurred_at":"2026-12-03T10:00:00Z","subjects":[{"role":"member","telegram_user_id":111111111,"account_ref":"acct_fixture_invitee"}],"data":{"game_id":"game_fixture_0001","result":"win","settled_at":"2026-12-03T10:00:00Z"}}
```

```json
{"version":"1","event_id":"fixture_refer_0001","event_type":"referral.qualified","occurred_at":"2026-12-03T10:03:00Z","subjects":[{"role":"invitee","telegram_user_id":111111111,"account_ref":"acct_fixture_invitee"},{"role":"referrer","telegram_user_id":222222222,"account_ref":"acct_fixture_referrer"}],"data":{"referral_id":"ref_fixture_0001","settled_games":3,"attributed_at":"2026-12-03T09:00:00Z","qualifying_game_ids":["game_fixture_0001","game_fixture_0002","game_fixture_0003"]}}
```

### پذیرش مشترک

مالک بات ابتدا migration `20261203103840_ecosystem_activity_receipts` و Promote همان candidate را تأیید می‌کند. Secret مشترک فقط از کانال امن تنظیمات سمت سرور تحویل داده می‌شود. آزمایش اتصال ابتدا با `EVENTS=yes` و `XP=no` انجام می‌شود. پاسخ 503 واقعی در این حالت فقط handshake احراز هویت است و هیچ فعالیتی ثبت نمی‌کند. پایان W1 تا W6 به تطبیق لینک، بازهٔ هویت، HMAC، replay عیناً یکسان، ثبت بدون XP و رسیدهای واقعی در هر دو سامانه نیاز دارد.

## سابقهٔ بررسی پیش از دریافت قرارداد نهایی

## CURRENT SUPPORTED CONTRACT

قرارداد تأییدشدهٔ لینک حساب در [مستند وب‌سایت](../TELEGRAM_WEBSITE_API_CONTRACT_FINAL.md) مربوط به مسیر **Bot → Website** است. پاسخ موفق `/api/telegram/link` با `linked` یا `already_linked` همان `account_ref` (UUID ثابت و غیرشفاف) را برمی‌گرداند. منبع هویت در سایت `earn_account_refs` و `earn_social_links` است. شناسهٔ تلگرام عدد صحیح مثبت و امن برای JSON است (حداکثر 9007199254740991). این API از Bearer استفاده می‌کند و قرارداد آن جایگزین قرارداد رویداد نیست.

مسیر **Website backend → Bot runtime** طبق مشخصات مالک، `POST https://headstails-runtime.vercel.app/api/ecosystem/events` است. نوع محتوا `application/json` با UTF-8 و `Content-Length` دقیق، حداکثر 16384 بایت. امضای `HMAC-SHA256(timestamp + "." + exact_raw_body)`، هدرهای `X-HeadsTails-Key-Id: v1`، `X-HeadsTails-Timestamp` و `X-HeadsTails-Signature: v1=<hex>`، تحمل اختلاف 300 ثانیه و Secret مستقل سمت سرور با حداقل 32 کاراکتر در شرح کار آمده‌اند. قالب دقیق timestamp، محدودیت‌های framing، نوع envelope، تک‌رویداد یا batch بودن، نمونهٔ پاسخ و حالت non-awarding باید از سورس یا نسخهٔ واقعی قرارداد گیرنده تأیید شوند. سند `docs/WEBSITE_XP_INTEGRATION_HANDOFF.md` در checkoutهای فعلی و مخازن شناسایی‌شده پیدا نشد. `gameplay.flip_completed`، `referral.qualified` و `website_task.verified` نام‌های اعلام‌شده‌اند. وضعیت پشتیبانی زنده، ثبت فعالیت صفر XP، تشخیص duplicate، همبستگی و دوام رابطهٔ دعوت **UNVERIFIED** است.

| داده | منبع قطعی در سایت | وضعیت گیرنده و اقدام |
| --- | --- | --- |
| شناسهٔ بازی و دو شرکت‌کننده | `matches`، کلید یکتای `cluster/program_id/onchain_match_id`، دو کیف‌پول `heads_wallet/tails_wallet`، نقش هر طرف | فیلدها و نوع JSON گیرنده **UNVERIFIED**؛ برای هر شرکت‌کننده رویداد جدا |
| زمان و مدرک تسویه | `settled_at`، `settled_slot`، `transaction_signature`، `event_index` از تاریخچهٔ معتبر تسویه | فیلد و نوع مدرک و الزامی‌بودن slot **UNVERIFIED**؛ زمان از ساعت ارسال ساخته نشود |
| نتیجه برای هر نفر | `winner_wallet` در مدل نتیجهٔ HEADS/TAILS | برد/باخت قابل استخراج؛ مدل فعلی بازی draw تسویه‌شده تولید نمی‌کند. enum گیرنده **UNVERIFIED** |
| هویت | نگاشت سمت سرور از `earn_social_links` به UUID موجود `earn_account_refs` | نام فیلدهای رویداد **UNVERIFIED**؛ آدرس کیف‌پول ارسال نشود |
| دعوت ثبت‌شده | `referral_attributions`، یک سطر برای invitee، `referrer_wallet`، `attributed_at`، `pending/qualified/blocked` | نمایش رابطهٔ پیش از بازی سوم **UNVERIFIED**؛ وضعیت `pending` معادل واجد شرایط جایزه نیست |
| شمارش بازی و شواهد | بازی‌های تأییدشدهٔ متمایز هر دعوت‌شده پس از `attributed_at`؛ زمان اصلی بازی سوم و شواهد آن | فیلد شمارش/مدرک و امکان نگهداری رابطه مستقل از دفتر XP **UNVERIFIED** |
| بازی‌های بدون XP | یک رکورد برای هر بازی/شرکت‌کننده بعد از فعال‌سازی و در مرز لینک معتبر | ثبت و قابلیت جست‌وجوی بازی بعد از سقف و موارد صفر XP **UNVERIFIED** |

منابع کد: [جدول matches](../supabase/migrations/20260920004853_create_matches.sql)، [مدل دعوت](../supabase/migrations/20260929000000_growth_systems.sql)، [هویت تلگرام و account_ref](../supabase/migrations/20261115124344_earn_points_social_verification.sql)، [مسیر ثبت دعوت](../apps/web/app/api/referrals/attribute/route.ts).

## PROPOSED CONTRACT EXTENSIONS (ONLY IF NEEDED)

نمونه‌های زیر **پیشنهادی‌اند و برای ارسال زنده نیستند**. نام فیلدها پس از مشاهدهٔ قرارداد واقعی تطبیق داده می‌شود. یک شناسهٔ پایدار برای هر بازی/شرکت‌کننده و یک شناسهٔ پایدار برای هر رابطه/qualification لازم است. در این پیشنهاد همهٔ فیلدهای نمونه الزامی هستند، زمان RFC3339 UTC، هویت UUID و عدد صحیح مثبت، slot عدد صحیح و `outcome` یکی از `win/loss/draw` است. نسخهٔ پیشنهادی `1` است.

```json
{"schema_version":1,"event_id":"d76f510e-25e0-481b-b3fa-60811007f1c1","event_type":"gameplay.flip_completed","occurred_at":"2026-12-03T12:00:00Z","data":{"account_ref":"109cf263-a171-47a8-96a3-f9cbfe41fad1","telegram_user_id":100000002,"game_ref":"81bb37a5-fe24-4bc9-b5f5-d72fd77629e1","outcome":"win","evidence":{"settlement_signature":"SYNTHETIC_PLACEHOLDER","settlement_slot":123456789}}}
```

```json
{"schema_version":1,"event_id":"3ce0911f-7971-4235-a21c-3e2b4d77ae96","event_type":"referral.qualified","occurred_at":"2026-12-03T12:02:00Z","data":{"referral_ref":"7654514a-6941-4773-812a-fa065c888396","inviter":{"account_ref":"1ea4b6ae-5839-40cc-948d-d54fd7a829f8","telegram_user_id":100000001},"invitee":{"account_ref":"109cf263-a171-47a8-96a3-f9cbfe41fad1","telegram_user_id":100000002},"attributed_at":"2026-12-03T11:00:00Z","confirmed_at":"2026-12-03T11:00:00Z","settled_game_count":3,"evidence":{"game_refs":["81bb37a5-fe24-4bc9-b5f5-d72fd77629e1","73bbe735-0804-4da0-93b3-b3e5d612928a","3d61f70f-debc-4d7d-b9a9-87810ee2d207"]}}}
```

در صورت نبود پشتیبانی از رابطهٔ زودهنگام، می‌توان قالب رابطهٔ مستقل یا همگام‌سازی فقط برای مشاهده توافق کرد. رکوردهای پیش از فعال‌سازی یا خارج از بازهٔ لینک معتبر نباید با زمان جدید یا به عنوان فعالیت تازهٔ واجد XP بازپخش شوند. شمارش تاریخی سایت، شمارش بازی‌های گزارش‌شده و واجدشرایط‌بودن XP سه مفهوم جدا هستند. اگر هویت تلگرام معتبر وجود ندارد، بازی و رابطه در سایت باقی می‌مانند.

## EXACT BOT-SIDE ACTIONS

1. نسخهٔ `WEBSITE_XP_INTEGRATION_HANDOFF.md`، مسیر repo/commit یا فایل validator و handler را بدهید. لازم است envelope و هر payload، timestamp و framing، پاسخ‌های success/duplicate/zero XP/conflict/disabled، Retry-After و حالت non-awarding با نمونهٔ پاک‌سازی‌شده تأیید شوند. مقدار Secret در سند یا چت قرار نگیرد.
2. تأیید کنید گیرنده موفقیت را تنها بعد از ثبت پایدار رسید اعلام می‌کند. ثبت و query بازی‌های بدون XP، اتصال دعوت به `account_ref` دعوت‌شده و نحوهٔ برخورد با ترتیب متفاوت تحویل باید با دادهٔ غیرپاداشی نشان داده شوند. اگر رابطهٔ زودهنگام با قرارداد فعلی قابل ارائه نیست، قالب سازگار را جدا توافق کنید.
3. مسیر پذیرش پیشنهادی: A با ID `100000001` دو رابطهٔ مستقل با B=`100000002` و C=`100000003` دارد. B بازی‌های B1 و B2 را دریافت می‌کند و qualification ندارد. C با C1 تا C3 یک qualification با count=3 دارد و C4 و C5 تنها بازی‌اند. B3 بعداً یک qualification برای B می‌سازد. C6 تا C25 هرکدام دوباره فقط یک بازی‌اند، حتی اگر در یک روز UTC بیش از ده بازی ثبت شود. ارسال دوبارهٔ C11 همان شناسه و همان بدنه را دارد و باید یک بازی در تاریخچه باشد. اگر B و C روبه‌روی هم بازی کنند، دو رویداد با game_ref یکسان و account_refهای متمایز دارند. نتایج واقعی پذیرش پس از آزمون گیرنده ثبت می‌شوند.
4. پس از تأیید قرارداد، بدنه و شناسه در همهٔ retryها ثابت می‌مانند و timestamp/signature تازه تولید می‌شوند. قطعی و HTTP 429/500/503 طبق قرارداد retry می‌شوند. تعارض معنایی و ناهماهنگی احراز هویت جدا ثبت می‌شوند. قبل از تأیید پاسخ واقعی، هیچ `2xx` به‌تنهایی معادل تحویل پذیرفته‌شده یا XP نیست.

## وضعیت پیاده‌سازی وب‌سایت در ۳ دسامبر ۲۰۲۶

درگاه واقعی با HTTPS در پاسخ به HEAD وضعیت 405 و `Allow: POST` داد. schema، ACK، حالت non-awarding و ماندگاری مستقل از XP هنوز تأیید نشده‌اند. این بررسی درخواست رویداد ارسال نکرد.

Migration `20261202222452` در Supabase پروژهٔ Devnet نصب شد. بازه‌های لینک از زمان نصب ثبت می‌شوند. پس از نصب ۲ لینک فعال، ۲ بازهٔ باز، صفر scope فعال و صفر رکورد صف تأیید شدند. schema برای anon و authenticated دسترسی ندارد. شروع capture نیازمند scope معتبر Devnet/برنامه/مینت و cutoff مشخص است. سپس تابع capture در دسته‌های محدود، هر شرکت‌کننده را با `game_ref + account_ref` و UUID ثابت نگه می‌دارد. اجرای دوباره از جدول معتبر بازی‌ها کار عقب‌افتاده را پیدا می‌کند و از تکرار همان رکورد جلوگیری می‌کند. این مرحله هنوز به worker ارسال وصل نشده است.

نمای پیشرفت دعوت، کل بازی‌های معتبرِ scope، بازی‌های پس از دعوت و بازی‌های قابل‌گزارش را جدا می‌کند. نامزد qualification از سه تسویهٔ متمایز به‌ترتیب زمان و slot ساخته می‌شود. در آزمون، ثبت دیرهنگام یک بازی قبلی، زمان آستانهٔ C را از 11:03 به 11:02 UTC اصلاح کرد و رابطه همان ماند. به همین دلیل، تا زمان توافق دربارهٔ ثبت دیرهنگام و finality، payload qualification را تثبیت و ارسال نمی‌کنیم. زمان تأیید مجزا برای attribution در مدل موجود ثبت نشده است؛ `attributed_at` زمان اولین ثبت معتبر است و `qualified_at` به سیاست قدیمی سایت تعلق دارد.

آزمون ایزوله ۸۶ رکورد صف و شش نامزد دعوت را بررسی کرد؛ شامل ۲۶ بازی یک دعوت‌شده در یک روز UTC، ثبت هر دو طرف، ثبت دیرهنگام، جلوگیری از تکرار و فاصلهٔ قطع و اتصال مجدد. ۷۴ رگرسیون قبلی Earn، لینک، رابط و Airdrop و دو آزمون امضای UTF-8 گذشتند. خروجی امضا از همان بایت‌های آمادهٔ ارسال و طول واقعی ساخته می‌شود. W1–W6 تا دریافت تعریف رسمی گیرنده و آزمون پذیرش سرتاسری قابل اعلام نیستند.
