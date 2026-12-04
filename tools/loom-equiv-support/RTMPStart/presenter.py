import re


def fixture_sources(repo, source, files, destination):
    library = (source / files[0]).read_text()
    subscription = library.split('implementSource("rtmp.credentials")', 1)[1]
    subscription = re.split(r'libraries\.implement\("rtmp\.credential"\)|libraries\.implementAction\("rtmp\.', subscription, maxsplit=1)[0]
    loading, ready, failure = re.findall(r"^\s*update\((.*)\)$", subscription, re.MULTILINE)
    destination.mkdir(exist_ok=True)
    fixture = destination / "RTMPSourceValues.swift"
    fixture.write_text(f"""import LoomCore

func rtmpLoading() -> Value {{ {loading} }}
func rtmpReady(reference: String, streamKey: String) -> Value {{
    let credentials = (streamKey: streamKey, url: "")
    return {ready}
}}
func rtmpFailure() -> Value {{ {failure} }}
""")
    return [fixture]
