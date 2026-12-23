import HTMLBubbles
import WidgetEngineXPC

func installWidgetEngineService() {
    WidgetEngineXPC.install()
    HTMLWidgetSnapshot.previewHostFactory = { html, theme, width, options, renderer in
        WidgetEngineXPC.makePreviewHost(html: html, theme: theme, width: width, options: options, renderer: renderer)
    }
}
