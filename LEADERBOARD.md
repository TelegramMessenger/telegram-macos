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
| 1 🥇 | [@lexeler](https://github.com/lexeler) | 16350 | Legend | 211 | 125 | 3992 |
| 2 🥈 | [@kremnyi](https://github.com/kremnyi) | 13544 | Legend | 762 | 120 | 1818 |
| 3 🥉 | [@PeterTokmakov](https://github.com/PeterTokmakov) | 7916 | Legend | 376 | 89 | 1309 |
| 4 | [@akamevsworld](https://github.com/akamevsworld) | 7578 | Legend | 349 | 62 | 3431 |
| 5 | [@lincoln-study](https://github.com/lincoln-study) | 6983 | Legend | 119 | 70 | 830 |
| 6 | [@vedma1337](https://github.com/vedma1337) | 6524 | Legend | 165 | 42 | 1631 |
| 7 | [@idkemty](https://github.com/idkemty) | 5045 | Legend | 384 | 30 | 319 |
| 8 | [@DanielLetto2020](https://github.com/DanielLetto2020) | 3717 | Legend | 80 | 29 | 2133 |
| 9 | [@markovvii](https://github.com/markovvii) | 3555 | Legend | 63 | 35 | 221 |
| 10 | [@savvax](https://github.com/savvax) | 3525 | Legend | 70 | 33 | 146 |
| 11 | [@amrual](https://github.com/amrual) | 3412 | Legend | 49 | 13 | 1678 |
| 12 | [@Jevga22](https://github.com/Jevga22) | 2766 | Legend | 65 | 25 | 57 |
| 13 | [@MYRSGRAL](https://github.com/MYRSGRAL) | 2702 | Legend | 163 | 41 | 452 |
| 14 | [@adirov](https://github.com/adirov) | 2645 | Legend | 40 | 23 | 328 |
| 15 | [@scarexx](https://github.com/scarexx) | 2534 | Legend | 85 | 25 | 154 |
| 16 | [@prorok210](https://github.com/prorok210) | 2484 | Legend | 63 | 25 | 114 |
| 17 | [@Stognushenko12](https://github.com/Stognushenko12) | 2347 | Legend | 72 | 26 | – |
| 18 | [@korolevpavel](https://github.com/korolevpavel) | 2293 | Legend | 119 | 6 | 141 |
| 19 | [@fizicore](https://github.com/fizicore) | 2173 | Legend | 43 | 23 | 51 |
| 20 | [@set-night](https://github.com/set-night) | 2109 | Legend | 73 | 11 | 334 |
| 21 | [@Ampermetorka](https://github.com/Ampermetorka) | 2063 | Legend | 41 | 20 | 76 |
| 22 | [@CBEPX](https://github.com/CBEPX) | 2004 | Legend | 33 | 19 | 12 |
| 23 | [@Breakdownx](https://github.com/Breakdownx) | 1956 | Legend | 56 | 20 | 18 |
| 24 | [@shttrkk](https://github.com/shttrkk) | 1939 | Legend | 54 | 19 | 79 |
| 25 | [@Alkury](https://github.com/Alkury) | 1878 | Legend | 55 | 12 | 108 |
| 26 | [@Radomir-Aksenenko](https://github.com/Radomir-Aksenenko) | 1801 | Legend | 69 | 11 | 314 |
| 27 | [@Zhelobov](https://github.com/Zhelobov) | 1730 | Legend | 68 | 42 | 9 |
| 28 | [@null00x](https://github.com/null00x) | 1708 | Legend | 33 | 17 | 353 |
| 29 | [@vezmenov](https://github.com/vezmenov) | 1550 | Legend | 43 | 7 | 154 |
| 30 | [@null-nick](https://github.com/null-nick) | 1537 | Legend | 92 | 13 | 6 |
| 31 | [@TinyFrontier](https://github.com/TinyFrontier) | 1534 | Legend | 24 | 15 | – |
| 32 | [@4RH1T3CT0R7](https://github.com/4RH1T3CT0R7) | 1471 | Legend | 34 | 12 | 80 |
| 33 | [@farmneft](https://github.com/farmneft) | 1449 | Legend | 55 | 21 | 346 |
| 34 | [@ZHURIk29](https://github.com/ZHURIk29) | 1391 | Legend | 32 | 12 | 31 |
| 35 | [@roxyash](https://github.com/roxyash) | 1377 | Legend | 25 | 12 | 6 |
| 36 | [@le-sanzhar](https://github.com/le-sanzhar) | 1294 | Legend | 20 | 10 | 319 |
| 37 | [@Pilot767](https://github.com/Pilot767) | 1282 | Legend | 22 | 13 | 100 |
| 38 | [@bozzhik](https://github.com/bozzhik) | 1242 | Legend | 23 | 12 | 103 |
| 39 | [@linkoln-1](https://github.com/linkoln-1) | 1175 | Legend | 21 | 11 | 38 |
| 40 | [@TysikGG](https://github.com/TysikGG) | 1038 | Legend | 60 | 10 | 150 |
| 41 | [@yakushevhk](https://github.com/yakushevhk) | 1032 | Legend | 65 | 5 | 243 |
| 42 | [@Asofwar](https://github.com/Asofwar) | 1027 | Legend | 27 | 6 | 227 |
| 43 | [@egoritak](https://github.com/egoritak) | 1025 | Legend | 22 | 10 | – |
| 44 | [@thmoscow-byte](https://github.com/thmoscow-byte) | 955 | Legend | 22 | 11 | 9 |
| 45 | [@ludislav](https://github.com/ludislav) | 877 | Legend | 27 | 6 | 30 |
| 46 | [@Zeosp](https://github.com/Zeosp) | 868 | Legend | 20 | 8 | 50 |
| 47 | [@tkorsi](https://github.com/tkorsi) | 850 | Legend | 16 | 10 | 3 |
| 48 | [@v0id-core](https://github.com/v0id-core) | 845 | Legend | 40 | 6 | 16 |
| 49 | [@TheStalin1](https://github.com/TheStalin1) | 828 | Legend | 74 | 3 | 48 |
| 50 | [@KLFzx](https://github.com/KLFzx) | 814 | Legend | 18 | 7 | 3 |
| 51 | [@SrlDnk](https://github.com/SrlDnk) | 808 | Legend | 25 | 6 | – |
| 52 | [@Sspozi](https://github.com/Sspozi) | 797 | Legend | 23 | 7 | – |
| 53 | [@waitmyhomie](https://github.com/waitmyhomie) | 792 | Legend | 21 | 3 | 185 |
| 54 | [@gulldan](https://github.com/gulldan) | 764 | Legend | 9 | 7 | 188 |
| 55 | [@DanyXC01](https://github.com/DanyXC01) | 752 | Legend | 26 | 4 | – |
| 56 | [@apolovenckov](https://github.com/apolovenckov) | 708 | Legend | 34 | 1 | – |
| 57 | [@larrymandes](https://github.com/larrymandes) | 686 | Legend | 35 | 2 | 29 |
| 58 | [@alemxaknazarov](https://github.com/alemxaknazarov) | 684 | Legend | 17 | 5 | 199 |
| 59 | [@govbss-spec](https://github.com/govbss-spec) | 667 | Legend | 17 | 7 | 6 |
| 60 | [@VolokhMike](https://github.com/VolokhMike) | 667 | Legend | 8 | 5 | 231 |
| 61 | [@lickovan2](https://github.com/lickovan2) | 658 | Legend | 15 | 8 | – |
| 62 | [@vanulkins](https://github.com/vanulkins) | 650 | Legend | 39 | 1 | – |
| 63 | [@ghostoftheeleven](https://github.com/ghostoftheeleven) | 627 | Legend | 17 | 3 | 28 |
| 64 | [@BayDACK777](https://github.com/BayDACK777) | 616 | Legend | 15 | 9 | 3 |
| 65 | [@aghasigrigorian](https://github.com/aghasigrigorian) | 616 | Legend | 18 | 5 | 9 |
| 66 | [@Zebatuq](https://github.com/Zebatuq) | 611 | Legend | 21 | 1 | – |
| 67 | [@ded-achtung](https://github.com/ded-achtung) | 607 | Legend | 23 | 6 | – |
| 68 | [@DemidPT](https://github.com/DemidPT) | 604 | Legend | 12 | 7 | – |
| 69 | [@zetgame123](https://github.com/zetgame123) | 601 | Legend | 32 | 2 | 143 |
| 70 | [@RealMidnightman](https://github.com/RealMidnightman) | 591 | Core | 14 | 7 | – |
| 71 | [@vexi1es](https://github.com/vexi1es) | 562 | Core | 14 | 4 | – |
| 72 | [@niikmynick](https://github.com/niikmynick) | 535 | Core | 14 | 5 | – |
| 73 | [@Devilumen](https://github.com/Devilumen) | 528 | Core | 20 | 10 | 3 |
| 74 | [@Tomato1337](https://github.com/Tomato1337) | 526 | Core | 13 | 7 | – |
| 75 | [@c1osed1](https://github.com/c1osed1) | 524 | Core | 23 | 2 | – |
| 76 | [@weeik28](https://github.com/weeik28) | 498 | Core | 24 | 3 | 37 |
| 77 | [@NoCodeBugsFree](https://github.com/NoCodeBugsFree) | 476 | Core | 13 | 4 | – |
| 78 | [@jettsba](https://github.com/jettsba) | 470 | Core | 17 | 1 | – |
| 79 | [@vitalikgpt](https://github.com/vitalikgpt) | 469 | Core | 15 | 3 | – |
| 80 | [@letmehateu](https://github.com/letmehateu) | 446 | Core | 20 | 4 | – |
| 81 | [@MAKSIM496](https://github.com/MAKSIM496) | 428 | Core | 48 | 2 | – |
| 82 | [@ballisarium](https://github.com/ballisarium) | 418 | Core | 17 | 1 | – |
| 83 | [@howdeploy](https://github.com/howdeploy) | 411 | Core | 13 | 2 | – |
| 84 | [@atvrd](https://github.com/atvrd) | 402 | Core | 27 | 2 | 33 |
| 85 | [@oviron](https://github.com/oviron) | 393 | Core | 25 | 4 | 9 |
| 86 | [@artembyblik337](https://github.com/artembyblik337) | 364 | Core | 19 | 0 | – |
| 87 | [@kirrpletnev-svg](https://github.com/kirrpletnev-svg) | 362 | Core | 18 | 3 | 25 |
| 88 | [@LDY55](https://github.com/LDY55) | 324 | Core | 18 | 1 | 84 |
| 89 | [@expl9dE](https://github.com/expl9dE) | 320 | Core | 22 | 0 | 3 |
| 90 | [@Igor-bite](https://github.com/Igor-bite) | 302 | Core | 6 | 2 | – |
| 91 | [@Kapuletti27](https://github.com/Kapuletti27) | 302 | Core | 11 | 1 | – |
| 92 | [@ixorium1337](https://github.com/ixorium1337) | 298 | Regular | 12 | 6 | – |
| 93 | [@toolittlecakes](https://github.com/toolittlecakes) | 292 | Regular | 10 | 1 | – |
| 94 | [@Chr0mat1x](https://github.com/Chr0mat1x) | 278 | Regular | 12 | 2 | – |
| 95 | [@funkovx](https://github.com/funkovx) | 271 | Regular | 8 | 2 | – |
| 96 | [@synt2x](https://github.com/synt2x) | 271 | Regular | 25 | 0 | 3 |
| 97 | [@tazhate](https://github.com/tazhate) | 256 | Regular | 62 | 0 | 12 |
| 98 | [@Stolasbaby](https://github.com/Stolasbaby) | 251 | Regular | 13 | 4 | 6 |
| 99 | [@starsinc1708](https://github.com/starsinc1708) | 251 | Regular | 56 | 0 | – |
| 100 | [@ymiletsgo-design](https://github.com/ymiletsgo-design) | 246 | Regular | 10 | 1 | – |
| 101 | [@fondton](https://github.com/fondton) | 220 | Regular | 13 | 0 | 50 |
| 102 | [@addavriance](https://github.com/addavriance) | 220 | Regular | 7 | 2 | – |
| 103 | [@egorprh](https://github.com/egorprh) | 208 | Regular | 19 | 0 | – |
| 104 | [@MrJackcall](https://github.com/MrJackcall) | 201 | Regular | 32 | 1 | 18 |
| 105 | [@07MAXQ](https://github.com/07MAXQ) | 187 | Regular | 12 | 0 | – |
| 106 | [@melonqww](https://github.com/melonqww) | 178 | Regular | 5 | 2 | – |
| 107 | [@abubakrmmarufov-tech](https://github.com/abubakrmmarufov-tech) | 175 | Regular | 10 | 1 | 3 |
| 108 | [@maximlafe](https://github.com/maximlafe) | 172 | Regular | 7 | 0 | 3 |
| 109 | [@mrzavhorodnii](https://github.com/mrzavhorodnii) | 166 | Regular | 7 | 2 | – |
| 110 | [@0443n](https://github.com/0443n) | 166 | Regular | 9 | 1 | – |
| 111 | [@divefoojewi](https://github.com/divefoojewi) | 164 | Regular | 10 | 0 | 55 |
| 112 | [@viteax](https://github.com/viteax) | 162 | Regular | 10 | 1 | 10 |
| 113 | [@MrMeddox](https://github.com/MrMeddox) | 158 | Regular | 10 | 0 | – |
| 114 | [@nikinamitech-cloud](https://github.com/nikinamitech-cloud) | 153 | Regular | 5 | 1 | 3 |
| 115 | [@esurvanov](https://github.com/esurvanov) | 151 | Regular | 3 | 1 | – |
| 116 | [@elbekayibov-web](https://github.com/elbekayibov-web) | 150 | Regular | 4 | 2 | – |
| 117 | [@gistrec](https://github.com/gistrec) | 149 | Contributor | 5 | 1 | 50 |
| 118 | [@almostpriyansh](https://github.com/almostpriyansh) | 146 | Contributor | 6 | 0 | – |
| 119 | [@Vantorrr](https://github.com/Vantorrr) | 139 | Contributor | 15 | 1 | – |
| 120 | [@escloseeysss](https://github.com/escloseeysss) | 139 | Contributor | 7 | 1 | 24 |
| 121 | [@qobulovasror](https://github.com/qobulovasror) | 138 | Contributor | 4 | 1 | – |
| 122 | [@elaylama](https://github.com/elaylama) | 128 | Contributor | 9 | 1 | 3 |
| 123 | [@sashcheka](https://github.com/sashcheka) | 119 | Contributor | 11 | 0 | 3 |
| 124 | [@H6Whub](https://github.com/H6Whub) | 118 | Contributor | 7 | 0 | 12 |
| 125 | [@pliseroid-glitch](https://github.com/pliseroid-glitch) | 116 | Contributor | 7 | 0 | 3 |
| 126 | [@sozidatel](https://github.com/sozidatel) | 113 | Contributor | 8 | 0 | 25 |
| 127 | [@IMBACOD](https://github.com/IMBACOD) | 113 | Contributor | 5 | 0 | – |
| 128 | [@saidraxmonovumarbek](https://github.com/saidraxmonovumarbek) | 106 | Contributor | 5 | 1 | – |
| 129 | [@Reitar0](https://github.com/Reitar0) | 103 | Contributor | 10 | 1 | – |
| 130 | [@zweeltow](https://github.com/zweeltow) | 100 | Contributor | 3 | 1 | – |
| 131 | [@MakStashkevich](https://github.com/MakStashkevich) | 100 | Contributor | 5 | 0 | – |
| 132 | [@goufon](https://github.com/goufon) | 94 | Contributor | 4 | 1 | 3 |
| 133 | [@abvgzxn](https://github.com/abvgzxn) | 93 | Contributor | 3 | 1 | – |
| 134 | [@brzvsk](https://github.com/brzvsk) | 88 | Contributor | 3 | 0 | – |
| 135 | [@denis1011101](https://github.com/denis1011101) | 85 | Contributor | 3 | 1 | – |
| 136 | [@jabrailkhalil](https://github.com/jabrailkhalil) | 85 | Contributor | 9 | 0 | – |
| 137 | [@Mnilax](https://github.com/Mnilax) | 85 | Contributor | 8 | 0 | – |
| 138 | [@gar28502-cyber](https://github.com/gar28502-cyber) | 84 | Contributor | 6 | 0 | – |
| 139 | [@EgoroffSoft](https://github.com/EgoroffSoft) | 79 | Contributor | 13 | 0 | 6 |
| 140 | [@alexanderpavlov01-cyber](https://github.com/alexanderpavlov01-cyber) | 76 | Contributor | 12 | 0 | 26 |
| 141 | [@citr00n](https://github.com/citr00n) | 75 | Contributor | 9 | 0 | 13 |
| 142 | [@whiteyod](https://github.com/whiteyod) | 75 | Contributor | 1 | 1 | – |
| 143 | [@Plausha2267](https://github.com/Plausha2267) | 75 | Contributor | 3 | 1 | – |
| 144 | [@Jiniys05](https://github.com/Jiniys05) | 73 | Contributor | 19 | 1 | – |
| 145 | [@EF-Code](https://github.com/EF-Code) | 72 | Contributor | 8 | 0 | – |
| 146 | [@Anton-Pankratov](https://github.com/Anton-Pankratov) | 72 | Contributor | 3 | 0 | 6 |
| 147 | [@Nel1r](https://github.com/Nel1r) | 69 | Contributor | 17 | 1 | – |
| 148 | [@Hqzdev](https://github.com/Hqzdev) | 66 | Contributor | 5 | 1 | – |
| 149 | [@quatr3ll](https://github.com/quatr3ll) | 64 | Contributor | 8 | 0 | – |
| 150 | [@Jamshid0601](https://github.com/Jamshid0601) | 62 | Contributor | 5 | 2 | – |
| 151 | [@Infinity-Kim](https://github.com/Infinity-Kim) | 50 | Contributor | 1 | 1 | – |
| 152 | [@kaktyz](https://github.com/kaktyz) | 50 | Contributor | 3 | 0 | – |
| 153 | [@tmlxrd](https://github.com/tmlxrd) | 50 | Contributor | 1 | 0 | 25 |
| 154 | [@Aerennel](https://github.com/Aerennel) | 50 | Contributor | 4 | 0 | – |
| 155 | [@polikhronidi](https://github.com/polikhronidi) | 44 | Newcomer | 7 | 0 | 9 |
| 156 | [@Saidkamron123](https://github.com/Saidkamron123) | 44 | Newcomer | 3 | 0 | – |
| 157 | [@maximivanow2000-tech](https://github.com/maximivanow2000-tech) | 40 | Newcomer | 3 | 0 | 9 |
| 158 | [@Danechka17](https://github.com/Danechka17) | 39 | Newcomer | 5 | 0 | 3 |
| 159 | [@tempalov](https://github.com/tempalov) | 38 | Newcomer | 1 | 0 | – |
| 160 | [@sergey-hack](https://github.com/sergey-hack) | 38 | Newcomer | 2 | 0 | 25 |
| 161 | [@Alexandr3-7](https://github.com/Alexandr3-7) | 35 | Newcomer | 2 | 0 | – |
| 162 | [@offkoenig](https://github.com/offkoenig) | 35 | Newcomer | 2 | 0 | – |
| 163 | [@hycosi](https://github.com/hycosi) | 35 | Newcomer | 2 | 0 | – |
| 164 | [@kellodori1](https://github.com/kellodori1) | 33 | Newcomer | 4 | 0 | 6 |
| 165 | [@githuber632](https://github.com/githuber632) | 31 | Newcomer | 8 | 0 | – |
| 166 | [@andrewpozdnakov7-jpg](https://github.com/andrewpozdnakov7-jpg) | 31 | Newcomer | 2 | 0 | 3 |
| 167 | [@Dezijer](https://github.com/Dezijer) | 31 | Newcomer | 4 | 0 | – |
| 168 | [@kesha1225](https://github.com/kesha1225) | 29 | Newcomer | 5 | 0 | – |
| 169 | [@c4tn0ir](https://github.com/c4tn0ir) | 29 | Newcomer | 5 | 0 | – |
| 170 | [@Shilmoon](https://github.com/Shilmoon) | 28 | Newcomer | 2 | 0 | – |
| 171 | [@morodima465-droid](https://github.com/morodima465-droid) | 28 | Newcomer | 7 | 0 | – |
| 172 | [@AlDtoll](https://github.com/AlDtoll) | 28 | Newcomer | 3 | 0 | – |
| 173 | [@aaaa24](https://github.com/aaaa24) | 26 | Newcomer | 4 | 0 | – |
| 174 | [@awyzyyy1](https://github.com/awyzyyy1) | 25 | Newcomer | 1 | 0 | – |
| 175 | [@chentyke](https://github.com/chentyke) | 25 | Newcomer | 1 | 0 | – |
| 176 | [@voropaevv](https://github.com/voropaevv) | 25 | Newcomer | 1 | 0 | – |
| 177 | [@robotandrey](https://github.com/robotandrey) | 23 | Newcomer | 3 | 0 | – |
| 178 | [@veniamin-tsaryuk-kowalt](https://github.com/veniamin-tsaryuk-kowalt) | 21 | Newcomer | 6 | 0 | 3 |
| 179 | [@Sdravstvuite](https://github.com/Sdravstvuite) | 21 | Newcomer | 1 | 0 | 18 |
| 180 | [@a95885805-ux](https://github.com/a95885805-ux) | 20 | Newcomer | 2 | 0 | – |
| 181 | [@Scvairy](https://github.com/Scvairy) | 16 | Newcomer | 3 | 0 | – |
| 182 | [@cardanobuybot](https://github.com/cardanobuybot) | 16 | Newcomer | 2 | 0 | 3 |
| 183 | [@MoPoZ76](https://github.com/MoPoZ76) | 15 | Newcomer | 1 | 0 | – |
| 184 | [@Ratiug-99](https://github.com/Ratiug-99) | 15 | Newcomer | 1 | 0 | – |
| 185 | [@arblark](https://github.com/arblark) | 15 | Newcomer | 1 | 0 | – |
| 186 | [@Raimbek-pro](https://github.com/Raimbek-pro) | 13 | Newcomer | 3 | 0 | – |
| 187 | [@Zero-Fetique](https://github.com/Zero-Fetique) | 13 | Newcomer | 2 | 0 | – |
| 188 | [@muurakami](https://github.com/muurakami) | 13 | Newcomer | 2 | 0 | – |
| 189 | [@xOrb1t](https://github.com/xOrb1t) | 12 | Newcomer | 4 | 0 | – |
| 190 | [@Anton4ikk](https://github.com/Anton4ikk) | 10 | Newcomer | 1 | 0 | – |
| 191 | [@bw496915-cmyk](https://github.com/bw496915-cmyk) | 10 | Newcomer | 1 | 0 | – |
| 192 | [@st3ffix](https://github.com/st3ffix) | 10 | Newcomer | 1 | 0 | – |
| 193 | [@canyalyad-svg](https://github.com/canyalyad-svg) | 10 | Newcomer | 1 | 0 | – |
| 194 | [@alexandrkarachyov-beep](https://github.com/alexandrkarachyov-beep) | 10 | Newcomer | 1 | 0 | – |
| 195 | [@ok32](https://github.com/ok32) | 10 | Newcomer | 1 | 0 | – |
| 196 | [@Just9120](https://github.com/Just9120) | 10 | Newcomer | 1 | 0 | – |
| 197 | [@claerceo](https://github.com/claerceo) | 10 | Newcomer | 1 | 0 | – |
| 198 | [@AlexandrBaranov7](https://github.com/AlexandrBaranov7) | 9 | Newcomer | 3 | 0 | – |
| 199 | [@Shk337](https://github.com/Shk337) | 6 | Newcomer | 2 | 0 | – |
| 200 | [@Volodymyr4K](https://github.com/Volodymyr4K) | 6 | Newcomer | 2 | 0 | – |
| 201 | [@Andyov0](https://github.com/Andyov0) | 6 | Newcomer | 1 | 0 | 3 |
| 202 | [@sozdatel3](https://github.com/sozdatel3) | 3 | Newcomer | 1 | 0 | – |
| 203 | [@sequoiatreeseed](https://github.com/sequoiatreeseed) | 3 | Newcomer | 1 | 0 | – |
| 204 | [@daniil161ru](https://github.com/daniil161ru) | 3 | Newcomer | 1 | 0 | – |
| 205 | [@pepelaz1](https://github.com/pepelaz1) | 3 | Newcomer | 1 | 0 | – |
| 206 | [@speech115](https://github.com/speech115) | 3 | Newcomer | 1 | 0 | – |
| 207 | [@HsEarth](https://github.com/HsEarth) | 3 | Newcomer | 1 | 0 | – |
