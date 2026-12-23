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
| 1 🥇 | [@idkemty](https://github.com/idkemty) | 5300 | Legend | 268 | 14 | 83 |
| 2 🥈 | [@kremnyi](https://github.com/kremnyi) | 2966 | Legend | 450 | 1 | 58 |
| 3 🥉 | [@DanielLetto2020](https://github.com/DanielLetto2020) | 2359 | Legend | 31 | 15 | 1403 |
| 4 | [@Stognushenko12](https://github.com/Stognushenko12) | 2097 | Legend | 58 | 21 | – |
| 5 | [@null-nick](https://github.com/null-nick) | 1540 | Legend | 89 | 12 | 6 |
| 6 | [@TysikGG](https://github.com/TysikGG) | 1504 | Legend | 60 | 10 | 150 |
| 7 | [@akamevsworld](https://github.com/akamevsworld) | 1376 | Legend | 33 | 4 | 746 |
| 8 | [@PeterTokmakov](https://github.com/PeterTokmakov) | 1220 | Legend | 21 | 6 | 693 |
| 9 | [@DanyXC01](https://github.com/DanyXC01) | 752 | Legend | 26 | 4 | – |
| 10 | [@yakushevhk](https://github.com/yakushevhk) | 665 | Legend | 51 | 1 | 177 |
| 11 | [@vanulkins](https://github.com/vanulkins) | 650 | Legend | 39 | 1 | – |
| 12 | [@c1osed1](https://github.com/c1osed1) | 524 | Core | 23 | 2 | – |
| 13 | [@vedma1337](https://github.com/vedma1337) | 468 | Core | 27 | 1 | 50 |
| 14 | [@Asofwar](https://github.com/Asofwar) | 449 | Core | 13 | 0 | 168 |
| 15 | [@Zhelobov](https://github.com/Zhelobov) | 447 | Core | 19 | 6 | 6 |
| 16 | [@letmehateu](https://github.com/letmehateu) | 446 | Core | 20 | 4 | – |
| 17 | [@TheStalin1](https://github.com/TheStalin1) | 399 | Core | 55 | 1 | 36 |
| 18 | [@set-night](https://github.com/set-night) | 399 | Core | 21 | 0 | 60 |
| 19 | [@zetgame123](https://github.com/zetgame123) | 372 | Core | 22 | 2 | 134 |
| 20 | [@Alkury](https://github.com/Alkury) | 361 | Core | 20 | 2 | 12 |
| 21 | [@Devilumen](https://github.com/Devilumen) | 357 | Core | 13 | 3 | 23 |
| 22 | [@oviron](https://github.com/oviron) | 321 | Core | 22 | 3 | 3 |
| 23 | [@atvrd](https://github.com/atvrd) | 293 | Regular | 24 | 0 | 27 |
| 24 | [@v0id-core](https://github.com/v0id-core) | 280 | Regular | 17 | 0 | 10 |
| 25 | [@MAKSIM496](https://github.com/MAKSIM496) | 221 | Regular | 42 | 0 | – |
| 26 | [@fondton](https://github.com/fondton) | 220 | Regular | 13 | 0 | 50 |
| 27 | [@MYRSGRAL](https://github.com/MYRSGRAL) | 206 | Regular | 33 | 1 | 9 |
| 28 | [@synt2x](https://github.com/synt2x) | 200 | Regular | 18 | 0 | 3 |
| 29 | [@Radomir-Aksenenko](https://github.com/Radomir-Aksenenko) | 192 | Regular | 6 | 2 | 58 |
| 30 | [@Jiniys05](https://github.com/Jiniys05) | 180 | Regular | 9 | 0 | – |
| 31 | [@tazhate](https://github.com/tazhate) | 180 | Regular | 56 | 0 | 12 |
| 32 | [@vitalikgpt](https://github.com/vitalikgpt) | 177 | Regular | 8 | 1 | – |
| 33 | [@abubakrmmarufov-tech](https://github.com/abubakrmmarufov-tech) | 175 | Regular | 10 | 1 | 3 |
| 34 | [@mrzavhorodnii](https://github.com/mrzavhorodnii) | 166 | Regular | 7 | 2 | – |
| 35 | [@Zeosp](https://github.com/Zeosp) | 165 | Regular | 7 | 2 | 50 |
| 36 | [@divefoojewi](https://github.com/divefoojewi) | 164 | Regular | 10 | 0 | 55 |
| 37 | [@farmneft](https://github.com/farmneft) | 159 | Regular | 2 | 1 | 106 |
| 38 | [@ballisarium](https://github.com/ballisarium) | 158 | Regular | 7 | 1 | – |
| 39 | [@lincoln-study](https://github.com/lincoln-study) | 153 | Regular | 3 | 2 | 50 |
| 40 | [@Reitar0](https://github.com/Reitar0) | 147 | Contributor | 8 | 1 | – |
| 41 | [@almostpriyansh](https://github.com/almostpriyansh) | 146 | Contributor | 6 | 0 | – |
| 42 | [@Vantorrr](https://github.com/Vantorrr) | 139 | Contributor | 15 | 1 | – |
| 43 | [@waitmyhomie](https://github.com/waitmyhomie) | 138 | Contributor | 5 | 0 | 28 |
| 44 | [@starsinc1708](https://github.com/starsinc1708) | 136 | Contributor | 43 | 0 | – |
| 45 | [@MrJackcall](https://github.com/MrJackcall) | 133 | Contributor | 20 | 0 | 15 |
| 46 | [@4RH1T3CT0R7](https://github.com/4RH1T3CT0R7) | 129 | Contributor | 4 | 0 | 29 |
| 47 | [@elaylama](https://github.com/elaylama) | 128 | Contributor | 9 | 1 | 3 |
| 48 | [@alemxaknazarov](https://github.com/alemxaknazarov) | 128 | Contributor | 8 | 0 | 31 |
| 49 | [@Stolasbaby](https://github.com/Stolasbaby) | 127 | Contributor | 9 | 1 | 3 |
| 50 | [@viteax](https://github.com/viteax) | 124 | Contributor | 9 | 0 | 10 |
| 51 | [@MrMeddox](https://github.com/MrMeddox) | 118 | Contributor | 8 | 0 | – |
| 52 | [@sozidatel](https://github.com/sozidatel) | 113 | Contributor | 8 | 0 | 25 |
| 53 | [@larrymandes](https://github.com/larrymandes) | 105 | Contributor | 12 | 0 | 20 |
| 54 | [@ixorium1337](https://github.com/ixorium1337) | 104 | Contributor | 6 | 1 | – |
| 55 | [@zweeltow](https://github.com/zweeltow) | 100 | Contributor | 3 | 1 | – |
| 56 | [@qobulovasror](https://github.com/qobulovasror) | 100 | Contributor | 3 | 1 | – |
| 57 | [@MakStashkevich](https://github.com/MakStashkevich) | 100 | Contributor | 5 | 0 | – |
| 58 | [@Jamshid0601](https://github.com/Jamshid0601) | 100 | Contributor | 2 | 1 | – |
| 59 | [@ludislav](https://github.com/ludislav) | 88 | Contributor | 7 | 0 | 23 |
| 60 | [@gar28502-cyber](https://github.com/gar28502-cyber) | 84 | Contributor | 6 | 0 | – |
| 61 | [@thmoscow-byte](https://github.com/thmoscow-byte) | 84 | Contributor | 4 | 1 | – |
| 62 | [@kirrpletnev-svg](https://github.com/kirrpletnev-svg) | 84 | Contributor | 6 | 0 | 22 |
| 63 | [@goufon](https://github.com/goufon) | 81 | Contributor | 2 | 1 | 3 |
| 64 | [@alexanderpavlov01-cyber](https://github.com/alexanderpavlov01-cyber) | 76 | Contributor | 12 | 0 | 26 |
| 65 | [@markovvii](https://github.com/markovvii) | 75 | Contributor | 5 | 0 | 31 |
| 66 | [@citr00n](https://github.com/citr00n) | 65 | Contributor | 8 | 0 | 13 |
| 67 | [@savvax](https://github.com/savvax) | 64 | Contributor | 4 | 0 | 45 |
| 68 | [@Hqzdev](https://github.com/Hqzdev) | 59 | Contributor | 4 | 1 | – |
| 69 | [@lickovan2](https://github.com/lickovan2) | 50 | Contributor | 1 | 1 | – |
| 70 | [@tmlxrd](https://github.com/tmlxrd) | 50 | Contributor | 1 | 0 | 25 |
| 71 | [@polikhronidi](https://github.com/polikhronidi) | 44 | Newcomer | 7 | 0 | 9 |
| 72 | [@shttrkk](https://github.com/shttrkk) | 44 | Newcomer | 5 | 0 | – |
| 73 | [@maximivanow2000-tech](https://github.com/maximivanow2000-tech) | 40 | Newcomer | 3 | 0 | 9 |
| 74 | [@LDY55](https://github.com/LDY55) | 40 | Newcomer | 5 | 0 | 3 |
| 75 | [@EgoroffSoft](https://github.com/EgoroffSoft) | 39 | Newcomer | 11 | 0 | 6 |
| 76 | [@offkoenig](https://github.com/offkoenig) | 35 | Newcomer | 2 | 0 | – |
| 77 | [@scarexx](https://github.com/scarexx) | 35 | Newcomer | 1 | 0 | 10 |
| 78 | [@saidraxmonovumarbek](https://github.com/saidraxmonovumarbek) | 31 | Newcomer | 3 | 0 | – |
| 79 | [@kesha1225](https://github.com/kesha1225) | 29 | Newcomer | 5 | 0 | – |
| 80 | [@c4tn0ir](https://github.com/c4tn0ir) | 29 | Newcomer | 5 | 0 | – |
| 81 | [@H6Whub](https://github.com/H6Whub) | 29 | Newcomer | 2 | 0 | 9 |
| 82 | [@Shilmoon](https://github.com/Shilmoon) | 28 | Newcomer | 2 | 0 | – |
| 83 | [@morodima465-droid](https://github.com/morodima465-droid) | 28 | Newcomer | 7 | 0 | – |
| 84 | [@chentyke](https://github.com/chentyke) | 25 | Newcomer | 1 | 0 | – |
| 85 | [@robotandrey](https://github.com/robotandrey) | 23 | Newcomer | 3 | 0 | – |
| 86 | [@null00x](https://github.com/null00x) | 21 | Newcomer | 7 | 0 | – |
| 87 | [@githuber632](https://github.com/githuber632) | 21 | Newcomer | 7 | 0 | – |
| 88 | [@veniamin-tsaryuk-kowalt](https://github.com/veniamin-tsaryuk-kowalt) | 21 | Newcomer | 6 | 0 | 3 |
| 89 | [@apolovenckov](https://github.com/apolovenckov) | 21 | Newcomer | 7 | 0 | – |
| 90 | [@BayDACK777](https://github.com/BayDACK777) | 20 | Newcomer | 2 | 0 | – |
| 91 | [@jabrailkhalil](https://github.com/jabrailkhalil) | 19 | Newcomer | 4 | 0 | – |
| 92 | [@sashcheka](https://github.com/sashcheka) | 18 | Newcomer | 5 | 0 | 3 |
| 93 | [@Scvairy](https://github.com/Scvairy) | 16 | Newcomer | 3 | 0 | – |
| 94 | [@niikmynick](https://github.com/niikmynick) | 15 | Newcomer | 5 | 0 | – |
| 95 | [@fizicore](https://github.com/fizicore) | 15 | Newcomer | 2 | 0 | 9 |
| 96 | [@Raimbek-pro](https://github.com/Raimbek-pro) | 13 | Newcomer | 3 | 0 | – |
| 97 | [@Zero-Fetique](https://github.com/Zero-Fetique) | 13 | Newcomer | 2 | 0 | – |
| 98 | [@NoCodeBugsFree](https://github.com/NoCodeBugsFree) | 13 | Newcomer | 2 | 0 | – |
| 99 | [@xOrb1t](https://github.com/xOrb1t) | 12 | Newcomer | 4 | 0 | – |
| 100 | [@Jevga22](https://github.com/Jevga22) | 12 | Newcomer | 2 | 0 | 6 |
| 101 | [@roxyash](https://github.com/roxyash) | 12 | Newcomer | 2 | 0 | 6 |
| 102 | [@Anton4ikk](https://github.com/Anton4ikk) | 10 | Newcomer | 1 | 0 | – |
| 103 | [@bw496915-cmyk](https://github.com/bw496915-cmyk) | 10 | Newcomer | 1 | 0 | – |
| 104 | [@st3ffix](https://github.com/st3ffix) | 10 | Newcomer | 1 | 0 | – |
| 105 | [@toolittlecakes](https://github.com/toolittlecakes) | 10 | Newcomer | 1 | 0 | – |
| 106 | [@Nel1r](https://github.com/Nel1r) | 10 | Newcomer | 1 | 0 | – |
| 107 | [@pliseroid-glitch](https://github.com/pliseroid-glitch) | 10 | Newcomer | 1 | 0 | – |
| 108 | [@AlexandrBaranov7](https://github.com/AlexandrBaranov7) | 9 | Newcomer | 3 | 0 | – |
| 109 | [@gistrec](https://github.com/gistrec) | 9 | Newcomer | 3 | 0 | – |
| 110 | [@Shk337](https://github.com/Shk337) | 6 | Newcomer | 2 | 0 | – |
| 111 | [@aaaa24](https://github.com/aaaa24) | 6 | Newcomer | 2 | 0 | – |
| 112 | [@Volodymyr4K](https://github.com/Volodymyr4K) | 6 | Newcomer | 2 | 0 | – |
| 113 | [@Sspozi](https://github.com/Sspozi) | 6 | Newcomer | 2 | 0 | – |
| 114 | [@ZHURIk29](https://github.com/ZHURIk29) | 6 | Newcomer | 2 | 0 | – |
| 115 | [@expl9dE](https://github.com/expl9dE) | 6 | Newcomer | 1 | 0 | 3 |
| 116 | [@sozdatel3](https://github.com/sozdatel3) | 3 | Newcomer | 1 | 0 | – |
| 117 | [@sequoiatreeseed](https://github.com/sequoiatreeseed) | 3 | Newcomer | 1 | 0 | – |
| 118 | [@EF-Code](https://github.com/EF-Code) | 3 | Newcomer | 1 | 0 | – |
| 119 | [@sergey-hack](https://github.com/sergey-hack) | 3 | Newcomer | 1 | 0 | – |
| 120 | [@daniil161ru](https://github.com/daniil161ru) | 3 | Newcomer | 1 | 0 | – |
| 121 | [@pepelaz1](https://github.com/pepelaz1) | 3 | Newcomer | 1 | 0 | – |
| 122 | [@speech115](https://github.com/speech115) | 3 | Newcomer | 1 | 0 | – |
