# Screen Templates

`InputDataController`, `InputDataModalController` and `TemplateController.swift` have been removed. All new screens, modals and popovers are Loom documents.

## Creating a New Screen

1. Follow [docs/START_HERE.md](../../START_HERE.md) §5 for the full walkthrough (`.loom` document, per-screen `<Feature>LoomLibrary.swift`, registration in `LoomScreenRegistry`, and host via `LoomScreens.make`).
2. Use [docs/loom/screens/cheatsheet.md](../../loom/screens/cheatsheet.md) for standard components (`Screen`, `Card`, `Row`, `InputRow`, `Header`, `Footer`), common patterns and commands.
3. Refer to the [Loom language reference](../../../packages/Loom/Sources/LoomCompiler/Docs/language.md) and [Telegram prelude](../../../packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.md) for available primitives and metadata (`presentation`, `button`, `done`, `closeButton`, `barButtons`, `sections`).
4. Consult [docs/loom/design/README.md](../../loom/design/README.md) for spacing, typography, colors and modal layout conventions.

## Key Host Types

- `packages/InputDataUI/Sources/InputDataUI/LoomScreens.swift` — `LoomScreens.make`
- `packages/InputDataUI/Sources/InputDataUI/LoomScreenRegistry.swift` — `LoomScreenRegistry.register`, `LoomScreens.controller`, `LoomScreens.modal`, `LoomScreens.open`
- `packages/InputDataUI/Sources/InputDataUI/LoomScreenController.swift` — pushed and embedded Loom screen host
- `packages/InputDataUI/Sources/InputDataUI/LoomModalController.swift` — modal Loom screen host
- `packages/InputDataUI/Sources/InputDataUI/LoomScreenRegistry.swift` — screen registration by id
