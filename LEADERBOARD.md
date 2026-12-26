# Leaderboard

Points reward how hard a task is and how good the work is, not how many lines it changes. Pull requests count in all three repositories: [telegram-macos](https://github.com/TelegramMessenger/telegram-macos/pulls) (branch `loom`), the [Loom](https://github.com/TelegramMessenger/Loom/pulls) engine (branch `main`) and our [GPUI](https://github.com/TelegramMessenger/gpui/pulls) fork (branch `telegram`). Tasks that bring the full app to Linux and Windows come first.

## 🏆 The first round is closed

Congratulations to the ten winners, and thank you to everyone who took part! The places are those of this table on 25 December 2026, 10:59 Dubai time (06:59 UTC), and the gifts have been sent in Telegram.

| Place | Winner | Gift |
|---:|---|---|
| 1 🥇 | [@lexeler](https://github.com/lexeler) | Resistance Dog |
| 2 🥈 | [@kremnyi](https://github.com/kremnyi) | Resistance Dog |
| 3 🥉 | PeterTokmakov | Resistance Dog |
| 4 | [@akamevsworld](https://github.com/akamevsworld) | Resistance Dog |
| 5 | [@idkemty](https://github.com/idkemty) | Resistance Dog |
| 6 | [@vedma1337](https://github.com/vedma1337) | Bling Binky |
| 7 | [@lincoln-study](https://github.com/lincoln-study) | Bling Binky |
| 8 | [@DanielLetto2020](https://github.com/DanielLetto2020) | Bling Binky |
| 9 | [@savvax](https://github.com/savvax) | Bling Binky |
| 10 | [@markovvii](https://github.com/markovvii) | Bling Binky |

Work that was sent before the round closed (25 December, 20:40 UTC) still gets its points in the table below when it lands. This doesn't change the winners. Please wait for the next round: we'll announce it in [the task list](https://github.com/TelegramMessenger/telegram-macos/issues/1244).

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
| 1 🥇 | [@lexeler](https://github.com/lexeler) | 17183 | Legend | 214 | 126 | 4727 |
| 2 🥈 | [@kremnyi](https://github.com/kremnyi) | 15258 | Legend | 765 | 121 | 3404 |
| 3 🥉 | [@lincoln-study](https://github.com/lincoln-study) | 8633 | Legend | 121 | 71 | 2367 |
| 4 | [@PeterTokmakov](https://github.com/PeterTokmakov) | 7916 | Legend | 376 | 89 | 1309 |
| 5 | [@akamevsworld](https://github.com/akamevsworld) | 7649 | Legend | 353 | 62 | 3431 |
| 6 | [@vedma1337](https://github.com/vedma1337) | 7258 | Legend | 175 | 46 | 1923 |
| 7 | [@idkemty](https://github.com/idkemty) | 5208 | Legend | 387 | 32 | 319 |
| 8 | [@amrual](https://github.com/amrual) | 4184 | Legend | 57 | 14 | 2178 |
| 9 | [@markovvii](https://github.com/markovvii) | 4120 | Legend | 72 | 38 | 410 |
| 10 | [@DanielLetto2020](https://github.com/DanielLetto2020) | 3811 | Legend | 87 | 29 | 2133 |
| 11 | [@savvax](https://github.com/savvax) | 3694 | Legend | 72 | 33 | 297 |
| 12 | [@adirov](https://github.com/adirov) | 3295 | Legend | 51 | 28 | 413 |
| 13 | [@prorok210](https://github.com/prorok210) | 3045 | Legend | 64 | 25 | 665 |
| 14 | [@Jevga22](https://github.com/Jevga22) | 2905 | Legend | 69 | 25 | 57 |
| 15 | [@MYRSGRAL](https://github.com/MYRSGRAL) | 2770 | Legend | 166 | 41 | 452 |
| 16 | [@scarexx](https://github.com/scarexx) | 2745 | Legend | 90 | 27 | 154 |
| 17 | [@vezmenov](https://github.com/vezmenov) | 2490 | Legend | 69 | 11 | 154 |
| 18 | [@korolevpavel](https://github.com/korolevpavel) | 2444 | Legend | 122 | 6 | 214 |
| 19 | [@fizicore](https://github.com/fizicore) | 2374 | Legend | 47 | 25 | 51 |
| 20 | [@Stognushenko12](https://github.com/Stognushenko12) | 2347 | Legend | 72 | 26 | – |
| 21 | [@shttrkk](https://github.com/shttrkk) | 2248 | Legend | 62 | 21 | 79 |
| 22 | [@set-night](https://github.com/set-night) | 2109 | Legend | 73 | 11 | 334 |
| 23 | [@Ampermetorka](https://github.com/Ampermetorka) | 2063 | Legend | 41 | 20 | 76 |
| 24 | [@Radomir-Aksenenko](https://github.com/Radomir-Aksenenko) | 2043 | Legend | 81 | 11 | 329 |
| 25 | [@CBEPX](https://github.com/CBEPX) | 2004 | Legend | 33 | 19 | 12 |
| 26 | [@Breakdownx](https://github.com/Breakdownx) | 1994 | Legend | 56 | 20 | 56 |
| 27 | [@Alkury](https://github.com/Alkury) | 1878 | Legend | 55 | 12 | 108 |
| 28 | [@Zhelobov](https://github.com/Zhelobov) | 1793 | Legend | 70 | 42 | 9 |
| 29 | [@null00x](https://github.com/null00x) | 1746 | Legend | 33 | 17 | 391 |
| 30 | [@null-nick](https://github.com/null-nick) | 1663 | Legend | 96 | 13 | 6 |
| 31 | [@le-sanzhar](https://github.com/le-sanzhar) | 1595 | Legend | 25 | 13 | 319 |
| 32 | [@TinyFrontier](https://github.com/TinyFrontier) | 1534 | Legend | 24 | 15 | – |
| 33 | [@4RH1T3CT0R7](https://github.com/4RH1T3CT0R7) | 1471 | Legend | 34 | 12 | 80 |
| 34 | [@farmneft](https://github.com/farmneft) | 1449 | Legend | 55 | 21 | 346 |
| 35 | [@ZHURIk29](https://github.com/ZHURIk29) | 1432 | Legend | 34 | 12 | 31 |
| 36 | [@roxyash](https://github.com/roxyash) | 1427 | Legend | 25 | 12 | 56 |
| 37 | [@Pilot767](https://github.com/Pilot767) | 1282 | Legend | 22 | 13 | 100 |
| 38 | [@bozzhik](https://github.com/bozzhik) | 1242 | Legend | 23 | 12 | 103 |
| 39 | [@Zebatuq](https://github.com/Zebatuq) | 1207 | Legend | 36 | 4 | 30 |
| 40 | [@linkoln-1](https://github.com/linkoln-1) | 1175 | Legend | 21 | 11 | 38 |
| 41 | [@Asofwar](https://github.com/Asofwar) | 1141 | Legend | 30 | 6 | 227 |
| 42 | [@yakushevhk](https://github.com/yakushevhk) | 1108 | Legend | 70 | 5 | 243 |
| 43 | [@lickovan2](https://github.com/lickovan2) | 1089 | Legend | 25 | 10 | – |
| 44 | [@TheStalin1](https://github.com/TheStalin1) | 1080 | Legend | 84 | 3 | 58 |
| 45 | [@thmoscow-byte](https://github.com/thmoscow-byte) | 1069 | Legend | 25 | 11 | 9 |
| 46 | [@TysikGG](https://github.com/TysikGG) | 1038 | Legend | 60 | 10 | 150 |
| 47 | [@egoritak](https://github.com/egoritak) | 1025 | Legend | 22 | 10 | – |
| 48 | [@ludislav](https://github.com/ludislav) | 990 | Legend | 29 | 7 | 30 |
| 49 | [@tkorsi](https://github.com/tkorsi) | 963 | Legend | 18 | 11 | 3 |
| 50 | [@waitmyhomie](https://github.com/waitmyhomie) | 941 | Legend | 26 | 3 | 185 |
| 51 | [@v0id-core](https://github.com/v0id-core) | 903 | Legend | 43 | 6 | 16 |
| 52 | [@Zeosp](https://github.com/Zeosp) | 868 | Legend | 20 | 8 | 50 |
| 53 | [@SrlDnk](https://github.com/SrlDnk) | 823 | Legend | 26 | 6 | – |
| 54 | [@KLFzx](https://github.com/KLFzx) | 814 | Legend | 18 | 7 | 3 |
| 55 | [@Sspozi](https://github.com/Sspozi) | 797 | Legend | 23 | 7 | – |
| 56 | [@ghostoftheeleven](https://github.com/ghostoftheeleven) | 793 | Legend | 17 | 3 | 194 |
| 57 | [@jettsba](https://github.com/jettsba) | 779 | Legend | 24 | 2 | 75 |
| 58 | [@gulldan](https://github.com/gulldan) | 764 | Legend | 9 | 7 | 188 |
| 59 | [@DanyXC01](https://github.com/DanyXC01) | 752 | Legend | 26 | 4 | – |
| 60 | [@VolokhMike](https://github.com/VolokhMike) | 742 | Legend | 9 | 6 | 231 |
| 61 | [@larrymandes](https://github.com/larrymandes) | 739 | Legend | 37 | 2 | 29 |
| 62 | [@alemxaknazarov](https://github.com/alemxaknazarov) | 734 | Legend | 18 | 6 | 199 |
| 63 | [@apolovenckov](https://github.com/apolovenckov) | 708 | Legend | 34 | 1 | – |
| 64 | [@govbss-spec](https://github.com/govbss-spec) | 705 | Legend | 18 | 7 | 6 |
| 65 | [@RealMidnightman](https://github.com/RealMidnightman) | 666 | Legend | 15 | 8 | – |
| 66 | [@vanulkins](https://github.com/vanulkins) | 650 | Legend | 39 | 1 | – |
| 67 | [@zetgame123](https://github.com/zetgame123) | 626 | Legend | 33 | 2 | 143 |
| 68 | [@BayDACK777](https://github.com/BayDACK777) | 616 | Legend | 15 | 9 | 3 |
| 69 | [@aghasigrigorian](https://github.com/aghasigrigorian) | 616 | Legend | 18 | 5 | 9 |
| 70 | [@ded-achtung](https://github.com/ded-achtung) | 607 | Legend | 23 | 6 | – |
| 71 | [@DemidPT](https://github.com/DemidPT) | 604 | Legend | 12 | 7 | – |
| 72 | [@vexi1es](https://github.com/vexi1es) | 600 | Legend | 15 | 4 | – |
| 73 | [@niikmynick](https://github.com/niikmynick) | 565 | Core | 16 | 5 | – |
| 74 | [@weeik28](https://github.com/weeik28) | 536 | Core | 25 | 3 | 37 |
| 75 | [@Devilumen](https://github.com/Devilumen) | 528 | Core | 20 | 10 | 3 |
| 76 | [@Tomato1337](https://github.com/Tomato1337) | 526 | Core | 13 | 7 | – |
| 77 | [@c1osed1](https://github.com/c1osed1) | 524 | Core | 23 | 2 | – |
| 78 | [@NoCodeBugsFree](https://github.com/NoCodeBugsFree) | 476 | Core | 13 | 4 | – |
| 79 | [@Kapuletti27](https://github.com/Kapuletti27) | 475 | Core | 16 | 2 | – |
| 80 | [@vitalikgpt](https://github.com/vitalikgpt) | 469 | Core | 15 | 3 | – |
| 81 | [@kirrpletnev-svg](https://github.com/kirrpletnev-svg) | 450 | Core | 20 | 4 | 25 |
| 82 | [@letmehateu](https://github.com/letmehateu) | 446 | Core | 20 | 4 | – |
| 83 | [@tazhate](https://github.com/tazhate) | 444 | Core | 73 | 0 | 12 |
| 84 | [@atvrd](https://github.com/atvrd) | 440 | Core | 28 | 2 | 33 |
| 85 | [@howdeploy](https://github.com/howdeploy) | 436 | Core | 13 | 2 | 25 |
| 86 | [@MAKSIM496](https://github.com/MAKSIM496) | 428 | Core | 48 | 2 | – |
| 87 | [@ballisarium](https://github.com/ballisarium) | 418 | Core | 17 | 1 | – |
| 88 | [@oviron](https://github.com/oviron) | 393 | Core | 25 | 4 | 9 |
| 89 | [@0443n](https://github.com/0443n) | 365 | Core | 15 | 2 | 15 |
| 90 | [@artembyblik337](https://github.com/artembyblik337) | 364 | Core | 19 | 0 | – |
| 91 | [@LDY55](https://github.com/LDY55) | 349 | Core | 19 | 1 | 84 |
| 92 | [@toolittlecakes](https://github.com/toolittlecakes) | 322 | Core | 12 | 1 | – |
| 93 | [@expl9dE](https://github.com/expl9dE) | 320 | Core | 22 | 0 | 3 |
| 94 | [@ivan-magda](https://github.com/ivan-magda) | 310 | Core | 9 | 1 | – |
| 95 | [@Igor-bite](https://github.com/Igor-bite) | 302 | Core | 6 | 2 | – |
| 96 | [@ixorium1337](https://github.com/ixorium1337) | 298 | Regular | 12 | 6 | – |
| 97 | [@ymiletsgo-design](https://github.com/ymiletsgo-design) | 291 | Regular | 14 | 1 | – |
| 98 | [@Chr0mat1x](https://github.com/Chr0mat1x) | 278 | Regular | 12 | 2 | – |
| 99 | [@starsinc1708](https://github.com/starsinc1708) | 276 | Regular | 58 | 0 | – |
| 100 | [@funkovx](https://github.com/funkovx) | 271 | Regular | 8 | 2 | – |
| 101 | [@synt2x](https://github.com/synt2x) | 271 | Regular | 25 | 0 | 3 |
| 102 | [@melonqww](https://github.com/melonqww) | 264 | Regular | 8 | 2 | – |
| 103 | [@sashcheka](https://github.com/sashcheka) | 263 | Regular | 16 | 0 | 3 |
| 104 | [@Stolasbaby](https://github.com/Stolasbaby) | 251 | Regular | 13 | 4 | 6 |
| 105 | [@nikinamitech-cloud](https://github.com/nikinamitech-cloud) | 228 | Regular | 6 | 2 | 3 |
| 106 | [@fondton](https://github.com/fondton) | 220 | Regular | 13 | 0 | 50 |
| 107 | [@addavriance](https://github.com/addavriance) | 220 | Regular | 7 | 2 | – |
| 108 | [@egorprh](https://github.com/egorprh) | 218 | Regular | 20 | 0 | – |
| 109 | [@viteax](https://github.com/viteax) | 215 | Regular | 12 | 2 | 10 |
| 110 | [@maximlafe](https://github.com/maximlafe) | 210 | Regular | 8 | 0 | 3 |
| 111 | [@07MAXQ](https://github.com/07MAXQ) | 207 | Regular | 14 | 0 | – |
| 112 | [@MrJackcall](https://github.com/MrJackcall) | 201 | Regular | 32 | 1 | 18 |
| 113 | [@abubakrmmarufov-tech](https://github.com/abubakrmmarufov-tech) | 175 | Regular | 10 | 1 | 3 |
| 114 | [@gistrec](https://github.com/gistrec) | 174 | Regular | 5 | 1 | 75 |
| 115 | [@mrzavhorodnii](https://github.com/mrzavhorodnii) | 166 | Regular | 7 | 2 | – |
| 116 | [@divefoojewi](https://github.com/divefoojewi) | 164 | Regular | 10 | 0 | 55 |
| 117 | [@MrMeddox](https://github.com/MrMeddox) | 161 | Regular | 11 | 0 | – |
| 118 | [@H6Whub](https://github.com/H6Whub) | 156 | Regular | 8 | 0 | 12 |
| 119 | [@esurvanov](https://github.com/esurvanov) | 151 | Regular | 3 | 1 | – |
| 120 | [@elbekayibov-web](https://github.com/elbekayibov-web) | 150 | Regular | 4 | 2 | – |
| 121 | [@Plausha2267](https://github.com/Plausha2267) | 150 | Regular | 4 | 2 | – |
| 122 | [@almostpriyansh](https://github.com/almostpriyansh) | 146 | Contributor | 6 | 0 | – |
| 123 | [@IMBACOD](https://github.com/IMBACOD) | 143 | Contributor | 7 | 0 | – |
| 124 | [@Gwsq](https://github.com/Gwsq) | 141 | Contributor | 5 | 0 | – |
| 125 | [@Vantorrr](https://github.com/Vantorrr) | 139 | Contributor | 15 | 1 | – |
| 126 | [@escloseeysss](https://github.com/escloseeysss) | 139 | Contributor | 7 | 1 | 24 |
| 127 | [@qobulovasror](https://github.com/qobulovasror) | 138 | Contributor | 4 | 1 | – |
| 128 | [@EgoroffSoft](https://github.com/EgoroffSoft) | 134 | Contributor | 16 | 0 | 6 |
| 129 | [@elaylama](https://github.com/elaylama) | 131 | Contributor | 10 | 1 | 3 |
| 130 | [@sozidatel](https://github.com/sozidatel) | 128 | Contributor | 9 | 0 | 25 |
| 131 | [@githuber632](https://github.com/githuber632) | 117 | Contributor | 13 | 0 | – |
| 132 | [@pliseroid-glitch](https://github.com/pliseroid-glitch) | 116 | Contributor | 7 | 0 | 3 |
| 133 | [@arblark](https://github.com/arblark) | 116 | Contributor | 5 | 0 | – |
| 134 | [@quatr3ll](https://github.com/quatr3ll) | 109 | Contributor | 12 | 0 | – |
| 135 | [@abvgzxn](https://github.com/abvgzxn) | 108 | Contributor | 4 | 1 | – |
| 136 | [@saidraxmonovumarbek](https://github.com/saidraxmonovumarbek) | 106 | Contributor | 5 | 1 | – |
| 137 | [@tempalov](https://github.com/tempalov) | 106 | Contributor | 4 | 0 | – |
| 138 | [@Reitar0](https://github.com/Reitar0) | 103 | Contributor | 10 | 1 | – |
| 139 | [@Dezijer](https://github.com/Dezijer) | 101 | Contributor | 9 | 0 | – |
| 140 | [@zweeltow](https://github.com/zweeltow) | 100 | Contributor | 3 | 1 | – |
| 141 | [@MakStashkevich](https://github.com/MakStashkevich) | 100 | Contributor | 5 | 0 | – |
| 142 | [@goufon](https://github.com/goufon) | 94 | Contributor | 4 | 1 | 3 |
| 143 | [@brzvsk](https://github.com/brzvsk) | 88 | Contributor | 3 | 0 | – |
| 144 | [@denis1011101](https://github.com/denis1011101) | 85 | Contributor | 3 | 1 | – |
| 145 | [@jabrailkhalil](https://github.com/jabrailkhalil) | 85 | Contributor | 9 | 0 | – |
| 146 | [@Mnilax](https://github.com/Mnilax) | 85 | Contributor | 8 | 0 | – |
| 147 | [@gar28502-cyber](https://github.com/gar28502-cyber) | 84 | Contributor | 6 | 0 | – |
| 148 | [@Alexandr3-7](https://github.com/Alexandr3-7) | 83 | Contributor | 4 | 0 | – |
| 149 | [@alexanderpavlov01-cyber](https://github.com/alexanderpavlov01-cyber) | 76 | Contributor | 12 | 0 | 26 |
| 150 | [@citr00n](https://github.com/citr00n) | 75 | Contributor | 9 | 0 | 13 |
| 151 | [@whiteyod](https://github.com/whiteyod) | 75 | Contributor | 1 | 1 | – |
| 152 | [@Jiniys05](https://github.com/Jiniys05) | 73 | Contributor | 19 | 1 | – |
| 153 | [@EF-Code](https://github.com/EF-Code) | 72 | Contributor | 8 | 0 | – |
| 154 | [@Anton-Pankratov](https://github.com/Anton-Pankratov) | 72 | Contributor | 3 | 0 | 6 |
| 155 | [@Nel1r](https://github.com/Nel1r) | 69 | Contributor | 17 | 1 | – |
| 156 | [@Danechka17](https://github.com/Danechka17) | 69 | Contributor | 7 | 0 | 3 |
| 157 | [@Hqzdev](https://github.com/Hqzdev) | 66 | Contributor | 5 | 1 | – |
| 158 | [@Aerennel](https://github.com/Aerennel) | 65 | Contributor | 5 | 0 | – |
| 159 | [@sergey-hack](https://github.com/sergey-hack) | 63 | Contributor | 3 | 0 | 25 |
| 160 | [@Jamshid0601](https://github.com/Jamshid0601) | 62 | Contributor | 5 | 2 | – |
| 161 | [@Zero-Fetique](https://github.com/Zero-Fetique) | 51 | Contributor | 3 | 0 | – |
| 162 | [@Infinity-Kim](https://github.com/Infinity-Kim) | 50 | Contributor | 1 | 1 | – |
| 163 | [@kaktyz](https://github.com/kaktyz) | 50 | Contributor | 3 | 0 | – |
| 164 | [@tmlxrd](https://github.com/tmlxrd) | 50 | Contributor | 1 | 0 | 25 |
| 165 | [@MoPoZ76](https://github.com/MoPoZ76) | 49 | Newcomer | 4 | 0 | – |
| 166 | [@polikhronidi](https://github.com/polikhronidi) | 44 | Newcomer | 7 | 0 | 9 |
| 167 | [@Saidkamron123](https://github.com/Saidkamron123) | 44 | Newcomer | 3 | 0 | – |
| 168 | [@maximivanow2000-tech](https://github.com/maximivanow2000-tech) | 40 | Newcomer | 3 | 0 | 9 |
| 169 | [@awyzyyy1](https://github.com/awyzyyy1) | 40 | Newcomer | 2 | 0 | – |
| 170 | [@w3L1k](https://github.com/w3L1k) | 38 | Newcomer | 1 | 0 | – |
| 171 | [@kotekompotek](https://github.com/kotekompotek) | 38 | Newcomer | 1 | 0 | – |
| 172 | [@offkoenig](https://github.com/offkoenig) | 35 | Newcomer | 2 | 0 | – |
| 173 | [@hycosi](https://github.com/hycosi) | 35 | Newcomer | 2 | 0 | – |
| 174 | [@kellodori1](https://github.com/kellodori1) | 33 | Newcomer | 4 | 0 | 6 |
| 175 | [@andrewpozdnakov7-jpg](https://github.com/andrewpozdnakov7-jpg) | 31 | Newcomer | 2 | 0 | 3 |
| 176 | [@kesha1225](https://github.com/kesha1225) | 29 | Newcomer | 5 | 0 | – |
| 177 | [@c4tn0ir](https://github.com/c4tn0ir) | 29 | Newcomer | 5 | 0 | – |
| 178 | [@Shilmoon](https://github.com/Shilmoon) | 28 | Newcomer | 2 | 0 | – |
| 179 | [@morodima465-droid](https://github.com/morodima465-droid) | 28 | Newcomer | 7 | 0 | – |
| 180 | [@AlDtoll](https://github.com/AlDtoll) | 28 | Newcomer | 3 | 0 | – |
| 181 | [@aaaa24](https://github.com/aaaa24) | 26 | Newcomer | 4 | 0 | – |
| 182 | [@chentyke](https://github.com/chentyke) | 25 | Newcomer | 1 | 0 | – |
| 183 | [@voropaevv](https://github.com/voropaevv) | 25 | Newcomer | 1 | 0 | – |
| 184 | [@robotandrey](https://github.com/robotandrey) | 23 | Newcomer | 3 | 0 | – |
| 185 | [@veniamin-tsaryuk-kowalt](https://github.com/veniamin-tsaryuk-kowalt) | 21 | Newcomer | 6 | 0 | 3 |
| 186 | [@Sdravstvuite](https://github.com/Sdravstvuite) | 21 | Newcomer | 1 | 0 | 18 |
| 187 | [@a95885805-ux](https://github.com/a95885805-ux) | 20 | Newcomer | 2 | 0 | – |
| 188 | [@AlexandrBaranov7](https://github.com/AlexandrBaranov7) | 19 | Newcomer | 4 | 0 | – |
| 189 | [@Ratiug-99](https://github.com/Ratiug-99) | 19 | Newcomer | 2 | 0 | – |
| 190 | [@Scvairy](https://github.com/Scvairy) | 16 | Newcomer | 3 | 0 | – |
| 191 | [@cardanobuybot](https://github.com/cardanobuybot) | 16 | Newcomer | 2 | 0 | 3 |
| 192 | [@Raimbek-pro](https://github.com/Raimbek-pro) | 13 | Newcomer | 3 | 0 | – |
| 193 | [@muurakami](https://github.com/muurakami) | 13 | Newcomer | 2 | 0 | – |
| 194 | [@xOrb1t](https://github.com/xOrb1t) | 12 | Newcomer | 4 | 0 | – |
| 195 | [@Anton4ikk](https://github.com/Anton4ikk) | 10 | Newcomer | 1 | 0 | – |
| 196 | [@bw496915-cmyk](https://github.com/bw496915-cmyk) | 10 | Newcomer | 1 | 0 | – |
| 197 | [@st3ffix](https://github.com/st3ffix) | 10 | Newcomer | 1 | 0 | – |
| 198 | [@canyalyad-svg](https://github.com/canyalyad-svg) | 10 | Newcomer | 1 | 0 | – |
| 199 | [@alexandrkarachyov-beep](https://github.com/alexandrkarachyov-beep) | 10 | Newcomer | 1 | 0 | – |
| 200 | [@ok32](https://github.com/ok32) | 10 | Newcomer | 1 | 0 | – |
| 201 | [@Just9120](https://github.com/Just9120) | 10 | Newcomer | 1 | 0 | – |
| 202 | [@claerceo](https://github.com/claerceo) | 10 | Newcomer | 1 | 0 | – |
| 203 | [@froziiik](https://github.com/froziiik) | 10 | Newcomer | 1 | 0 | – |
| 204 | [@Golopmoui3](https://github.com/Golopmoui3) | 10 | Newcomer | 1 | 0 | – |
| 205 | [@Shk337](https://github.com/Shk337) | 6 | Newcomer | 2 | 0 | – |
| 206 | [@Volodymyr4K](https://github.com/Volodymyr4K) | 6 | Newcomer | 2 | 0 | – |
| 207 | [@Andyov0](https://github.com/Andyov0) | 6 | Newcomer | 1 | 0 | 3 |
| 208 | [@sozdatel3](https://github.com/sozdatel3) | 3 | Newcomer | 1 | 0 | – |
| 209 | [@sequoiatreeseed](https://github.com/sequoiatreeseed) | 3 | Newcomer | 1 | 0 | – |
| 210 | [@daniil161ru](https://github.com/daniil161ru) | 3 | Newcomer | 1 | 0 | – |
| 211 | [@pepelaz1](https://github.com/pepelaz1) | 3 | Newcomer | 1 | 0 | – |
| 212 | [@speech115](https://github.com/speech115) | 3 | Newcomer | 1 | 0 | – |
| 213 | [@HsEarth](https://github.com/HsEarth) | 3 | Newcomer | 1 | 0 | – |
