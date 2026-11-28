# Dictator localization glossary

Use concise, neutral UI language. Product names, commands, tool names and code stay unchanged. Address the user politely in Russian and Ukrainian. Persian uses Persian punctuation and half-spaces where appropriate.

| English | Русский | Українська | Español | Italiano | فارسی |
|---|---|---|---|---|---|
| agent | агент | агент | agente | agente | عامل |
| model | модель | модель | modelo | modello | مدل |
| dictation | диктовка | диктування | dictado | dettatura | گفتارنویسی |
| plugin | плагин | плагін | plugin | plugin | افزونه |
| pairing | сопряжение | сполучення | vinculación | abbinamento | جفت‌سازی |
| confirmation | подтверждение | підтвердження | confirmación | conferma | تأیید |
| Lockdown Mode | режим блокировки | режим блокування | modo de bloqueo | modalità di blocco | حالت قفل |
| Full Access | полный доступ | повний доступ | acceso completo | accesso completo | دسترسی کامل |
| Allow | разрешить | дозволити | permitir | consenti | اجازه دادن |
| Ask | спрашивать | запитувати | preguntar | chiedi | پرسیدن |
| Never | никогда | ніколи | nunca | mai | هرگز |
| virtual machine / VM | виртуальная машина / ВМ | віртуальна машина / ВМ | máquina virtual / MV | macchina virtuale / VM | ماشین مجازی |
| memory | память | пам’ять | memoria | memoria | حافظه |
| deep memory | глубокая память | глибока пам’ять | memoria profunda | memoria profonda | حافظهٔ عمیق |
| secret | секрет | секрет | secreto | segreto | دادهٔ محرمانه |
| background task | фоновая задача | фонове завдання | tarea en segundo plano | attività in background | کار پس‌زمینه |
| take over | взять управление | взяти керування | tomar el control | prendi il controllo | در دست گرفتن کنترل |
| settings | настройки | налаштування | ajustes | impostazioni | تنظیمات |
| sign in | войти | увійти | iniciar sesión | accedi | ورود |
| disconnect | отключить | від’єднати | desconectar | disconnetti | قطع اتصال |
| permission | разрешение | дозвіл | permiso | permesso | مجوز |

App and Core lookups honor the preferred app language and fall back to English. CoreL10n.diagnostic translates owned diagnostic templates at display boundaries; HarnessMessage.diagnostic keeps the English value for journals and model/retry logic. Keep new user text in the resource catalogues.

The localization test runs Tests/LocalizationLint.py against both modules. The scanner checks UI calls, named labels, alert/notification properties, raw/multiline/interpolated strings, and shared failure constructors. CLI usage, debug routes, model tool payloads and evaluation fixtures keep their protocol text. Their strings must not be reused as UI labels.
