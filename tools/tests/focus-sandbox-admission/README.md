# macOS sandbox admission regression

On macOS with Xcode and `/usr/bin/sandbox-exec`, run this command from the repository root.

```sh
python3 tools/tests/focus-sandbox-admission/run.py
```

The test builds the production `MacExtensionServices` module in a temporary
directory and links its object file into the fixture alongside the catalog
access and installation code. It launches an owner from a temporary application
and a reader from that application's embedded `FocusIntents.appex`. The reader
uses the production `extensionBundle` initializer and checks the loaded Mach-O
executable's identity.

The Darwin sandbox denies reads of the host application's `Info.plist` and
executable. The fixture first proves that both reads fail, then checks initial
denial, unlocking, relocking, verification failure/recovery and owner crash using
one persistent reader. The test fails if macOS or `sandbox-exec` is missing.

The fixture uses ad hoc signatures, temporary storage and a selective sandbox
profile. Verifying the App Group entitlement, the full Telegram App Sandbox
profile and the handling of cached entity names in System Settings requires
the signed application and extension.
