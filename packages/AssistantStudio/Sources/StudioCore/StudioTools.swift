
package struct StudioToolSpec {
    package let name: String
    package let title: String
    package let subtitle: String
    package let rule: String
    package let description: String
    package let parameters: [String: [String: Any]]
    package let required: [String]

    package var catalogEntry: [String: Any] {
        ["name": name, "group": "addons", "title": title, "subtitle": subtitle, "rule": rule, "description": description,
         "parameters": parameters, "required": required]
    }
}

extension StudioToolSpec {
    package static let group: [String: String] = ["id": "addons", "title": "Interface add-ons"]

    package static let all = StudioResources.objects("tools.json").map { entry -> StudioToolSpec in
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

    package static let names = Set(all.map(\.name))
}
