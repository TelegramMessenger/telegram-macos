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
| 1 🥇 | [@kremnyi](https://github.com/kremnyi) | 24816 | Legend | 1046 | 162 | 3574 |
| 2 🥈 | [@lexeler](https://github.com/lexeler) | 23531 | Legend | 434 | 153 | 4877 |
| 3 🥉 | [@lincoln-study](https://github.com/lincoln-study) | 11004 | Legend | 178 | 87 | 2382 |
| 4 | [@PeterTokmakov](https://github.com/PeterTokmakov) | 7916 | Legend | 376 | 89 | 1309 |
| 5 | [@amrual](https://github.com/amrual) | 7876 | Legend | 283 | 20 | 2178 |
| 6 | [@akamevsworld](https://github.com/akamevsworld) | 7765 | Legend | 371 | 62 | 3431 |
| 7 | [@vedma1337](https://github.com/vedma1337) | 7619 | Legend | 200 | 46 | 1923 |
| 8 | [@idkemty](https://github.com/idkemty) | 6110 | Legend | 419 | 37 | 319 |
| 9 | [@null00x](https://github.com/null00x) | 5734 | Legend | 183 | 29 | 651 |
| 10 | [@shttrkk](https://github.com/shttrkk) | 5403 | Legend | 155 | 36 | 433 |
| 11 | [@prorok210](https://github.com/prorok210) | 5035 | Legend | 96 | 49 | 665 |
| 12 | [@adirov](https://github.com/adirov) | 4195 | Legend | 83 | 35 | 413 |
| 13 | [@markovvii](https://github.com/markovvii) | 4124 | Legend | 73 | 38 | 410 |
| 14 | [@Jevga22](https://github.com/Jevga22) | 4044 | Legend | 126 | 29 | 57 |
| 15 | [@scarexx](https://github.com/scarexx) | 3992 | Legend | 120 | 39 | 154 |
| 16 | [@vezmenov](https://github.com/vezmenov) | 3966 | Legend | 185 | 15 | 154 |
| 17 | [@DanielLetto2020](https://github.com/DanielLetto2020) | 3826 | Legend | 88 | 29 | 2133 |
| 18 | [@Ampermetorka](https://github.com/Ampermetorka) | 3780 | Legend | 117 | 26 | 76 |
| 19 | [@savvax](https://github.com/savvax) | 3732 | Legend | 73 | 33 | 297 |
| 20 | [@Zebatuq](https://github.com/Zebatuq) | 3394 | Legend | 89 | 19 | 30 |
| 21 | [@fizicore](https://github.com/fizicore) | 3294 | Legend | 68 | 33 | 126 |
| 22 | [@MYRSGRAL](https://github.com/MYRSGRAL) | 2815 | Legend | 169 | 41 | 452 |
| 23 | [@korolevpavel](https://github.com/korolevpavel) | 2708 | Legend | 152 | 6 | 214 |
| 24 | [@bozzhik](https://github.com/bozzhik) | 2617 | Legend | 59 | 19 | 166 |
| 25 | [@Stognushenko12](https://github.com/Stognushenko12) | 2347 | Legend | 72 | 26 | – |
| 26 | [@Radomir-Aksenenko](https://github.com/Radomir-Aksenenko) | 2201 | Legend | 86 | 12 | 329 |
| 27 | [@set-night](https://github.com/set-night) | 2109 | Legend | 73 | 11 | 334 |
| 28 | [@le-sanzhar](https://github.com/le-sanzhar) | 2071 | Legend | 37 | 15 | 319 |
| 29 | [@CBEPX](https://github.com/CBEPX) | 2004 | Legend | 33 | 19 | 12 |
| 30 | [@Breakdownx](https://github.com/Breakdownx) | 1994 | Legend | 56 | 20 | 56 |
| 31 | [@Alkury](https://github.com/Alkury) | 1878 | Legend | 55 | 12 | 108 |
| 32 | [@Zhelobov](https://github.com/Zhelobov) | 1793 | Legend | 70 | 42 | 9 |
| 33 | [@null-nick](https://github.com/null-nick) | 1688 | Legend | 97 | 13 | 6 |
| 34 | [@waitmyhomie](https://github.com/waitmyhomie) | 1682 | Legend | 44 | 8 | 299 |
| 35 | [@TinyFrontier](https://github.com/TinyFrontier) | 1572 | Legend | 25 | 15 | – |
| 36 | [@farmneft](https://github.com/farmneft) | 1526 | Legend | 64 | 21 | 346 |
| 37 | [@lickovan2](https://github.com/lickovan2) | 1479 | Legend | 47 | 11 | – |
| 38 | [@4RH1T3CT0R7](https://github.com/4RH1T3CT0R7) | 1471 | Legend | 34 | 12 | 80 |
| 39 | [@ZHURIk29](https://github.com/ZHURIk29) | 1432 | Legend | 34 | 12 | 31 |
| 40 | [@roxyash](https://github.com/roxyash) | 1427 | Legend | 25 | 12 | 56 |
| 41 | [@TheStalin1](https://github.com/TheStalin1) | 1371 | Legend | 104 | 3 | 58 |
| 42 | [@Pilot767](https://github.com/Pilot767) | 1297 | Legend | 23 | 13 | 100 |
| 43 | [@linkoln-1](https://github.com/linkoln-1) | 1175 | Legend | 21 | 11 | 38 |
| 44 | [@SrlDnk](https://github.com/SrlDnk) | 1165 | Legend | 33 | 9 | – |
| 45 | [@VolokhMike](https://github.com/VolokhMike) | 1161 | Legend | 20 | 9 | 231 |
| 46 | [@Asofwar](https://github.com/Asofwar) | 1141 | Legend | 30 | 6 | 227 |
| 47 | [@yakushevhk](https://github.com/yakushevhk) | 1108 | Legend | 70 | 5 | 243 |
| 48 | [@thmoscow-byte](https://github.com/thmoscow-byte) | 1107 | Legend | 26 | 11 | 9 |
| 49 | [@v0id-core](https://github.com/v0id-core) | 1079 | Legend | 56 | 6 | 16 |
| 50 | [@TysikGG](https://github.com/TysikGG) | 1038 | Legend | 60 | 10 | 150 |
| 51 | [@egoritak](https://github.com/egoritak) | 1025 | Legend | 22 | 10 | – |
| 52 | [@ludislav](https://github.com/ludislav) | 990 | Legend | 29 | 7 | 30 |
| 53 | [@tkorsi](https://github.com/tkorsi) | 978 | Legend | 19 | 11 | 3 |
| 54 | [@ghostoftheeleven](https://github.com/ghostoftheeleven) | 913 | Legend | 25 | 3 | 194 |
| 55 | [@tempalov](https://github.com/tempalov) | 912 | Legend | 19 | 7 | – |
| 56 | [@Zeosp](https://github.com/Zeosp) | 868 | Legend | 20 | 8 | 50 |
| 57 | [@jettsba](https://github.com/jettsba) | 854 | Legend | 25 | 3 | 75 |
| 58 | [@gulldan](https://github.com/gulldan) | 839 | Legend | 10 | 8 | 188 |
| 59 | [@ymiletsgo-design](https://github.com/ymiletsgo-design) | 823 | Legend | 41 | 2 | – |
| 60 | [@KLFzx](https://github.com/KLFzx) | 814 | Legend | 18 | 7 | 3 |
| 61 | [@Sspozi](https://github.com/Sspozi) | 797 | Legend | 23 | 7 | – |
| 62 | [@Kapuletti27](https://github.com/Kapuletti27) | 765 | Legend | 23 | 3 | – |
| 63 | [@DanyXC01](https://github.com/DanyXC01) | 752 | Legend | 26 | 4 | – |
| 64 | [@larrymandes](https://github.com/larrymandes) | 739 | Legend | 37 | 2 | 29 |
| 65 | [@alemxaknazarov](https://github.com/alemxaknazarov) | 734 | Legend | 18 | 6 | 199 |
| 66 | [@ivan-magda](https://github.com/ivan-magda) | 723 | Legend | 28 | 2 | – |
| 67 | [@apolovenckov](https://github.com/apolovenckov) | 708 | Legend | 34 | 1 | – |
| 68 | [@govbss-spec](https://github.com/govbss-spec) | 705 | Legend | 18 | 7 | 6 |
| 69 | [@RealMidnightman](https://github.com/RealMidnightman) | 666 | Legend | 15 | 8 | – |
| 70 | [@vanulkins](https://github.com/vanulkins) | 650 | Legend | 39 | 1 | – |
| 71 | [@niikmynick](https://github.com/niikmynick) | 628 | Legend | 18 | 5 | – |
| 72 | [@zetgame123](https://github.com/zetgame123) | 626 | Legend | 33 | 2 | 143 |
| 73 | [@BayDACK777](https://github.com/BayDACK777) | 616 | Legend | 15 | 9 | 3 |
| 74 | [@aghasigrigorian](https://github.com/aghasigrigorian) | 616 | Legend | 18 | 5 | 9 |
| 75 | [@ded-achtung](https://github.com/ded-achtung) | 607 | Legend | 23 | 6 | – |
| 76 | [@DemidPT](https://github.com/DemidPT) | 604 | Legend | 12 | 7 | – |
| 77 | [@vexi1es](https://github.com/vexi1es) | 600 | Legend | 15 | 4 | – |
| 78 | [@expl9dE](https://github.com/expl9dE) | 585 | Core | 36 | 0 | 3 |
| 79 | [@weeik28](https://github.com/weeik28) | 536 | Core | 25 | 3 | 37 |
| 80 | [@0443n](https://github.com/0443n) | 534 | Core | 29 | 2 | 15 |
| 81 | [@Devilumen](https://github.com/Devilumen) | 528 | Core | 20 | 10 | 3 |
| 82 | [@Tomato1337](https://github.com/Tomato1337) | 526 | Core | 13 | 7 | – |
| 83 | [@c1osed1](https://github.com/c1osed1) | 524 | Core | 23 | 2 | – |
| 84 | [@toolittlecakes](https://github.com/toolittlecakes) | 510 | Core | 15 | 3 | – |
| 85 | [@NoCodeBugsFree](https://github.com/NoCodeBugsFree) | 476 | Core | 13 | 4 | – |
| 86 | [@vitalikgpt](https://github.com/vitalikgpt) | 469 | Core | 15 | 3 | – |
| 87 | [@quatr3ll](https://github.com/quatr3ll) | 453 | Core | 70 | 1 | – |
| 88 | [@kirrpletnev-svg](https://github.com/kirrpletnev-svg) | 450 | Core | 20 | 4 | 25 |
| 89 | [@letmehateu](https://github.com/letmehateu) | 446 | Core | 20 | 4 | – |
| 90 | [@tazhate](https://github.com/tazhate) | 444 | Core | 73 | 0 | 12 |
| 91 | [@atvrd](https://github.com/atvrd) | 440 | Core | 28 | 2 | 33 |
| 92 | [@howdeploy](https://github.com/howdeploy) | 436 | Core | 13 | 2 | 25 |
| 93 | [@MAKSIM496](https://github.com/MAKSIM496) | 428 | Core | 48 | 2 | – |
| 94 | [@ballisarium](https://github.com/ballisarium) | 418 | Core | 17 | 1 | – |
| 95 | [@oviron](https://github.com/oviron) | 393 | Core | 25 | 4 | 9 |
| 96 | [@Danechka17](https://github.com/Danechka17) | 366 | Core | 25 | 0 | 3 |
| 97 | [@artembyblik337](https://github.com/artembyblik337) | 364 | Core | 19 | 0 | – |
| 98 | [@LDY55](https://github.com/LDY55) | 349 | Core | 19 | 1 | 84 |
| 99 | [@gistrec](https://github.com/gistrec) | 340 | Core | 9 | 2 | 75 |
| 100 | [@arblark](https://github.com/arblark) | 339 | Core | 24 | 0 | – |
| 101 | [@sashcheka](https://github.com/sashcheka) | 326 | Core | 23 | 0 | 3 |
| 102 | [@melonqww](https://github.com/melonqww) | 304 | Core | 11 | 2 | – |
| 103 | [@Igor-bite](https://github.com/Igor-bite) | 302 | Core | 6 | 2 | – |
| 104 | [@ixorium1337](https://github.com/ixorium1337) | 298 | Regular | 12 | 6 | – |
| 105 | [@IMBACOD](https://github.com/IMBACOD) | 289 | Regular | 22 | 0 | – |
| 106 | [@synt2x](https://github.com/synt2x) | 281 | Regular | 26 | 0 | 3 |
| 107 | [@Chr0mat1x](https://github.com/Chr0mat1x) | 278 | Regular | 12 | 2 | – |
| 108 | [@starsinc1708](https://github.com/starsinc1708) | 276 | Regular | 58 | 0 | – |
| 109 | [@Mnilax](https://github.com/Mnilax) | 274 | Regular | 18 | 0 | – |
| 110 | [@funkovx](https://github.com/funkovx) | 271 | Regular | 8 | 2 | – |
| 111 | [@Dezijer](https://github.com/Dezijer) | 252 | Regular | 17 | 0 | – |
| 112 | [@Stolasbaby](https://github.com/Stolasbaby) | 251 | Regular | 13 | 4 | 6 |
| 113 | [@Gwsq](https://github.com/Gwsq) | 247 | Regular | 12 | 0 | – |
| 114 | [@nikinamitech-cloud](https://github.com/nikinamitech-cloud) | 228 | Regular | 6 | 2 | 3 |
| 115 | [@fondton](https://github.com/fondton) | 220 | Regular | 13 | 0 | 50 |
| 116 | [@addavriance](https://github.com/addavriance) | 220 | Regular | 7 | 2 | – |
| 117 | [@Aerennel](https://github.com/Aerennel) | 220 | Regular | 19 | 0 | – |
| 118 | [@egorprh](https://github.com/egorprh) | 218 | Regular | 20 | 0 | – |
| 119 | [@viteax](https://github.com/viteax) | 215 | Regular | 12 | 2 | 10 |
| 120 | [@esurvanov](https://github.com/esurvanov) | 214 | Regular | 5 | 1 | – |
| 121 | [@maximlafe](https://github.com/maximlafe) | 210 | Regular | 8 | 0 | 3 |
| 122 | [@07MAXQ](https://github.com/07MAXQ) | 207 | Regular | 14 | 0 | – |
| 123 | [@MrJackcall](https://github.com/MrJackcall) | 201 | Regular | 32 | 1 | 18 |
| 124 | [@abubakrmmarufov-tech](https://github.com/abubakrmmarufov-tech) | 175 | Regular | 10 | 1 | 3 |
| 125 | [@mrzavhorodnii](https://github.com/mrzavhorodnii) | 166 | Regular | 7 | 2 | – |
| 126 | [@pliseroid-glitch](https://github.com/pliseroid-glitch) | 166 | Regular | 9 | 0 | 3 |
| 127 | [@divefoojewi](https://github.com/divefoojewi) | 164 | Regular | 10 | 0 | 55 |
| 128 | [@MrMeddox](https://github.com/MrMeddox) | 161 | Regular | 11 | 0 | – |
| 129 | [@VladislavKrasnov](https://github.com/VladislavKrasnov) | 161 | Regular | 4 | 1 | – |
| 130 | [@Plausha2267](https://github.com/Plausha2267) | 160 | Regular | 5 | 2 | – |
| 131 | [@EgoroffSoft](https://github.com/EgoroffSoft) | 157 | Regular | 19 | 0 | 6 |
| 132 | [@H6Whub](https://github.com/H6Whub) | 156 | Regular | 8 | 0 | 12 |
| 133 | [@elbekayibov-web](https://github.com/elbekayibov-web) | 150 | Regular | 4 | 2 | – |
| 134 | [@almostpriyansh](https://github.com/almostpriyansh) | 146 | Contributor | 6 | 0 | – |
| 135 | [@Vantorrr](https://github.com/Vantorrr) | 139 | Contributor | 15 | 1 | – |
| 136 | [@escloseeysss](https://github.com/escloseeysss) | 139 | Contributor | 7 | 1 | 24 |
| 137 | [@qobulovasror](https://github.com/qobulovasror) | 138 | Contributor | 4 | 1 | – |
| 138 | [@elaylama](https://github.com/elaylama) | 131 | Contributor | 10 | 1 | 3 |
| 139 | [@sozidatel](https://github.com/sozidatel) | 128 | Contributor | 9 | 0 | 25 |
| 140 | [@w3L1k](https://github.com/w3L1k) | 119 | Contributor | 5 | 0 | – |
| 141 | [@githuber632](https://github.com/githuber632) | 117 | Contributor | 13 | 0 | – |
| 142 | [@Alexandr3-7](https://github.com/Alexandr3-7) | 114 | Contributor | 8 | 0 | – |
| 143 | [@Golopmoui3](https://github.com/Golopmoui3) | 111 | Contributor | 4 | 0 | – |
| 144 | [@abvgzxn](https://github.com/abvgzxn) | 108 | Contributor | 4 | 1 | – |
| 145 | [@saidraxmonovumarbek](https://github.com/saidraxmonovumarbek) | 106 | Contributor | 5 | 1 | – |
| 146 | [@Reitar0](https://github.com/Reitar0) | 103 | Contributor | 10 | 1 | – |
| 147 | [@qupe](https://github.com/qupe) | 102 | Contributor | 8 | 0 | – |
| 148 | [@zweeltow](https://github.com/zweeltow) | 100 | Contributor | 3 | 1 | – |
| 149 | [@MakStashkevich](https://github.com/MakStashkevich) | 100 | Contributor | 5 | 0 | – |
| 150 | [@goufon](https://github.com/goufon) | 94 | Contributor | 4 | 1 | 3 |
| 151 | [@brzvsk](https://github.com/brzvsk) | 88 | Contributor | 3 | 0 | – |
| 152 | [@dispetcherkeks0](https://github.com/dispetcherkeks0) | 86 | Contributor | 4 | 0 | – |
| 153 | [@denis1011101](https://github.com/denis1011101) | 85 | Contributor | 3 | 1 | – |
| 154 | [@jabrailkhalil](https://github.com/jabrailkhalil) | 85 | Contributor | 9 | 0 | – |
| 155 | [@gar28502-cyber](https://github.com/gar28502-cyber) | 84 | Contributor | 6 | 0 | – |
| 156 | [@alexanderpavlov01-cyber](https://github.com/alexanderpavlov01-cyber) | 76 | Contributor | 12 | 0 | 26 |
| 157 | [@citr00n](https://github.com/citr00n) | 75 | Contributor | 9 | 0 | 13 |
| 158 | [@whiteyod](https://github.com/whiteyod) | 75 | Contributor | 1 | 1 | – |
| 159 | [@kaktyz](https://github.com/kaktyz) | 75 | Contributor | 8 | 0 | – |
| 160 | [@Jiniys05](https://github.com/Jiniys05) | 73 | Contributor | 19 | 1 | – |
| 161 | [@EF-Code](https://github.com/EF-Code) | 72 | Contributor | 8 | 0 | – |
| 162 | [@Anton-Pankratov](https://github.com/Anton-Pankratov) | 72 | Contributor | 3 | 0 | 6 |
| 163 | [@Nel1r](https://github.com/Nel1r) | 69 | Contributor | 17 | 1 | – |
| 164 | [@Hqzdev](https://github.com/Hqzdev) | 66 | Contributor | 5 | 1 | – |
| 165 | [@AlDtoll](https://github.com/AlDtoll) | 66 | Contributor | 9 | 0 | – |
| 166 | [@sergey-hack](https://github.com/sergey-hack) | 66 | Contributor | 4 | 0 | 25 |
| 167 | [@Jamshid0601](https://github.com/Jamshid0601) | 62 | Contributor | 5 | 2 | – |
| 168 | [@AlexandrBaranov7](https://github.com/AlexandrBaranov7) | 54 | Contributor | 6 | 0 | – |
| 169 | [@omauser119](https://github.com/omauser119) | 53 | Contributor | 2 | 0 | – |
| 170 | [@Zero-Fetique](https://github.com/Zero-Fetique) | 51 | Contributor | 3 | 0 | – |
| 171 | [@Infinity-Kim](https://github.com/Infinity-Kim) | 50 | Contributor | 1 | 1 | – |
| 172 | [@tmlxrd](https://github.com/tmlxrd) | 50 | Contributor | 1 | 0 | 25 |
| 173 | [@MoPoZ76](https://github.com/MoPoZ76) | 49 | Newcomer | 4 | 0 | – |
| 174 | [@polikhronidi](https://github.com/polikhronidi) | 44 | Newcomer | 7 | 0 | 9 |
| 175 | [@Saidkamron123](https://github.com/Saidkamron123) | 44 | Newcomer | 3 | 0 | – |
| 176 | [@maximivanow2000-tech](https://github.com/maximivanow2000-tech) | 40 | Newcomer | 3 | 0 | 9 |
| 177 | [@awyzyyy1](https://github.com/awyzyyy1) | 40 | Newcomer | 2 | 0 | – |
| 178 | [@kotekompotek](https://github.com/kotekompotek) | 38 | Newcomer | 1 | 0 | – |
| 179 | [@Mort1d](https://github.com/Mort1d) | 38 | Newcomer | 1 | 0 | – |
| 180 | [@insomfaze](https://github.com/insomfaze) | 38 | Newcomer | 1 | 0 | – |
| 181 | [@fiks9](https://github.com/fiks9) | 38 | Newcomer | 1 | 0 | – |
| 182 | [@offkoenig](https://github.com/offkoenig) | 35 | Newcomer | 2 | 0 | – |
| 183 | [@hycosi](https://github.com/hycosi) | 35 | Newcomer | 2 | 0 | – |
| 184 | [@kellodori1](https://github.com/kellodori1) | 33 | Newcomer | 4 | 0 | 6 |
| 185 | [@andrewpozdnakov7-jpg](https://github.com/andrewpozdnakov7-jpg) | 31 | Newcomer | 2 | 0 | 3 |
| 186 | [@a95885805-ux](https://github.com/a95885805-ux) | 30 | Newcomer | 3 | 0 | – |
| 187 | [@kesha1225](https://github.com/kesha1225) | 29 | Newcomer | 5 | 0 | – |
| 188 | [@c4tn0ir](https://github.com/c4tn0ir) | 29 | Newcomer | 5 | 0 | – |
| 189 | [@Shilmoon](https://github.com/Shilmoon) | 28 | Newcomer | 2 | 0 | – |
| 190 | [@morodima465-droid](https://github.com/morodima465-droid) | 28 | Newcomer | 7 | 0 | – |
| 191 | [@maksvavrikNAU](https://github.com/maksvavrikNAU) | 28 | Newcomer | 2 | 0 | – |
| 192 | [@aaaa24](https://github.com/aaaa24) | 26 | Newcomer | 4 | 0 | – |
| 193 | [@chentyke](https://github.com/chentyke) | 25 | Newcomer | 1 | 0 | – |
| 194 | [@voropaevv](https://github.com/voropaevv) | 25 | Newcomer | 1 | 0 | – |
| 195 | [@robotandrey](https://github.com/robotandrey) | 23 | Newcomer | 3 | 0 | – |
| 196 | [@Ratiug-99](https://github.com/Ratiug-99) | 22 | Newcomer | 3 | 0 | – |
| 197 | [@veniamin-tsaryuk-kowalt](https://github.com/veniamin-tsaryuk-kowalt) | 21 | Newcomer | 6 | 0 | 3 |
| 198 | [@Sdravstvuite](https://github.com/Sdravstvuite) | 21 | Newcomer | 1 | 0 | 18 |
| 199 | [@Scvairy](https://github.com/Scvairy) | 16 | Newcomer | 3 | 0 | – |
| 200 | [@cardanobuybot](https://github.com/cardanobuybot) | 16 | Newcomer | 2 | 0 | 3 |
| 201 | [@Raimbek-pro](https://github.com/Raimbek-pro) | 13 | Newcomer | 3 | 0 | – |
| 202 | [@muurakami](https://github.com/muurakami) | 13 | Newcomer | 2 | 0 | – |
| 203 | [@xOrb1t](https://github.com/xOrb1t) | 12 | Newcomer | 4 | 0 | – |
| 204 | [@Anton4ikk](https://github.com/Anton4ikk) | 10 | Newcomer | 1 | 0 | – |
| 205 | [@bw496915-cmyk](https://github.com/bw496915-cmyk) | 10 | Newcomer | 1 | 0 | – |
| 206 | [@st3ffix](https://github.com/st3ffix) | 10 | Newcomer | 1 | 0 | – |
| 207 | [@canyalyad-svg](https://github.com/canyalyad-svg) | 10 | Newcomer | 1 | 0 | – |
| 208 | [@alexandrkarachyov-beep](https://github.com/alexandrkarachyov-beep) | 10 | Newcomer | 1 | 0 | – |
| 209 | [@ok32](https://github.com/ok32) | 10 | Newcomer | 1 | 0 | – |
| 210 | [@Just9120](https://github.com/Just9120) | 10 | Newcomer | 1 | 0 | – |
| 211 | [@claerceo](https://github.com/claerceo) | 10 | Newcomer | 1 | 0 | – |
| 212 | [@froziiik](https://github.com/froziiik) | 10 | Newcomer | 1 | 0 | – |
| 213 | [@Shk337](https://github.com/Shk337) | 6 | Newcomer | 2 | 0 | – |
| 214 | [@Volodymyr4K](https://github.com/Volodymyr4K) | 6 | Newcomer | 2 | 0 | – |
| 215 | [@Andyov0](https://github.com/Andyov0) | 6 | Newcomer | 1 | 0 | 3 |
| 216 | [@sozdatel3](https://github.com/sozdatel3) | 3 | Newcomer | 1 | 0 | – |
| 217 | [@sequoiatreeseed](https://github.com/sequoiatreeseed) | 3 | Newcomer | 1 | 0 | – |
| 218 | [@daniil161ru](https://github.com/daniil161ru) | 3 | Newcomer | 1 | 0 | – |
| 219 | [@pepelaz1](https://github.com/pepelaz1) | 3 | Newcomer | 1 | 0 | – |
| 220 | [@speech115](https://github.com/speech115) | 3 | Newcomer | 1 | 0 | – |
| 221 | [@HsEarth](https://github.com/HsEarth) | 3 | Newcomer | 1 | 0 | – |
| 222 | [@miuton](https://github.com/miuton) | 3 | Newcomer | 1 | 0 | – |
