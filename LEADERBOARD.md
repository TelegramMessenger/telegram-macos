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
| 1 🥇 | [@akamevsworld](https://github.com/akamevsworld) | 7005 | Legend | 324 | 58 | 3431 |
| 2 🥈 | [@PeterTokmakov](https://github.com/PeterTokmakov) | 6341 | Legend | 321 | 79 | 1309 |
| 3 🥉 | [@kremnyi](https://github.com/kremnyi) | 5270 | Legend | 646 | 52 | 67 |
| 4 | [@idkemty](https://github.com/idkemty) | 5045 | Legend | 384 | 30 | 319 |
| 5 | [@DanielLetto2020](https://github.com/DanielLetto2020) | 3491 | Legend | 76 | 27 | 2133 |
| 6 | [@MYRSGRAL](https://github.com/MYRSGRAL) | 2211 | Legend | 130 | 40 | 452 |
| 7 | [@vedma1337](https://github.com/vedma1337) | 2204 | Legend | 92 | 16 | 614 |
| 8 | [@Stognushenko12](https://github.com/Stognushenko12) | 2047 | Legend | 63 | 23 | – |
| 9 | [@lincoln-study](https://github.com/lincoln-study) | 1927 | Legend | 43 | 27 | 50 |
| 10 | [@set-night](https://github.com/set-night) | 1785 | Legend | 58 | 10 | 334 |
| 11 | [@Zhelobov](https://github.com/Zhelobov) | 1730 | Legend | 68 | 42 | 9 |
| 12 | [@null-nick](https://github.com/null-nick) | 1449 | Legend | 90 | 12 | 6 |
| 13 | [@Alkury](https://github.com/Alkury) | 1302 | Legend | 46 | 6 | 108 |
| 14 | [@farmneft](https://github.com/farmneft) | 1248 | Legend | 50 | 20 | 346 |
| 15 | [@4RH1T3CT0R7](https://github.com/4RH1T3CT0R7) | 1046 | Legend | 28 | 6 | 80 |
| 16 | [@TysikGG](https://github.com/TysikGG) | 1038 | Legend | 60 | 10 | 150 |
| 17 | [@yakushevhk](https://github.com/yakushevhk) | 1032 | Legend | 65 | 5 | 243 |
| 18 | [@Asofwar](https://github.com/Asofwar) | 1027 | Legend | 27 | 6 | 227 |
| 19 | [@markovvii](https://github.com/markovvii) | 978 | Legend | 29 | 7 | 121 |
| 20 | [@null00x](https://github.com/null00x) | 812 | Legend | 17 | 7 | 353 |
| 21 | [@DanyXC01](https://github.com/DanyXC01) | 752 | Legend | 26 | 4 | – |
| 22 | [@scarexx](https://github.com/scarexx) | 737 | Legend | 28 | 12 | 154 |
| 23 | [@Sspozi](https://github.com/Sspozi) | 734 | Legend | 21 | 7 | – |
| 24 | [@savvax](https://github.com/savvax) | 698 | Legend | 23 | 4 | 93 |
| 25 | [@alemxaknazarov](https://github.com/alemxaknazarov) | 684 | Legend | 17 | 5 | 199 |
| 26 | [@ludislav](https://github.com/ludislav) | 651 | Legend | 23 | 4 | 30 |
| 27 | [@vanulkins](https://github.com/vanulkins) | 650 | Legend | 39 | 1 | – |
| 28 | [@lexeler](https://github.com/lexeler) | 631 | Legend | 10 | 8 | 6 |
| 29 | [@zetgame123](https://github.com/zetgame123) | 601 | Legend | 32 | 2 | 143 |
| 30 | [@Radomir-Aksenenko](https://github.com/Radomir-Aksenenko) | 594 | Core | 14 | 4 | 314 |
| 31 | [@BayDACK777](https://github.com/BayDACK777) | 576 | Core | 13 | 9 | 3 |
| 32 | [@v0id-core](https://github.com/v0id-core) | 551 | Core | 26 | 4 | 16 |
| 33 | [@roxyash](https://github.com/roxyash) | 538 | Core | 12 | 4 | 6 |
| 34 | [@TheStalin1](https://github.com/TheStalin1) | 536 | Core | 59 | 2 | 48 |
| 35 | [@Breakdownx](https://github.com/Breakdownx) | 529 | Core | 13 | 6 | 3 |
| 36 | [@c1osed1](https://github.com/c1osed1) | 524 | Core | 23 | 2 | – |
| 37 | [@weeik28](https://github.com/weeik28) | 498 | Core | 24 | 3 | 37 |
| 38 | [@thmoscow-byte](https://github.com/thmoscow-byte) | 478 | Core | 13 | 6 | 9 |
| 39 | [@linkoln-1](https://github.com/linkoln-1) | 474 | Core | 10 | 5 | – |
| 40 | [@letmehateu](https://github.com/letmehateu) | 446 | Core | 20 | 4 | – |
| 41 | [@ZHURIk29](https://github.com/ZHURIk29) | 440 | Core | 11 | 4 | 31 |
| 42 | [@MAKSIM496](https://github.com/MAKSIM496) | 409 | Core | 46 | 2 | – |
| 43 | [@CBEPX](https://github.com/CBEPX) | 409 | Core | 4 | 3 | 9 |
| 44 | [@Devilumen](https://github.com/Devilumen) | 403 | Core | 18 | 8 | 3 |
| 45 | [@atvrd](https://github.com/atvrd) | 402 | Core | 27 | 2 | 33 |
| 46 | [@oviron](https://github.com/oviron) | 393 | Core | 25 | 4 | 9 |
| 47 | [@govbss-spec](https://github.com/govbss-spec) | 369 | Core | 8 | 5 | 6 |
| 48 | [@Jevga22](https://github.com/Jevga22) | 367 | Core | 14 | 4 | 57 |
| 49 | [@kirrpletnev-svg](https://github.com/kirrpletnev-svg) | 362 | Core | 18 | 3 | 25 |
| 50 | [@egoritak](https://github.com/egoritak) | 335 | Core | 8 | 4 | – |
| 51 | [@RealMidnightman](https://github.com/RealMidnightman) | 325 | Core | 5 | 5 | – |
| 52 | [@LDY55](https://github.com/LDY55) | 324 | Core | 18 | 1 | 84 |
| 53 | [@shttrkk](https://github.com/shttrkk) | 309 | Core | 17 | 3 | 21 |
| 54 | [@larrymandes](https://github.com/larrymandes) | 292 | Regular | 19 | 1 | 29 |
| 55 | [@ded-achtung](https://github.com/ded-achtung) | 282 | Regular | 13 | 3 | – |
| 56 | [@waitmyhomie](https://github.com/waitmyhomie) | 269 | Regular | 9 | 1 | 34 |
| 57 | [@funkovx](https://github.com/funkovx) | 261 | Regular | 7 | 2 | – |
| 58 | [@Stolasbaby](https://github.com/Stolasbaby) | 251 | Regular | 13 | 4 | 6 |
| 59 | [@Ampermetorka](https://github.com/Ampermetorka) | 248 | Regular | 5 | 3 | – |
| 60 | [@Zeosp](https://github.com/Zeosp) | 243 | Regular | 10 | 3 | 50 |
| 61 | [@ixorium1337](https://github.com/ixorium1337) | 242 | Regular | 10 | 5 | – |
| 62 | [@adirov](https://github.com/adirov) | 228 | Regular | 4 | 3 | 3 |
| 63 | [@synt2x](https://github.com/synt2x) | 225 | Regular | 19 | 0 | 3 |
| 64 | [@TinyFrontier](https://github.com/TinyFrontier) | 225 | Regular | 3 | 3 | – |
| 65 | [@fondton](https://github.com/fondton) | 220 | Regular | 13 | 0 | 50 |
| 66 | [@starsinc1708](https://github.com/starsinc1708) | 211 | Regular | 54 | 0 | – |
| 67 | [@korolevpavel](https://github.com/korolevpavel) | 203 | Regular | 8 | 0 | – |
| 68 | [@MrJackcall](https://github.com/MrJackcall) | 201 | Regular | 32 | 1 | 18 |
| 69 | [@ballisarium](https://github.com/ballisarium) | 198 | Regular | 9 | 1 | – |
| 70 | [@tazhate](https://github.com/tazhate) | 193 | Regular | 57 | 0 | 12 |
| 71 | [@le-sanzhar](https://github.com/le-sanzhar) | 181 | Regular | 4 | 2 | 6 |
| 72 | [@abubakrmmarufov-tech](https://github.com/abubakrmmarufov-tech) | 175 | Regular | 10 | 1 | 3 |
| 73 | [@mrzavhorodnii](https://github.com/mrzavhorodnii) | 166 | Regular | 7 | 2 | – |
| 74 | [@vitalikgpt](https://github.com/vitalikgpt) | 165 | Regular | 8 | 1 | – |
| 75 | [@divefoojewi](https://github.com/divefoojewi) | 164 | Regular | 10 | 0 | 55 |
| 76 | [@viteax](https://github.com/viteax) | 162 | Regular | 10 | 1 | 10 |
| 77 | [@MrMeddox](https://github.com/MrMeddox) | 158 | Regular | 10 | 0 | – |
| 78 | [@addavriance](https://github.com/addavriance) | 150 | Regular | 2 | 2 | – |
| 79 | [@almostpriyansh](https://github.com/almostpriyansh) | 146 | Contributor | 6 | 0 | – |
| 80 | [@Vantorrr](https://github.com/Vantorrr) | 139 | Contributor | 15 | 1 | – |
| 81 | [@escloseeysss](https://github.com/escloseeysss) | 139 | Contributor | 7 | 1 | 24 |
| 82 | [@NoCodeBugsFree](https://github.com/NoCodeBugsFree) | 139 | Contributor | 5 | 1 | – |
| 83 | [@qobulovasror](https://github.com/qobulovasror) | 138 | Contributor | 4 | 1 | – |
| 84 | [@aghasigrigorian](https://github.com/aghasigrigorian) | 137 | Contributor | 8 | 0 | 6 |
| 85 | [@apolovenckov](https://github.com/apolovenckov) | 133 | Contributor | 16 | 0 | – |
| 86 | [@elaylama](https://github.com/elaylama) | 128 | Contributor | 9 | 1 | 3 |
| 87 | [@DemidPT](https://github.com/DemidPT) | 125 | Contributor | 2 | 2 | – |
| 88 | [@sashcheka](https://github.com/sashcheka) | 119 | Contributor | 11 | 0 | 3 |
| 89 | [@H6Whub](https://github.com/H6Whub) | 118 | Contributor | 7 | 0 | 12 |
| 90 | [@sozidatel](https://github.com/sozidatel) | 113 | Contributor | 8 | 0 | 25 |
| 91 | [@Igor-bite](https://github.com/Igor-bite) | 113 | Contributor | 2 | 1 | – |
| 92 | [@fizicore](https://github.com/fizicore) | 110 | Contributor | 4 | 1 | 51 |
| 93 | [@saidraxmonovumarbek](https://github.com/saidraxmonovumarbek) | 106 | Contributor | 5 | 1 | – |
| 94 | [@nikinamitech-cloud](https://github.com/nikinamitech-cloud) | 103 | Contributor | 3 | 1 | 3 |
| 95 | [@zweeltow](https://github.com/zweeltow) | 100 | Contributor | 3 | 1 | – |
| 96 | [@MakStashkevich](https://github.com/MakStashkevich) | 100 | Contributor | 5 | 0 | – |
| 97 | [@toolittlecakes](https://github.com/toolittlecakes) | 88 | Contributor | 5 | 0 | – |
| 98 | [@denis1011101](https://github.com/denis1011101) | 85 | Contributor | 3 | 1 | – |
| 99 | [@gar28502-cyber](https://github.com/gar28502-cyber) | 84 | Contributor | 6 | 0 | – |
| 100 | [@Reitar0](https://github.com/Reitar0) | 78 | Contributor | 9 | 1 | – |
| 101 | [@lickovan2](https://github.com/lickovan2) | 78 | Contributor | 3 | 2 | – |
| 102 | [@alexanderpavlov01-cyber](https://github.com/alexanderpavlov01-cyber) | 76 | Contributor | 12 | 0 | 26 |
| 103 | [@citr00n](https://github.com/citr00n) | 75 | Contributor | 9 | 0 | 13 |
| 104 | [@tkorsi](https://github.com/tkorsi) | 75 | Contributor | 1 | 1 | – |
| 105 | [@Jiniys05](https://github.com/Jiniys05) | 73 | Contributor | 19 | 1 | – |
| 106 | [@Anton-Pankratov](https://github.com/Anton-Pankratov) | 72 | Contributor | 3 | 0 | 6 |
| 107 | [@Hqzdev](https://github.com/Hqzdev) | 66 | Contributor | 5 | 1 | – |
| 108 | [@niikmynick](https://github.com/niikmynick) | 65 | Contributor | 6 | 1 | – |
| 109 | [@EgoroffSoft](https://github.com/EgoroffSoft) | 64 | Contributor | 12 | 0 | 6 |
| 110 | [@Jamshid0601](https://github.com/Jamshid0601) | 62 | Contributor | 5 | 2 | – |
| 111 | [@vexi1es](https://github.com/vexi1es) | 60 | Contributor | 3 | 0 | – |
| 112 | [@EF-Code](https://github.com/EF-Code) | 57 | Contributor | 7 | 0 | – |
| 113 | [@pliseroid-glitch](https://github.com/pliseroid-glitch) | 53 | Contributor | 5 | 0 | 3 |
| 114 | [@tmlxrd](https://github.com/tmlxrd) | 50 | Contributor | 1 | 0 | 25 |
| 115 | [@bozzhik](https://github.com/bozzhik) | 50 | Contributor | 2 | 0 | – |
| 116 | [@Nel1r](https://github.com/Nel1r) | 48 | Newcomer | 16 | 1 | – |
| 117 | [@polikhronidi](https://github.com/polikhronidi) | 44 | Newcomer | 7 | 0 | 9 |
| 118 | [@goufon](https://github.com/goufon) | 44 | Newcomer | 2 | 1 | 3 |
| 119 | [@maximivanow2000-tech](https://github.com/maximivanow2000-tech) | 40 | Newcomer | 3 | 0 | 9 |
| 120 | [@offkoenig](https://github.com/offkoenig) | 35 | Newcomer | 2 | 0 | – |
| 121 | [@hycosi](https://github.com/hycosi) | 35 | Newcomer | 2 | 0 | – |
| 122 | [@githuber632](https://github.com/githuber632) | 31 | Newcomer | 8 | 0 | – |
| 123 | [@maximlafe](https://github.com/maximlafe) | 31 | Newcomer | 2 | 0 | 3 |
| 124 | [@andrewpozdnakov7-jpg](https://github.com/andrewpozdnakov7-jpg) | 31 | Newcomer | 2 | 0 | 3 |
| 125 | [@kesha1225](https://github.com/kesha1225) | 29 | Newcomer | 5 | 0 | – |
| 126 | [@c4tn0ir](https://github.com/c4tn0ir) | 29 | Newcomer | 5 | 0 | – |
| 127 | [@kellodori1](https://github.com/kellodori1) | 29 | Newcomer | 3 | 0 | 6 |
| 128 | [@Shilmoon](https://github.com/Shilmoon) | 28 | Newcomer | 2 | 0 | – |
| 129 | [@morodima465-droid](https://github.com/morodima465-droid) | 28 | Newcomer | 7 | 0 | – |
| 130 | [@0443n](https://github.com/0443n) | 26 | Newcomer | 4 | 0 | – |
| 131 | [@aaaa24](https://github.com/aaaa24) | 26 | Newcomer | 4 | 0 | – |
| 132 | [@chentyke](https://github.com/chentyke) | 25 | Newcomer | 1 | 0 | – |
| 133 | [@elbekayibov-web](https://github.com/elbekayibov-web) | 25 | Newcomer | 1 | 0 | – |
| 134 | [@voropaevv](https://github.com/voropaevv) | 25 | Newcomer | 1 | 0 | – |
| 135 | [@ghostoftheeleven](https://github.com/ghostoftheeleven) | 25 | Newcomer | 1 | 0 | – |
| 136 | [@robotandrey](https://github.com/robotandrey) | 23 | Newcomer | 3 | 0 | – |
| 137 | [@veniamin-tsaryuk-kowalt](https://github.com/veniamin-tsaryuk-kowalt) | 21 | Newcomer | 6 | 0 | 3 |
| 138 | [@Sdravstvuite](https://github.com/Sdravstvuite) | 21 | Newcomer | 1 | 0 | 18 |
| 139 | [@jabrailkhalil](https://github.com/jabrailkhalil) | 19 | Newcomer | 4 | 0 | – |
| 140 | [@Scvairy](https://github.com/Scvairy) | 16 | Newcomer | 3 | 0 | – |
| 141 | [@cardanobuybot](https://github.com/cardanobuybot) | 16 | Newcomer | 2 | 0 | 3 |
| 142 | [@Ratiug-99](https://github.com/Ratiug-99) | 15 | Newcomer | 1 | 0 | – |
| 143 | [@melonqww](https://github.com/melonqww) | 15 | Newcomer | 1 | 0 | – |
| 144 | [@Raimbek-pro](https://github.com/Raimbek-pro) | 13 | Newcomer | 3 | 0 | – |
| 145 | [@Zero-Fetique](https://github.com/Zero-Fetique) | 13 | Newcomer | 2 | 0 | – |
| 146 | [@muurakami](https://github.com/muurakami) | 13 | Newcomer | 2 | 0 | – |
| 147 | [@Chr0mat1x](https://github.com/Chr0mat1x) | 13 | Newcomer | 2 | 0 | – |
| 148 | [@xOrb1t](https://github.com/xOrb1t) | 12 | Newcomer | 4 | 0 | – |
| 149 | [@Anton4ikk](https://github.com/Anton4ikk) | 10 | Newcomer | 1 | 0 | – |
| 150 | [@bw496915-cmyk](https://github.com/bw496915-cmyk) | 10 | Newcomer | 1 | 0 | – |
| 151 | [@st3ffix](https://github.com/st3ffix) | 10 | Newcomer | 1 | 0 | – |
| 152 | [@Aerennel](https://github.com/Aerennel) | 10 | Newcomer | 1 | 0 | – |
| 153 | [@canyalyad-svg](https://github.com/canyalyad-svg) | 10 | Newcomer | 1 | 0 | – |
| 154 | [@alexandrkarachyov-beep](https://github.com/alexandrkarachyov-beep) | 10 | Newcomer | 1 | 0 | – |
| 155 | [@ok32](https://github.com/ok32) | 10 | Newcomer | 1 | 0 | – |
| 156 | [@Just9120](https://github.com/Just9120) | 10 | Newcomer | 1 | 0 | – |
| 157 | [@vezmenov](https://github.com/vezmenov) | 10 | Newcomer | 1 | 0 | – |
| 158 | [@AlexandrBaranov7](https://github.com/AlexandrBaranov7) | 9 | Newcomer | 3 | 0 | – |
| 159 | [@gistrec](https://github.com/gistrec) | 9 | Newcomer | 3 | 0 | – |
| 160 | [@Shk337](https://github.com/Shk337) | 6 | Newcomer | 2 | 0 | – |
| 161 | [@Volodymyr4K](https://github.com/Volodymyr4K) | 6 | Newcomer | 2 | 0 | – |
| 162 | [@expl9dE](https://github.com/expl9dE) | 6 | Newcomer | 1 | 0 | 3 |
| 163 | [@Saidkamron123](https://github.com/Saidkamron123) | 6 | Newcomer | 2 | 0 | – |
| 164 | [@Andyov0](https://github.com/Andyov0) | 6 | Newcomer | 1 | 0 | 3 |
| 165 | [@sozdatel3](https://github.com/sozdatel3) | 3 | Newcomer | 1 | 0 | – |
| 166 | [@sequoiatreeseed](https://github.com/sequoiatreeseed) | 3 | Newcomer | 1 | 0 | – |
| 167 | [@sergey-hack](https://github.com/sergey-hack) | 3 | Newcomer | 1 | 0 | – |
| 168 | [@daniil161ru](https://github.com/daniil161ru) | 3 | Newcomer | 1 | 0 | – |
| 169 | [@pepelaz1](https://github.com/pepelaz1) | 3 | Newcomer | 1 | 0 | – |
| 170 | [@speech115](https://github.com/speech115) | 3 | Newcomer | 1 | 0 | – |
| 171 | [@AlDtoll](https://github.com/AlDtoll) | 3 | Newcomer | 1 | 0 | – |
| 172 | [@Kapuletti27](https://github.com/Kapuletti27) | 3 | Newcomer | 1 | 0 | – |
| 173 | [@HsEarth](https://github.com/HsEarth) | 3 | Newcomer | 1 | 0 | – |
| 174 | [@abvgzxn](https://github.com/abvgzxn) | 3 | Newcomer | 1 | 0 | – |
| 175 | [@07MAXQ](https://github.com/07MAXQ) | 2 | Newcomer | 1 | 0 | – |
