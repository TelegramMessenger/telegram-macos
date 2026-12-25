# Leaderboard

Points reward how hard a task is and how good the work is, not how many lines it changes. Pull requests count in all three repositories: [telegram-macos](https://github.com/TelegramMessenger/telegram-macos/pulls) (branch `loom`), the [Loom](https://github.com/TelegramMessenger/Loom/pulls) engine (branch `main`) and our [GPUI](https://github.com/TelegramMessenger/gpui/pulls) fork (branch `telegram`). Tasks that bring the full app to Linux and Windows come first.

## 🏆 Prize

At the end of the season:

- **1st place** wins the collectible Telegram gift [Resistance Dog #11655](https://t.me/nft/ResistanceDog-11655).
- **2nd to 5th place** each win a collectible **Bling Binky** gift.

The first season ends when the full app runs on Linux and Windows without the separate client in `tools/portable-client`, and that folder is gone. [The task list](https://github.com/TelegramMessenger/telegram-macos/issues/1244) holds only what this needs. There is no fixed date; maintainers announce the end here and in the repository.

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
| 1 🥇 | [@lexeler](https://github.com/lexeler) | 12366 | Legend | 175 | 116 | 1382 |
| 2 🥈 | [@kremnyi](https://github.com/kremnyi) | 10488 | Legend | 727 | 108 | 270 |
| 3 🥉 | [@PeterTokmakov](https://github.com/PeterTokmakov) | 7916 | Legend | 376 | 89 | 1309 |
| 4 | [@akamevsworld](https://github.com/akamevsworld) | 7528 | Legend | 348 | 61 | 3431 |
| 5 | [@vedma1337](https://github.com/vedma1337) | 5133 | Legend | 148 | 37 | 930 |
| 6 | [@idkemty](https://github.com/idkemty) | 5045 | Legend | 384 | 30 | 319 |
| 7 | [@lincoln-study](https://github.com/lincoln-study) | 4901 | Legend | 87 | 59 | 75 |
| 8 | [@DanielLetto2020](https://github.com/DanielLetto2020) | 3717 | Legend | 80 | 29 | 2133 |
| 9 | [@savvax](https://github.com/savvax) | 3525 | Legend | 70 | 33 | 146 |
| 10 | [@markovvii](https://github.com/markovvii) | 3217 | Legend | 57 | 31 | 221 |
| 11 | [@MYRSGRAL](https://github.com/MYRSGRAL) | 2536 | Legend | 149 | 41 | 452 |
| 12 | [@Stognushenko12](https://github.com/Stognushenko12) | 2347 | Legend | 72 | 26 | – |
| 13 | [@Jevga22](https://github.com/Jevga22) | 2285 | Legend | 54 | 20 | 57 |
| 14 | [@adirov](https://github.com/adirov) | 2118 | Legend | 30 | 20 | 228 |
| 15 | [@set-night](https://github.com/set-night) | 2109 | Legend | 73 | 11 | 334 |
| 16 | [@fizicore](https://github.com/fizicore) | 2035 | Legend | 39 | 22 | 51 |
| 17 | [@CBEPX](https://github.com/CBEPX) | 2004 | Legend | 33 | 19 | 12 |
| 18 | [@Alkury](https://github.com/Alkury) | 1878 | Legend | 55 | 12 | 108 |
| 19 | [@korolevpavel](https://github.com/korolevpavel) | 1799 | Legend | 79 | 6 | 106 |
| 20 | [@Zhelobov](https://github.com/Zhelobov) | 1730 | Legend | 68 | 42 | 9 |
| 21 | [@Breakdownx](https://github.com/Breakdownx) | 1675 | Legend | 44 | 19 | 18 |
| 22 | [@null00x](https://github.com/null00x) | 1645 | Legend | 31 | 17 | 353 |
| 23 | [@shttrkk](https://github.com/shttrkk) | 1588 | Legend | 45 | 16 | 21 |
| 24 | [@scarexx](https://github.com/scarexx) | 1555 | Legend | 57 | 18 | 154 |
| 25 | [@Ampermetorka](https://github.com/Ampermetorka) | 1545 | Legend | 28 | 17 | – |
| 26 | [@TinyFrontier](https://github.com/TinyFrontier) | 1481 | Legend | 22 | 15 | – |
| 27 | [@4RH1T3CT0R7](https://github.com/4RH1T3CT0R7) | 1471 | Legend | 34 | 12 | 80 |
| 28 | [@null-nick](https://github.com/null-nick) | 1449 | Legend | 90 | 12 | 6 |
| 29 | [@farmneft](https://github.com/farmneft) | 1449 | Legend | 55 | 21 | 346 |
| 30 | [@roxyash](https://github.com/roxyash) | 1352 | Legend | 24 | 12 | 6 |
| 31 | [@Pilot767](https://github.com/Pilot767) | 1272 | Legend | 21 | 13 | 100 |
| 32 | [@bozzhik](https://github.com/bozzhik) | 1242 | Legend | 23 | 12 | 103 |
| 33 | [@ZHURIk29](https://github.com/ZHURIk29) | 1197 | Legend | 25 | 12 | 31 |
| 34 | [@amrual](https://github.com/amrual) | 1195 | Legend | 27 | 6 | 191 |
| 35 | [@linkoln-1](https://github.com/linkoln-1) | 1175 | Legend | 21 | 11 | 38 |
| 36 | [@le-sanzhar](https://github.com/le-sanzhar) | 1161 | Legend | 17 | 10 | 259 |
| 37 | [@TysikGG](https://github.com/TysikGG) | 1038 | Legend | 60 | 10 | 150 |
| 38 | [@yakushevhk](https://github.com/yakushevhk) | 1032 | Legend | 65 | 5 | 243 |
| 39 | [@Asofwar](https://github.com/Asofwar) | 1027 | Legend | 27 | 6 | 227 |
| 40 | [@egoritak](https://github.com/egoritak) | 1025 | Legend | 22 | 10 | – |
| 41 | [@Radomir-Aksenenko](https://github.com/Radomir-Aksenenko) | 1022 | Legend | 27 | 8 | 314 |
| 42 | [@Zeosp](https://github.com/Zeosp) | 868 | Legend | 20 | 8 | 50 |
| 43 | [@thmoscow-byte](https://github.com/thmoscow-byte) | 842 | Legend | 20 | 10 | 9 |
| 44 | [@vezmenov](https://github.com/vezmenov) | 825 | Legend | 22 | 6 | – |
| 45 | [@v0id-core](https://github.com/v0id-core) | 814 | Legend | 35 | 6 | 16 |
| 46 | [@Sspozi](https://github.com/Sspozi) | 797 | Legend | 23 | 7 | – |
| 47 | [@ludislav](https://github.com/ludislav) | 789 | Legend | 25 | 5 | 30 |
| 48 | [@DanyXC01](https://github.com/DanyXC01) | 752 | Legend | 26 | 4 | – |
| 49 | [@prorok210](https://github.com/prorok210) | 713 | Legend | 13 | 10 | – |
| 50 | [@apolovenckov](https://github.com/apolovenckov) | 708 | Legend | 34 | 1 | – |
| 51 | [@TheStalin1](https://github.com/TheStalin1) | 697 | Legend | 63 | 3 | 48 |
| 52 | [@alemxaknazarov](https://github.com/alemxaknazarov) | 684 | Legend | 17 | 5 | 199 |
| 53 | [@lickovan2](https://github.com/lickovan2) | 658 | Legend | 15 | 8 | – |
| 54 | [@govbss-spec](https://github.com/govbss-spec) | 657 | Legend | 16 | 7 | 6 |
| 55 | [@vanulkins](https://github.com/vanulkins) | 650 | Legend | 39 | 1 | – |
| 56 | [@BayDACK777](https://github.com/BayDACK777) | 616 | Legend | 15 | 9 | 3 |
| 57 | [@aghasigrigorian](https://github.com/aghasigrigorian) | 616 | Legend | 18 | 5 | 9 |
| 58 | [@ded-achtung](https://github.com/ded-achtung) | 607 | Legend | 23 | 6 | – |
| 59 | [@zetgame123](https://github.com/zetgame123) | 601 | Legend | 32 | 2 | 143 |
| 60 | [@waitmyhomie](https://github.com/waitmyhomie) | 601 | Legend | 20 | 2 | 44 |
| 61 | [@KLFzx](https://github.com/KLFzx) | 598 | Core | 13 | 5 | 3 |
| 62 | [@RealMidnightman](https://github.com/RealMidnightman) | 591 | Core | 14 | 7 | – |
| 63 | [@larrymandes](https://github.com/larrymandes) | 573 | Core | 30 | 2 | 29 |
| 64 | [@SrlDnk](https://github.com/SrlDnk) | 547 | Core | 18 | 4 | – |
| 65 | [@Devilumen](https://github.com/Devilumen) | 528 | Core | 20 | 10 | 3 |
| 66 | [@c1osed1](https://github.com/c1osed1) | 524 | Core | 23 | 2 | – |
| 67 | [@DemidPT](https://github.com/DemidPT) | 515 | Core | 8 | 7 | – |
| 68 | [@vexi1es](https://github.com/vexi1es) | 499 | Core | 12 | 4 | – |
| 69 | [@weeik28](https://github.com/weeik28) | 498 | Core | 24 | 3 | 37 |
| 70 | [@NoCodeBugsFree](https://github.com/NoCodeBugsFree) | 476 | Core | 13 | 4 | – |
| 71 | [@vitalikgpt](https://github.com/vitalikgpt) | 469 | Core | 15 | 3 | – |
| 72 | [@tkorsi](https://github.com/tkorsi) | 466 | Core | 7 | 6 | 3 |
| 73 | [@niikmynick](https://github.com/niikmynick) | 460 | Core | 13 | 4 | – |
| 74 | [@gulldan](https://github.com/gulldan) | 451 | Core | 5 | 4 | 113 |
| 75 | [@letmehateu](https://github.com/letmehateu) | 446 | Core | 20 | 4 | – |
| 76 | [@MAKSIM496](https://github.com/MAKSIM496) | 409 | Core | 46 | 2 | – |
| 77 | [@jettsba](https://github.com/jettsba) | 405 | Core | 14 | 1 | – |
| 78 | [@atvrd](https://github.com/atvrd) | 402 | Core | 27 | 2 | 33 |
| 79 | [@oviron](https://github.com/oviron) | 393 | Core | 25 | 4 | 9 |
| 80 | [@ballisarium](https://github.com/ballisarium) | 370 | Core | 15 | 1 | – |
| 81 | [@artembyblik337](https://github.com/artembyblik337) | 364 | Core | 19 | 0 | – |
| 82 | [@kirrpletnev-svg](https://github.com/kirrpletnev-svg) | 362 | Core | 18 | 3 | 25 |
| 83 | [@Zebatuq](https://github.com/Zebatuq) | 349 | Core | 12 | 0 | – |
| 84 | [@LDY55](https://github.com/LDY55) | 324 | Core | 18 | 1 | 84 |
| 85 | [@VolokhMike](https://github.com/VolokhMike) | 323 | Core | 6 | 4 | – |
| 86 | [@ixorium1337](https://github.com/ixorium1337) | 298 | Regular | 12 | 6 | – |
| 87 | [@toolittlecakes](https://github.com/toolittlecakes) | 292 | Regular | 10 | 1 | – |
| 88 | [@expl9dE](https://github.com/expl9dE) | 290 | Regular | 19 | 0 | 3 |
| 89 | [@funkovx](https://github.com/funkovx) | 271 | Regular | 8 | 2 | – |
| 90 | [@Igor-bite](https://github.com/Igor-bite) | 264 | Regular | 5 | 2 | – |
| 91 | [@Stolasbaby](https://github.com/Stolasbaby) | 251 | Regular | 13 | 4 | 6 |
| 92 | [@synt2x](https://github.com/synt2x) | 251 | Regular | 23 | 0 | 3 |
| 93 | [@starsinc1708](https://github.com/starsinc1708) | 251 | Regular | 56 | 0 | – |
| 94 | [@Chr0mat1x](https://github.com/Chr0mat1x) | 246 | Regular | 8 | 2 | – |
| 95 | [@ymiletsgo-design](https://github.com/ymiletsgo-design) | 229 | Regular | 8 | 1 | – |
| 96 | [@Kapuletti27](https://github.com/Kapuletti27) | 224 | Regular | 8 | 1 | – |
| 97 | [@fondton](https://github.com/fondton) | 220 | Regular | 13 | 0 | 50 |
| 98 | [@addavriance](https://github.com/addavriance) | 220 | Regular | 7 | 2 | – |
| 99 | [@howdeploy](https://github.com/howdeploy) | 204 | Regular | 5 | 1 | – |
| 100 | [@MrJackcall](https://github.com/MrJackcall) | 201 | Regular | 32 | 1 | 18 |
| 101 | [@tazhate](https://github.com/tazhate) | 196 | Regular | 58 | 0 | 12 |
| 102 | [@melonqww](https://github.com/melonqww) | 178 | Regular | 5 | 2 | – |
| 103 | [@07MAXQ](https://github.com/07MAXQ) | 177 | Regular | 11 | 0 | – |
| 104 | [@abubakrmmarufov-tech](https://github.com/abubakrmmarufov-tech) | 175 | Regular | 10 | 1 | 3 |
| 105 | [@mrzavhorodnii](https://github.com/mrzavhorodnii) | 166 | Regular | 7 | 2 | – |
| 106 | [@divefoojewi](https://github.com/divefoojewi) | 164 | Regular | 10 | 0 | 55 |
| 107 | [@viteax](https://github.com/viteax) | 162 | Regular | 10 | 1 | 10 |
| 108 | [@MrMeddox](https://github.com/MrMeddox) | 158 | Regular | 10 | 0 | – |
| 109 | [@nikinamitech-cloud](https://github.com/nikinamitech-cloud) | 153 | Regular | 5 | 1 | 3 |
| 110 | [@0443n](https://github.com/0443n) | 151 | Regular | 8 | 1 | – |
| 111 | [@elbekayibov-web](https://github.com/elbekayibov-web) | 150 | Regular | 4 | 2 | – |
| 112 | [@almostpriyansh](https://github.com/almostpriyansh) | 146 | Contributor | 6 | 0 | – |
| 113 | [@Vantorrr](https://github.com/Vantorrr) | 139 | Contributor | 15 | 1 | – |
| 114 | [@escloseeysss](https://github.com/escloseeysss) | 139 | Contributor | 7 | 1 | 24 |
| 115 | [@qobulovasror](https://github.com/qobulovasror) | 138 | Contributor | 4 | 1 | – |
| 116 | [@elaylama](https://github.com/elaylama) | 128 | Contributor | 9 | 1 | 3 |
| 117 | [@ghostoftheeleven](https://github.com/ghostoftheeleven) | 126 | Contributor | 4 | 1 | 3 |
| 118 | [@sashcheka](https://github.com/sashcheka) | 119 | Contributor | 11 | 0 | 3 |
| 119 | [@H6Whub](https://github.com/H6Whub) | 118 | Contributor | 7 | 0 | 12 |
| 120 | [@pliseroid-glitch](https://github.com/pliseroid-glitch) | 116 | Contributor | 7 | 0 | 3 |
| 121 | [@sozidatel](https://github.com/sozidatel) | 113 | Contributor | 8 | 0 | 25 |
| 122 | [@esurvanov](https://github.com/esurvanov) | 113 | Contributor | 2 | 1 | – |
| 123 | [@saidraxmonovumarbek](https://github.com/saidraxmonovumarbek) | 106 | Contributor | 5 | 1 | – |
| 124 | [@Reitar0](https://github.com/Reitar0) | 103 | Contributor | 10 | 1 | – |
| 125 | [@zweeltow](https://github.com/zweeltow) | 100 | Contributor | 3 | 1 | – |
| 126 | [@MakStashkevich](https://github.com/MakStashkevich) | 100 | Contributor | 5 | 0 | – |
| 127 | [@abvgzxn](https://github.com/abvgzxn) | 93 | Contributor | 3 | 1 | – |
| 128 | [@IMBACOD](https://github.com/IMBACOD) | 88 | Contributor | 3 | 0 | – |
| 129 | [@brzvsk](https://github.com/brzvsk) | 88 | Contributor | 3 | 0 | – |
| 130 | [@denis1011101](https://github.com/denis1011101) | 85 | Contributor | 3 | 1 | – |
| 131 | [@jabrailkhalil](https://github.com/jabrailkhalil) | 85 | Contributor | 9 | 0 | – |
| 132 | [@gar28502-cyber](https://github.com/gar28502-cyber) | 84 | Contributor | 6 | 0 | – |
| 133 | [@gistrec](https://github.com/gistrec) | 84 | Contributor | 4 | 1 | – |
| 134 | [@alexanderpavlov01-cyber](https://github.com/alexanderpavlov01-cyber) | 76 | Contributor | 12 | 0 | 26 |
| 135 | [@citr00n](https://github.com/citr00n) | 75 | Contributor | 9 | 0 | 13 |
| 136 | [@whiteyod](https://github.com/whiteyod) | 75 | Contributor | 1 | 1 | – |
| 137 | [@Jiniys05](https://github.com/Jiniys05) | 73 | Contributor | 19 | 1 | – |
| 138 | [@Anton-Pankratov](https://github.com/Anton-Pankratov) | 72 | Contributor | 3 | 0 | 6 |
| 139 | [@Nel1r](https://github.com/Nel1r) | 69 | Contributor | 17 | 1 | – |
| 140 | [@Hqzdev](https://github.com/Hqzdev) | 66 | Contributor | 5 | 1 | – |
| 141 | [@EgoroffSoft](https://github.com/EgoroffSoft) | 64 | Contributor | 12 | 0 | 6 |
| 142 | [@Jamshid0601](https://github.com/Jamshid0601) | 62 | Contributor | 5 | 2 | – |
| 143 | [@EF-Code](https://github.com/EF-Code) | 57 | Contributor | 7 | 0 | – |
| 144 | [@maximlafe](https://github.com/maximlafe) | 56 | Contributor | 3 | 0 | 3 |
| 145 | [@Infinity-Kim](https://github.com/Infinity-Kim) | 50 | Contributor | 1 | 1 | – |
| 146 | [@Tomato1337](https://github.com/Tomato1337) | 50 | Contributor | 1 | 1 | – |
| 147 | [@tmlxrd](https://github.com/tmlxrd) | 50 | Contributor | 1 | 0 | 25 |
| 148 | [@polikhronidi](https://github.com/polikhronidi) | 44 | Newcomer | 7 | 0 | 9 |
| 149 | [@goufon](https://github.com/goufon) | 44 | Newcomer | 2 | 1 | 3 |
| 150 | [@Saidkamron123](https://github.com/Saidkamron123) | 44 | Newcomer | 3 | 0 | – |
| 151 | [@maximivanow2000-tech](https://github.com/maximivanow2000-tech) | 40 | Newcomer | 3 | 0 | 9 |
| 152 | [@offkoenig](https://github.com/offkoenig) | 35 | Newcomer | 2 | 0 | – |
| 153 | [@hycosi](https://github.com/hycosi) | 35 | Newcomer | 2 | 0 | – |
| 154 | [@kellodori1](https://github.com/kellodori1) | 33 | Newcomer | 4 | 0 | 6 |
| 155 | [@githuber632](https://github.com/githuber632) | 31 | Newcomer | 8 | 0 | – |
| 156 | [@andrewpozdnakov7-jpg](https://github.com/andrewpozdnakov7-jpg) | 31 | Newcomer | 2 | 0 | 3 |
| 157 | [@kesha1225](https://github.com/kesha1225) | 29 | Newcomer | 5 | 0 | – |
| 158 | [@c4tn0ir](https://github.com/c4tn0ir) | 29 | Newcomer | 5 | 0 | – |
| 159 | [@Shilmoon](https://github.com/Shilmoon) | 28 | Newcomer | 2 | 0 | – |
| 160 | [@morodima465-droid](https://github.com/morodima465-droid) | 28 | Newcomer | 7 | 0 | – |
| 161 | [@AlDtoll](https://github.com/AlDtoll) | 28 | Newcomer | 3 | 0 | – |
| 162 | [@aaaa24](https://github.com/aaaa24) | 26 | Newcomer | 4 | 0 | – |
| 163 | [@chentyke](https://github.com/chentyke) | 25 | Newcomer | 1 | 0 | – |
| 164 | [@voropaevv](https://github.com/voropaevv) | 25 | Newcomer | 1 | 0 | – |
| 165 | [@robotandrey](https://github.com/robotandrey) | 23 | Newcomer | 3 | 0 | – |
| 166 | [@veniamin-tsaryuk-kowalt](https://github.com/veniamin-tsaryuk-kowalt) | 21 | Newcomer | 6 | 0 | 3 |
| 167 | [@Sdravstvuite](https://github.com/Sdravstvuite) | 21 | Newcomer | 1 | 0 | 18 |
| 168 | [@a95885805-ux](https://github.com/a95885805-ux) | 20 | Newcomer | 2 | 0 | – |
| 169 | [@Mnilax](https://github.com/Mnilax) | 20 | Newcomer | 2 | 0 | – |
| 170 | [@Scvairy](https://github.com/Scvairy) | 16 | Newcomer | 3 | 0 | – |
| 171 | [@cardanobuybot](https://github.com/cardanobuybot) | 16 | Newcomer | 2 | 0 | 3 |
| 172 | [@kaktyz](https://github.com/kaktyz) | 15 | Newcomer | 1 | 0 | – |
| 173 | [@Ratiug-99](https://github.com/Ratiug-99) | 15 | Newcomer | 1 | 0 | – |
| 174 | [@arblark](https://github.com/arblark) | 15 | Newcomer | 1 | 0 | – |
| 175 | [@Raimbek-pro](https://github.com/Raimbek-pro) | 13 | Newcomer | 3 | 0 | – |
| 176 | [@Zero-Fetique](https://github.com/Zero-Fetique) | 13 | Newcomer | 2 | 0 | – |
| 177 | [@muurakami](https://github.com/muurakami) | 13 | Newcomer | 2 | 0 | – |
| 178 | [@xOrb1t](https://github.com/xOrb1t) | 12 | Newcomer | 4 | 0 | – |
| 179 | [@Anton4ikk](https://github.com/Anton4ikk) | 10 | Newcomer | 1 | 0 | – |
| 180 | [@bw496915-cmyk](https://github.com/bw496915-cmyk) | 10 | Newcomer | 1 | 0 | – |
| 181 | [@st3ffix](https://github.com/st3ffix) | 10 | Newcomer | 1 | 0 | – |
| 182 | [@Aerennel](https://github.com/Aerennel) | 10 | Newcomer | 1 | 0 | – |
| 183 | [@canyalyad-svg](https://github.com/canyalyad-svg) | 10 | Newcomer | 1 | 0 | – |
| 184 | [@alexandrkarachyov-beep](https://github.com/alexandrkarachyov-beep) | 10 | Newcomer | 1 | 0 | – |
| 185 | [@ok32](https://github.com/ok32) | 10 | Newcomer | 1 | 0 | – |
| 186 | [@Just9120](https://github.com/Just9120) | 10 | Newcomer | 1 | 0 | – |
| 187 | [@egorprh](https://github.com/egorprh) | 10 | Newcomer | 1 | 0 | – |
| 188 | [@AlexandrBaranov7](https://github.com/AlexandrBaranov7) | 9 | Newcomer | 3 | 0 | – |
| 189 | [@Shk337](https://github.com/Shk337) | 6 | Newcomer | 2 | 0 | – |
| 190 | [@Volodymyr4K](https://github.com/Volodymyr4K) | 6 | Newcomer | 2 | 0 | – |
| 191 | [@Andyov0](https://github.com/Andyov0) | 6 | Newcomer | 1 | 0 | 3 |
| 192 | [@sozdatel3](https://github.com/sozdatel3) | 3 | Newcomer | 1 | 0 | – |
| 193 | [@sequoiatreeseed](https://github.com/sequoiatreeseed) | 3 | Newcomer | 1 | 0 | – |
| 194 | [@sergey-hack](https://github.com/sergey-hack) | 3 | Newcomer | 1 | 0 | – |
| 195 | [@daniil161ru](https://github.com/daniil161ru) | 3 | Newcomer | 1 | 0 | – |
| 196 | [@pepelaz1](https://github.com/pepelaz1) | 3 | Newcomer | 1 | 0 | – |
| 197 | [@speech115](https://github.com/speech115) | 3 | Newcomer | 1 | 0 | – |
| 198 | [@HsEarth](https://github.com/HsEarth) | 3 | Newcomer | 1 | 0 | – |
