# Private Sparkle 2 CI test

Use app branch `sparkle2-test` and deploy branch `sparkle2-port`. The job builds
`Beta` with real CI signing/notarization, `TELEGRAM_FEED_CHANNEL=beta-sparkle2-test`,
and a separate deploy checkout. The runner needs the existing DSA credentials
and `~/.credentials/sparkle-ed25519/ed25519_private_seed.txt`; never print the seed.
The feed is unadvertised on the existing public update host, not access-controlled.
No beta/XML Telegram channel receives these builds. No symbols job is scheduled.

1. Publish build **289001** first, setting `CFBundleVersion` in both
   `Telegram-Mac/Info.plist` and `TelegramShare/Info.plist`. Wait for its
   `sparkle2-test` CI job to finish successfully. Do not publish #2 yet.
2. Quit Telegram. Download and unzip
   <https://mac-updates.telegram.org/beta-sparkle2-test/Telegram-13.2.0.289001.app.zip>.
   Replace `/Applications/Telegram.app` manually and launch that copy. Confirm
   build 289001 and Sparkle 2.9.6. If the marketing version changes, use the zip
   enclosure URL from
   <https://mac-updates.telegram.org/beta-sparkle2-test/versions.xml> instead.
3. Check the installed plist: `SUFeedURL` must be
   `https://mac-updates.telegram.org/beta-sparkle2-test/versions.xml`, and
   `TelegramDisableUpdateChannel` must be true. A check before #2 should report
   that Telegram is up to date, including when logged into an account.
4. Publish **289002** on the same branch, changing both build numbers. After CI
   succeeds, check for updates in Telegram's own Settings update screen. Keep
   #1 installed; do not install #2 manually. The feed must contain both builds,
   DSA and EdDSA archive signatures, and its signed-feed trailer. All archive
   and delta URLs must stay under `/beta-sparkle2-test/`; deltas, when generated,
   may use only that channel's previous builds.
5. Watch our download progress and preparation state, then **Update Telegram**.
   Click it, confirm Telegram quits and relaunches, and verify installed build
   **289002**. Only our UI may appear: no Sparkle update, extraction, installer,
   or progress windows. Record the build, macOS/architecture, UI sequence and
   any failure. Repeat a check after relaunch; it should be up to date.
6. Return to normal beta by quitting Telegram and manually installing the current
   beta zip from the enclosure URL in
   <https://mac-updates.telegram.org/beta/versions.xml>. Confirm the installed
   build and normal beta feed. The private build number is deliberately higher,
   so returning to beta requires this manual install.

Keep 289001 and 289002 exclusive to this test branch. Never merge their build
number commits into `beta`. Normal beta/stable feeds, files and Telegram posts
must remain unchanged throughout both private publications.
