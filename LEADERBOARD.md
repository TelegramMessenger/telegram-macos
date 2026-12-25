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
| 1 🥇 | [@kremnyi](https://github.com/kremnyi) | 9114 | Legend | 708 | 95 | 70 |
| 2 🥈 | [@lexeler](https://github.com/lexeler) | 8760 | Legend | 127 | 93 | 18 |
| 3 🥉 | [@PeterTokmakov](https://github.com/PeterTokmakov) | 7732 | Legend | 370 | 88 | 1309 |
| 4 | [@akamevsworld](https://github.com/akamevsworld) | 7233 | Legend | 332 | 59 | 3431 |
| 5 | [@idkemty](https://github.com/idkemty) | 5045 | Legend | 384 | 30 | 319 |
| 6 | [@lincoln-study](https://github.com/lincoln-study) | 4600 | Legend | 82 | 56 | 50 |
| 7 | [@vedma1337](https://github.com/vedma1337) | 4061 | Legend | 129 | 31 | 614 |
| 8 | [@DanielLetto2020](https://github.com/DanielLetto2020) | 3717 | Legend | 80 | 29 | 2133 |
| 9 | [@savvax](https://github.com/savvax) | 3062 | Legend | 65 | 29 | 96 |
| 10 | [@markovvii](https://github.com/markovvii) | 2417 | Legend | 48 | 22 | 121 |
| 11 | [@MYRSGRAL](https://github.com/MYRSGRAL) | 2414 | Legend | 140 | 41 | 452 |
| 12 | [@Stognushenko12](https://github.com/Stognushenko12) | 2197 | Legend | 69 | 24 | – |
| 13 | [@set-night](https://github.com/set-night) | 2028 | Legend | 71 | 10 | 334 |
| 14 | [@Alkury](https://github.com/Alkury) | 1878 | Legend | 55 | 12 | 108 |
| 15 | [@CBEPX](https://github.com/CBEPX) | 1876 | Legend | 29 | 18 | 12 |
| 16 | [@Jevga22](https://github.com/Jevga22) | 1812 | Legend | 43 | 18 | 57 |
| 17 | [@Zhelobov](https://github.com/Zhelobov) | 1730 | Legend | 68 | 42 | 9 |
| 18 | [@fizicore](https://github.com/fizicore) | 1608 | Legend | 31 | 18 | 51 |
| 19 | [@null00x](https://github.com/null00x) | 1545 | Legend | 29 | 16 | 353 |
| 20 | [@Ampermetorka](https://github.com/Ampermetorka) | 1507 | Legend | 27 | 17 | – |
| 21 | [@4RH1T3CT0R7](https://github.com/4RH1T3CT0R7) | 1471 | Legend | 34 | 12 | 80 |
| 22 | [@Breakdownx](https://github.com/Breakdownx) | 1452 | Legend | 36 | 18 | 18 |
| 23 | [@null-nick](https://github.com/null-nick) | 1449 | Legend | 90 | 12 | 6 |
| 24 | [@farmneft](https://github.com/farmneft) | 1449 | Legend | 55 | 21 | 346 |
| 25 | [@roxyash](https://github.com/roxyash) | 1352 | Legend | 24 | 12 | 6 |
| 26 | [@scarexx](https://github.com/scarexx) | 1339 | Legend | 49 | 17 | 154 |
| 27 | [@TinyFrontier](https://github.com/TinyFrontier) | 1256 | Legend | 19 | 12 | – |
| 28 | [@adirov](https://github.com/adirov) | 1230 | Legend | 18 | 12 | 3 |
| 29 | [@linkoln-1](https://github.com/linkoln-1) | 1137 | Legend | 21 | 11 | – |
| 30 | [@TysikGG](https://github.com/TysikGG) | 1038 | Legend | 60 | 10 | 150 |
| 31 | [@yakushevhk](https://github.com/yakushevhk) | 1032 | Legend | 65 | 5 | 243 |
| 32 | [@Asofwar](https://github.com/Asofwar) | 1027 | Legend | 27 | 6 | 227 |
| 33 | [@ZHURIk29](https://github.com/ZHURIk29) | 997 | Legend | 21 | 10 | 31 |
| 34 | [@shttrkk](https://github.com/shttrkk) | 984 | Legend | 32 | 10 | 21 |
| 35 | [@egoritak](https://github.com/egoritak) | 949 | Legend | 20 | 10 | – |
| 36 | [@bozzhik](https://github.com/bozzhik) | 904 | Legend | 19 | 9 | 3 |
| 37 | [@Pilot767](https://github.com/Pilot767) | 847 | Legend | 16 | 9 | – |
| 38 | [@Sspozi](https://github.com/Sspozi) | 797 | Legend | 23 | 7 | – |
| 39 | [@ludislav](https://github.com/ludislav) | 789 | Legend | 25 | 5 | 30 |
| 40 | [@v0id-core](https://github.com/v0id-core) | 789 | Legend | 33 | 6 | 16 |
| 41 | [@DanyXC01](https://github.com/DanyXC01) | 752 | Legend | 26 | 4 | – |
| 42 | [@Zeosp](https://github.com/Zeosp) | 718 | Legend | 17 | 6 | 50 |
| 43 | [@thmoscow-byte](https://github.com/thmoscow-byte) | 717 | Legend | 18 | 8 | 9 |
| 44 | [@alemxaknazarov](https://github.com/alemxaknazarov) | 684 | Legend | 17 | 5 | 199 |
| 45 | [@apolovenckov](https://github.com/apolovenckov) | 670 | Legend | 33 | 1 | – |
| 46 | [@TheStalin1](https://github.com/TheStalin1) | 659 | Legend | 62 | 3 | 48 |
| 47 | [@vanulkins](https://github.com/vanulkins) | 650 | Legend | 39 | 1 | – |
| 48 | [@le-sanzhar](https://github.com/le-sanzhar) | 622 | Legend | 11 | 7 | 9 |
| 49 | [@BayDACK777](https://github.com/BayDACK777) | 616 | Legend | 15 | 9 | 3 |
| 50 | [@aghasigrigorian](https://github.com/aghasigrigorian) | 616 | Legend | 18 | 5 | 9 |
| 51 | [@vezmenov](https://github.com/vezmenov) | 613 | Legend | 15 | 5 | – |
| 52 | [@ded-achtung](https://github.com/ded-achtung) | 607 | Legend | 23 | 6 | – |
| 53 | [@zetgame123](https://github.com/zetgame123) | 601 | Legend | 32 | 2 | 143 |
| 54 | [@Radomir-Aksenenko](https://github.com/Radomir-Aksenenko) | 594 | Core | 14 | 4 | 314 |
| 55 | [@korolevpavel](https://github.com/korolevpavel) | 569 | Core | 33 | 0 | 6 |
| 56 | [@Devilumen](https://github.com/Devilumen) | 528 | Core | 20 | 10 | 3 |
| 57 | [@c1osed1](https://github.com/c1osed1) | 524 | Core | 23 | 2 | – |
| 58 | [@RealMidnightman](https://github.com/RealMidnightman) | 516 | Core | 13 | 6 | – |
| 59 | [@lickovan2](https://github.com/lickovan2) | 507 | Core | 12 | 7 | – |
| 60 | [@weeik28](https://github.com/weeik28) | 498 | Core | 24 | 3 | 37 |
| 61 | [@govbss-spec](https://github.com/govbss-spec) | 482 | Core | 10 | 6 | 6 |
| 62 | [@waitmyhomie](https://github.com/waitmyhomie) | 450 | Core | 16 | 1 | 34 |
| 63 | [@letmehateu](https://github.com/letmehateu) | 446 | Core | 20 | 4 | – |
| 64 | [@DemidPT](https://github.com/DemidPT) | 440 | Core | 7 | 6 | – |
| 65 | [@vitalikgpt](https://github.com/vitalikgpt) | 431 | Core | 14 | 3 | – |
| 66 | [@tkorsi](https://github.com/tkorsi) | 428 | Core | 6 | 6 | 3 |
| 67 | [@larrymandes](https://github.com/larrymandes) | 415 | Core | 25 | 1 | 29 |
| 68 | [@MAKSIM496](https://github.com/MAKSIM496) | 409 | Core | 46 | 2 | – |
| 69 | [@atvrd](https://github.com/atvrd) | 402 | Core | 27 | 2 | 33 |
| 70 | [@oviron](https://github.com/oviron) | 393 | Core | 25 | 4 | 9 |
| 71 | [@artembyblik337](https://github.com/artembyblik337) | 364 | Core | 19 | 0 | – |
| 72 | [@NoCodeBugsFree](https://github.com/NoCodeBugsFree) | 363 | Core | 11 | 3 | – |
| 73 | [@kirrpletnev-svg](https://github.com/kirrpletnev-svg) | 362 | Core | 18 | 3 | 25 |
| 74 | [@KLFzx](https://github.com/KLFzx) | 357 | Core | 8 | 3 | 3 |
| 75 | [@vexi1es](https://github.com/vexi1es) | 336 | Core | 8 | 3 | – |
| 76 | [@LDY55](https://github.com/LDY55) | 324 | Core | 18 | 1 | 84 |
| 77 | [@ballisarium](https://github.com/ballisarium) | 312 | Core | 12 | 1 | – |
| 78 | [@ixorium1337](https://github.com/ixorium1337) | 298 | Regular | 12 | 6 | – |
| 79 | [@toolittlecakes](https://github.com/toolittlecakes) | 292 | Regular | 10 | 1 | – |
| 80 | [@funkovx](https://github.com/funkovx) | 271 | Regular | 8 | 2 | – |
| 81 | [@Igor-bite](https://github.com/Igor-bite) | 264 | Regular | 5 | 2 | – |
| 82 | [@Stolasbaby](https://github.com/Stolasbaby) | 251 | Regular | 13 | 4 | 6 |
| 83 | [@synt2x](https://github.com/synt2x) | 251 | Regular | 23 | 0 | 3 |
| 84 | [@starsinc1708](https://github.com/starsinc1708) | 251 | Regular | 56 | 0 | – |
| 85 | [@Chr0mat1x](https://github.com/Chr0mat1x) | 221 | Regular | 7 | 2 | – |
| 86 | [@fondton](https://github.com/fondton) | 220 | Regular | 13 | 0 | 50 |
| 87 | [@addavriance](https://github.com/addavriance) | 220 | Regular | 7 | 2 | – |
| 88 | [@jettsba](https://github.com/jettsba) | 216 | Regular | 7 | 1 | – |
| 89 | [@MrJackcall](https://github.com/MrJackcall) | 201 | Regular | 32 | 1 | 18 |
| 90 | [@tazhate](https://github.com/tazhate) | 196 | Regular | 58 | 0 | 12 |
| 91 | [@abubakrmmarufov-tech](https://github.com/abubakrmmarufov-tech) | 175 | Regular | 10 | 1 | 3 |
| 92 | [@Zebatuq](https://github.com/Zebatuq) | 172 | Regular | 7 | 0 | – |
| 93 | [@mrzavhorodnii](https://github.com/mrzavhorodnii) | 166 | Regular | 7 | 2 | – |
| 94 | [@divefoojewi](https://github.com/divefoojewi) | 164 | Regular | 10 | 0 | 55 |
| 95 | [@viteax](https://github.com/viteax) | 162 | Regular | 10 | 1 | 10 |
| 96 | [@VolokhMike](https://github.com/VolokhMike) | 160 | Regular | 3 | 2 | – |
| 97 | [@MrMeddox](https://github.com/MrMeddox) | 158 | Regular | 10 | 0 | – |
| 98 | [@07MAXQ](https://github.com/07MAXQ) | 157 | Regular | 9 | 0 | – |
| 99 | [@expl9dE](https://github.com/expl9dE) | 156 | Regular | 13 | 0 | 3 |
| 100 | [@nikinamitech-cloud](https://github.com/nikinamitech-cloud) | 153 | Regular | 5 | 1 | 3 |
| 101 | [@elbekayibov-web](https://github.com/elbekayibov-web) | 150 | Regular | 4 | 2 | – |
| 102 | [@almostpriyansh](https://github.com/almostpriyansh) | 146 | Contributor | 6 | 0 | – |
| 103 | [@niikmynick](https://github.com/niikmynick) | 141 | Contributor | 8 | 1 | – |
| 104 | [@melonqww](https://github.com/melonqww) | 140 | Contributor | 4 | 2 | – |
| 105 | [@Vantorrr](https://github.com/Vantorrr) | 139 | Contributor | 15 | 1 | – |
| 106 | [@escloseeysss](https://github.com/escloseeysss) | 139 | Contributor | 7 | 1 | 24 |
| 107 | [@qobulovasror](https://github.com/qobulovasror) | 138 | Contributor | 4 | 1 | – |
| 108 | [@0443n](https://github.com/0443n) | 136 | Contributor | 7 | 1 | – |
| 109 | [@ymiletsgo-design](https://github.com/ymiletsgo-design) | 131 | Contributor | 4 | 1 | – |
| 110 | [@elaylama](https://github.com/elaylama) | 128 | Contributor | 9 | 1 | 3 |
| 111 | [@sashcheka](https://github.com/sashcheka) | 119 | Contributor | 11 | 0 | 3 |
| 112 | [@H6Whub](https://github.com/H6Whub) | 118 | Contributor | 7 | 0 | 12 |
| 113 | [@ghostoftheeleven](https://github.com/ghostoftheeleven) | 116 | Contributor | 3 | 1 | 3 |
| 114 | [@pliseroid-glitch](https://github.com/pliseroid-glitch) | 116 | Contributor | 7 | 0 | 3 |
| 115 | [@Kapuletti27](https://github.com/Kapuletti27) | 116 | Contributor | 3 | 1 | – |
| 116 | [@sozidatel](https://github.com/sozidatel) | 113 | Contributor | 8 | 0 | 25 |
| 117 | [@esurvanov](https://github.com/esurvanov) | 113 | Contributor | 2 | 1 | – |
| 118 | [@SrlDnk](https://github.com/SrlDnk) | 113 | Contributor | 8 | 0 | – |
| 119 | [@amrual](https://github.com/amrual) | 113 | Contributor | 3 | 1 | – |
| 120 | [@saidraxmonovumarbek](https://github.com/saidraxmonovumarbek) | 106 | Contributor | 5 | 1 | – |
| 121 | [@Reitar0](https://github.com/Reitar0) | 103 | Contributor | 10 | 1 | – |
| 122 | [@zweeltow](https://github.com/zweeltow) | 100 | Contributor | 3 | 1 | – |
| 123 | [@MakStashkevich](https://github.com/MakStashkevich) | 100 | Contributor | 5 | 0 | – |
| 124 | [@abvgzxn](https://github.com/abvgzxn) | 93 | Contributor | 3 | 1 | – |
| 125 | [@howdeploy](https://github.com/howdeploy) | 90 | Contributor | 2 | 1 | – |
| 126 | [@denis1011101](https://github.com/denis1011101) | 85 | Contributor | 3 | 1 | – |
| 127 | [@gar28502-cyber](https://github.com/gar28502-cyber) | 84 | Contributor | 6 | 0 | – |
| 128 | [@alexanderpavlov01-cyber](https://github.com/alexanderpavlov01-cyber) | 76 | Contributor | 12 | 0 | 26 |
| 129 | [@citr00n](https://github.com/citr00n) | 75 | Contributor | 9 | 0 | 13 |
| 130 | [@gulldan](https://github.com/gulldan) | 75 | Contributor | 1 | 1 | – |
| 131 | [@whiteyod](https://github.com/whiteyod) | 75 | Contributor | 1 | 1 | – |
| 132 | [@Jiniys05](https://github.com/Jiniys05) | 73 | Contributor | 19 | 1 | – |
| 133 | [@Anton-Pankratov](https://github.com/Anton-Pankratov) | 72 | Contributor | 3 | 0 | 6 |
| 134 | [@Nel1r](https://github.com/Nel1r) | 69 | Contributor | 17 | 1 | – |
| 135 | [@Hqzdev](https://github.com/Hqzdev) | 66 | Contributor | 5 | 1 | – |
| 136 | [@EgoroffSoft](https://github.com/EgoroffSoft) | 64 | Contributor | 12 | 0 | 6 |
| 137 | [@IMBACOD](https://github.com/IMBACOD) | 63 | Contributor | 2 | 0 | – |
| 138 | [@Jamshid0601](https://github.com/Jamshid0601) | 62 | Contributor | 5 | 2 | – |
| 139 | [@EF-Code](https://github.com/EF-Code) | 57 | Contributor | 7 | 0 | – |
| 140 | [@Infinity-Kim](https://github.com/Infinity-Kim) | 50 | Contributor | 1 | 1 | – |
| 141 | [@tmlxrd](https://github.com/tmlxrd) | 50 | Contributor | 1 | 0 | 25 |
| 142 | [@brzvsk](https://github.com/brzvsk) | 50 | Contributor | 2 | 0 | – |
| 143 | [@polikhronidi](https://github.com/polikhronidi) | 44 | Newcomer | 7 | 0 | 9 |
| 144 | [@goufon](https://github.com/goufon) | 44 | Newcomer | 2 | 1 | 3 |
| 145 | [@Saidkamron123](https://github.com/Saidkamron123) | 44 | Newcomer | 3 | 0 | – |
| 146 | [@maximivanow2000-tech](https://github.com/maximivanow2000-tech) | 40 | Newcomer | 3 | 0 | 9 |
| 147 | [@offkoenig](https://github.com/offkoenig) | 35 | Newcomer | 2 | 0 | – |
| 148 | [@hycosi](https://github.com/hycosi) | 35 | Newcomer | 2 | 0 | – |
| 149 | [@jabrailkhalil](https://github.com/jabrailkhalil) | 35 | Newcomer | 7 | 0 | – |
| 150 | [@kellodori1](https://github.com/kellodori1) | 33 | Newcomer | 4 | 0 | 6 |
| 151 | [@githuber632](https://github.com/githuber632) | 31 | Newcomer | 8 | 0 | – |
| 152 | [@maximlafe](https://github.com/maximlafe) | 31 | Newcomer | 2 | 0 | 3 |
| 153 | [@andrewpozdnakov7-jpg](https://github.com/andrewpozdnakov7-jpg) | 31 | Newcomer | 2 | 0 | 3 |
| 154 | [@kesha1225](https://github.com/kesha1225) | 29 | Newcomer | 5 | 0 | – |
| 155 | [@c4tn0ir](https://github.com/c4tn0ir) | 29 | Newcomer | 5 | 0 | – |
| 156 | [@Shilmoon](https://github.com/Shilmoon) | 28 | Newcomer | 2 | 0 | – |
| 157 | [@morodima465-droid](https://github.com/morodima465-droid) | 28 | Newcomer | 7 | 0 | – |
| 158 | [@aaaa24](https://github.com/aaaa24) | 26 | Newcomer | 4 | 0 | – |
| 159 | [@chentyke](https://github.com/chentyke) | 25 | Newcomer | 1 | 0 | – |
| 160 | [@voropaevv](https://github.com/voropaevv) | 25 | Newcomer | 1 | 0 | – |
| 161 | [@robotandrey](https://github.com/robotandrey) | 23 | Newcomer | 3 | 0 | – |
| 162 | [@veniamin-tsaryuk-kowalt](https://github.com/veniamin-tsaryuk-kowalt) | 21 | Newcomer | 6 | 0 | 3 |
| 163 | [@Sdravstvuite](https://github.com/Sdravstvuite) | 21 | Newcomer | 1 | 0 | 18 |
| 164 | [@Scvairy](https://github.com/Scvairy) | 16 | Newcomer | 3 | 0 | – |
| 165 | [@cardanobuybot](https://github.com/cardanobuybot) | 16 | Newcomer | 2 | 0 | 3 |
| 166 | [@Ratiug-99](https://github.com/Ratiug-99) | 15 | Newcomer | 1 | 0 | – |
| 167 | [@Raimbek-pro](https://github.com/Raimbek-pro) | 13 | Newcomer | 3 | 0 | – |
| 168 | [@Zero-Fetique](https://github.com/Zero-Fetique) | 13 | Newcomer | 2 | 0 | – |
| 169 | [@muurakami](https://github.com/muurakami) | 13 | Newcomer | 2 | 0 | – |
| 170 | [@AlDtoll](https://github.com/AlDtoll) | 13 | Newcomer | 2 | 0 | – |
| 171 | [@xOrb1t](https://github.com/xOrb1t) | 12 | Newcomer | 4 | 0 | – |
| 172 | [@Anton4ikk](https://github.com/Anton4ikk) | 10 | Newcomer | 1 | 0 | – |
| 173 | [@bw496915-cmyk](https://github.com/bw496915-cmyk) | 10 | Newcomer | 1 | 0 | – |
| 174 | [@Mnilax](https://github.com/Mnilax) | 10 | Newcomer | 1 | 0 | – |
| 175 | [@st3ffix](https://github.com/st3ffix) | 10 | Newcomer | 1 | 0 | – |
| 176 | [@Aerennel](https://github.com/Aerennel) | 10 | Newcomer | 1 | 0 | – |
| 177 | [@canyalyad-svg](https://github.com/canyalyad-svg) | 10 | Newcomer | 1 | 0 | – |
| 178 | [@alexandrkarachyov-beep](https://github.com/alexandrkarachyov-beep) | 10 | Newcomer | 1 | 0 | – |
| 179 | [@ok32](https://github.com/ok32) | 10 | Newcomer | 1 | 0 | – |
| 180 | [@Just9120](https://github.com/Just9120) | 10 | Newcomer | 1 | 0 | – |
| 181 | [@a95885805-ux](https://github.com/a95885805-ux) | 10 | Newcomer | 1 | 0 | – |
| 182 | [@AlexandrBaranov7](https://github.com/AlexandrBaranov7) | 9 | Newcomer | 3 | 0 | – |
| 183 | [@gistrec](https://github.com/gistrec) | 9 | Newcomer | 3 | 0 | – |
| 184 | [@Shk337](https://github.com/Shk337) | 6 | Newcomer | 2 | 0 | – |
| 185 | [@Volodymyr4K](https://github.com/Volodymyr4K) | 6 | Newcomer | 2 | 0 | – |
| 186 | [@Andyov0](https://github.com/Andyov0) | 6 | Newcomer | 1 | 0 | 3 |
| 187 | [@sozdatel3](https://github.com/sozdatel3) | 3 | Newcomer | 1 | 0 | – |
| 188 | [@sequoiatreeseed](https://github.com/sequoiatreeseed) | 3 | Newcomer | 1 | 0 | – |
| 189 | [@sergey-hack](https://github.com/sergey-hack) | 3 | Newcomer | 1 | 0 | – |
| 190 | [@daniil161ru](https://github.com/daniil161ru) | 3 | Newcomer | 1 | 0 | – |
| 191 | [@pepelaz1](https://github.com/pepelaz1) | 3 | Newcomer | 1 | 0 | – |
| 192 | [@speech115](https://github.com/speech115) | 3 | Newcomer | 1 | 0 | – |
| 193 | [@HsEarth](https://github.com/HsEarth) | 3 | Newcomer | 1 | 0 | – |
