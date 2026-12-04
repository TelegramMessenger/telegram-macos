from pathlib import Path
import runpy


def fixture_sources(repo, source, files, destination):
    path = source / files[0]
    shared = Path(__file__).resolve().parents[1] / "EntertainmentUI/favorite_limit.py"
    notice = runpy.run_path(str(shared))["notice_source"](path, "saved_gifs_limit_premium", destination)
    return [notice, path.parent / "Strings+EntertainmentUI.swift"]
