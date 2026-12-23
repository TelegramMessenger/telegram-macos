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
| 2 🥈 | [@PeterTokmakov](https://github.com/PeterTokmakov) | 10951 | Legend | 300 | 78 | 1309 |
| 3 🥉 | [@kremnyi](https://github.com/kremnyi) | 9127 | Legend | 642 | 48 | 67 |
| 4 | [@idkemty](https://github.com/idkemty) | 8800 | Legend | 384 | 30 | 319 |
| 5 | [@DanielLetto2020](https://github.com/DanielLetto2020) | 4502 | Legend | 76 | 27 | 2133 |
| 6 | [@MYRSGRAL](https://github.com/MYRSGRAL) | 4464 | Legend | 125 | 39 | 452 |
| 7 | [@Zhelobov](https://github.com/Zhelobov) | 3265 | Legend | 66 | 42 | 9 |
| 8 | [@vedma1337](https://github.com/vedma1337) | 2614 | Legend | 79 | 12 | 614 |
| 9 | [@farmneft](https://github.com/farmneft) | 2368 | Legend | 50 | 20 | 346 |
| 10 | [@Stognushenko12](https://github.com/Stognushenko12) | 2172 | Legend | 61 | 21 | – |
| 11 | [@lincoln-study](https://github.com/lincoln-study) | 1889 | Legend | 35 | 22 | 50 |
| 12 | [@set-night](https://github.com/set-night) | 1823 | Legend | 52 | 10 | 334 |
| 13 | [@null-nick](https://github.com/null-nick) | 1543 | Legend | 90 | 12 | 6 |
| 14 | [@TysikGG](https://github.com/TysikGG) | 1504 | Legend | 60 | 10 | 150 |
| 15 | [@Alkury](https://github.com/Alkury) | 1317 | Legend | 46 | 6 | 108 |
| 16 | [@yakushevhk](https://github.com/yakushevhk) | 1180 | Legend | 65 | 5 | 243 |
| 17 | [@scarexx](https://github.com/scarexx) | 1109 | Legend | 27 | 11 | 154 |
| 18 | [@Asofwar](https://github.com/Asofwar) | 1064 | Legend | 27 | 6 | 227 |
| 19 | [@4RH1T3CT0R7](https://github.com/4RH1T3CT0R7) | 918 | Legend | 25 | 4 | 80 |
| 20 | [@markovvii](https://github.com/markovvii) | 878 | Legend | 27 | 6 | 121 |
| 21 | [@Devilumen](https://github.com/Devilumen) | 812 | Legend | 18 | 8 | 3 |
| 22 | [@null00x](https://github.com/null00x) | 787 | Legend | 14 | 5 | 353 |
| 23 | [@DanyXC01](https://github.com/DanyXC01) | 752 | Legend | 26 | 4 | – |
| 24 | [@weeik28](https://github.com/weeik28) | 726 | Legend | 24 | 3 | 37 |
| 25 | [@Radomir-Aksenenko](https://github.com/Radomir-Aksenenko) | 697 | Legend | 14 | 4 | 314 |
| 26 | [@savvax](https://github.com/savvax) | 688 | Legend | 22 | 4 | 93 |
| 27 | [@alemxaknazarov](https://github.com/alemxaknazarov) | 684 | Legend | 17 | 5 | 199 |
| 28 | [@vanulkins](https://github.com/vanulkins) | 650 | Legend | 39 | 1 | – |
| 29 | [@Sspozi](https://github.com/Sspozi) | 634 | Legend | 19 | 6 | – |
| 30 | [@zetgame123](https://github.com/zetgame123) | 601 | Legend | 32 | 2 | 143 |
| 31 | [@ludislav](https://github.com/ludislav) | 576 | Core | 22 | 3 | 30 |
| 32 | [@BayDACK777](https://github.com/BayDACK777) | 576 | Core | 13 | 9 | 3 |
| 33 | [@v0id-core](https://github.com/v0id-core) | 551 | Core | 26 | 4 | 16 |
| 34 | [@roxyash](https://github.com/roxyash) | 538 | Core | 12 | 4 | 6 |
| 35 | [@TheStalin1](https://github.com/TheStalin1) | 536 | Core | 59 | 2 | 48 |
| 36 | [@Jiniys05](https://github.com/Jiniys05) | 526 | Core | 19 | 1 | – |
| 37 | [@c1osed1](https://github.com/c1osed1) | 524 | Core | 23 | 2 | – |
| 38 | [@MrJackcall](https://github.com/MrJackcall) | 507 | Core | 32 | 1 | 18 |
| 39 | [@thmoscow-byte](https://github.com/thmoscow-byte) | 478 | Core | 13 | 6 | 9 |
| 40 | [@ixorium1337](https://github.com/ixorium1337) | 454 | Core | 10 | 5 | – |
| 41 | [@kirrpletnev-svg](https://github.com/kirrpletnev-svg) | 448 | Core | 18 | 3 | 25 |
| 42 | [@letmehateu](https://github.com/letmehateu) | 446 | Core | 20 | 4 | – |
| 43 | [@ded-achtung](https://github.com/ded-achtung) | 444 | Core | 12 | 3 | – |
| 44 | [@ZHURIk29](https://github.com/ZHURIk29) | 440 | Core | 11 | 4 | 31 |
| 45 | [@shttrkk](https://github.com/shttrkk) | 435 | Core | 16 | 3 | 21 |
| 46 | [@oviron](https://github.com/oviron) | 430 | Core | 25 | 4 | 9 |
| 47 | [@MAKSIM496](https://github.com/MAKSIM496) | 409 | Core | 46 | 2 | – |
| 48 | [@CBEPX](https://github.com/CBEPX) | 409 | Core | 4 | 3 | 9 |
| 49 | [@atvrd](https://github.com/atvrd) | 402 | Core | 27 | 2 | 33 |
| 50 | [@Nel1r](https://github.com/Nel1r) | 379 | Core | 16 | 1 | – |
| 51 | [@starsinc1708](https://github.com/starsinc1708) | 373 | Core | 53 | 0 | – |
| 52 | [@Stolasbaby](https://github.com/Stolasbaby) | 368 | Core | 13 | 4 | 6 |
| 53 | [@Jevga22](https://github.com/Jevga22) | 331 | Core | 13 | 4 | 57 |
| 54 | [@Breakdownx](https://github.com/Breakdownx) | 329 | Core | 10 | 3 | 3 |
| 55 | [@egoritak](https://github.com/egoritak) | 325 | Core | 7 | 4 | – |
| 56 | [@LDY55](https://github.com/LDY55) | 324 | Core | 18 | 1 | 84 |
| 57 | [@linkoln-1](https://github.com/linkoln-1) | 299 | Regular | 7 | 3 | – |
| 58 | [@larrymandes](https://github.com/larrymandes) | 292 | Regular | 19 | 1 | 29 |
| 59 | [@Jamshid0601](https://github.com/Jamshid0601) | 276 | Regular | 5 | 2 | – |
| 60 | [@waitmyhomie](https://github.com/waitmyhomie) | 269 | Regular | 9 | 1 | 34 |
| 61 | [@RealMidnightman](https://github.com/RealMidnightman) | 250 | Regular | 4 | 4 | – |
| 62 | [@synt2x](https://github.com/synt2x) | 225 | Regular | 19 | 0 | 3 |
| 63 | [@fondton](https://github.com/fondton) | 220 | Regular | 13 | 0 | 50 |
| 64 | [@Zeosp](https://github.com/Zeosp) | 218 | Regular | 9 | 3 | 50 |
| 65 | [@tazhate](https://github.com/tazhate) | 205 | Regular | 57 | 0 | 12 |
| 66 | [@viteax](https://github.com/viteax) | 199 | Regular | 10 | 1 | 10 |
| 67 | [@ballisarium](https://github.com/ballisarium) | 198 | Regular | 9 | 1 | – |
| 68 | [@govbss-spec](https://github.com/govbss-spec) | 194 | Regular | 5 | 2 | 6 |
| 69 | [@lexeler](https://github.com/lexeler) | 178 | Regular | 3 | 2 | 3 |
| 70 | [@adirov](https://github.com/adirov) | 178 | Regular | 3 | 2 | 3 |
| 71 | [@vitalikgpt](https://github.com/vitalikgpt) | 177 | Regular | 8 | 1 | – |
| 72 | [@abubakrmmarufov-tech](https://github.com/abubakrmmarufov-tech) | 175 | Regular | 10 | 1 | 3 |
| 73 | [@Ampermetorka](https://github.com/Ampermetorka) | 173 | Regular | 4 | 2 | – |
| 74 | [@mrzavhorodnii](https://github.com/mrzavhorodnii) | 166 | Regular | 7 | 2 | – |
| 75 | [@divefoojewi](https://github.com/divefoojewi) | 164 | Regular | 10 | 0 | 55 |
| 76 | [@Reitar0](https://github.com/Reitar0) | 150 | Regular | 9 | 1 | – |
| 77 | [@addavriance](https://github.com/addavriance) | 150 | Regular | 2 | 2 | – |
| 78 | [@almostpriyansh](https://github.com/almostpriyansh) | 146 | Contributor | 6 | 0 | – |
| 79 | [@Vantorrr](https://github.com/Vantorrr) | 139 | Contributor | 15 | 1 | – |
| 80 | [@escloseeysss](https://github.com/escloseeysss) | 139 | Contributor | 7 | 1 | 24 |
| 81 | [@qobulovasror](https://github.com/qobulovasror) | 138 | Contributor | 4 | 1 | – |
| 82 | [@apolovenckov](https://github.com/apolovenckov) | 133 | Contributor | 16 | 0 | – |
| 83 | [@MrMeddox](https://github.com/MrMeddox) | 133 | Contributor | 9 | 0 | – |
| 84 | [@le-sanzhar](https://github.com/le-sanzhar) | 131 | Contributor | 3 | 1 | 6 |
| 85 | [@elaylama](https://github.com/elaylama) | 128 | Contributor | 9 | 1 | 3 |
| 86 | [@DemidPT](https://github.com/DemidPT) | 125 | Contributor | 2 | 2 | – |
| 87 | [@EF-Code](https://github.com/EF-Code) | 124 | Contributor | 7 | 0 | – |
| 88 | [@funkovx](https://github.com/funkovx) | 123 | Contributor | 4 | 1 | – |
| 89 | [@sashcheka](https://github.com/sashcheka) | 119 | Contributor | 11 | 0 | 3 |
| 90 | [@H6Whub](https://github.com/H6Whub) | 118 | Contributor | 7 | 0 | 12 |
| 91 | [@sozidatel](https://github.com/sozidatel) | 113 | Contributor | 8 | 0 | 25 |
| 92 | [@Igor-bite](https://github.com/Igor-bite) | 113 | Contributor | 2 | 1 | – |
| 93 | [@korolevpavel](https://github.com/korolevpavel) | 113 | Contributor | 4 | 0 | – |
| 94 | [@aghasigrigorian](https://github.com/aghasigrigorian) | 112 | Contributor | 7 | 0 | 6 |
| 95 | [@fizicore](https://github.com/fizicore) | 110 | Contributor | 4 | 1 | 51 |
| 96 | [@saidraxmonovumarbek](https://github.com/saidraxmonovumarbek) | 106 | Contributor | 5 | 1 | – |
| 97 | [@nikinamitech-cloud](https://github.com/nikinamitech-cloud) | 103 | Contributor | 3 | 1 | 3 |
| 98 | [@NoCodeBugsFree](https://github.com/NoCodeBugsFree) | 101 | Contributor | 4 | 1 | – |
| 99 | [@zweeltow](https://github.com/zweeltow) | 100 | Contributor | 3 | 1 | – |
| 100 | [@MakStashkevich](https://github.com/MakStashkevich) | 100 | Contributor | 5 | 0 | – |
| 101 | [@denis1011101](https://github.com/denis1011101) | 85 | Contributor | 3 | 1 | – |
| 102 | [@gar28502-cyber](https://github.com/gar28502-cyber) | 84 | Contributor | 6 | 0 | – |
| 103 | [@goufon](https://github.com/goufon) | 81 | Contributor | 2 | 1 | 3 |
| 104 | [@alexanderpavlov01-cyber](https://github.com/alexanderpavlov01-cyber) | 76 | Contributor | 12 | 0 | 26 |
| 105 | [@lickovan2](https://github.com/lickovan2) | 75 | Contributor | 2 | 1 | – |
| 106 | [@citr00n](https://github.com/citr00n) | 75 | Contributor | 9 | 0 | 13 |
| 107 | [@TinyFrontier](https://github.com/TinyFrontier) | 75 | Contributor | 1 | 1 | – |
| 108 | [@tkorsi](https://github.com/tkorsi) | 75 | Contributor | 1 | 1 | – |
| 109 | [@toolittlecakes](https://github.com/toolittlecakes) | 73 | Contributor | 4 | 0 | – |
| 110 | [@Anton-Pankratov](https://github.com/Anton-Pankratov) | 72 | Contributor | 3 | 0 | 6 |
| 111 | [@Hqzdev](https://github.com/Hqzdev) | 66 | Contributor | 5 | 1 | – |
| 112 | [@niikmynick](https://github.com/niikmynick) | 65 | Contributor | 6 | 1 | – |
| 113 | [@EgoroffSoft](https://github.com/EgoroffSoft) | 64 | Contributor | 12 | 0 | 6 |
| 114 | [@vexi1es](https://github.com/vexi1es) | 60 | Contributor | 3 | 0 | – |
| 115 | [@Saidkamron123](https://github.com/Saidkamron123) | 53 | Contributor | 2 | 0 | – |
| 116 | [@pliseroid-glitch](https://github.com/pliseroid-glitch) | 53 | Contributor | 5 | 0 | 3 |
| 117 | [@tmlxrd](https://github.com/tmlxrd) | 50 | Contributor | 1 | 0 | 25 |
| 118 | [@bozzhik](https://github.com/bozzhik) | 50 | Contributor | 2 | 0 | – |
| 119 | [@polikhronidi](https://github.com/polikhronidi) | 44 | Newcomer | 7 | 0 | 9 |
| 120 | [@maximivanow2000-tech](https://github.com/maximivanow2000-tech) | 40 | Newcomer | 3 | 0 | 9 |
| 121 | [@offkoenig](https://github.com/offkoenig) | 35 | Newcomer | 2 | 0 | – |
| 122 | [@hycosi](https://github.com/hycosi) | 35 | Newcomer | 2 | 0 | – |
| 123 | [@githuber632](https://github.com/githuber632) | 31 | Newcomer | 8 | 0 | – |
| 124 | [@maximlafe](https://github.com/maximlafe) | 31 | Newcomer | 2 | 0 | 3 |
| 125 | [@andrewpozdnakov7-jpg](https://github.com/andrewpozdnakov7-jpg) | 31 | Newcomer | 2 | 0 | 3 |
| 126 | [@kesha1225](https://github.com/kesha1225) | 29 | Newcomer | 5 | 0 | – |
| 127 | [@c4tn0ir](https://github.com/c4tn0ir) | 29 | Newcomer | 5 | 0 | – |
| 128 | [@kellodori1](https://github.com/kellodori1) | 29 | Newcomer | 3 | 0 | 6 |
| 129 | [@Shilmoon](https://github.com/Shilmoon) | 28 | Newcomer | 2 | 0 | – |
| 130 | [@morodima465-droid](https://github.com/morodima465-droid) | 28 | Newcomer | 7 | 0 | – |
| 131 | [@0443n](https://github.com/0443n) | 26 | Newcomer | 4 | 0 | – |
| 132 | [@aaaa24](https://github.com/aaaa24) | 26 | Newcomer | 4 | 0 | – |
| 133 | [@chentyke](https://github.com/chentyke) | 25 | Newcomer | 1 | 0 | – |
| 134 | [@elbekayibov-web](https://github.com/elbekayibov-web) | 25 | Newcomer | 1 | 0 | – |
| 135 | [@voropaevv](https://github.com/voropaevv) | 25 | Newcomer | 1 | 0 | – |
| 136 | [@ghostoftheeleven](https://github.com/ghostoftheeleven) | 25 | Newcomer | 1 | 0 | – |
| 137 | [@robotandrey](https://github.com/robotandrey) | 23 | Newcomer | 3 | 0 | – |
| 138 | [@veniamin-tsaryuk-kowalt](https://github.com/veniamin-tsaryuk-kowalt) | 21 | Newcomer | 6 | 0 | 3 |
| 139 | [@Sdravstvuite](https://github.com/Sdravstvuite) | 21 | Newcomer | 1 | 0 | 18 |
| 140 | [@jabrailkhalil](https://github.com/jabrailkhalil) | 19 | Newcomer | 4 | 0 | – |
| 141 | [@Scvairy](https://github.com/Scvairy) | 16 | Newcomer | 3 | 0 | – |
| 142 | [@Ratiug-99](https://github.com/Ratiug-99) | 15 | Newcomer | 1 | 0 | – |
| 143 | [@melonqww](https://github.com/melonqww) | 15 | Newcomer | 1 | 0 | – |
| 144 | [@Raimbek-pro](https://github.com/Raimbek-pro) | 13 | Newcomer | 3 | 0 | – |
| 145 | [@Zero-Fetique](https://github.com/Zero-Fetique) | 13 | Newcomer | 2 | 0 | – |
| 146 | [@cardanobuybot](https://github.com/cardanobuybot) | 13 | Newcomer | 1 | 0 | 3 |
| 147 | [@muurakami](https://github.com/muurakami) | 13 | Newcomer | 2 | 0 | – |
| 148 | [@Chr0mat1x](https://github.com/Chr0mat1x) | 13 | Newcomer | 2 | 0 | – |
| 149 | [@xOrb1t](https://github.com/xOrb1t) | 12 | Newcomer | 4 | 0 | – |
| 150 | [@Anton4ikk](https://github.com/Anton4ikk) | 10 | Newcomer | 1 | 0 | – |
| 151 | [@bw496915-cmyk](https://github.com/bw496915-cmyk) | 10 | Newcomer | 1 | 0 | – |
| 152 | [@st3ffix](https://github.com/st3ffix) | 10 | Newcomer | 1 | 0 | – |
| 153 | [@Aerennel](https://github.com/Aerennel) | 10 | Newcomer | 1 | 0 | – |
| 154 | [@canyalyad-svg](https://github.com/canyalyad-svg) | 10 | Newcomer | 1 | 0 | – |
| 155 | [@alexandrkarachyov-beep](https://github.com/alexandrkarachyov-beep) | 10 | Newcomer | 1 | 0 | – |
| 156 | [@ok32](https://github.com/ok32) | 10 | Newcomer | 1 | 0 | – |
| 157 | [@Just9120](https://github.com/Just9120) | 10 | Newcomer | 1 | 0 | – |
| 158 | [@AlexandrBaranov7](https://github.com/AlexandrBaranov7) | 9 | Newcomer | 3 | 0 | – |
| 159 | [@gistrec](https://github.com/gistrec) | 9 | Newcomer | 3 | 0 | – |
| 160 | [@Shk337](https://github.com/Shk337) | 6 | Newcomer | 2 | 0 | – |
| 161 | [@Volodymyr4K](https://github.com/Volodymyr4K) | 6 | Newcomer | 2 | 0 | – |
| 162 | [@expl9dE](https://github.com/expl9dE) | 6 | Newcomer | 1 | 0 | 3 |
| 163 | [@Andyov0](https://github.com/Andyov0) | 6 | Newcomer | 1 | 0 | 3 |
| 164 | [@sozdatel3](https://github.com/sozdatel3) | 3 | Newcomer | 1 | 0 | – |
| 165 | [@sequoiatreeseed](https://github.com/sequoiatreeseed) | 3 | Newcomer | 1 | 0 | – |
| 166 | [@sergey-hack](https://github.com/sergey-hack) | 3 | Newcomer | 1 | 0 | – |
| 167 | [@daniil161ru](https://github.com/daniil161ru) | 3 | Newcomer | 1 | 0 | – |
| 168 | [@pepelaz1](https://github.com/pepelaz1) | 3 | Newcomer | 1 | 0 | – |
| 169 | [@speech115](https://github.com/speech115) | 3 | Newcomer | 1 | 0 | – |
| 170 | [@AlDtoll](https://github.com/AlDtoll) | 3 | Newcomer | 1 | 0 | – |
| 171 | [@Kapuletti27](https://github.com/Kapuletti27) | 3 | Newcomer | 1 | 0 | – |
| 172 | [@HsEarth](https://github.com/HsEarth) | 3 | Newcomer | 1 | 0 | – |
| 173 | [@abvgzxn](https://github.com/abvgzxn) | 3 | Newcomer | 1 | 0 | – |
| 174 | [@07MAXQ](https://github.com/07MAXQ) | 2 | Newcomer | 1 | 0 | – |
