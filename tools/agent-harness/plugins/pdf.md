---
id: pdf
name: PDF builder
summary: Turns Markdown or HTML into PDF documents.
---

# PDF builder
Write the document as Markdown (or HTML), then run:

    mkpdf report.md report.pdf "Optional title"

Tables, headings, lists and code blocks are supported. Send the result to the user with send_file.

## Setup

```bash setup
python3 -m venv "$HOME/.harness/plugins/pdf/venv"
"$HOME/.harness/plugins/pdf/venv/bin/pip" install --quiet --disable-pip-version-check fpdf2 markdown
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/mkpdf" <<'HARNESS_PLUGIN_HELPER'
#!/bin/sh
exec "$HOME/.harness/plugins/pdf/venv/bin/python" - "$@" <<'PY'
import sys, markdown
from fpdf import FPDF
args = sys.argv[1:]
if len(args) < 2:
    sys.exit("usage: mkpdf input.md|input.html output.pdf [title]")
source, target = args[0], args[1]
text = open(source, encoding="utf-8").read()
html = text if source.lower().endswith((".html", ".htm")) else markdown.markdown(text, extensions=["tables", "fenced_code"])
pdf = FPDF()
pdf.set_auto_page_break(True, margin=15)
pdf.add_page()
if len(args) > 2:
    pdf.set_title(args[2])
for font in ["/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"]:
    try:
        pdf.add_font("DejaVu", "", font)
        pdf.add_font("DejaVu", "B", font.replace("DejaVuSans.ttf", "DejaVuSans-Bold.ttf"))
        pdf.set_font("DejaVu", size=11)
        break
    except Exception:
        pdf.set_font("Helvetica", size=11)
pdf.write_html(html)
pdf.output(target)
print(target)
PY
HARNESS_PLUGIN_HELPER
chmod +x "$HOME/.local/bin/mkpdf"
```
