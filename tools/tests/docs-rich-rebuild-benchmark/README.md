Run `python3 tools/tests/docs-rich-rebuild-benchmark/run.py OUTPUT_DIRECTORY` for an unsigned reconstruction CPU regression check. It builds only a standalone release executable with `-O` and reflection metadata disabled.

The first comparison extracts the prior reconstruction method from `7d527fefca8432b27ea98903a702765641737de8` and runs it beside the current method on the signed lab's formatted Unicode RTF fixture. Thirty alternating sample pairs contain 500 operations each, after three warmups. Full attributed-string equality is checked outside timing. The check requires the current median to be at most 0.90 times the previous median; the original implementation fails this check.

The same run extracts the unchanged native RTF importer from `8c4109ea0` and measures it against the complete local parse, safe wire round trip and reconstruction. Text, font traits and links are compared outside timing, matching the signed fixture's consumed attributes. This comparison records its ratio without claiming an acceptance pass.

This diagnostic excludes IPC, helper launch, admission, poison persistence and sandbox enforcement. Its reconstruction improvement threshold does not replace or relax the signed lab's mandatory 1.10× cold, median and p95 budgets. Only `tools/tests/docs-lab/signed-run.sh` measures those end-to-end acceptance budgets.
