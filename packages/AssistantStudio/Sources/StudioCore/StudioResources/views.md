# Views an add-on may use

{{views}}, plus `if`, `for item in list key item.id`, components you declare in the same file and Telegram's components (topic design): {{addonComponents}}. {{surfaceGuide}} {{effectsGuide}} Not allowed in add-ons: {{unavailablePluginViews}}; no timers in background entries.

Screen overlays (point overlay) use {{overlayViews}}, plus if and components. They are the only add-on views with continuous Particles, the built-in shaders (.shader("name", …, animated: true) or MetalView("name") with {{shaders}}) and their GPU time budget; animations, keyframes and timers work as usual. {{overlayGuide}} Not allowed in overlays: {{unavailableOverlayViews}}.

Common modifiers: .padding(n | h:v:), .frame(width:height:), .fillWidth(), .fillHeight(), .grow(n), .font(size:weight:), .color(token | "#RRGGBB"), .background(token | "#hex"), .cornerRadius(n), .lineLimit(n), .opacity(x), .disabled(bool), .id("name"), .onTap { … }. Theme tokens: background, surface, highlight, text, secondary, muted, accent, accentText. Use .id on everything a test taps or reads.

{{loomReference}}