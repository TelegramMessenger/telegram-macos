import Foundation
import HTMLBubbles
import WidgetEngineXPC

func installWidgetEngineService() {
    WidgetEngineXPC.install(resolvingServiceName: { WidgetEngineXPC.embeddedServiceName() ?? "ru.keepcoder.Telegram.WidgetService" })
    HTMLWidgetSnapshot.previewHostFactory = { html, theme, width, options, renderer in
        WidgetEngineXPC.makePreviewHost(html: html, theme: theme, width: width, options: options, renderer: renderer)
    }
}
