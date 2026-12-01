---
id: xcode
name: Xcode
summary: Lets the agent build, test and read the project open in Xcode on this Mac.
kind: mcp
command: xcrun mcpbridge
---

Needs Xcode 26.3 or later running, with Xcode → Settings → Intelligence → Model Context Protocol → Xcode Tools turned on (or run sudo xcrun mcp-server enable in Terminal once). Just call the Xcode tool you need: when Xcode hasn't approved the agent yet, Dictator opens the project that's open in Xcode for you and Xcode asks the user once to allow it. If the result says no project is open, ask the user to open it in Xcode or for the full path of the .xcworkspace or .xcodeproj, then call XcodeOpenWorkspace with it.
