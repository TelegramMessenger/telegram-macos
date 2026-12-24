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
| 1 🥇 | [@PeterTokmakov](https://github.com/PeterTokmakov) | 7267 | Legend | 351 | 86 | 1309 |
| 2 🥈 | [@kremnyi](https://github.com/kremnyi) | 7212 | Legend | 678 | 72 | 70 |
| 3 🥉 | [@akamevsworld](https://github.com/akamevsworld) | 7130 | Legend | 327 | 59 | 3431 |
| 4 | [@idkemty](https://github.com/idkemty) | 5045 | Legend | 384 | 30 | 319 |
| 5 | [@lexeler](https://github.com/lexeler) | 4548 | Legend | 66 | 51 | 18 |
| 6 | [@DanielLetto2020](https://github.com/DanielLetto2020) | 3566 | Legend | 77 | 28 | 2133 |
| 7 | [@vedma1337](https://github.com/vedma1337) | 3082 | Legend | 105 | 24 | 614 |
| 8 | [@lincoln-study](https://github.com/lincoln-study) | 2959 | Legend | 59 | 38 | 50 |
| 9 | [@MYRSGRAL](https://github.com/MYRSGRAL) | 2389 | Legend | 139 | 41 | 452 |
| 10 | [@Stognushenko12](https://github.com/Stognushenko12) | 2097 | Legend | 65 | 23 | – |
| 11 | [@savvax](https://github.com/savvax) | 2022 | Legend | 48 | 18 | 96 |
| 12 | [@set-night](https://github.com/set-night) | 1859 | Legend | 62 | 10 | 334 |
| 13 | [@Zhelobov](https://github.com/Zhelobov) | 1730 | Legend | 68 | 42 | 9 |
| 14 | [@markovvii](https://github.com/markovvii) | 1729 | Legend | 40 | 15 | 121 |
| 15 | [@Alkury](https://github.com/Alkury) | 1590 | Legend | 52 | 10 | 108 |
| 16 | [@null-nick](https://github.com/null-nick) | 1449 | Legend | 90 | 12 | 6 |
| 17 | [@farmneft](https://github.com/farmneft) | 1449 | Legend | 55 | 21 | 346 |
| 18 | [@CBEPX](https://github.com/CBEPX) | 1422 | Legend | 23 | 14 | 9 |
| 19 | [@4RH1T3CT0R7](https://github.com/4RH1T3CT0R7) | 1396 | Legend | 33 | 11 | 80 |
| 20 | [@null00x](https://github.com/null00x) | 1395 | Legend | 27 | 14 | 353 |
| 21 | [@scarexx](https://github.com/scarexx) | 1171 | Legend | 45 | 15 | 154 |
| 22 | [@TysikGG](https://github.com/TysikGG) | 1038 | Legend | 60 | 10 | 150 |
| 23 | [@yakushevhk](https://github.com/yakushevhk) | 1032 | Legend | 65 | 5 | 243 |
| 24 | [@Asofwar](https://github.com/Asofwar) | 1027 | Legend | 27 | 6 | 227 |
| 25 | [@roxyash](https://github.com/roxyash) | 913 | Legend | 17 | 9 | 6 |
| 26 | [@Jevga22](https://github.com/Jevga22) | 887 | Legend | 27 | 9 | 57 |
| 27 | [@linkoln-1](https://github.com/linkoln-1) | 874 | Legend | 18 | 9 | – |
| 28 | [@Breakdownx](https://github.com/Breakdownx) | 851 | Legend | 21 | 10 | 12 |
| 29 | [@fizicore](https://github.com/fizicore) | 810 | Legend | 14 | 11 | 51 |
| 30 | [@ludislav](https://github.com/ludislav) | 789 | Legend | 25 | 5 | 30 |
| 31 | [@egoritak](https://github.com/egoritak) | 786 | Legend | 16 | 9 | – |
| 32 | [@Sspozi](https://github.com/Sspozi) | 759 | Legend | 22 | 7 | – |
| 33 | [@ZHURIk29](https://github.com/ZHURIk29) | 753 | Legend | 16 | 8 | 31 |
| 34 | [@DanyXC01](https://github.com/DanyXC01) | 752 | Legend | 26 | 4 | – |
| 35 | [@alemxaknazarov](https://github.com/alemxaknazarov) | 684 | Legend | 17 | 5 | 199 |
| 36 | [@vanulkins](https://github.com/vanulkins) | 650 | Legend | 39 | 1 | – |
| 37 | [@Ampermetorka](https://github.com/Ampermetorka) | 622 | Legend | 11 | 7 | – |
| 38 | [@TheStalin1](https://github.com/TheStalin1) | 611 | Legend | 60 | 3 | 48 |
| 39 | [@thmoscow-byte](https://github.com/thmoscow-byte) | 604 | Legend | 16 | 7 | 9 |
| 40 | [@zetgame123](https://github.com/zetgame123) | 601 | Legend | 32 | 2 | 143 |
| 41 | [@BayDACK777](https://github.com/BayDACK777) | 601 | Legend | 14 | 9 | 3 |
| 42 | [@Radomir-Aksenenko](https://github.com/Radomir-Aksenenko) | 594 | Core | 14 | 4 | 314 |
| 43 | [@v0id-core](https://github.com/v0id-core) | 576 | Core | 27 | 4 | 16 |
| 44 | [@adirov](https://github.com/adirov) | 566 | Core | 8 | 6 | 3 |
| 45 | [@Devilumen](https://github.com/Devilumen) | 528 | Core | 20 | 10 | 3 |
| 46 | [@c1osed1](https://github.com/c1osed1) | 524 | Core | 23 | 2 | – |
| 47 | [@TinyFrontier](https://github.com/TinyFrontier) | 500 | Core | 8 | 6 | – |
| 48 | [@weeik28](https://github.com/weeik28) | 498 | Core | 24 | 3 | 37 |
| 49 | [@letmehateu](https://github.com/letmehateu) | 446 | Core | 20 | 4 | – |
| 50 | [@RealMidnightman](https://github.com/RealMidnightman) | 413 | Core | 9 | 5 | – |
| 51 | [@MAKSIM496](https://github.com/MAKSIM496) | 409 | Core | 46 | 2 | – |
| 52 | [@atvrd](https://github.com/atvrd) | 402 | Core | 27 | 2 | 33 |
| 53 | [@oviron](https://github.com/oviron) | 393 | Core | 25 | 4 | 9 |
| 54 | [@govbss-spec](https://github.com/govbss-spec) | 369 | Core | 8 | 5 | 6 |
| 55 | [@kirrpletnev-svg](https://github.com/kirrpletnev-svg) | 362 | Core | 18 | 3 | 25 |
| 56 | [@apolovenckov](https://github.com/apolovenckov) | 334 | Core | 22 | 1 | – |
| 57 | [@larrymandes](https://github.com/larrymandes) | 330 | Core | 20 | 1 | 29 |
| 58 | [@korolevpavel](https://github.com/korolevpavel) | 329 | Core | 15 | 0 | 6 |
| 59 | [@LDY55](https://github.com/LDY55) | 324 | Core | 18 | 1 | 84 |
| 60 | [@shttrkk](https://github.com/shttrkk) | 309 | Core | 17 | 3 | 21 |
| 61 | [@waitmyhomie](https://github.com/waitmyhomie) | 294 | Regular | 10 | 1 | 34 |
| 62 | [@Zeosp](https://github.com/Zeosp) | 293 | Regular | 12 | 3 | 50 |
| 63 | [@ded-achtung](https://github.com/ded-achtung) | 291 | Regular | 14 | 3 | – |
| 64 | [@DemidPT](https://github.com/DemidPT) | 275 | Regular | 4 | 4 | – |
| 65 | [@funkovx](https://github.com/funkovx) | 271 | Regular | 8 | 2 | – |
| 66 | [@Stolasbaby](https://github.com/Stolasbaby) | 251 | Regular | 13 | 4 | 6 |
| 67 | [@ixorium1337](https://github.com/ixorium1337) | 242 | Regular | 10 | 5 | – |
| 68 | [@bozzhik](https://github.com/bozzhik) | 228 | Regular | 7 | 2 | 3 |
| 69 | [@aghasigrigorian](https://github.com/aghasigrigorian) | 228 | Regular | 12 | 0 | 9 |
| 70 | [@Igor-bite](https://github.com/Igor-bite) | 226 | Regular | 4 | 2 | – |
| 71 | [@synt2x](https://github.com/synt2x) | 225 | Regular | 19 | 0 | 3 |
| 72 | [@fondton](https://github.com/fondton) | 220 | Regular | 13 | 0 | 50 |
| 73 | [@starsinc1708](https://github.com/starsinc1708) | 211 | Regular | 54 | 0 | – |
| 74 | [@le-sanzhar](https://github.com/le-sanzhar) | 209 | Regular | 5 | 2 | 9 |
| 75 | [@MrJackcall](https://github.com/MrJackcall) | 201 | Regular | 32 | 1 | 18 |
| 76 | [@ballisarium](https://github.com/ballisarium) | 198 | Regular | 9 | 1 | – |
| 77 | [@tazhate](https://github.com/tazhate) | 193 | Regular | 57 | 0 | 12 |
| 78 | [@NoCodeBugsFree](https://github.com/NoCodeBugsFree) | 189 | Regular | 6 | 2 | – |
| 79 | [@abubakrmmarufov-tech](https://github.com/abubakrmmarufov-tech) | 175 | Regular | 10 | 1 | 3 |
| 80 | [@mrzavhorodnii](https://github.com/mrzavhorodnii) | 166 | Regular | 7 | 2 | – |
| 81 | [@vitalikgpt](https://github.com/vitalikgpt) | 165 | Regular | 8 | 1 | – |
| 82 | [@divefoojewi](https://github.com/divefoojewi) | 164 | Regular | 10 | 0 | 55 |
| 83 | [@viteax](https://github.com/viteax) | 162 | Regular | 10 | 1 | 10 |
| 84 | [@MrMeddox](https://github.com/MrMeddox) | 158 | Regular | 10 | 0 | – |
| 85 | [@addavriance](https://github.com/addavriance) | 150 | Regular | 2 | 2 | – |
| 86 | [@almostpriyansh](https://github.com/almostpriyansh) | 146 | Contributor | 6 | 0 | – |
| 87 | [@artembyblik337](https://github.com/artembyblik337) | 143 | Contributor | 8 | 0 | – |
| 88 | [@toolittlecakes](https://github.com/toolittlecakes) | 141 | Contributor | 7 | 0 | – |
| 89 | [@Vantorrr](https://github.com/Vantorrr) | 139 | Contributor | 15 | 1 | – |
| 90 | [@escloseeysss](https://github.com/escloseeysss) | 139 | Contributor | 7 | 1 | 24 |
| 91 | [@qobulovasror](https://github.com/qobulovasror) | 138 | Contributor | 4 | 1 | – |
| 92 | [@elaylama](https://github.com/elaylama) | 128 | Contributor | 9 | 1 | 3 |
| 93 | [@nikinamitech-cloud](https://github.com/nikinamitech-cloud) | 128 | Contributor | 4 | 1 | 3 |
| 94 | [@vezmenov](https://github.com/vezmenov) | 123 | Contributor | 3 | 1 | – |
| 95 | [@sashcheka](https://github.com/sashcheka) | 119 | Contributor | 11 | 0 | 3 |
| 96 | [@H6Whub](https://github.com/H6Whub) | 118 | Contributor | 7 | 0 | 12 |
| 97 | [@ghostoftheeleven](https://github.com/ghostoftheeleven) | 116 | Contributor | 3 | 1 | 3 |
| 98 | [@sozidatel](https://github.com/sozidatel) | 113 | Contributor | 8 | 0 | 25 |
| 99 | [@Chr0mat1x](https://github.com/Chr0mat1x) | 113 | Contributor | 4 | 1 | – |
| 100 | [@saidraxmonovumarbek](https://github.com/saidraxmonovumarbek) | 106 | Contributor | 5 | 1 | – |
| 101 | [@zweeltow](https://github.com/zweeltow) | 100 | Contributor | 3 | 1 | – |
| 102 | [@MakStashkevich](https://github.com/MakStashkevich) | 100 | Contributor | 5 | 0 | – |
| 103 | [@vexi1es](https://github.com/vexi1es) | 98 | Contributor | 4 | 0 | – |
| 104 | [@lickovan2](https://github.com/lickovan2) | 94 | Contributor | 6 | 2 | – |
| 105 | [@abvgzxn](https://github.com/abvgzxn) | 93 | Contributor | 3 | 1 | – |
| 106 | [@denis1011101](https://github.com/denis1011101) | 85 | Contributor | 3 | 1 | – |
| 107 | [@gar28502-cyber](https://github.com/gar28502-cyber) | 84 | Contributor | 6 | 0 | – |
| 108 | [@Pilot767](https://github.com/Pilot767) | 83 | Contributor | 4 | 0 | – |
| 109 | [@Reitar0](https://github.com/Reitar0) | 78 | Contributor | 9 | 1 | – |
| 110 | [@alexanderpavlov01-cyber](https://github.com/alexanderpavlov01-cyber) | 76 | Contributor | 12 | 0 | 26 |
| 111 | [@citr00n](https://github.com/citr00n) | 75 | Contributor | 9 | 0 | 13 |
| 112 | [@tkorsi](https://github.com/tkorsi) | 75 | Contributor | 1 | 1 | – |
| 113 | [@elbekayibov-web](https://github.com/elbekayibov-web) | 75 | Contributor | 2 | 1 | – |
| 114 | [@Jiniys05](https://github.com/Jiniys05) | 73 | Contributor | 19 | 1 | – |
| 115 | [@Anton-Pankratov](https://github.com/Anton-Pankratov) | 72 | Contributor | 3 | 0 | 6 |
| 116 | [@Hqzdev](https://github.com/Hqzdev) | 66 | Contributor | 5 | 1 | – |
| 117 | [@KLFzx](https://github.com/KLFzx) | 66 | Contributor | 2 | 0 | 3 |
| 118 | [@niikmynick](https://github.com/niikmynick) | 65 | Contributor | 6 | 1 | – |
| 119 | [@melonqww](https://github.com/melonqww) | 65 | Contributor | 2 | 1 | – |
| 120 | [@EgoroffSoft](https://github.com/EgoroffSoft) | 64 | Contributor | 12 | 0 | 6 |
| 121 | [@Zebatuq](https://github.com/Zebatuq) | 63 | Contributor | 2 | 0 | – |
| 122 | [@Jamshid0601](https://github.com/Jamshid0601) | 62 | Contributor | 5 | 2 | – |
| 123 | [@EF-Code](https://github.com/EF-Code) | 57 | Contributor | 7 | 0 | – |
| 124 | [@pliseroid-glitch](https://github.com/pliseroid-glitch) | 53 | Contributor | 5 | 0 | 3 |
| 125 | [@tmlxrd](https://github.com/tmlxrd) | 50 | Contributor | 1 | 0 | 25 |
| 126 | [@Nel1r](https://github.com/Nel1r) | 48 | Newcomer | 16 | 1 | – |
| 127 | [@polikhronidi](https://github.com/polikhronidi) | 44 | Newcomer | 7 | 0 | 9 |
| 128 | [@goufon](https://github.com/goufon) | 44 | Newcomer | 2 | 1 | 3 |
| 129 | [@maximivanow2000-tech](https://github.com/maximivanow2000-tech) | 40 | Newcomer | 3 | 0 | 9 |
| 130 | [@offkoenig](https://github.com/offkoenig) | 35 | Newcomer | 2 | 0 | – |
| 131 | [@hycosi](https://github.com/hycosi) | 35 | Newcomer | 2 | 0 | – |
| 132 | [@07MAXQ](https://github.com/07MAXQ) | 34 | Newcomer | 3 | 0 | – |
| 133 | [@kellodori1](https://github.com/kellodori1) | 33 | Newcomer | 4 | 0 | 6 |
| 134 | [@githuber632](https://github.com/githuber632) | 31 | Newcomer | 8 | 0 | – |
| 135 | [@maximlafe](https://github.com/maximlafe) | 31 | Newcomer | 2 | 0 | 3 |
| 136 | [@andrewpozdnakov7-jpg](https://github.com/andrewpozdnakov7-jpg) | 31 | Newcomer | 2 | 0 | 3 |
| 137 | [@kesha1225](https://github.com/kesha1225) | 29 | Newcomer | 5 | 0 | – |
| 138 | [@c4tn0ir](https://github.com/c4tn0ir) | 29 | Newcomer | 5 | 0 | – |
| 139 | [@Shilmoon](https://github.com/Shilmoon) | 28 | Newcomer | 2 | 0 | – |
| 140 | [@morodima465-droid](https://github.com/morodima465-droid) | 28 | Newcomer | 7 | 0 | – |
| 141 | [@0443n](https://github.com/0443n) | 26 | Newcomer | 4 | 0 | – |
| 142 | [@aaaa24](https://github.com/aaaa24) | 26 | Newcomer | 4 | 0 | – |
| 143 | [@chentyke](https://github.com/chentyke) | 25 | Newcomer | 1 | 0 | – |
| 144 | [@voropaevv](https://github.com/voropaevv) | 25 | Newcomer | 1 | 0 | – |
| 145 | [@robotandrey](https://github.com/robotandrey) | 23 | Newcomer | 3 | 0 | – |
| 146 | [@expl9dE](https://github.com/expl9dE) | 21 | Newcomer | 2 | 0 | 3 |
| 147 | [@veniamin-tsaryuk-kowalt](https://github.com/veniamin-tsaryuk-kowalt) | 21 | Newcomer | 6 | 0 | 3 |
| 148 | [@Sdravstvuite](https://github.com/Sdravstvuite) | 21 | Newcomer | 1 | 0 | 18 |
| 149 | [@jabrailkhalil](https://github.com/jabrailkhalil) | 19 | Newcomer | 4 | 0 | – |
| 150 | [@Scvairy](https://github.com/Scvairy) | 16 | Newcomer | 3 | 0 | – |
| 151 | [@cardanobuybot](https://github.com/cardanobuybot) | 16 | Newcomer | 2 | 0 | 3 |
| 152 | [@Ratiug-99](https://github.com/Ratiug-99) | 15 | Newcomer | 1 | 0 | – |
| 153 | [@Raimbek-pro](https://github.com/Raimbek-pro) | 13 | Newcomer | 3 | 0 | – |
| 154 | [@Zero-Fetique](https://github.com/Zero-Fetique) | 13 | Newcomer | 2 | 0 | – |
| 155 | [@muurakami](https://github.com/muurakami) | 13 | Newcomer | 2 | 0 | – |
| 156 | [@AlDtoll](https://github.com/AlDtoll) | 13 | Newcomer | 2 | 0 | – |
| 157 | [@xOrb1t](https://github.com/xOrb1t) | 12 | Newcomer | 4 | 0 | – |
| 158 | [@Anton4ikk](https://github.com/Anton4ikk) | 10 | Newcomer | 1 | 0 | – |
| 159 | [@bw496915-cmyk](https://github.com/bw496915-cmyk) | 10 | Newcomer | 1 | 0 | – |
| 160 | [@st3ffix](https://github.com/st3ffix) | 10 | Newcomer | 1 | 0 | – |
| 161 | [@Aerennel](https://github.com/Aerennel) | 10 | Newcomer | 1 | 0 | – |
| 162 | [@canyalyad-svg](https://github.com/canyalyad-svg) | 10 | Newcomer | 1 | 0 | – |
| 163 | [@alexandrkarachyov-beep](https://github.com/alexandrkarachyov-beep) | 10 | Newcomer | 1 | 0 | – |
| 164 | [@ok32](https://github.com/ok32) | 10 | Newcomer | 1 | 0 | – |
| 165 | [@Just9120](https://github.com/Just9120) | 10 | Newcomer | 1 | 0 | – |
| 166 | [@AlexandrBaranov7](https://github.com/AlexandrBaranov7) | 9 | Newcomer | 3 | 0 | – |
| 167 | [@gistrec](https://github.com/gistrec) | 9 | Newcomer | 3 | 0 | – |
| 168 | [@Shk337](https://github.com/Shk337) | 6 | Newcomer | 2 | 0 | – |
| 169 | [@Volodymyr4K](https://github.com/Volodymyr4K) | 6 | Newcomer | 2 | 0 | – |
| 170 | [@Saidkamron123](https://github.com/Saidkamron123) | 6 | Newcomer | 2 | 0 | – |
| 171 | [@Andyov0](https://github.com/Andyov0) | 6 | Newcomer | 1 | 0 | 3 |
| 172 | [@sozdatel3](https://github.com/sozdatel3) | 3 | Newcomer | 1 | 0 | – |
| 173 | [@sequoiatreeseed](https://github.com/sequoiatreeseed) | 3 | Newcomer | 1 | 0 | – |
| 174 | [@sergey-hack](https://github.com/sergey-hack) | 3 | Newcomer | 1 | 0 | – |
| 175 | [@daniil161ru](https://github.com/daniil161ru) | 3 | Newcomer | 1 | 0 | – |
| 176 | [@pepelaz1](https://github.com/pepelaz1) | 3 | Newcomer | 1 | 0 | – |
| 177 | [@speech115](https://github.com/speech115) | 3 | Newcomer | 1 | 0 | – |
| 178 | [@Kapuletti27](https://github.com/Kapuletti27) | 3 | Newcomer | 1 | 0 | – |
| 179 | [@HsEarth](https://github.com/HsEarth) | 3 | Newcomer | 1 | 0 | – |
