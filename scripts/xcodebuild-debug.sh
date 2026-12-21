#!/bin/sh
unset CODEX_TOOL_CALL_ID
export SWIFT_DETERMINISTIC_HASHING=1
exec xcodebuild -workspace Telegram-Mac.xcworkspace -scheme Telegram -configuration Debug -skipPackagePluginValidation "$@"
