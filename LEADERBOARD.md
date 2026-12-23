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
| 1 🥇 | [@idkemty](https://github.com/idkemty) | 5559 | Legend | 270 | 15 | 289 |
| 2 🥈 | [@akamevsworld](https://github.com/akamevsworld) | 5106 | Legend | 61 | 21 | 3447 |
| 3 🥉 | [@DanielLetto2020](https://github.com/DanielLetto2020) | 3264 | Legend | 36 | 18 | 2130 |
| 4 | [@kremnyi](https://github.com/kremnyi) | 2966 | Legend | 450 | 1 | 58 |
| 5 | [@PeterTokmakov](https://github.com/PeterTokmakov) | 2170 | Legend | 33 | 11 | 1270 |
| 6 | [@Stognushenko12](https://github.com/Stognushenko12) | 2097 | Legend | 58 | 21 | – |
| 7 | [@null-nick](https://github.com/null-nick) | 1543 | Legend | 90 | 12 | 6 |
| 8 | [@TysikGG](https://github.com/TysikGG) | 1504 | Legend | 60 | 10 | 150 |
| 9 | [@vedma1337](https://github.com/vedma1337) | 1336 | Legend | 35 | 6 | 615 |
| 10 | [@set-night](https://github.com/set-night) | 945 | Legend | 28 | 4 | 331 |
| 11 | [@yakushevhk](https://github.com/yakushevhk) | 829 | Legend | 57 | 1 | 243 |
| 12 | [@DanyXC01](https://github.com/DanyXC01) | 752 | Legend | 26 | 4 | – |
| 13 | [@MYRSGRAL](https://github.com/MYRSGRAL) | 746 | Legend | 36 | 3 | 446 |
| 14 | [@vanulkins](https://github.com/vanulkins) | 650 | Legend | 39 | 1 | – |
| 15 | [@Alkury](https://github.com/Alkury) | 645 | Legend | 29 | 2 | 108 |
| 16 | [@Asofwar](https://github.com/Asofwar) | 580 | Core | 17 | 0 | 221 |
| 17 | [@alemxaknazarov](https://github.com/alemxaknazarov) | 559 | Core | 14 | 4 | 199 |
| 18 | [@c1osed1](https://github.com/c1osed1) | 524 | Core | 23 | 2 | – |
| 19 | [@farmneft](https://github.com/farmneft) | 524 | Core | 6 | 3 | 343 |
| 20 | [@Zhelobov](https://github.com/Zhelobov) | 503 | Core | 21 | 7 | 9 |
| 21 | [@Radomir-Aksenenko](https://github.com/Radomir-Aksenenko) | 495 | Core | 7 | 3 | 311 |
| 22 | [@letmehateu](https://github.com/letmehateu) | 446 | Core | 20 | 4 | – |
| 23 | [@TheStalin1](https://github.com/TheStalin1) | 399 | Core | 55 | 1 | 36 |
| 24 | [@null00x](https://github.com/null00x) | 399 | Core | 8 | 0 | 353 |
| 25 | [@zetgame123](https://github.com/zetgame123) | 397 | Core | 23 | 2 | 134 |
| 26 | [@atvrd](https://github.com/atvrd) | 352 | Core | 26 | 1 | 33 |
| 27 | [@oviron](https://github.com/oviron) | 349 | Core | 23 | 3 | 6 |
| 28 | [@markovvii](https://github.com/markovvii) | 340 | Core | 13 | 1 | 115 |
| 29 | [@Devilumen](https://github.com/Devilumen) | 337 | Core | 13 | 3 | 3 |
| 30 | [@v0id-core](https://github.com/v0id-core) | 303 | Core | 19 | 0 | 13 |
| 31 | [@4RH1T3CT0R7](https://github.com/4RH1T3CT0R7) | 296 | Regular | 8 | 1 | 71 |
| 32 | [@scarexx](https://github.com/scarexx) | 283 | Regular | 6 | 0 | 133 |
| 33 | [@MAKSIM496](https://github.com/MAKSIM496) | 221 | Regular | 42 | 0 | – |
| 34 | [@fondton](https://github.com/fondton) | 220 | Regular | 13 | 0 | 50 |
| 35 | [@Sspozi](https://github.com/Sspozi) | 206 | Regular | 9 | 1 | – |
| 36 | [@synt2x](https://github.com/synt2x) | 200 | Regular | 18 | 0 | 3 |
| 37 | [@waitmyhomie](https://github.com/waitmyhomie) | 191 | Regular | 6 | 1 | 31 |
| 38 | [@Jiniys05](https://github.com/Jiniys05) | 180 | Regular | 9 | 0 | – |
| 39 | [@tazhate](https://github.com/tazhate) | 180 | Regular | 56 | 0 | 12 |
| 40 | [@vitalikgpt](https://github.com/vitalikgpt) | 177 | Regular | 8 | 1 | – |
| 41 | [@abubakrmmarufov-tech](https://github.com/abubakrmmarufov-tech) | 175 | Regular | 10 | 1 | 3 |
| 42 | [@Zeosp](https://github.com/Zeosp) | 168 | Regular | 8 | 2 | 50 |
| 43 | [@mrzavhorodnii](https://github.com/mrzavhorodnii) | 166 | Regular | 7 | 2 | – |
| 44 | [@divefoojewi](https://github.com/divefoojewi) | 164 | Regular | 10 | 0 | 55 |
| 45 | [@ballisarium](https://github.com/ballisarium) | 158 | Regular | 7 | 1 | – |
| 46 | [@ludislav](https://github.com/ludislav) | 155 | Regular | 10 | 0 | 15 |
| 47 | [@lincoln-study](https://github.com/lincoln-study) | 153 | Regular | 3 | 2 | 50 |
| 48 | [@MrJackcall](https://github.com/MrJackcall) | 149 | Contributor | 22 | 0 | 18 |
| 49 | [@Reitar0](https://github.com/Reitar0) | 147 | Contributor | 8 | 1 | – |
| 50 | [@almostpriyansh](https://github.com/almostpriyansh) | 146 | Contributor | 6 | 0 | – |
| 51 | [@savvax](https://github.com/savvax) | 144 | Contributor | 7 | 0 | 87 |
| 52 | [@thmoscow-byte](https://github.com/thmoscow-byte) | 140 | Contributor | 6 | 1 | 6 |
| 53 | [@Vantorrr](https://github.com/Vantorrr) | 139 | Contributor | 15 | 1 | – |
| 54 | [@starsinc1708](https://github.com/starsinc1708) | 136 | Contributor | 43 | 0 | – |
| 55 | [@larrymandes](https://github.com/larrymandes) | 136 | Contributor | 14 | 0 | 23 |
| 56 | [@LDY55](https://github.com/LDY55) | 134 | Contributor | 10 | 0 | 75 |
| 57 | [@elaylama](https://github.com/elaylama) | 128 | Contributor | 9 | 1 | 3 |
| 58 | [@Stolasbaby](https://github.com/Stolasbaby) | 127 | Contributor | 9 | 1 | 3 |
| 59 | [@viteax](https://github.com/viteax) | 124 | Contributor | 9 | 0 | 10 |
| 60 | [@sashcheka](https://github.com/sashcheka) | 119 | Contributor | 11 | 0 | 3 |
| 61 | [@MrMeddox](https://github.com/MrMeddox) | 118 | Contributor | 8 | 0 | – |
| 62 | [@sozidatel](https://github.com/sozidatel) | 113 | Contributor | 8 | 0 | 25 |
| 63 | [@ixorium1337](https://github.com/ixorium1337) | 104 | Contributor | 6 | 1 | – |
| 64 | [@zweeltow](https://github.com/zweeltow) | 100 | Contributor | 3 | 1 | – |
| 65 | [@qobulovasror](https://github.com/qobulovasror) | 100 | Contributor | 3 | 1 | – |
| 66 | [@MakStashkevich](https://github.com/MakStashkevich) | 100 | Contributor | 5 | 0 | – |
| 67 | [@Jamshid0601](https://github.com/Jamshid0601) | 100 | Contributor | 2 | 1 | – |
| 68 | [@kirrpletnev-svg](https://github.com/kirrpletnev-svg) | 100 | Contributor | 8 | 0 | 25 |
| 69 | [@ZHURIk29](https://github.com/ZHURIk29) | 90 | Contributor | 5 | 0 | 31 |
| 70 | [@gar28502-cyber](https://github.com/gar28502-cyber) | 84 | Contributor | 6 | 0 | – |
| 71 | [@goufon](https://github.com/goufon) | 81 | Contributor | 2 | 1 | 3 |
| 72 | [@weeik28](https://github.com/weeik28) | 81 | Contributor | 3 | 0 | 28 |
| 73 | [@Jevga22](https://github.com/Jevga22) | 78 | Contributor | 8 | 0 | 54 |
| 74 | [@alexanderpavlov01-cyber](https://github.com/alexanderpavlov01-cyber) | 76 | Contributor | 12 | 0 | 26 |
| 75 | [@shttrkk](https://github.com/shttrkk) | 71 | Contributor | 7 | 0 | 21 |
| 76 | [@citr00n](https://github.com/citr00n) | 65 | Contributor | 8 | 0 | 13 |
| 77 | [@aghasigrigorian](https://github.com/aghasigrigorian) | 61 | Contributor | 3 | 0 | 3 |
| 78 | [@fizicore](https://github.com/fizicore) | 60 | Contributor | 3 | 0 | 51 |
| 79 | [@Hqzdev](https://github.com/Hqzdev) | 59 | Contributor | 4 | 1 | – |
| 80 | [@saidraxmonovumarbek](https://github.com/saidraxmonovumarbek) | 56 | Contributor | 4 | 0 | – |
| 81 | [@lickovan2](https://github.com/lickovan2) | 50 | Contributor | 1 | 1 | – |
| 82 | [@tmlxrd](https://github.com/tmlxrd) | 50 | Contributor | 1 | 0 | 25 |
| 83 | [@polikhronidi](https://github.com/polikhronidi) | 44 | Newcomer | 7 | 0 | 9 |
| 84 | [@apolovenckov](https://github.com/apolovenckov) | 41 | Newcomer | 9 | 0 | – |
| 85 | [@maximivanow2000-tech](https://github.com/maximivanow2000-tech) | 40 | Newcomer | 3 | 0 | 9 |
| 86 | [@EgoroffSoft](https://github.com/EgoroffSoft) | 39 | Newcomer | 11 | 0 | 6 |
| 87 | [@escloseeysss](https://github.com/escloseeysss) | 36 | Newcomer | 5 | 0 | 21 |
| 88 | [@offkoenig](https://github.com/offkoenig) | 35 | Newcomer | 2 | 0 | – |
| 89 | [@H6Whub](https://github.com/H6Whub) | 35 | Newcomer | 3 | 0 | 12 |
| 90 | [@Breakdownx](https://github.com/Breakdownx) | 35 | Newcomer | 2 | 0 | – |
| 91 | [@govbss-spec](https://github.com/govbss-spec) | 31 | Newcomer | 2 | 0 | 3 |
| 92 | [@kesha1225](https://github.com/kesha1225) | 29 | Newcomer | 5 | 0 | – |
| 93 | [@c4tn0ir](https://github.com/c4tn0ir) | 29 | Newcomer | 5 | 0 | – |
| 94 | [@Shilmoon](https://github.com/Shilmoon) | 28 | Newcomer | 2 | 0 | – |
| 95 | [@morodima465-droid](https://github.com/morodima465-droid) | 28 | Newcomer | 7 | 0 | – |
| 96 | [@andrewpozdnakov7-jpg](https://github.com/andrewpozdnakov7-jpg) | 28 | Newcomer | 1 | 0 | 3 |
| 97 | [@maximlafe](https://github.com/maximlafe) | 28 | Newcomer | 2 | 0 | – |
| 98 | [@BayDACK777](https://github.com/BayDACK777) | 26 | Newcomer | 3 | 0 | 3 |
| 99 | [@chentyke](https://github.com/chentyke) | 25 | Newcomer | 1 | 0 | – |
| 100 | [@vexi1es](https://github.com/vexi1es) | 25 | Newcomer | 1 | 0 | – |
| 101 | [@robotandrey](https://github.com/robotandrey) | 23 | Newcomer | 3 | 0 | – |
| 102 | [@githuber632](https://github.com/githuber632) | 21 | Newcomer | 7 | 0 | – |
| 103 | [@veniamin-tsaryuk-kowalt](https://github.com/veniamin-tsaryuk-kowalt) | 21 | Newcomer | 6 | 0 | 3 |
| 104 | [@Sdravstvuite](https://github.com/Sdravstvuite) | 21 | Newcomer | 1 | 0 | 18 |
| 105 | [@pliseroid-glitch](https://github.com/pliseroid-glitch) | 20 | Newcomer | 2 | 0 | – |
| 106 | [@jabrailkhalil](https://github.com/jabrailkhalil) | 19 | Newcomer | 4 | 0 | – |
| 107 | [@Scvairy](https://github.com/Scvairy) | 16 | Newcomer | 3 | 0 | – |
| 108 | [@kellodori1](https://github.com/kellodori1) | 16 | Newcomer | 2 | 0 | 3 |
| 109 | [@niikmynick](https://github.com/niikmynick) | 15 | Newcomer | 5 | 0 | – |
| 110 | [@roxyash](https://github.com/roxyash) | 15 | Newcomer | 3 | 0 | 6 |
| 111 | [@Raimbek-pro](https://github.com/Raimbek-pro) | 13 | Newcomer | 3 | 0 | – |
| 112 | [@Zero-Fetique](https://github.com/Zero-Fetique) | 13 | Newcomer | 2 | 0 | – |
| 113 | [@NoCodeBugsFree](https://github.com/NoCodeBugsFree) | 13 | Newcomer | 2 | 0 | – |
| 114 | [@cardanobuybot](https://github.com/cardanobuybot) | 13 | Newcomer | 1 | 0 | 3 |
| 115 | [@0443n](https://github.com/0443n) | 13 | Newcomer | 2 | 0 | – |
| 116 | [@xOrb1t](https://github.com/xOrb1t) | 12 | Newcomer | 4 | 0 | – |
| 117 | [@Anton4ikk](https://github.com/Anton4ikk) | 10 | Newcomer | 1 | 0 | – |
| 118 | [@bw496915-cmyk](https://github.com/bw496915-cmyk) | 10 | Newcomer | 1 | 0 | – |
| 119 | [@st3ffix](https://github.com/st3ffix) | 10 | Newcomer | 1 | 0 | – |
| 120 | [@toolittlecakes](https://github.com/toolittlecakes) | 10 | Newcomer | 1 | 0 | – |
| 121 | [@Nel1r](https://github.com/Nel1r) | 10 | Newcomer | 1 | 0 | – |
| 122 | [@Aerennel](https://github.com/Aerennel) | 10 | Newcomer | 1 | 0 | – |
| 123 | [@hycosi](https://github.com/hycosi) | 10 | Newcomer | 1 | 0 | – |
| 124 | [@AlexandrBaranov7](https://github.com/AlexandrBaranov7) | 9 | Newcomer | 3 | 0 | – |
| 125 | [@gistrec](https://github.com/gistrec) | 9 | Newcomer | 3 | 0 | – |
| 126 | [@Shk337](https://github.com/Shk337) | 6 | Newcomer | 2 | 0 | – |
| 127 | [@aaaa24](https://github.com/aaaa24) | 6 | Newcomer | 2 | 0 | – |
| 128 | [@Volodymyr4K](https://github.com/Volodymyr4K) | 6 | Newcomer | 2 | 0 | – |
| 129 | [@expl9dE](https://github.com/expl9dE) | 6 | Newcomer | 1 | 0 | 3 |
| 130 | [@Anton-Pankratov](https://github.com/Anton-Pankratov) | 6 | Newcomer | 1 | 0 | 3 |
| 131 | [@sozdatel3](https://github.com/sozdatel3) | 3 | Newcomer | 1 | 0 | – |
| 132 | [@sequoiatreeseed](https://github.com/sequoiatreeseed) | 3 | Newcomer | 1 | 0 | – |
| 133 | [@EF-Code](https://github.com/EF-Code) | 3 | Newcomer | 1 | 0 | – |
| 134 | [@sergey-hack](https://github.com/sergey-hack) | 3 | Newcomer | 1 | 0 | – |
| 135 | [@daniil161ru](https://github.com/daniil161ru) | 3 | Newcomer | 1 | 0 | – |
| 136 | [@pepelaz1](https://github.com/pepelaz1) | 3 | Newcomer | 1 | 0 | – |
| 137 | [@speech115](https://github.com/speech115) | 3 | Newcomer | 1 | 0 | – |
| 138 | [@AlDtoll](https://github.com/AlDtoll) | 3 | Newcomer | 1 | 0 | – |
| 139 | [@Kapuletti27](https://github.com/Kapuletti27) | 3 | Newcomer | 1 | 0 | – |
