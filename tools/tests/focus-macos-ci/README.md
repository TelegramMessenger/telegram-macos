# Focus verification

[Focus on Loom](../../../.github/workflows/loom-focus-checks.yml) runs on pushes
to the PR branch and on pull requests affecting the selected paths. Use the
commit markers below on the feature branch. The equivalent manual inputs work
once the workflow is on the default branch.

| Check | Trigger | Scope |
| --- | --- | --- |
| Policy | Automatic | Linux package, queries, lock transitions, deployment checks, lints and generated strings |
| Adapters | Automatic | Chat list, folders, notification delivery and catalog updates |
| Bundle | Automatic | Debug extension, App Intents, replacement, access and sandbox admission |
| System Settings | Automatic | Build the test host, extension and UI tests with synthetic data |
| Extended | `[focus-extended]` or `extended` | macOS package, Release architectures, large catalog benchmark, Loom scenarios and screenshots |
| User interface | `[focus-ui]` or `system_settings` | Run the [nine System Settings tests](../focus-system-settings/README.md) on a disposable Mac |
| Full build | `Focus-Full-Build: true` or `full_build` | Build unsigned Telegram and compare the build numbers of all three bundles |

Only the isolated adapter tests can fall back to a public Telegram-iOS revision
when the pinned source requires authentication. The job reports the revision.
The full build requires access to the pinned submodules. Signed builds and
[manual checks](../../../docs/focus-filters.md) still require a Mac.
