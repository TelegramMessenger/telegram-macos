
struct StudioToolSpec {
    let name: String
    let title: String
    let subtitle: String
    let rule: String
    let description: String
    let parameters: [String: [String: Any]]
    let required: [String]

    var catalogEntry: [String: Any] {
        ["name": name, "group": "addons", "title": title, "subtitle": subtitle, "rule": rule, "description": description,
         "parameters": parameters, "required": required]
    }
}

extension AssistantStudio {
    static let group: [String: String] = ["id": "addons", "title": "Interface add-ons"]

    static let specs = StudioResources.objects("tools.json").map { entry -> StudioToolSpec in
        guard let name = entry["name"] as? String,
              let title = entry["title"] as? String,
              let subtitle = entry["subtitle"] as? String,
              let rule = entry["rule"] as? String,
              let description = entry["description"] as? String,
              let parameters = entry["parameters"] as? [String: [String: Any]],
              let required = entry["required"] as? [String] else {
            preconditionFailure("Invalid Assistant Studio tool catalog")
        }
        return StudioToolSpec(name: name, title: title, subtitle: subtitle, rule: rule,
                              description: description, parameters: parameters, required: required)
    }

    public static var toolNames: Set<String> { Set(specs.map(\.name)) }
}
