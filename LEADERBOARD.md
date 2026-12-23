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
| 1 🥇 | [@akamevsworld](https://github.com/akamevsworld) | 12921 | Legend | 323 | 58 | 3431 |
| 2 🥈 | [@PeterTokmakov](https://github.com/PeterTokmakov) | 10901 | Legend | 295 | 78 | 1309 |
| 3 🥉 | [@kremnyi](https://github.com/kremnyi) | 9042 | Legend | 640 | 47 | 67 |
| 4 | [@idkemty](https://github.com/idkemty) | 8800 | Legend | 384 | 30 | 319 |
| 5 | [@DanielLetto2020](https://github.com/DanielLetto2020) | 4502 | Legend | 76 | 27 | 2133 |
| 6 | [@MYRSGRAL](https://github.com/MYRSGRAL) | 4439 | Legend | 124 | 39 | 452 |
| 7 | [@Zhelobov](https://github.com/Zhelobov) | 3265 | Legend | 66 | 42 | 9 |
| 8 | [@vedma1337](https://github.com/vedma1337) | 2614 | Legend | 79 | 12 | 614 |
| 9 | [@farmneft](https://github.com/farmneft) | 2368 | Legend | 50 | 20 | 346 |
| 10 | [@Stognushenko12](https://github.com/Stognushenko12) | 2147 | Legend | 60 | 21 | – |
| 11 | [@set-night](https://github.com/set-night) | 1660 | Legend | 47 | 9 | 334 |
| 12 | [@null-nick](https://github.com/null-nick) | 1543 | Legend | 90 | 12 | 6 |
| 13 | [@TysikGG](https://github.com/TysikGG) | 1504 | Legend | 60 | 10 | 150 |
| 14 | [@lincoln-study](https://github.com/lincoln-study) | 1414 | Legend | 27 | 16 | 50 |
| 15 | [@Alkury](https://github.com/Alkury) | 1317 | Legend | 46 | 6 | 108 |
| 16 | [@yakushevhk](https://github.com/yakushevhk) | 1180 | Legend | 65 | 5 | 243 |
| 17 | [@scarexx](https://github.com/scarexx) | 1109 | Legend | 27 | 11 | 154 |
| 18 | [@Asofwar](https://github.com/Asofwar) | 1064 | Legend | 27 | 6 | 227 |
| 19 | [@Devilumen](https://github.com/Devilumen) | 812 | Legend | 18 | 8 | 3 |
| 20 | [@DanyXC01](https://github.com/DanyXC01) | 752 | Legend | 26 | 4 | – |
| 21 | [@4RH1T3CT0R7](https://github.com/4RH1T3CT0R7) | 743 | Legend | 22 | 2 | 80 |
| 22 | [@weeik28](https://github.com/weeik28) | 726 | Legend | 24 | 3 | 37 |
| 23 | [@null00x](https://github.com/null00x) | 712 | Legend | 13 | 4 | 353 |
| 24 | [@Radomir-Aksenenko](https://github.com/Radomir-Aksenenko) | 697 | Legend | 14 | 4 | 314 |
| 25 | [@alemxaknazarov](https://github.com/alemxaknazarov) | 684 | Legend | 17 | 5 | 199 |
| 26 | [@markovvii](https://github.com/markovvii) | 678 | Legend | 24 | 3 | 121 |
| 27 | [@vanulkins](https://github.com/vanulkins) | 650 | Legend | 39 | 1 | – |
| 28 | [@Sspozi](https://github.com/Sspozi) | 634 | Legend | 19 | 6 | – |
| 29 | [@savvax](https://github.com/savvax) | 625 | Legend | 20 | 4 | 93 |
| 30 | [@zetgame123](https://github.com/zetgame123) | 601 | Legend | 32 | 2 | 143 |
| 31 | [@ludislav](https://github.com/ludislav) | 576 | Core | 22 | 3 | 30 |
| 32 | [@BayDACK777](https://github.com/BayDACK777) | 576 | Core | 13 | 9 | 3 |
| 33 | [@v0id-core](https://github.com/v0id-core) | 551 | Core | 26 | 4 | 16 |
| 34 | [@TheStalin1](https://github.com/TheStalin1) | 536 | Core | 59 | 2 | 48 |
| 35 | [@Jiniys05](https://github.com/Jiniys05) | 526 | Core | 19 | 1 | – |
| 36 | [@c1osed1](https://github.com/c1osed1) | 524 | Core | 23 | 2 | – |
| 37 | [@MrJackcall](https://github.com/MrJackcall) | 507 | Core | 32 | 1 | 18 |
| 38 | [@thmoscow-byte](https://github.com/thmoscow-byte) | 478 | Core | 13 | 6 | 9 |
| 39 | [@ixorium1337](https://github.com/ixorium1337) | 454 | Core | 10 | 5 | – |
| 40 | [@kirrpletnev-svg](https://github.com/kirrpletnev-svg) | 448 | Core | 18 | 3 | 25 |
| 41 | [@letmehateu](https://github.com/letmehateu) | 446 | Core | 20 | 4 | – |
| 42 | [@shttrkk](https://github.com/shttrkk) | 435 | Core | 16 | 3 | 21 |
| 43 | [@MAKSIM496](https://github.com/MAKSIM496) | 409 | Core | 46 | 2 | – |
| 44 | [@atvrd](https://github.com/atvrd) | 402 | Core | 27 | 2 | 33 |
| 45 | [@roxyash](https://github.com/roxyash) | 388 | Core | 11 | 3 | 6 |
| 46 | [@Nel1r](https://github.com/Nel1r) | 379 | Core | 16 | 1 | – |
| 47 | [@starsinc1708](https://github.com/starsinc1708) | 373 | Core | 53 | 0 | – |
| 48 | [@ded-achtung](https://github.com/ded-achtung) | 369 | Core | 11 | 2 | – |
| 49 | [@Stolasbaby](https://github.com/Stolasbaby) | 368 | Core | 13 | 4 | 6 |
| 50 | [@ZHURIk29](https://github.com/ZHURIk29) | 365 | Core | 10 | 3 | 31 |
| 51 | [@oviron](https://github.com/oviron) | 355 | Core | 24 | 3 | 9 |
| 52 | [@Jevga22](https://github.com/Jevga22) | 331 | Core | 13 | 4 | 57 |
| 53 | [@LDY55](https://github.com/LDY55) | 324 | Core | 18 | 1 | 84 |
| 54 | [@larrymandes](https://github.com/larrymandes) | 292 | Regular | 19 | 1 | 29 |
| 55 | [@Jamshid0601](https://github.com/Jamshid0601) | 276 | Regular | 5 | 2 | – |
| 56 | [@waitmyhomie](https://github.com/waitmyhomie) | 269 | Regular | 9 | 1 | 34 |
| 57 | [@Breakdownx](https://github.com/Breakdownx) | 254 | Regular | 8 | 2 | 3 |
| 58 | [@RealMidnightman](https://github.com/RealMidnightman) | 250 | Regular | 4 | 4 | – |
| 59 | [@synt2x](https://github.com/synt2x) | 225 | Regular | 19 | 0 | 3 |
| 60 | [@linkoln-1](https://github.com/linkoln-1) | 224 | Regular | 6 | 2 | – |
| 61 | [@fondton](https://github.com/fondton) | 220 | Regular | 13 | 0 | 50 |
| 62 | [@Zeosp](https://github.com/Zeosp) | 218 | Regular | 9 | 3 | 50 |
| 63 | [@tazhate](https://github.com/tazhate) | 205 | Regular | 57 | 0 | 12 |
| 64 | [@egoritak](https://github.com/egoritak) | 200 | Regular | 5 | 2 | – |
| 65 | [@viteax](https://github.com/viteax) | 199 | Regular | 10 | 1 | 10 |
| 66 | [@ballisarium](https://github.com/ballisarium) | 198 | Regular | 9 | 1 | – |
| 67 | [@CBEPX](https://github.com/CBEPX) | 184 | Regular | 2 | 1 | 9 |
| 68 | [@vitalikgpt](https://github.com/vitalikgpt) | 177 | Regular | 8 | 1 | – |
| 69 | [@abubakrmmarufov-tech](https://github.com/abubakrmmarufov-tech) | 175 | Regular | 10 | 1 | 3 |
| 70 | [@Ampermetorka](https://github.com/Ampermetorka) | 173 | Regular | 4 | 2 | – |
| 71 | [@mrzavhorodnii](https://github.com/mrzavhorodnii) | 166 | Regular | 7 | 2 | – |
| 72 | [@divefoojewi](https://github.com/divefoojewi) | 164 | Regular | 10 | 0 | 55 |
| 73 | [@adirov](https://github.com/adirov) | 153 | Regular | 2 | 2 | 3 |
| 74 | [@Reitar0](https://github.com/Reitar0) | 150 | Regular | 9 | 1 | – |
| 75 | [@addavriance](https://github.com/addavriance) | 150 | Regular | 2 | 2 | – |
| 76 | [@almostpriyansh](https://github.com/almostpriyansh) | 146 | Contributor | 6 | 0 | – |
| 77 | [@Vantorrr](https://github.com/Vantorrr) | 139 | Contributor | 15 | 1 | – |
| 78 | [@escloseeysss](https://github.com/escloseeysss) | 139 | Contributor | 7 | 1 | 24 |
| 79 | [@qobulovasror](https://github.com/qobulovasror) | 138 | Contributor | 4 | 1 | – |
| 80 | [@le-sanzhar](https://github.com/le-sanzhar) | 131 | Contributor | 3 | 1 | 6 |
| 81 | [@elaylama](https://github.com/elaylama) | 128 | Contributor | 9 | 1 | 3 |
| 82 | [@EF-Code](https://github.com/EF-Code) | 124 | Contributor | 7 | 0 | – |
| 83 | [@sashcheka](https://github.com/sashcheka) | 119 | Contributor | 11 | 0 | 3 |
| 84 | [@govbss-spec](https://github.com/govbss-spec) | 119 | Contributor | 4 | 1 | 6 |
| 85 | [@MrMeddox](https://github.com/MrMeddox) | 118 | Contributor | 8 | 0 | – |
| 86 | [@H6Whub](https://github.com/H6Whub) | 118 | Contributor | 7 | 0 | 12 |
| 87 | [@sozidatel](https://github.com/sozidatel) | 113 | Contributor | 8 | 0 | 25 |
| 88 | [@Igor-bite](https://github.com/Igor-bite) | 113 | Contributor | 2 | 1 | – |
| 89 | [@aghasigrigorian](https://github.com/aghasigrigorian) | 112 | Contributor | 7 | 0 | 6 |
| 90 | [@fizicore](https://github.com/fizicore) | 110 | Contributor | 4 | 1 | 51 |
| 91 | [@apolovenckov](https://github.com/apolovenckov) | 108 | Contributor | 15 | 0 | – |
| 92 | [@saidraxmonovumarbek](https://github.com/saidraxmonovumarbek) | 106 | Contributor | 5 | 1 | – |
| 93 | [@nikinamitech-cloud](https://github.com/nikinamitech-cloud) | 103 | Contributor | 3 | 1 | 3 |
| 94 | [@NoCodeBugsFree](https://github.com/NoCodeBugsFree) | 101 | Contributor | 4 | 1 | – |
| 95 | [@zweeltow](https://github.com/zweeltow) | 100 | Contributor | 3 | 1 | – |
| 96 | [@MakStashkevich](https://github.com/MakStashkevich) | 100 | Contributor | 5 | 0 | – |
| 97 | [@denis1011101](https://github.com/denis1011101) | 85 | Contributor | 3 | 1 | – |
| 98 | [@gar28502-cyber](https://github.com/gar28502-cyber) | 84 | Contributor | 6 | 0 | – |
| 99 | [@goufon](https://github.com/goufon) | 81 | Contributor | 2 | 1 | 3 |
| 100 | [@alexanderpavlov01-cyber](https://github.com/alexanderpavlov01-cyber) | 76 | Contributor | 12 | 0 | 26 |
| 101 | [@lickovan2](https://github.com/lickovan2) | 75 | Contributor | 2 | 1 | – |
| 102 | [@citr00n](https://github.com/citr00n) | 75 | Contributor | 9 | 0 | 13 |
| 103 | [@TinyFrontier](https://github.com/TinyFrontier) | 75 | Contributor | 1 | 1 | – |
| 104 | [@tkorsi](https://github.com/tkorsi) | 75 | Contributor | 1 | 1 | – |
| 105 | [@toolittlecakes](https://github.com/toolittlecakes) | 73 | Contributor | 4 | 0 | – |
| 106 | [@Anton-Pankratov](https://github.com/Anton-Pankratov) | 72 | Contributor | 3 | 0 | 6 |
| 107 | [@Hqzdev](https://github.com/Hqzdev) | 66 | Contributor | 5 | 1 | – |
| 108 | [@niikmynick](https://github.com/niikmynick) | 65 | Contributor | 6 | 1 | – |
| 109 | [@EgoroffSoft](https://github.com/EgoroffSoft) | 64 | Contributor | 12 | 0 | 6 |
| 110 | [@korolevpavel](https://github.com/korolevpavel) | 63 | Contributor | 2 | 0 | – |
| 111 | [@vexi1es](https://github.com/vexi1es) | 60 | Contributor | 3 | 0 | – |
| 112 | [@Saidkamron123](https://github.com/Saidkamron123) | 53 | Contributor | 2 | 0 | – |
| 113 | [@pliseroid-glitch](https://github.com/pliseroid-glitch) | 53 | Contributor | 5 | 0 | 3 |
| 114 | [@tmlxrd](https://github.com/tmlxrd) | 50 | Contributor | 1 | 0 | 25 |
| 115 | [@DemidPT](https://github.com/DemidPT) | 50 | Contributor | 1 | 1 | – |
| 116 | [@bozzhik](https://github.com/bozzhik) | 50 | Contributor | 2 | 0 | – |
| 117 | [@polikhronidi](https://github.com/polikhronidi) | 44 | Newcomer | 7 | 0 | 9 |
| 118 | [@maximivanow2000-tech](https://github.com/maximivanow2000-tech) | 40 | Newcomer | 3 | 0 | 9 |
| 119 | [@offkoenig](https://github.com/offkoenig) | 35 | Newcomer | 2 | 0 | – |
| 120 | [@hycosi](https://github.com/hycosi) | 35 | Newcomer | 2 | 0 | – |
| 121 | [@githuber632](https://github.com/githuber632) | 31 | Newcomer | 8 | 0 | – |
| 122 | [@maximlafe](https://github.com/maximlafe) | 31 | Newcomer | 2 | 0 | 3 |
| 123 | [@andrewpozdnakov7-jpg](https://github.com/andrewpozdnakov7-jpg) | 31 | Newcomer | 2 | 0 | 3 |
| 124 | [@kesha1225](https://github.com/kesha1225) | 29 | Newcomer | 5 | 0 | – |
| 125 | [@c4tn0ir](https://github.com/c4tn0ir) | 29 | Newcomer | 5 | 0 | – |
| 126 | [@kellodori1](https://github.com/kellodori1) | 29 | Newcomer | 3 | 0 | 6 |
| 127 | [@Shilmoon](https://github.com/Shilmoon) | 28 | Newcomer | 2 | 0 | – |
| 128 | [@morodima465-droid](https://github.com/morodima465-droid) | 28 | Newcomer | 7 | 0 | – |
| 129 | [@0443n](https://github.com/0443n) | 26 | Newcomer | 4 | 0 | – |
| 130 | [@aaaa24](https://github.com/aaaa24) | 26 | Newcomer | 4 | 0 | – |
| 131 | [@chentyke](https://github.com/chentyke) | 25 | Newcomer | 1 | 0 | – |
| 132 | [@elbekayibov-web](https://github.com/elbekayibov-web) | 25 | Newcomer | 1 | 0 | – |
| 133 | [@voropaevv](https://github.com/voropaevv) | 25 | Newcomer | 1 | 0 | – |
| 134 | [@robotandrey](https://github.com/robotandrey) | 23 | Newcomer | 3 | 0 | – |
| 135 | [@veniamin-tsaryuk-kowalt](https://github.com/veniamin-tsaryuk-kowalt) | 21 | Newcomer | 6 | 0 | 3 |
| 136 | [@Sdravstvuite](https://github.com/Sdravstvuite) | 21 | Newcomer | 1 | 0 | 18 |
| 137 | [@jabrailkhalil](https://github.com/jabrailkhalil) | 19 | Newcomer | 4 | 0 | – |
| 138 | [@Scvairy](https://github.com/Scvairy) | 16 | Newcomer | 3 | 0 | – |
| 139 | [@Ratiug-99](https://github.com/Ratiug-99) | 15 | Newcomer | 1 | 0 | – |
| 140 | [@melonqww](https://github.com/melonqww) | 15 | Newcomer | 1 | 0 | – |
| 141 | [@Raimbek-pro](https://github.com/Raimbek-pro) | 13 | Newcomer | 3 | 0 | – |
| 142 | [@Zero-Fetique](https://github.com/Zero-Fetique) | 13 | Newcomer | 2 | 0 | – |
| 143 | [@cardanobuybot](https://github.com/cardanobuybot) | 13 | Newcomer | 1 | 0 | 3 |
| 144 | [@muurakami](https://github.com/muurakami) | 13 | Newcomer | 2 | 0 | – |
| 145 | [@xOrb1t](https://github.com/xOrb1t) | 12 | Newcomer | 4 | 0 | – |
| 146 | [@Anton4ikk](https://github.com/Anton4ikk) | 10 | Newcomer | 1 | 0 | – |
| 147 | [@bw496915-cmyk](https://github.com/bw496915-cmyk) | 10 | Newcomer | 1 | 0 | – |
| 148 | [@st3ffix](https://github.com/st3ffix) | 10 | Newcomer | 1 | 0 | – |
| 149 | [@Aerennel](https://github.com/Aerennel) | 10 | Newcomer | 1 | 0 | – |
| 150 | [@Chr0mat1x](https://github.com/Chr0mat1x) | 10 | Newcomer | 1 | 0 | – |
| 151 | [@canyalyad-svg](https://github.com/canyalyad-svg) | 10 | Newcomer | 1 | 0 | – |
| 152 | [@alexandrkarachyov-beep](https://github.com/alexandrkarachyov-beep) | 10 | Newcomer | 1 | 0 | – |
| 153 | [@ok32](https://github.com/ok32) | 10 | Newcomer | 1 | 0 | – |
| 154 | [@funkovx](https://github.com/funkovx) | 10 | Newcomer | 1 | 0 | – |
| 155 | [@AlexandrBaranov7](https://github.com/AlexandrBaranov7) | 9 | Newcomer | 3 | 0 | – |
| 156 | [@gistrec](https://github.com/gistrec) | 9 | Newcomer | 3 | 0 | – |
| 157 | [@Shk337](https://github.com/Shk337) | 6 | Newcomer | 2 | 0 | – |
| 158 | [@Volodymyr4K](https://github.com/Volodymyr4K) | 6 | Newcomer | 2 | 0 | – |
| 159 | [@expl9dE](https://github.com/expl9dE) | 6 | Newcomer | 1 | 0 | 3 |
| 160 | [@Andyov0](https://github.com/Andyov0) | 6 | Newcomer | 1 | 0 | 3 |
| 161 | [@sozdatel3](https://github.com/sozdatel3) | 3 | Newcomer | 1 | 0 | – |
| 162 | [@sequoiatreeseed](https://github.com/sequoiatreeseed) | 3 | Newcomer | 1 | 0 | – |
| 163 | [@sergey-hack](https://github.com/sergey-hack) | 3 | Newcomer | 1 | 0 | – |
| 164 | [@daniil161ru](https://github.com/daniil161ru) | 3 | Newcomer | 1 | 0 | – |
| 165 | [@pepelaz1](https://github.com/pepelaz1) | 3 | Newcomer | 1 | 0 | – |
| 166 | [@speech115](https://github.com/speech115) | 3 | Newcomer | 1 | 0 | – |
| 167 | [@AlDtoll](https://github.com/AlDtoll) | 3 | Newcomer | 1 | 0 | – |
| 168 | [@Kapuletti27](https://github.com/Kapuletti27) | 3 | Newcomer | 1 | 0 | – |
| 169 | [@HsEarth](https://github.com/HsEarth) | 3 | Newcomer | 1 | 0 | – |
| 170 | [@abvgzxn](https://github.com/abvgzxn) | 3 | Newcomer | 1 | 0 | – |
| 171 | [@07MAXQ](https://github.com/07MAXQ) | 2 | Newcomer | 1 | 0 | – |
