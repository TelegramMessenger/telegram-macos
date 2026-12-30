import argparse
import email.utils
import os
import sys
from xml.sax.saxutils import escape, quoteattr


def appcast(title, build, version, signature, length, url, internal_url, minimum, notes, file_name, ed_signature=""):
    description = "<br>".join(notes.strip().splitlines())
    attributes = [
        ("sparkle:version", str(build)),
        ("sparkle:shortVersionString", version),
        ("sparkle:dsaSignature", signature),
        ("url", url),
        ("length", str(length)),
        ("forbidden", "false"),
        ("critical", "false"),
        ("environment", "beta"),
        ("fileName", file_name),
        ("internalUrl", internal_url),
        ("type", "application/octet-stream"),
    ]
    if ed_signature:
        attributes.insert(3, ("sparkle:edSignature", ed_signature))
    enclosure = " ".join("%s=%s" % (name, quoteattr(value)) for name, value in attributes)
    lines = [
        '<?xml version="1.0" encoding="utf-8"?>',
        '<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" xmlns:dc="http://purl.org/dc/elements/1.1/">',
        "<channel>",
        "<title>%s</title>" % escape(title),
        "<item>",
        "<title>%s</title>" % escape("%s (%s)" % (version, build)),
        "<description>%s</description>" % escape(description),
        "<pubDate>%s</pubDate>" % email.utils.formatdate(localtime=False),
        "<enclosure %s/>" % enclosure,
        "<sparkle:minimumSystemVersion>%s</sparkle:minimumSystemVersion>" % escape(minimum),
        "</item>",
        "</channel>",
        "</rss>",
    ]
    return "\n".join(lines) + "\n"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--title", default="Dictator")
    parser.add_argument("--build", required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--signature", required=True)
    parser.add_argument("--ed-signature", default="")
    parser.add_argument("--archive", required=True)
    parser.add_argument("--internal-url", required=True)
    parser.add_argument("--minimum-system", default="14.0")
    parser.add_argument("--notes", default="")
    arguments = parser.parse_args()
    notes = ""
    try:
        if arguments.notes and os.path.isfile(arguments.notes):
            with open(arguments.notes, encoding="utf-8") as handle:
                notes = handle.read()
        length = os.path.getsize(arguments.archive)
    except (OSError, ValueError) as error:
        sys.stderr.write("teleharness-appcast.py: cannot read %s: %s\n" % (getattr(error, "filename", None) or "the notes", getattr(error, "strerror", None) or error))
        return 2
    sys.stdout.write(appcast(
        title=arguments.title,
        build=arguments.build,
        version=arguments.version,
        signature=arguments.signature,
        length=length,
        url=arguments.internal_url,
        internal_url=arguments.internal_url,
        minimum=arguments.minimum_system,
        notes=notes,
        file_name=os.path.basename(arguments.archive),
        ed_signature=arguments.ed_signature,
    ))
    return 0


if __name__ == "__main__":
    sys.exit(main())
