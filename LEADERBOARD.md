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

**GPUI recount, 23 December 2026.** GPUI made up about 40% of all points because we had rated small changes there too high. Every GPUI pull request merged before 22:00 UTC that day now counts by the same rules for everyone: each separate bug fix earns at most 3 points, an optimisation without a before and after measurement in its description earns 0, and measured optimisations and new features count half. From now on each separate GPUI bug fix earns at most 3 points, also when one pull request holds many of them, and optimisations need a measurement. This corrects our own ratings: we reviewed the ten contributors with the most activity there and found no cheating. The numbers in older comments under pull requests are out of date.

Titles: Newcomer, Contributor (50), Regular (150), Core (300), Legend (600).

| # | Contributor | Points | Title | Merged PRs | Hard or expert | Arena |
|---:|---|---:|---|---:|---:|---:|
| 1 🥇 | [@akamevsworld](https://github.com/akamevsworld) | 7055 | Legend | 326 | 58 | 3431 |
| 2 🥈 | [@PeterTokmakov](https://github.com/PeterTokmakov) | 6574 | Legend | 330 | 80 | 1309 |
| 3 🥉 | [@kremnyi](https://github.com/kremnyi) | 5558 | Legend | 651 | 55 | 67 |
| 4 | [@idkemty](https://github.com/idkemty) | 5045 | Legend | 384 | 30 | 319 |
| 5 | [@DanielLetto2020](https://github.com/DanielLetto2020) | 3491 | Legend | 76 | 27 | 2133 |
| 6 | [@vedma1337](https://github.com/vedma1337) | 2367 | Legend | 95 | 18 | 614 |
| 7 | [@MYRSGRAL](https://github.com/MYRSGRAL) | 2323 | Legend | 136 | 41 | 452 |
| 8 | [@lincoln-study](https://github.com/lincoln-study) | 2302 | Legend | 48 | 32 | 50 |
| 9 | [@Stognushenko12](https://github.com/Stognushenko12) | 2047 | Legend | 63 | 23 | – |
| 10 | [@set-night](https://github.com/set-night) | 1825 | Legend | 60 | 10 | 334 |
| 11 | [@Zhelobov](https://github.com/Zhelobov) | 1730 | Legend | 68 | 42 | 9 |
| 12 | [@null-nick](https://github.com/null-nick) | 1449 | Legend | 90 | 12 | 6 |
| 13 | [@farmneft](https://github.com/farmneft) | 1424 | Legend | 53 | 21 | 346 |
| 14 | [@Alkury](https://github.com/Alkury) | 1365 | Legend | 48 | 6 | 108 |
| 15 | [@markovvii](https://github.com/markovvii) | 1353 | Legend | 33 | 11 | 121 |
| 16 | [@4RH1T3CT0R7](https://github.com/4RH1T3CT0R7) | 1321 | Legend | 32 | 10 | 80 |
| 17 | [@TysikGG](https://github.com/TysikGG) | 1038 | Legend | 60 | 10 | 150 |
| 18 | [@yakushevhk](https://github.com/yakushevhk) | 1032 | Legend | 65 | 5 | 243 |
| 19 | [@Asofwar](https://github.com/Asofwar) | 1027 | Legend | 27 | 6 | 227 |
| 20 | [@null00x](https://github.com/null00x) | 995 | Legend | 21 | 9 | 353 |
| 21 | [@savvax](https://github.com/savvax) | 919 | Legend | 27 | 7 | 93 |
| 22 | [@scarexx](https://github.com/scarexx) | 862 | Legend | 33 | 12 | 154 |
| 23 | [@lexeler](https://github.com/lexeler) | 857 | Legend | 14 | 10 | 6 |
| 24 | [@DanyXC01](https://github.com/DanyXC01) | 752 | Legend | 26 | 4 | – |
| 25 | [@Sspozi](https://github.com/Sspozi) | 734 | Legend | 21 | 7 | – |
| 26 | [@ludislav](https://github.com/ludislav) | 689 | Legend | 24 | 4 | 30 |
| 27 | [@roxyash](https://github.com/roxyash) | 688 | Legend | 14 | 6 | 6 |
| 28 | [@alemxaknazarov](https://github.com/alemxaknazarov) | 684 | Legend | 17 | 5 | 199 |
| 29 | [@vanulkins](https://github.com/vanulkins) | 650 | Legend | 39 | 1 | – |
| 30 | [@TheStalin1](https://github.com/TheStalin1) | 611 | Legend | 60 | 3 | 48 |
| 31 | [@Breakdownx](https://github.com/Breakdownx) | 604 | Legend | 15 | 7 | 3 |
| 32 | [@zetgame123](https://github.com/zetgame123) | 601 | Legend | 32 | 2 | 143 |
| 33 | [@linkoln-1](https://github.com/linkoln-1) | 599 | Core | 13 | 6 | – |
| 34 | [@Radomir-Aksenenko](https://github.com/Radomir-Aksenenko) | 594 | Core | 14 | 4 | 314 |
| 35 | [@BayDACK777](https://github.com/BayDACK777) | 576 | Core | 13 | 9 | 3 |
| 36 | [@v0id-core](https://github.com/v0id-core) | 551 | Core | 26 | 4 | 16 |
| 37 | [@Devilumen](https://github.com/Devilumen) | 528 | Core | 20 | 10 | 3 |
| 38 | [@c1osed1](https://github.com/c1osed1) | 524 | Core | 23 | 2 | – |
| 39 | [@CBEPX](https://github.com/CBEPX) | 509 | Core | 6 | 4 | 9 |
| 40 | [@weeik28](https://github.com/weeik28) | 498 | Core | 24 | 3 | 37 |
| 41 | [@Jevga22](https://github.com/Jevga22) | 494 | Core | 17 | 5 | 57 |
| 42 | [@thmoscow-byte](https://github.com/thmoscow-byte) | 478 | Core | 13 | 6 | 9 |
| 43 | [@egoritak](https://github.com/egoritak) | 473 | Core | 11 | 5 | – |
| 44 | [@letmehateu](https://github.com/letmehateu) | 446 | Core | 20 | 4 | – |
| 45 | [@ZHURIk29](https://github.com/ZHURIk29) | 440 | Core | 11 | 4 | 31 |
| 46 | [@MAKSIM496](https://github.com/MAKSIM496) | 409 | Core | 46 | 2 | – |
| 47 | [@atvrd](https://github.com/atvrd) | 402 | Core | 27 | 2 | 33 |
| 48 | [@oviron](https://github.com/oviron) | 393 | Core | 25 | 4 | 9 |
| 49 | [@fizicore](https://github.com/fizicore) | 385 | Core | 8 | 5 | 51 |
| 50 | [@govbss-spec](https://github.com/govbss-spec) | 369 | Core | 8 | 5 | 6 |
| 51 | [@kirrpletnev-svg](https://github.com/kirrpletnev-svg) | 362 | Core | 18 | 3 | 25 |
| 52 | [@Ampermetorka](https://github.com/Ampermetorka) | 359 | Core | 7 | 4 | – |
| 53 | [@larrymandes](https://github.com/larrymandes) | 330 | Core | 20 | 1 | 29 |
| 54 | [@RealMidnightman](https://github.com/RealMidnightman) | 325 | Core | 5 | 5 | – |
| 55 | [@LDY55](https://github.com/LDY55) | 324 | Core | 18 | 1 | 84 |
| 56 | [@shttrkk](https://github.com/shttrkk) | 309 | Core | 17 | 3 | 21 |
| 57 | [@TinyFrontier](https://github.com/TinyFrontier) | 300 | Core | 4 | 4 | – |
| 58 | [@waitmyhomie](https://github.com/waitmyhomie) | 294 | Regular | 10 | 1 | 34 |
| 59 | [@Zeosp](https://github.com/Zeosp) | 293 | Regular | 12 | 3 | 50 |
| 60 | [@ded-achtung](https://github.com/ded-achtung) | 282 | Regular | 13 | 3 | – |
| 61 | [@korolevpavel](https://github.com/korolevpavel) | 274 | Regular | 11 | 0 | 6 |
| 62 | [@funkovx](https://github.com/funkovx) | 271 | Regular | 8 | 2 | – |
| 63 | [@Stolasbaby](https://github.com/Stolasbaby) | 251 | Regular | 13 | 4 | 6 |
| 64 | [@ixorium1337](https://github.com/ixorium1337) | 242 | Regular | 10 | 5 | – |
| 65 | [@adirov](https://github.com/adirov) | 228 | Regular | 4 | 3 | 3 |
| 66 | [@synt2x](https://github.com/synt2x) | 225 | Regular | 19 | 0 | 3 |
| 67 | [@fondton](https://github.com/fondton) | 220 | Regular | 13 | 0 | 50 |
| 68 | [@starsinc1708](https://github.com/starsinc1708) | 211 | Regular | 54 | 0 | – |
| 69 | [@MrJackcall](https://github.com/MrJackcall) | 201 | Regular | 32 | 1 | 18 |
| 70 | [@DemidPT](https://github.com/DemidPT) | 200 | Regular | 3 | 3 | – |
| 71 | [@ballisarium](https://github.com/ballisarium) | 198 | Regular | 9 | 1 | – |
| 72 | [@apolovenckov](https://github.com/apolovenckov) | 196 | Regular | 18 | 0 | – |
| 73 | [@tazhate](https://github.com/tazhate) | 193 | Regular | 57 | 0 | 12 |
| 74 | [@le-sanzhar](https://github.com/le-sanzhar) | 181 | Regular | 4 | 2 | 6 |
| 75 | [@abubakrmmarufov-tech](https://github.com/abubakrmmarufov-tech) | 175 | Regular | 10 | 1 | 3 |
| 76 | [@mrzavhorodnii](https://github.com/mrzavhorodnii) | 166 | Regular | 7 | 2 | – |
| 77 | [@vitalikgpt](https://github.com/vitalikgpt) | 165 | Regular | 8 | 1 | – |
| 78 | [@divefoojewi](https://github.com/divefoojewi) | 164 | Regular | 10 | 0 | 55 |
| 79 | [@viteax](https://github.com/viteax) | 162 | Regular | 10 | 1 | 10 |
| 80 | [@MrMeddox](https://github.com/MrMeddox) | 158 | Regular | 10 | 0 | – |
| 81 | [@addavriance](https://github.com/addavriance) | 150 | Regular | 2 | 2 | – |
| 82 | [@bozzhik](https://github.com/bozzhik) | 150 | Regular | 5 | 1 | – |
| 83 | [@almostpriyansh](https://github.com/almostpriyansh) | 146 | Contributor | 6 | 0 | – |
| 84 | [@Vantorrr](https://github.com/Vantorrr) | 139 | Contributor | 15 | 1 | – |
| 85 | [@escloseeysss](https://github.com/escloseeysss) | 139 | Contributor | 7 | 1 | 24 |
| 86 | [@NoCodeBugsFree](https://github.com/NoCodeBugsFree) | 139 | Contributor | 5 | 1 | – |
| 87 | [@qobulovasror](https://github.com/qobulovasror) | 138 | Contributor | 4 | 1 | – |
| 88 | [@aghasigrigorian](https://github.com/aghasigrigorian) | 137 | Contributor | 8 | 0 | 6 |
| 89 | [@elaylama](https://github.com/elaylama) | 128 | Contributor | 9 | 1 | 3 |
| 90 | [@vezmenov](https://github.com/vezmenov) | 123 | Contributor | 3 | 1 | – |
| 91 | [@sashcheka](https://github.com/sashcheka) | 119 | Contributor | 11 | 0 | 3 |
| 92 | [@H6Whub](https://github.com/H6Whub) | 118 | Contributor | 7 | 0 | 12 |
| 93 | [@sozidatel](https://github.com/sozidatel) | 113 | Contributor | 8 | 0 | 25 |
| 94 | [@Igor-bite](https://github.com/Igor-bite) | 113 | Contributor | 2 | 1 | – |
| 95 | [@saidraxmonovumarbek](https://github.com/saidraxmonovumarbek) | 106 | Contributor | 5 | 1 | – |
| 96 | [@nikinamitech-cloud](https://github.com/nikinamitech-cloud) | 103 | Contributor | 3 | 1 | 3 |
| 97 | [@zweeltow](https://github.com/zweeltow) | 100 | Contributor | 3 | 1 | – |
| 98 | [@MakStashkevich](https://github.com/MakStashkevich) | 100 | Contributor | 5 | 0 | – |
| 99 | [@lickovan2](https://github.com/lickovan2) | 91 | Contributor | 5 | 2 | – |
| 100 | [@toolittlecakes](https://github.com/toolittlecakes) | 88 | Contributor | 5 | 0 | – |
| 101 | [@denis1011101](https://github.com/denis1011101) | 85 | Contributor | 3 | 1 | – |
| 102 | [@gar28502-cyber](https://github.com/gar28502-cyber) | 84 | Contributor | 6 | 0 | – |
| 103 | [@Reitar0](https://github.com/Reitar0) | 78 | Contributor | 9 | 1 | – |
| 104 | [@alexanderpavlov01-cyber](https://github.com/alexanderpavlov01-cyber) | 76 | Contributor | 12 | 0 | 26 |
| 105 | [@citr00n](https://github.com/citr00n) | 75 | Contributor | 9 | 0 | 13 |
| 106 | [@tkorsi](https://github.com/tkorsi) | 75 | Contributor | 1 | 1 | – |
| 107 | [@Jiniys05](https://github.com/Jiniys05) | 73 | Contributor | 19 | 1 | – |
| 108 | [@Anton-Pankratov](https://github.com/Anton-Pankratov) | 72 | Contributor | 3 | 0 | 6 |
| 109 | [@Hqzdev](https://github.com/Hqzdev) | 66 | Contributor | 5 | 1 | – |
| 110 | [@niikmynick](https://github.com/niikmynick) | 65 | Contributor | 6 | 1 | – |
| 111 | [@EgoroffSoft](https://github.com/EgoroffSoft) | 64 | Contributor | 12 | 0 | 6 |
| 112 | [@ghostoftheeleven](https://github.com/ghostoftheeleven) | 63 | Contributor | 2 | 0 | – |
| 113 | [@Jamshid0601](https://github.com/Jamshid0601) | 62 | Contributor | 5 | 2 | – |
| 114 | [@vexi1es](https://github.com/vexi1es) | 60 | Contributor | 3 | 0 | – |
| 115 | [@EF-Code](https://github.com/EF-Code) | 57 | Contributor | 7 | 0 | – |
| 116 | [@pliseroid-glitch](https://github.com/pliseroid-glitch) | 53 | Contributor | 5 | 0 | 3 |
| 117 | [@tmlxrd](https://github.com/tmlxrd) | 50 | Contributor | 1 | 0 | 25 |
| 118 | [@Nel1r](https://github.com/Nel1r) | 48 | Newcomer | 16 | 1 | – |
| 119 | [@polikhronidi](https://github.com/polikhronidi) | 44 | Newcomer | 7 | 0 | 9 |
| 120 | [@goufon](https://github.com/goufon) | 44 | Newcomer | 2 | 1 | 3 |
| 121 | [@maximivanow2000-tech](https://github.com/maximivanow2000-tech) | 40 | Newcomer | 3 | 0 | 9 |
| 122 | [@offkoenig](https://github.com/offkoenig) | 35 | Newcomer | 2 | 0 | – |
| 123 | [@hycosi](https://github.com/hycosi) | 35 | Newcomer | 2 | 0 | – |
| 124 | [@githuber632](https://github.com/githuber632) | 31 | Newcomer | 8 | 0 | – |
| 125 | [@maximlafe](https://github.com/maximlafe) | 31 | Newcomer | 2 | 0 | 3 |
| 126 | [@andrewpozdnakov7-jpg](https://github.com/andrewpozdnakov7-jpg) | 31 | Newcomer | 2 | 0 | 3 |
| 127 | [@kesha1225](https://github.com/kesha1225) | 29 | Newcomer | 5 | 0 | – |
| 128 | [@c4tn0ir](https://github.com/c4tn0ir) | 29 | Newcomer | 5 | 0 | – |
| 129 | [@kellodori1](https://github.com/kellodori1) | 29 | Newcomer | 3 | 0 | 6 |
| 130 | [@Shilmoon](https://github.com/Shilmoon) | 28 | Newcomer | 2 | 0 | – |
| 131 | [@morodima465-droid](https://github.com/morodima465-droid) | 28 | Newcomer | 7 | 0 | – |
| 132 | [@0443n](https://github.com/0443n) | 26 | Newcomer | 4 | 0 | – |
| 133 | [@aaaa24](https://github.com/aaaa24) | 26 | Newcomer | 4 | 0 | – |
| 134 | [@chentyke](https://github.com/chentyke) | 25 | Newcomer | 1 | 0 | – |
| 135 | [@elbekayibov-web](https://github.com/elbekayibov-web) | 25 | Newcomer | 1 | 0 | – |
| 136 | [@voropaevv](https://github.com/voropaevv) | 25 | Newcomer | 1 | 0 | – |
| 137 | [@robotandrey](https://github.com/robotandrey) | 23 | Newcomer | 3 | 0 | – |
| 138 | [@veniamin-tsaryuk-kowalt](https://github.com/veniamin-tsaryuk-kowalt) | 21 | Newcomer | 6 | 0 | 3 |
| 139 | [@Sdravstvuite](https://github.com/Sdravstvuite) | 21 | Newcomer | 1 | 0 | 18 |
| 140 | [@jabrailkhalil](https://github.com/jabrailkhalil) | 19 | Newcomer | 4 | 0 | – |
| 141 | [@abvgzxn](https://github.com/abvgzxn) | 18 | Newcomer | 2 | 0 | – |
| 142 | [@Scvairy](https://github.com/Scvairy) | 16 | Newcomer | 3 | 0 | – |
| 143 | [@cardanobuybot](https://github.com/cardanobuybot) | 16 | Newcomer | 2 | 0 | 3 |
| 144 | [@Ratiug-99](https://github.com/Ratiug-99) | 15 | Newcomer | 1 | 0 | – |
| 145 | [@melonqww](https://github.com/melonqww) | 15 | Newcomer | 1 | 0 | – |
| 146 | [@Raimbek-pro](https://github.com/Raimbek-pro) | 13 | Newcomer | 3 | 0 | – |
| 147 | [@Zero-Fetique](https://github.com/Zero-Fetique) | 13 | Newcomer | 2 | 0 | – |
| 148 | [@muurakami](https://github.com/muurakami) | 13 | Newcomer | 2 | 0 | – |
| 149 | [@Chr0mat1x](https://github.com/Chr0mat1x) | 13 | Newcomer | 2 | 0 | – |
| 150 | [@xOrb1t](https://github.com/xOrb1t) | 12 | Newcomer | 4 | 0 | – |
| 151 | [@Anton4ikk](https://github.com/Anton4ikk) | 10 | Newcomer | 1 | 0 | – |
| 152 | [@bw496915-cmyk](https://github.com/bw496915-cmyk) | 10 | Newcomer | 1 | 0 | – |
| 153 | [@st3ffix](https://github.com/st3ffix) | 10 | Newcomer | 1 | 0 | – |
| 154 | [@Aerennel](https://github.com/Aerennel) | 10 | Newcomer | 1 | 0 | – |
| 155 | [@canyalyad-svg](https://github.com/canyalyad-svg) | 10 | Newcomer | 1 | 0 | – |
| 156 | [@alexandrkarachyov-beep](https://github.com/alexandrkarachyov-beep) | 10 | Newcomer | 1 | 0 | – |
| 157 | [@ok32](https://github.com/ok32) | 10 | Newcomer | 1 | 0 | – |
| 158 | [@Just9120](https://github.com/Just9120) | 10 | Newcomer | 1 | 0 | – |
| 159 | [@AlexandrBaranov7](https://github.com/AlexandrBaranov7) | 9 | Newcomer | 3 | 0 | – |
| 160 | [@gistrec](https://github.com/gistrec) | 9 | Newcomer | 3 | 0 | – |
| 161 | [@Shk337](https://github.com/Shk337) | 6 | Newcomer | 2 | 0 | – |
| 162 | [@Volodymyr4K](https://github.com/Volodymyr4K) | 6 | Newcomer | 2 | 0 | – |
| 163 | [@expl9dE](https://github.com/expl9dE) | 6 | Newcomer | 1 | 0 | 3 |
| 164 | [@Saidkamron123](https://github.com/Saidkamron123) | 6 | Newcomer | 2 | 0 | – |
| 165 | [@Andyov0](https://github.com/Andyov0) | 6 | Newcomer | 1 | 0 | 3 |
| 166 | [@sozdatel3](https://github.com/sozdatel3) | 3 | Newcomer | 1 | 0 | – |
| 167 | [@sequoiatreeseed](https://github.com/sequoiatreeseed) | 3 | Newcomer | 1 | 0 | – |
| 168 | [@sergey-hack](https://github.com/sergey-hack) | 3 | Newcomer | 1 | 0 | – |
| 169 | [@daniil161ru](https://github.com/daniil161ru) | 3 | Newcomer | 1 | 0 | – |
| 170 | [@pepelaz1](https://github.com/pepelaz1) | 3 | Newcomer | 1 | 0 | – |
| 171 | [@speech115](https://github.com/speech115) | 3 | Newcomer | 1 | 0 | – |
| 172 | [@AlDtoll](https://github.com/AlDtoll) | 3 | Newcomer | 1 | 0 | – |
| 173 | [@Kapuletti27](https://github.com/Kapuletti27) | 3 | Newcomer | 1 | 0 | – |
| 174 | [@HsEarth](https://github.com/HsEarth) | 3 | Newcomer | 1 | 0 | – |
| 175 | [@07MAXQ](https://github.com/07MAXQ) | 2 | Newcomer | 1 | 0 | – |
