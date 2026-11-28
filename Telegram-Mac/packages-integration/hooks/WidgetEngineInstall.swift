import Foundation
import WidgetEngineXPC

func installWidgetEngineService() {
    let serviceName = WidgetEngineXPC.embeddedServiceName() ?? "ru.keepcoder.Telegram.WidgetService"
    WidgetEngineXPC.install(serviceName: serviceName)
}
