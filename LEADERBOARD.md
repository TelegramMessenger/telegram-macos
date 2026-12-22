# Leaderboard

Points reward how hard a task is and how good the work is, not how many lines it changes. Pull requests count in all three repositories: [telegram-macos](https://github.com/TelegramMessenger/telegram-macos/pulls) (branch `loom`), the [Loom](https://github.com/TelegramMessenger/Loom/pulls) engine (branch `main`) and our [GPUI](https://github.com/TelegramMessenger/gpui/pulls) fork (branch `telegram`). Engine and GPUI optimisations are rated by their measured effect.

## 🏆 Prize

At the end of the season:

- **1st place** wins the collectible Telegram gift [Resistance Dog #11655](https://t.me/nft/ResistanceDog-11655).
- **2nd to 5th place** each win a collectible **Bling Binky** gift.

Maintainers announce the end of the season here and in the repository.

## How points work

A maintainer or the review bot rates every merged pull request:

| Difficulty | Points | Typical task |
|---|---:|---|
| minor | 3 | a small fix that isn't a task from the board (owner 2026-12-22) |
| easy | 10 | a focused test, a small helper, a dead-code removal |
| medium | 25 | moving screen logic into Loom, a portable model with tests |
| hard | 50 | an engine or platform feature, a tricky migration, a measured Loom or GPUI speed-up |
| expert | 100 | architecture-level work: a backend, a renderer path, a new platform |

| Quality | Multiplier | Means |
|---|---:|---|
| excellent | ×1.5 | right the first time: builds, tests, follows AGENTS.md, deletes what it replaces |
| good | ×1.0 | merged after small fixes |
| fair | ×0.7 | needed several rounds |

The [perf arena](https://github.com/TelegramMessenger/Loom/blob/main/tools/arena/README.md) pays extra points for beating a speed record: round *n* of a bench pays 50 × 1.25^(n−1), up to 300, and ×1.5 for a gain of 15% or more. **GPUI memory pays up to ×3** ([Loom#630](https://github.com/TelegramMessenger/Loom/issues/630)): ×1.5 from a 15% cut, ×2 from 30%, ×3 from 50%.

Titles: Newcomer, Contributor (50), Regular (150), Core (300), Legend (600).

| # | Contributor | Points | Title | Merged PRs | Hard or expert | Arena |
|---:|---|---:|---|---:|---:|---:|
| 1 🥇 | [@kremnyi](https://github.com/kremnyi) | 2379 | Legend | 409 | 0 | 10 |
| 2 🥈 | [@idkemty](https://github.com/idkemty) | 2294 | Legend | 93 | 12 | – |
| 3 🥉 | [@Stognushenko12](https://github.com/Stognushenko12) | 1947 | Legend | 55 | 19 | – |
| 4 | [@TysikGG](https://github.com/TysikGG) | 1504 | Legend | 60 | 10 | 150 |
| 5 | [@null-nick](https://github.com/null-nick) | 1347 | Legend | 78 | 12 | 6 |
| 6 | [@DanyXC01](https://github.com/DanyXC01) | 752 | Legend | 26 | 4 | – |
| 7 | [@vanulkins](https://github.com/vanulkins) | 650 | Legend | 39 | 1 | – |
| 8 | [@c1osed1](https://github.com/c1osed1) | 524 | Core | 23 | 2 | – |
| 9 | [@letmehateu](https://github.com/letmehateu) | 446 | Core | 20 | 4 | – |
| 10 | [@vedma1337](https://github.com/vedma1337) | 268 | Regular | 22 | 0 | – |
| 11 | [@v0id-core](https://github.com/v0id-core) | 250 | Regular | 15 | 0 | – |
| 12 | [@oviron](https://github.com/oviron) | 247 | Regular | 14 | 2 | – |
| 13 | [@atvrd](https://github.com/atvrd) | 245 | Regular | 17 | 0 | – |
| 14 | [@fondton](https://github.com/fondton) | 220 | Regular | 13 | 0 | 50 |
| 15 | [@synt2x](https://github.com/synt2x) | 184 | Regular | 15 | 0 | 3 |
| 16 | [@vitalikgpt](https://github.com/vitalikgpt) | 177 | Regular | 8 | 1 | – |
| 17 | [@mrzavhorodnii](https://github.com/mrzavhorodnii) | 166 | Regular | 7 | 2 | – |
| 18 | [@ballisarium](https://github.com/ballisarium) | 155 | Regular | 6 | 1 | – |
| 19 | [@almostpriyansh](https://github.com/almostpriyansh) | 146 | Contributor | 6 | 0 | – |
| 20 | [@yakushevhk](https://github.com/yakushevhk) | 143 | Contributor | 19 | 0 | – |
| 21 | [@divefoojewi](https://github.com/divefoojewi) | 139 | Contributor | 9 | 0 | 55 |
| 22 | [@tazhate](https://github.com/tazhate) | 135 | Contributor | 44 | 0 | 3 |
| 23 | [@elaylama](https://github.com/elaylama) | 119 | Contributor | 7 | 1 | – |
| 24 | [@starsinc1708](https://github.com/starsinc1708) | 109 | Contributor | 34 | 0 | – |
| 25 | [@MAKSIM496](https://github.com/MAKSIM496) | 106 | Contributor | 33 | 0 | – |
| 26 | [@MrMeddox](https://github.com/MrMeddox) | 105 | Contributor | 6 | 0 | – |
| 27 | [@zweeltow](https://github.com/zweeltow) | 100 | Contributor | 3 | 1 | – |
| 28 | [@qobulovasror](https://github.com/qobulovasror) | 100 | Contributor | 3 | 1 | – |
| 29 | [@larrymandes](https://github.com/larrymandes) | 90 | Contributor | 7 | 0 | 20 |
| 30 | [@viteax](https://github.com/viteax) | 79 | Contributor | 6 | 0 | 10 |
| 31 | [@goufon](https://github.com/goufon) | 75 | Contributor | 1 | 1 | – |
| 32 | [@MakStashkevich](https://github.com/MakStashkevich) | 75 | Contributor | 4 | 0 | – |
| 33 | [@alemxaknazarov](https://github.com/alemxaknazarov) | 69 | Contributor | 5 | 0 | 25 |
| 34 | [@sozidatel](https://github.com/sozidatel) | 63 | Contributor | 7 | 0 | – |
| 35 | [@TheStalin1](https://github.com/TheStalin1) | 57 | Contributor | 19 | 0 | – |
| 36 | [@alexanderpavlov01-cyber](https://github.com/alexanderpavlov01-cyber) | 50 | Contributor | 10 | 0 | 13 |
| 37 | [@polikhronidi](https://github.com/polikhronidi) | 44 | Newcomer | 7 | 0 | 9 |
| 38 | [@Zhelobov](https://github.com/Zhelobov) | 38 | Newcomer | 7 | 0 | 3 |
| 39 | [@ludislav](https://github.com/ludislav) | 34 | Newcomer | 4 | 0 | – |
| 40 | [@citr00n](https://github.com/citr00n) | 33 | Newcomer | 4 | 0 | – |
| 41 | [@saidraxmonovumarbek](https://github.com/saidraxmonovumarbek) | 31 | Newcomer | 3 | 0 | – |
| 42 | [@MYRSGRAL](https://github.com/MYRSGRAL) | 30 | Newcomer | 10 | 0 | – |
| 43 | [@EgoroffSoft](https://github.com/EgoroffSoft) | 30 | Newcomer | 9 | 0 | 3 |
| 44 | [@kesha1225](https://github.com/kesha1225) | 29 | Newcomer | 5 | 0 | – |
| 45 | [@chentyke](https://github.com/chentyke) | 25 | Newcomer | 1 | 0 | – |
| 46 | [@Radomir-Aksenenko](https://github.com/Radomir-Aksenenko) | 25 | Newcomer | 1 | 0 | – |
| 47 | [@zetgame123](https://github.com/zetgame123) | 24 | Newcomer | 8 | 0 | – |
| 48 | [@Stolasbaby](https://github.com/Stolasbaby) | 22 | Newcomer | 4 | 0 | 3 |
| 49 | [@morodima465-droid](https://github.com/morodima465-droid) | 22 | Newcomer | 5 | 0 | – |
| 50 | [@null00x](https://github.com/null00x) | 21 | Newcomer | 7 | 0 | – |
| 51 | [@Alkury](https://github.com/Alkury) | 21 | Newcomer | 7 | 0 | – |
| 52 | [@MrJackcall](https://github.com/MrJackcall) | 21 | Newcomer | 7 | 0 | – |
| 53 | [@ixorium1337](https://github.com/ixorium1337) | 19 | Newcomer | 4 | 0 | – |
| 54 | [@Devilumen](https://github.com/Devilumen) | 15 | Newcomer | 5 | 0 | – |
| 55 | [@Vantorrr](https://github.com/Vantorrr) | 15 | Newcomer | 5 | 0 | – |
| 56 | [@apolovenckov](https://github.com/apolovenckov) | 15 | Newcomer | 5 | 0 | – |
| 57 | [@niikmynick](https://github.com/niikmynick) | 15 | Newcomer | 5 | 0 | – |
| 58 | [@Scvairy](https://github.com/Scvairy) | 13 | Newcomer | 2 | 0 | – |
| 59 | [@Zero-Fetique](https://github.com/Zero-Fetique) | 13 | Newcomer | 2 | 0 | – |
| 60 | [@xOrb1t](https://github.com/xOrb1t) | 12 | Newcomer | 4 | 0 | – |
| 61 | [@Reitar0](https://github.com/Reitar0) | 12 | Newcomer | 4 | 0 | – |
| 62 | [@akamevsworld](https://github.com/akamevsworld) | 12 | Newcomer | 4 | 0 | – |
| 63 | [@Anton4ikk](https://github.com/Anton4ikk) | 10 | Newcomer | 1 | 0 | – |
| 64 | [@bw496915-cmyk](https://github.com/bw496915-cmyk) | 10 | Newcomer | 1 | 0 | – |
| 65 | [@st3ffix](https://github.com/st3ffix) | 10 | Newcomer | 1 | 0 | – |
| 66 | [@offkoenig](https://github.com/offkoenig) | 10 | Newcomer | 1 | 0 | – |
| 67 | [@Jiniys05](https://github.com/Jiniys05) | 10 | Newcomer | 1 | 0 | – |
| 68 | [@waitmyhomie](https://github.com/waitmyhomie) | 10 | Newcomer | 1 | 0 | – |
| 69 | [@robotandrey](https://github.com/robotandrey) | 10 | Newcomer | 1 | 0 | – |
| 70 | [@Hqzdev](https://github.com/Hqzdev) | 9 | Newcomer | 3 | 0 | – |
| 71 | [@AlexandrBaranov7](https://github.com/AlexandrBaranov7) | 9 | Newcomer | 3 | 0 | – |
| 72 | [@gar28502-cyber](https://github.com/gar28502-cyber) | 9 | Newcomer | 3 | 0 | – |
| 73 | [@githuber632](https://github.com/githuber632) | 9 | Newcomer | 3 | 0 | – |
| 74 | [@sashcheka](https://github.com/sashcheka) | 9 | Newcomer | 2 | 0 | 3 |
| 75 | [@thmoscow-byte](https://github.com/thmoscow-byte) | 9 | Newcomer | 3 | 0 | – |
| 76 | [@c4tn0ir](https://github.com/c4tn0ir) | 9 | Newcomer | 3 | 0 | – |
| 77 | [@gistrec](https://github.com/gistrec) | 6 | Newcomer | 2 | 0 | – |
| 78 | [@Shk337](https://github.com/Shk337) | 6 | Newcomer | 2 | 0 | – |
| 79 | [@aaaa24](https://github.com/aaaa24) | 6 | Newcomer | 2 | 0 | – |
| 80 | [@Volodymyr4K](https://github.com/Volodymyr4K) | 6 | Newcomer | 2 | 0 | – |
| 81 | [@LDY55](https://github.com/LDY55) | 6 | Newcomer | 2 | 0 | – |
| 82 | [@Raimbek-pro](https://github.com/Raimbek-pro) | 6 | Newcomer | 2 | 0 | – |
| 83 | [@Zeosp](https://github.com/Zeosp) | 6 | Newcomer | 2 | 0 | – |
| 84 | [@shttrkk](https://github.com/shttrkk) | 6 | Newcomer | 2 | 0 | – |
| 85 | [@Shilmoon](https://github.com/Shilmoon) | 3 | Newcomer | 1 | 0 | – |
| 86 | [@sozdatel3](https://github.com/sozdatel3) | 3 | Newcomer | 1 | 0 | – |
| 87 | [@sequoiatreeseed](https://github.com/sequoiatreeseed) | 3 | Newcomer | 1 | 0 | – |
| 88 | [@maximivanow2000-tech](https://github.com/maximivanow2000-tech) | 3 | Newcomer | 1 | 0 | – |
| 89 | [@EF-Code](https://github.com/EF-Code) | 3 | Newcomer | 1 | 0 | – |
| 90 | [@jabrailkhalil](https://github.com/jabrailkhalil) | 3 | Newcomer | 1 | 0 | – |
| 91 | [@Sspozi](https://github.com/Sspozi) | 3 | Newcomer | 1 | 0 | – |
| 92 | [@sergey-hack](https://github.com/sergey-hack) | 3 | Newcomer | 1 | 0 | – |
| 93 | [@daniil161ru](https://github.com/daniil161ru) | 3 | Newcomer | 1 | 0 | – |
