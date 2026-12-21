---
name: Cross-platform task
about: Make one feature or platform boundary portable on the loom branch
title: "[Cross-platform] "
---

## Current behavior

Describe what the user does and what macOS does today. Include the platform-specific type, import or service that prevents reuse.

## Scope and files

List the package, source paths, symbols and test target. Describe the portable data or action and where the macOS implementation should stay. Identify work outside this issue.

## Acceptance criteria

- [ ] Specify the platform dependency that disappears and how to measure it.
- [ ] Cover the behavior and one failure or edge case with a repeatable test.
- [ ] Verify macOS behavior, including keyboard access and VoiceOver where relevant.
- [ ] Run the checks in CONTRIBUTING.md and target the pull request at `loom`.

## Size and dependencies

Choose small, medium or large. Link any prerequisite issues. The platform host type, screen factories and hooks, and `*ModalController` functions are in progress by maintainers.
