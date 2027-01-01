import InputDataUI
import LoomApp
import LoomUI

private let question = (try? LoomScreenSource.bundled(id: "webapp.question", bundle: .module).bundledDocument()).map {
    Rules(document: $0, environment: LoomStrings.shared, libraries: .standard, trust: .app)
}

func webAppAlertInformation(_ kind: String, _ names: String...) -> Value {
    question?.run("question", [.string(kind), .list(names.map(Value.string))], reading: "result") ?? .list([])
}
