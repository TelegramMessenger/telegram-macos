import json
import re


def registry(data):
    contracts = data.get("contracts") if isinstance(data, dict) else None
    if not isinstance(contracts, dict):
        raise ValueError("contracts.json: expected a contracts object")
    names = {}
    for name, entry in contracts.items():
        if not isinstance(entry, dict) or not re.fullmatch("[A-Z][A-Za-z0-9_]*", name):
            raise ValueError(f"Invalid contract {name}")
        component = entry.get("component", name)
        if not isinstance(component, str) or component in names or not re.fullmatch("[A-Z][A-Za-z0-9_]*", component):
            raise ValueError(f"{name}: duplicate or invalid component {component}")
        names[component] = name
        parameters = arguments(entry)
        if not isinstance(entry.get("allowedValues", {}), dict):
            raise ValueError(f"{name}: expected an allowedValues object")
        for key, choices in entry.get("allowedValues", {}).items():
            if key not in parameters or not isinstance(choices, list) or not choices or any(not isinstance(item, str) for item in choices) or len(set(choices)) != len(choices):
                raise ValueError(f"{name}: invalid allowedValues for {key}")
        allowed_values = entry.get("allowedValues", {})
        for parameter in entry.get("parameters", []):
            if "=" not in parameter:
                continue
            param_name = parameter.split("=")[0].split(":")[0].strip()
            if param_name not in allowed_values and param_name != "variant":
                continue
            raw_default = parameter.split("=", 1)[1].strip()
            if len(raw_default) >= 2 and raw_default[0] == '"' and raw_default[-1] == '"':
                default = raw_default[1:-1]
            elif raw_default.startswith("."):
                default = raw_default[1:]
            else:
                default = raw_default
            if param_name != "variant" and (raw_default == "nil" or default == ""):
                continue
            if default not in allowed_values.get(param_name, []):
                raise ValueError(f"{name}: invalid default {param_name} {default}")
        if not isinstance(entry.get("protected", False), bool):
            raise ValueError(f"{name}: protected must be a boolean")
        if "base" not in entry:
            if "variant" in entry or "map" in entry or "content" in entry:
                raise ValueError(f"{name}: missing base")
            continue
        seen = {name}
        ancestor = entry
        while "base" in ancestor:
            parent = ancestor["base"]
            if not isinstance(parent, str) or parent not in contracts or parent in seen:
                raise ValueError(f"{name}: missing or cyclic base {parent}")
            if not isinstance(contracts[parent], dict):
                raise ValueError(f"Invalid contract {parent}")
            seen.add(parent)
            ancestor = contracts[parent]
        base = contracts[entry["base"]]
        if not isinstance(entry.get("content", False), bool):
            raise ValueError(f"{name}: content must be a boolean")
        if entry.get("protected", False) != base.get("protected", False):
            raise ValueError(f"{name}: protection differs from base")
        mapping = entry.get("map", {})
        if not isinstance(mapping, dict) or not mapping.keys() <= parameters.keys():
            raise ValueError(f"{name}: unknown source parameter")
        targets = [mapping.get(key, key) for key in parameters]
        if "variant" in entry:
            base_allowed = base.get("allowedValues", {})
            if not isinstance(base_allowed, dict):
                raise ValueError(f"{entry['base']}: expected an allowedValues object")
            if not isinstance(entry["variant"], str) or not re.fullmatch("[a-zA-Z_][a-zA-Z_0-9]*", entry["variant"]) or entry["variant"] not in base_allowed.get("variant", []):
                raise ValueError(f"{name}: unknown variant {entry['variant']}")
            targets.append("variant")
        allowed = arguments(base)
        required = {key for key, default in allowed.items() if not default}
        if any(not isinstance(key, str) or key not in allowed for key in targets) or len(set(targets)) != len(targets) or required.difference(targets):
            raise ValueError(f"{name}: invalid parameter mapping to {entry['base']}")
    return contracts


def arguments(entry):
    fields = entry.get("parameters", [])
    if not isinstance(fields, list) or not all(isinstance(p, str) for p in fields):
        raise ValueError("contracts.json: expected parameter declarations")
    result = {param.split("=")[0].split(":")[0].strip(): "=" in param for param in fields}
    if len(result) != len(fields) or "" in result:
        raise ValueError("contracts.json: duplicate or empty parameter")
    return result


def read_contracts(path):
    with open(path, encoding="utf-8") as handle:
        return registry(json.load(handle))


def components(contracts):
    return {entry.get("component", name): entry for name, entry in contracts.items()}
