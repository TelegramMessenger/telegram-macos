import LoomCore

func webAppAlertInformation(_ template: (LoomMarkdownTemplate) -> String) -> Value {
    let values = LoomMarkdownTemplate()
    return values.plainRuns(template(values), emphasizeLinks: true)
}
