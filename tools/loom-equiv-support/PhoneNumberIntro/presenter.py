import re


def fixture_sources(repo, source, files, destination):
    destination.mkdir(exist_ok=True)
    output = destination / files[0]
    library = (source / files[0]).read_text()
    imports = r"^import (?:InputDataUI|LocalAnimations|PhoneNumberUtils|Postbox|TelegramContext|TelegramCore)\n"
    output.write_text(re.sub(imports, "", library, flags=re.MULTILINE))
    return [output]
