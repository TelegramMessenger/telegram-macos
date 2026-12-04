import re


def notice_source(path, field, destination):
    call, = re.findall(r"showModalText\(for: context.window, (text: .*?, title: .*?), callback:", path.read_text())
    arguments = call.replace("context.premiumLimits." + field, "premiumLimit")
    destination.mkdir(exist_ok=True)
    output = destination / (path.stem + "Notice.swift")
    output.write_text(f'''import LoomCore

func favoriteLimitNotice(_ premiumLimit: Int) -> [Value] {{
    func notice(text: String, title: String) -> [Value] {{ [.string(title), .string(text)] }}
    return notice({arguments})
}}
''')
    return output
