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
| 1 🥇 | [@akamevsworld](https://github.com/akamevsworld) | 8363 | Legend | 183 | 40 | 3450 |
| 2 🥈 | [@idkemty](https://github.com/idkemty) | 7118 | Legend | 332 | 21 | 289 |
| 3 🥉 | [@kremnyi](https://github.com/kremnyi) | 6075 | Legend | 547 | 28 | 61 |
| 4 | [@PeterTokmakov](https://github.com/PeterTokmakov) | 3892 | Legend | 87 | 34 | 1285 |
| 5 | [@DanielLetto2020](https://github.com/DanielLetto2020) | 3369 | Legend | 41 | 19 | 2130 |
| 6 | [@Stognushenko12](https://github.com/Stognushenko12) | 2122 | Legend | 59 | 21 | – |
| 7 | [@MYRSGRAL](https://github.com/MYRSGRAL) | 1818 | Legend | 66 | 14 | 452 |
| 8 | [@null-nick](https://github.com/null-nick) | 1543 | Legend | 90 | 12 | 6 |
| 9 | [@vedma1337](https://github.com/vedma1337) | 1522 | Legend | 43 | 7 | 621 |
| 10 | [@TysikGG](https://github.com/TysikGG) | 1504 | Legend | 60 | 10 | 150 |
| 11 | [@Zhelobov](https://github.com/Zhelobov) | 1153 | Legend | 32 | 16 | 9 |
| 12 | [@set-night](https://github.com/set-night) | 1146 | Legend | 34 | 5 | 334 |
| 13 | [@yakushevhk](https://github.com/yakushevhk) | 879 | Legend | 58 | 2 | 243 |
| 14 | [@Alkury](https://github.com/Alkury) | 840 | Legend | 35 | 3 | 108 |
| 15 | [@DanyXC01](https://github.com/DanyXC01) | 752 | Legend | 26 | 4 | – |
| 16 | [@Devilumen](https://github.com/Devilumen) | 737 | Legend | 17 | 7 | 3 |
| 17 | [@scarexx](https://github.com/scarexx) | 671 | Legend | 14 | 7 | 136 |
| 18 | [@Asofwar](https://github.com/Asofwar) | 664 | Legend | 20 | 1 | 227 |
| 19 | [@vanulkins](https://github.com/vanulkins) | 650 | Legend | 39 | 1 | – |
| 20 | [@Radomir-Aksenenko](https://github.com/Radomir-Aksenenko) | 641 | Legend | 12 | 4 | 314 |
| 21 | [@lincoln-study](https://github.com/lincoln-study) | 639 | Legend | 14 | 7 | 50 |
| 22 | [@farmneft](https://github.com/farmneft) | 577 | Core | 7 | 4 | 346 |
| 23 | [@alemxaknazarov](https://github.com/alemxaknazarov) | 559 | Core | 14 | 4 | 199 |
| 24 | [@c1osed1](https://github.com/c1osed1) | 524 | Core | 23 | 2 | – |
| 25 | [@letmehateu](https://github.com/letmehateu) | 446 | Core | 20 | 4 | – |
| 26 | [@Jiniys05](https://github.com/Jiniys05) | 441 | Core | 14 | 1 | – |
| 27 | [@zetgame123](https://github.com/zetgame123) | 428 | Core | 24 | 2 | 140 |
| 28 | [@TheStalin1](https://github.com/TheStalin1) | 399 | Core | 55 | 1 | 36 |
| 29 | [@null00x](https://github.com/null00x) | 399 | Core | 8 | 0 | 353 |
| 30 | [@markovvii](https://github.com/markovvii) | 396 | Core | 16 | 1 | 118 |
| 31 | [@oviron](https://github.com/oviron) | 355 | Core | 24 | 3 | 9 |
| 32 | [@atvrd](https://github.com/atvrd) | 352 | Core | 26 | 1 | 33 |
| 33 | [@ludislav](https://github.com/ludislav) | 326 | Core | 18 | 0 | 30 |
| 34 | [@v0id-core](https://github.com/v0id-core) | 303 | Core | 19 | 0 | 13 |
| 35 | [@4RH1T3CT0R7](https://github.com/4RH1T3CT0R7) | 296 | Regular | 8 | 1 | 71 |
| 36 | [@Stolasbaby](https://github.com/Stolasbaby) | 277 | Regular | 10 | 2 | 3 |
| 37 | [@Jamshid0601](https://github.com/Jamshid0601) | 276 | Regular | 5 | 2 | – |
| 38 | [@MAKSIM496](https://github.com/MAKSIM496) | 271 | Regular | 43 | 1 | – |
| 39 | [@Sspozi](https://github.com/Sspozi) | 256 | Regular | 11 | 1 | – |
| 40 | [@ixorium1337](https://github.com/ixorium1337) | 254 | Regular | 7 | 2 | – |
| 41 | [@savvax](https://github.com/savvax) | 250 | Regular | 10 | 1 | 93 |
| 42 | [@synt2x](https://github.com/synt2x) | 225 | Regular | 19 | 0 | 3 |
| 43 | [@fondton](https://github.com/fondton) | 220 | Regular | 13 | 0 | 50 |
| 44 | [@waitmyhomie](https://github.com/waitmyhomie) | 216 | Regular | 7 | 1 | 31 |
| 45 | [@tazhate](https://github.com/tazhate) | 205 | Regular | 57 | 0 | 12 |
| 46 | [@viteax](https://github.com/viteax) | 199 | Regular | 10 | 1 | 10 |
| 47 | [@ballisarium](https://github.com/ballisarium) | 198 | Regular | 9 | 1 | – |
| 48 | [@LDY55](https://github.com/LDY55) | 193 | Regular | 13 | 0 | 81 |
| 49 | [@Jevga22](https://github.com/Jevga22) | 181 | Regular | 10 | 2 | 57 |
| 50 | [@thmoscow-byte](https://github.com/thmoscow-byte) | 178 | Regular | 8 | 1 | 9 |
| 51 | [@vitalikgpt](https://github.com/vitalikgpt) | 177 | Regular | 8 | 1 | – |
| 52 | [@abubakrmmarufov-tech](https://github.com/abubakrmmarufov-tech) | 175 | Regular | 10 | 1 | 3 |
| 53 | [@Zeosp](https://github.com/Zeosp) | 168 | Regular | 8 | 2 | 50 |
| 54 | [@mrzavhorodnii](https://github.com/mrzavhorodnii) | 166 | Regular | 7 | 2 | – |
| 55 | [@divefoojewi](https://github.com/divefoojewi) | 164 | Regular | 10 | 0 | 55 |
| 56 | [@larrymandes](https://github.com/larrymandes) | 161 | Regular | 15 | 0 | 23 |
| 57 | [@Reitar0](https://github.com/Reitar0) | 150 | Regular | 9 | 1 | – |
| 58 | [@MrJackcall](https://github.com/MrJackcall) | 149 | Contributor | 22 | 0 | 18 |
| 59 | [@almostpriyansh](https://github.com/almostpriyansh) | 146 | Contributor | 6 | 0 | – |
| 60 | [@starsinc1708](https://github.com/starsinc1708) | 146 | Contributor | 44 | 0 | – |
| 61 | [@Vantorrr](https://github.com/Vantorrr) | 139 | Contributor | 15 | 1 | – |
| 62 | [@weeik28](https://github.com/weeik28) | 137 | Contributor | 5 | 0 | 34 |
| 63 | [@elaylama](https://github.com/elaylama) | 128 | Contributor | 9 | 1 | 3 |
| 64 | [@BayDACK777](https://github.com/BayDACK777) | 126 | Contributor | 5 | 2 | 3 |
| 65 | [@sashcheka](https://github.com/sashcheka) | 119 | Contributor | 11 | 0 | 3 |
| 66 | [@MrMeddox](https://github.com/MrMeddox) | 118 | Contributor | 8 | 0 | – |
| 67 | [@ZHURIk29](https://github.com/ZHURIk29) | 115 | Contributor | 6 | 0 | 31 |
| 68 | [@sozidatel](https://github.com/sozidatel) | 113 | Contributor | 8 | 0 | 25 |
| 69 | [@aghasigrigorian](https://github.com/aghasigrigorian) | 112 | Contributor | 7 | 0 | 6 |
| 70 | [@fizicore](https://github.com/fizicore) | 110 | Contributor | 4 | 1 | 51 |
| 71 | [@zweeltow](https://github.com/zweeltow) | 100 | Contributor | 3 | 1 | – |
| 72 | [@qobulovasror](https://github.com/qobulovasror) | 100 | Contributor | 3 | 1 | – |
| 73 | [@MakStashkevich](https://github.com/MakStashkevich) | 100 | Contributor | 5 | 0 | – |
| 74 | [@kirrpletnev-svg](https://github.com/kirrpletnev-svg) | 100 | Contributor | 8 | 0 | 25 |
| 75 | [@gar28502-cyber](https://github.com/gar28502-cyber) | 84 | Contributor | 6 | 0 | – |
| 76 | [@goufon](https://github.com/goufon) | 81 | Contributor | 2 | 1 | 3 |
| 77 | [@shttrkk](https://github.com/shttrkk) | 81 | Contributor | 8 | 0 | 21 |
| 78 | [@alexanderpavlov01-cyber](https://github.com/alexanderpavlov01-cyber) | 76 | Contributor | 12 | 0 | 26 |
| 79 | [@lickovan2](https://github.com/lickovan2) | 75 | Contributor | 2 | 1 | – |
| 80 | [@Nel1r](https://github.com/Nel1r) | 70 | Contributor | 4 | 0 | – |
| 81 | [@citr00n](https://github.com/citr00n) | 65 | Contributor | 8 | 0 | 13 |
| 82 | [@escloseeysss](https://github.com/escloseeysss) | 64 | Contributor | 6 | 0 | 24 |
| 83 | [@NoCodeBugsFree](https://github.com/NoCodeBugsFree) | 63 | Contributor | 3 | 1 | – |
| 84 | [@Hqzdev](https://github.com/Hqzdev) | 59 | Contributor | 4 | 1 | – |
| 85 | [@saidraxmonovumarbek](https://github.com/saidraxmonovumarbek) | 56 | Contributor | 4 | 0 | – |
| 86 | [@adirov](https://github.com/adirov) | 53 | Contributor | 1 | 1 | 3 |
| 87 | [@nikinamitech-cloud](https://github.com/nikinamitech-cloud) | 53 | Contributor | 1 | 1 | 3 |
| 88 | [@tmlxrd](https://github.com/tmlxrd) | 50 | Contributor | 1 | 0 | 25 |
| 89 | [@vexi1es](https://github.com/vexi1es) | 50 | Contributor | 2 | 0 | – |
| 90 | [@polikhronidi](https://github.com/polikhronidi) | 44 | Newcomer | 7 | 0 | 9 |
| 91 | [@apolovenckov](https://github.com/apolovenckov) | 44 | Newcomer | 10 | 0 | – |
| 92 | [@Breakdownx](https://github.com/Breakdownx) | 41 | Newcomer | 3 | 0 | 3 |
| 93 | [@maximivanow2000-tech](https://github.com/maximivanow2000-tech) | 40 | Newcomer | 3 | 0 | 9 |
| 94 | [@roxyash](https://github.com/roxyash) | 40 | Newcomer | 4 | 0 | 6 |
| 95 | [@EgoroffSoft](https://github.com/EgoroffSoft) | 39 | Newcomer | 11 | 0 | 6 |
| 96 | [@offkoenig](https://github.com/offkoenig) | 35 | Newcomer | 2 | 0 | – |
| 97 | [@ded-achtung](https://github.com/ded-achtung) | 35 | Newcomer | 2 | 0 | – |
| 98 | [@H6Whub](https://github.com/H6Whub) | 35 | Newcomer | 3 | 0 | 12 |
| 99 | [@hycosi](https://github.com/hycosi) | 35 | Newcomer | 2 | 0 | – |
| 100 | [@govbss-spec](https://github.com/govbss-spec) | 34 | Newcomer | 2 | 0 | 6 |
| 101 | [@Anton-Pankratov](https://github.com/Anton-Pankratov) | 34 | Newcomer | 2 | 0 | 6 |
| 102 | [@githuber632](https://github.com/githuber632) | 31 | Newcomer | 8 | 0 | – |
| 103 | [@maximlafe](https://github.com/maximlafe) | 31 | Newcomer | 2 | 0 | 3 |
| 104 | [@andrewpozdnakov7-jpg](https://github.com/andrewpozdnakov7-jpg) | 31 | Newcomer | 2 | 0 | 3 |
| 105 | [@kesha1225](https://github.com/kesha1225) | 29 | Newcomer | 5 | 0 | – |
| 106 | [@c4tn0ir](https://github.com/c4tn0ir) | 29 | Newcomer | 5 | 0 | – |
| 107 | [@Shilmoon](https://github.com/Shilmoon) | 28 | Newcomer | 2 | 0 | – |
| 108 | [@morodima465-droid](https://github.com/morodima465-droid) | 28 | Newcomer | 7 | 0 | – |
| 109 | [@le-sanzhar](https://github.com/le-sanzhar) | 28 | Newcomer | 1 | 0 | 3 |
| 110 | [@0443n](https://github.com/0443n) | 26 | Newcomer | 4 | 0 | – |
| 111 | [@chentyke](https://github.com/chentyke) | 25 | Newcomer | 1 | 0 | – |
| 112 | [@egoritak](https://github.com/egoritak) | 25 | Newcomer | 1 | 0 | – |
| 113 | [@robotandrey](https://github.com/robotandrey) | 23 | Newcomer | 3 | 0 | – |
| 114 | [@veniamin-tsaryuk-kowalt](https://github.com/veniamin-tsaryuk-kowalt) | 21 | Newcomer | 6 | 0 | 3 |
| 115 | [@Sdravstvuite](https://github.com/Sdravstvuite) | 21 | Newcomer | 1 | 0 | 18 |
| 116 | [@pliseroid-glitch](https://github.com/pliseroid-glitch) | 20 | Newcomer | 2 | 0 | – |
| 117 | [@jabrailkhalil](https://github.com/jabrailkhalil) | 19 | Newcomer | 4 | 0 | – |
| 118 | [@Scvairy](https://github.com/Scvairy) | 16 | Newcomer | 3 | 0 | – |
| 119 | [@kellodori1](https://github.com/kellodori1) | 16 | Newcomer | 2 | 0 | 3 |
| 120 | [@aaaa24](https://github.com/aaaa24) | 16 | Newcomer | 3 | 0 | – |
| 121 | [@niikmynick](https://github.com/niikmynick) | 15 | Newcomer | 5 | 0 | – |
| 122 | [@Raimbek-pro](https://github.com/Raimbek-pro) | 13 | Newcomer | 3 | 0 | – |
| 123 | [@Zero-Fetique](https://github.com/Zero-Fetique) | 13 | Newcomer | 2 | 0 | – |
| 124 | [@cardanobuybot](https://github.com/cardanobuybot) | 13 | Newcomer | 1 | 0 | 3 |
| 125 | [@xOrb1t](https://github.com/xOrb1t) | 12 | Newcomer | 4 | 0 | – |
| 126 | [@Anton4ikk](https://github.com/Anton4ikk) | 10 | Newcomer | 1 | 0 | – |
| 127 | [@bw496915-cmyk](https://github.com/bw496915-cmyk) | 10 | Newcomer | 1 | 0 | – |
| 128 | [@st3ffix](https://github.com/st3ffix) | 10 | Newcomer | 1 | 0 | – |
| 129 | [@toolittlecakes](https://github.com/toolittlecakes) | 10 | Newcomer | 1 | 0 | – |
| 130 | [@Aerennel](https://github.com/Aerennel) | 10 | Newcomer | 1 | 0 | – |
| 131 | [@Chr0mat1x](https://github.com/Chr0mat1x) | 10 | Newcomer | 1 | 0 | – |
| 132 | [@AlexandrBaranov7](https://github.com/AlexandrBaranov7) | 9 | Newcomer | 3 | 0 | – |
| 133 | [@gistrec](https://github.com/gistrec) | 9 | Newcomer | 3 | 0 | – |
| 134 | [@Shk337](https://github.com/Shk337) | 6 | Newcomer | 2 | 0 | – |
| 135 | [@Volodymyr4K](https://github.com/Volodymyr4K) | 6 | Newcomer | 2 | 0 | – |
| 136 | [@expl9dE](https://github.com/expl9dE) | 6 | Newcomer | 1 | 0 | 3 |
| 137 | [@Andyov0](https://github.com/Andyov0) | 6 | Newcomer | 1 | 0 | 3 |
| 138 | [@sozdatel3](https://github.com/sozdatel3) | 3 | Newcomer | 1 | 0 | – |
| 139 | [@sequoiatreeseed](https://github.com/sequoiatreeseed) | 3 | Newcomer | 1 | 0 | – |
| 140 | [@EF-Code](https://github.com/EF-Code) | 3 | Newcomer | 1 | 0 | – |
| 141 | [@sergey-hack](https://github.com/sergey-hack) | 3 | Newcomer | 1 | 0 | – |
| 142 | [@daniil161ru](https://github.com/daniil161ru) | 3 | Newcomer | 1 | 0 | – |
| 143 | [@pepelaz1](https://github.com/pepelaz1) | 3 | Newcomer | 1 | 0 | – |
| 144 | [@speech115](https://github.com/speech115) | 3 | Newcomer | 1 | 0 | – |
| 145 | [@AlDtoll](https://github.com/AlDtoll) | 3 | Newcomer | 1 | 0 | – |
| 146 | [@Kapuletti27](https://github.com/Kapuletti27) | 3 | Newcomer | 1 | 0 | – |
| 147 | [@muurakami](https://github.com/muurakami) | 3 | Newcomer | 1 | 0 | – |
