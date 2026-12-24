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
| 1 🥇 | [@kremnyi](https://github.com/kremnyi) | 8050 | Legend | 690 | 83 | 70 |
| 2 🥈 | [@PeterTokmakov](https://github.com/PeterTokmakov) | 7664 | Legend | 365 | 88 | 1309 |
| 3 🥉 | [@akamevsworld](https://github.com/akamevsworld) | 7130 | Legend | 327 | 59 | 3431 |
| 4 | [@lexeler](https://github.com/lexeler) | 6745 | Legend | 95 | 72 | 18 |
| 5 | [@idkemty](https://github.com/idkemty) | 5045 | Legend | 384 | 30 | 319 |
| 6 | [@DanielLetto2020](https://github.com/DanielLetto2020) | 3679 | Legend | 79 | 29 | 2133 |
| 7 | [@lincoln-study](https://github.com/lincoln-study) | 3599 | Legend | 68 | 45 | 50 |
| 8 | [@vedma1337](https://github.com/vedma1337) | 3282 | Legend | 110 | 26 | 614 |
| 9 | [@savvax](https://github.com/savvax) | 2473 | Legend | 55 | 23 | 96 |
| 10 | [@MYRSGRAL](https://github.com/MYRSGRAL) | 2389 | Legend | 139 | 41 | 452 |
| 11 | [@Stognushenko12](https://github.com/Stognushenko12) | 2157 | Legend | 67 | 24 | – |
| 12 | [@set-night](https://github.com/set-night) | 1955 | Legend | 67 | 10 | 334 |
| 13 | [@markovvii](https://github.com/markovvii) | 1929 | Legend | 42 | 17 | 121 |
| 14 | [@Zhelobov](https://github.com/Zhelobov) | 1730 | Legend | 68 | 42 | 9 |
| 15 | [@Alkury](https://github.com/Alkury) | 1590 | Legend | 52 | 10 | 108 |
| 16 | [@CBEPX](https://github.com/CBEPX) | 1575 | Legend | 25 | 16 | 12 |
| 17 | [@null-nick](https://github.com/null-nick) | 1449 | Legend | 90 | 12 | 6 |
| 18 | [@farmneft](https://github.com/farmneft) | 1449 | Legend | 55 | 21 | 346 |
| 19 | [@4RH1T3CT0R7](https://github.com/4RH1T3CT0R7) | 1396 | Legend | 33 | 11 | 80 |
| 20 | [@null00x](https://github.com/null00x) | 1395 | Legend | 27 | 14 | 353 |
| 21 | [@scarexx](https://github.com/scarexx) | 1289 | Legend | 48 | 16 | 154 |
| 22 | [@Jevga22](https://github.com/Jevga22) | 1112 | Legend | 29 | 11 | 57 |
| 23 | [@Breakdownx](https://github.com/Breakdownx) | 1063 | Legend | 25 | 12 | 18 |
| 24 | [@TysikGG](https://github.com/TysikGG) | 1038 | Legend | 60 | 10 | 150 |
| 25 | [@yakushevhk](https://github.com/yakushevhk) | 1032 | Legend | 65 | 5 | 243 |
| 26 | [@Asofwar](https://github.com/Asofwar) | 1027 | Legend | 27 | 6 | 227 |
| 27 | [@roxyash](https://github.com/roxyash) | 1026 | Legend | 19 | 10 | 6 |
| 28 | [@fizicore](https://github.com/fizicore) | 986 | Legend | 18 | 12 | 51 |
| 29 | [@linkoln-1](https://github.com/linkoln-1) | 949 | Legend | 19 | 10 | – |
| 30 | [@Ampermetorka](https://github.com/Ampermetorka) | 922 | Legend | 15 | 11 | – |
| 31 | [@egoritak](https://github.com/egoritak) | 861 | Legend | 17 | 10 | – |
| 32 | [@ZHURIk29](https://github.com/ZHURIk29) | 853 | Legend | 18 | 9 | 31 |
| 33 | [@Sspozi](https://github.com/Sspozi) | 797 | Legend | 23 | 7 | – |
| 34 | [@ludislav](https://github.com/ludislav) | 789 | Legend | 25 | 5 | 30 |
| 35 | [@DanyXC01](https://github.com/DanyXC01) | 752 | Legend | 26 | 4 | – |
| 36 | [@adirov](https://github.com/adirov) | 716 | Legend | 10 | 8 | 3 |
| 37 | [@v0id-core](https://github.com/v0id-core) | 714 | Legend | 30 | 6 | 16 |
| 38 | [@alemxaknazarov](https://github.com/alemxaknazarov) | 684 | Legend | 17 | 5 | 199 |
| 39 | [@thmoscow-byte](https://github.com/thmoscow-byte) | 679 | Legend | 17 | 8 | 9 |
| 40 | [@vanulkins](https://github.com/vanulkins) | 650 | Legend | 39 | 1 | – |
| 41 | [@TinyFrontier](https://github.com/TinyFrontier) | 614 | Legend | 11 | 6 | – |
| 42 | [@TheStalin1](https://github.com/TheStalin1) | 611 | Legend | 60 | 3 | 48 |
| 43 | [@zetgame123](https://github.com/zetgame123) | 601 | Legend | 32 | 2 | 143 |
| 44 | [@BayDACK777](https://github.com/BayDACK777) | 601 | Legend | 14 | 9 | 3 |
| 45 | [@Radomir-Aksenenko](https://github.com/Radomir-Aksenenko) | 594 | Core | 14 | 4 | 314 |
| 46 | [@Devilumen](https://github.com/Devilumen) | 528 | Core | 20 | 10 | 3 |
| 47 | [@c1osed1](https://github.com/c1osed1) | 524 | Core | 23 | 2 | – |
| 48 | [@weeik28](https://github.com/weeik28) | 498 | Core | 24 | 3 | 37 |
| 49 | [@letmehateu](https://github.com/letmehateu) | 446 | Core | 20 | 4 | – |
| 50 | [@RealMidnightman](https://github.com/RealMidnightman) | 413 | Core | 9 | 5 | – |
| 51 | [@MAKSIM496](https://github.com/MAKSIM496) | 409 | Core | 46 | 2 | – |
| 52 | [@shttrkk](https://github.com/shttrkk) | 409 | Core | 19 | 4 | 21 |
| 53 | [@atvrd](https://github.com/atvrd) | 402 | Core | 27 | 2 | 33 |
| 54 | [@Pilot767](https://github.com/Pilot767) | 396 | Core | 9 | 4 | – |
| 55 | [@oviron](https://github.com/oviron) | 393 | Core | 25 | 4 | 9 |
| 56 | [@apolovenckov](https://github.com/apolovenckov) | 372 | Core | 23 | 1 | – |
| 57 | [@govbss-spec](https://github.com/govbss-spec) | 369 | Core | 8 | 5 | 6 |
| 58 | [@ded-achtung](https://github.com/ded-achtung) | 366 | Core | 16 | 4 | – |
| 59 | [@kirrpletnev-svg](https://github.com/kirrpletnev-svg) | 362 | Core | 18 | 3 | 25 |
| 60 | [@aghasigrigorian](https://github.com/aghasigrigorian) | 353 | Core | 14 | 2 | 9 |
| 61 | [@korolevpavel](https://github.com/korolevpavel) | 339 | Core | 16 | 0 | 6 |
| 62 | [@waitmyhomie](https://github.com/waitmyhomie) | 334 | Core | 12 | 1 | 34 |
| 63 | [@larrymandes](https://github.com/larrymandes) | 330 | Core | 20 | 1 | 29 |
| 64 | [@bozzhik](https://github.com/bozzhik) | 328 | Core | 9 | 3 | 3 |
| 65 | [@LDY55](https://github.com/LDY55) | 324 | Core | 18 | 1 | 84 |
| 66 | [@Zeosp](https://github.com/Zeosp) | 293 | Regular | 12 | 3 | 50 |
| 67 | [@vexi1es](https://github.com/vexi1es) | 286 | Regular | 7 | 2 | – |
| 68 | [@DemidPT](https://github.com/DemidPT) | 275 | Regular | 4 | 4 | – |
| 69 | [@vezmenov](https://github.com/vezmenov) | 273 | Regular | 5 | 3 | – |
| 70 | [@funkovx](https://github.com/funkovx) | 271 | Regular | 8 | 2 | – |
| 71 | [@Igor-bite](https://github.com/Igor-bite) | 264 | Regular | 5 | 2 | – |
| 72 | [@Stolasbaby](https://github.com/Stolasbaby) | 251 | Regular | 13 | 4 | 6 |
| 73 | [@ixorium1337](https://github.com/ixorium1337) | 242 | Regular | 10 | 5 | – |
| 74 | [@NoCodeBugsFree](https://github.com/NoCodeBugsFree) | 239 | Regular | 7 | 3 | – |
| 75 | [@ballisarium](https://github.com/ballisarium) | 236 | Regular | 10 | 1 | – |
| 76 | [@synt2x](https://github.com/synt2x) | 235 | Regular | 20 | 0 | 3 |
| 77 | [@starsinc1708](https://github.com/starsinc1708) | 226 | Regular | 55 | 0 | – |
| 78 | [@artembyblik337](https://github.com/artembyblik337) | 221 | Regular | 13 | 0 | – |
| 79 | [@fondton](https://github.com/fondton) | 220 | Regular | 13 | 0 | 50 |
| 80 | [@le-sanzhar](https://github.com/le-sanzhar) | 209 | Regular | 5 | 2 | 9 |
| 81 | [@vitalikgpt](https://github.com/vitalikgpt) | 203 | Regular | 9 | 1 | – |
| 82 | [@MrJackcall](https://github.com/MrJackcall) | 201 | Regular | 32 | 1 | 18 |
| 83 | [@tazhate](https://github.com/tazhate) | 196 | Regular | 58 | 0 | 12 |
| 84 | [@Chr0mat1x](https://github.com/Chr0mat1x) | 188 | Regular | 5 | 2 | – |
| 85 | [@toolittlecakes](https://github.com/toolittlecakes) | 179 | Regular | 8 | 0 | – |
| 86 | [@abubakrmmarufov-tech](https://github.com/abubakrmmarufov-tech) | 175 | Regular | 10 | 1 | 3 |
| 87 | [@lickovan2](https://github.com/lickovan2) | 169 | Regular | 7 | 3 | – |
| 88 | [@mrzavhorodnii](https://github.com/mrzavhorodnii) | 166 | Regular | 7 | 2 | – |
| 89 | [@divefoojewi](https://github.com/divefoojewi) | 164 | Regular | 10 | 0 | 55 |
| 90 | [@viteax](https://github.com/viteax) | 162 | Regular | 10 | 1 | 10 |
| 91 | [@MrMeddox](https://github.com/MrMeddox) | 158 | Regular | 10 | 0 | – |
| 92 | [@tkorsi](https://github.com/tkorsi) | 153 | Regular | 2 | 2 | 3 |
| 93 | [@nikinamitech-cloud](https://github.com/nikinamitech-cloud) | 153 | Regular | 5 | 1 | 3 |
| 94 | [@addavriance](https://github.com/addavriance) | 150 | Regular | 2 | 2 | – |
| 95 | [@almostpriyansh](https://github.com/almostpriyansh) | 146 | Contributor | 6 | 0 | – |
| 96 | [@Vantorrr](https://github.com/Vantorrr) | 139 | Contributor | 15 | 1 | – |
| 97 | [@escloseeysss](https://github.com/escloseeysss) | 139 | Contributor | 7 | 1 | 24 |
| 98 | [@qobulovasror](https://github.com/qobulovasror) | 138 | Contributor | 4 | 1 | – |
| 99 | [@elaylama](https://github.com/elaylama) | 128 | Contributor | 9 | 1 | 3 |
| 100 | [@Zebatuq](https://github.com/Zebatuq) | 126 | Contributor | 4 | 0 | – |
| 101 | [@elbekayibov-web](https://github.com/elbekayibov-web) | 125 | Contributor | 3 | 2 | – |
| 102 | [@sashcheka](https://github.com/sashcheka) | 119 | Contributor | 11 | 0 | 3 |
| 103 | [@H6Whub](https://github.com/H6Whub) | 118 | Contributor | 7 | 0 | 12 |
| 104 | [@ghostoftheeleven](https://github.com/ghostoftheeleven) | 116 | Contributor | 3 | 1 | 3 |
| 105 | [@pliseroid-glitch](https://github.com/pliseroid-glitch) | 116 | Contributor | 7 | 0 | 3 |
| 106 | [@melonqww](https://github.com/melonqww) | 115 | Contributor | 3 | 2 | – |
| 107 | [@sozidatel](https://github.com/sozidatel) | 113 | Contributor | 8 | 0 | 25 |
| 108 | [@expl9dE](https://github.com/expl9dE) | 111 | Contributor | 8 | 0 | 3 |
| 109 | [@saidraxmonovumarbek](https://github.com/saidraxmonovumarbek) | 106 | Contributor | 5 | 1 | – |
| 110 | [@zweeltow](https://github.com/zweeltow) | 100 | Contributor | 3 | 1 | – |
| 111 | [@MakStashkevich](https://github.com/MakStashkevich) | 100 | Contributor | 5 | 0 | – |
| 112 | [@abvgzxn](https://github.com/abvgzxn) | 93 | Contributor | 3 | 1 | – |
| 113 | [@denis1011101](https://github.com/denis1011101) | 85 | Contributor | 3 | 1 | – |
| 114 | [@gar28502-cyber](https://github.com/gar28502-cyber) | 84 | Contributor | 6 | 0 | – |
| 115 | [@Reitar0](https://github.com/Reitar0) | 78 | Contributor | 9 | 1 | – |
| 116 | [@Kapuletti27](https://github.com/Kapuletti27) | 78 | Contributor | 2 | 1 | – |
| 117 | [@alexanderpavlov01-cyber](https://github.com/alexanderpavlov01-cyber) | 76 | Contributor | 12 | 0 | 26 |
| 118 | [@citr00n](https://github.com/citr00n) | 75 | Contributor | 9 | 0 | 13 |
| 119 | [@Jiniys05](https://github.com/Jiniys05) | 73 | Contributor | 19 | 1 | – |
| 120 | [@Anton-Pankratov](https://github.com/Anton-Pankratov) | 72 | Contributor | 3 | 0 | 6 |
| 121 | [@Hqzdev](https://github.com/Hqzdev) | 66 | Contributor | 5 | 1 | – |
| 122 | [@KLFzx](https://github.com/KLFzx) | 66 | Contributor | 2 | 0 | 3 |
| 123 | [@niikmynick](https://github.com/niikmynick) | 65 | Contributor | 6 | 1 | – |
| 124 | [@EgoroffSoft](https://github.com/EgoroffSoft) | 64 | Contributor | 12 | 0 | 6 |
| 125 | [@Jamshid0601](https://github.com/Jamshid0601) | 62 | Contributor | 5 | 2 | – |
| 126 | [@EF-Code](https://github.com/EF-Code) | 57 | Contributor | 7 | 0 | – |
| 127 | [@Infinity-Kim](https://github.com/Infinity-Kim) | 50 | Contributor | 1 | 1 | – |
| 128 | [@tmlxrd](https://github.com/tmlxrd) | 50 | Contributor | 1 | 0 | 25 |
| 129 | [@Nel1r](https://github.com/Nel1r) | 48 | Newcomer | 16 | 1 | – |
| 130 | [@polikhronidi](https://github.com/polikhronidi) | 44 | Newcomer | 7 | 0 | 9 |
| 131 | [@goufon](https://github.com/goufon) | 44 | Newcomer | 2 | 1 | 3 |
| 132 | [@maximivanow2000-tech](https://github.com/maximivanow2000-tech) | 40 | Newcomer | 3 | 0 | 9 |
| 133 | [@offkoenig](https://github.com/offkoenig) | 35 | Newcomer | 2 | 0 | – |
| 134 | [@hycosi](https://github.com/hycosi) | 35 | Newcomer | 2 | 0 | – |
| 135 | [@07MAXQ](https://github.com/07MAXQ) | 34 | Newcomer | 3 | 0 | – |
| 136 | [@kellodori1](https://github.com/kellodori1) | 33 | Newcomer | 4 | 0 | 6 |
| 137 | [@githuber632](https://github.com/githuber632) | 31 | Newcomer | 8 | 0 | – |
| 138 | [@maximlafe](https://github.com/maximlafe) | 31 | Newcomer | 2 | 0 | 3 |
| 139 | [@andrewpozdnakov7-jpg](https://github.com/andrewpozdnakov7-jpg) | 31 | Newcomer | 2 | 0 | 3 |
| 140 | [@kesha1225](https://github.com/kesha1225) | 29 | Newcomer | 5 | 0 | – |
| 141 | [@c4tn0ir](https://github.com/c4tn0ir) | 29 | Newcomer | 5 | 0 | – |
| 142 | [@Shilmoon](https://github.com/Shilmoon) | 28 | Newcomer | 2 | 0 | – |
| 143 | [@morodima465-droid](https://github.com/morodima465-droid) | 28 | Newcomer | 7 | 0 | – |
| 144 | [@0443n](https://github.com/0443n) | 26 | Newcomer | 4 | 0 | – |
| 145 | [@aaaa24](https://github.com/aaaa24) | 26 | Newcomer | 4 | 0 | – |
| 146 | [@chentyke](https://github.com/chentyke) | 25 | Newcomer | 1 | 0 | – |
| 147 | [@voropaevv](https://github.com/voropaevv) | 25 | Newcomer | 1 | 0 | – |
| 148 | [@robotandrey](https://github.com/robotandrey) | 23 | Newcomer | 3 | 0 | – |
| 149 | [@jabrailkhalil](https://github.com/jabrailkhalil) | 22 | Newcomer | 5 | 0 | – |
| 150 | [@veniamin-tsaryuk-kowalt](https://github.com/veniamin-tsaryuk-kowalt) | 21 | Newcomer | 6 | 0 | 3 |
| 151 | [@Sdravstvuite](https://github.com/Sdravstvuite) | 21 | Newcomer | 1 | 0 | 18 |
| 152 | [@Scvairy](https://github.com/Scvairy) | 16 | Newcomer | 3 | 0 | – |
| 153 | [@cardanobuybot](https://github.com/cardanobuybot) | 16 | Newcomer | 2 | 0 | 3 |
| 154 | [@Ratiug-99](https://github.com/Ratiug-99) | 15 | Newcomer | 1 | 0 | – |
| 155 | [@ymiletsgo-design](https://github.com/ymiletsgo-design) | 15 | Newcomer | 1 | 0 | – |
| 156 | [@Raimbek-pro](https://github.com/Raimbek-pro) | 13 | Newcomer | 3 | 0 | – |
| 157 | [@Zero-Fetique](https://github.com/Zero-Fetique) | 13 | Newcomer | 2 | 0 | – |
| 158 | [@muurakami](https://github.com/muurakami) | 13 | Newcomer | 2 | 0 | – |
| 159 | [@AlDtoll](https://github.com/AlDtoll) | 13 | Newcomer | 2 | 0 | – |
| 160 | [@xOrb1t](https://github.com/xOrb1t) | 12 | Newcomer | 4 | 0 | – |
| 161 | [@Anton4ikk](https://github.com/Anton4ikk) | 10 | Newcomer | 1 | 0 | – |
| 162 | [@bw496915-cmyk](https://github.com/bw496915-cmyk) | 10 | Newcomer | 1 | 0 | – |
| 163 | [@st3ffix](https://github.com/st3ffix) | 10 | Newcomer | 1 | 0 | – |
| 164 | [@Aerennel](https://github.com/Aerennel) | 10 | Newcomer | 1 | 0 | – |
| 165 | [@canyalyad-svg](https://github.com/canyalyad-svg) | 10 | Newcomer | 1 | 0 | – |
| 166 | [@alexandrkarachyov-beep](https://github.com/alexandrkarachyov-beep) | 10 | Newcomer | 1 | 0 | – |
| 167 | [@ok32](https://github.com/ok32) | 10 | Newcomer | 1 | 0 | – |
| 168 | [@Just9120](https://github.com/Just9120) | 10 | Newcomer | 1 | 0 | – |
| 169 | [@AlexandrBaranov7](https://github.com/AlexandrBaranov7) | 9 | Newcomer | 3 | 0 | – |
| 170 | [@gistrec](https://github.com/gistrec) | 9 | Newcomer | 3 | 0 | – |
| 171 | [@Shk337](https://github.com/Shk337) | 6 | Newcomer | 2 | 0 | – |
| 172 | [@Volodymyr4K](https://github.com/Volodymyr4K) | 6 | Newcomer | 2 | 0 | – |
| 173 | [@Saidkamron123](https://github.com/Saidkamron123) | 6 | Newcomer | 2 | 0 | – |
| 174 | [@Andyov0](https://github.com/Andyov0) | 6 | Newcomer | 1 | 0 | 3 |
| 175 | [@sozdatel3](https://github.com/sozdatel3) | 3 | Newcomer | 1 | 0 | – |
| 176 | [@sequoiatreeseed](https://github.com/sequoiatreeseed) | 3 | Newcomer | 1 | 0 | – |
| 177 | [@sergey-hack](https://github.com/sergey-hack) | 3 | Newcomer | 1 | 0 | – |
| 178 | [@daniil161ru](https://github.com/daniil161ru) | 3 | Newcomer | 1 | 0 | – |
| 179 | [@pepelaz1](https://github.com/pepelaz1) | 3 | Newcomer | 1 | 0 | – |
| 180 | [@speech115](https://github.com/speech115) | 3 | Newcomer | 1 | 0 | – |
| 181 | [@HsEarth](https://github.com/HsEarth) | 3 | Newcomer | 1 | 0 | – |
