from pathlib import Path
import hashlib
import json
import os
import subprocess
import sys

if len(sys.argv) != 2:
    raise SystemExit('usage: benchmark.py OUTPUT_DIRECTORY')

root = Path(__file__).resolve().parents[3]
output = Path(sys.argv[1]).resolve()
output.mkdir(parents=True, exist_ok=True)
revision = '8c4109ea0'
markdown_path = 'packages/InstantPageUI/Sources/InstantPageUI/MarkdownInstantPage.swift'
current_markdown_path = 'packages/InstantPageRendering/Sources/InstantPageRendering/MarkdownInstantPage.swift'
map_path = 'packages/TelegramMediaResources/Sources/TelegramMediaResources/MapResources.swift'
originals = {path: subprocess.check_output(['git', 'show', f'{revision}:{path}'], cwd=root, text=True) for path in [markdown_path, map_path]}
current_markdown = (root / current_markdown_path).read_text()
current_map = (root / map_path).read_text()

def resolver(source):
    return source[source.index('private func markdownResolveImageSource('):source.index('private func markdownImageCaption(')]

def projection(source):
    return source[source.index('let TGGoogleMapsOffset:'):source.index('public func fetchMapSnapshotResource(')]

limits = current_markdown[current_markdown.index('private struct MarkdownSafetyLimits {'):current_markdown.index('private let markdownSafetyLimits')]
baseline_projection = projection(originals[map_path])
for name in ['TGGoogleMaps', 'yToLatitude', 'latitudeToY', 'adjustGMapLatitude']:
    baseline_projection = baseline_projection.replace(name, 'baseline' + name)
source = Path(__file__).with_name('Benchmark.swift').read_text()
source = source.replace('__LIMITS__', limits).replace('__CURRENT_MARKDOWN__', resolver(current_markdown)).replace('__BASELINE_MARKDOWN__', resolver(originals[markdown_path]).replace('markdown', 'baselineMarkdown'))
source = source.replace('__CURRENT_MAP__', projection(current_map)).replace('__BASELINE_MAP__', baseline_projection)
(output / 'Benchmark.swift').write_text(source)
(output / 'baseline.json').write_text(json.dumps({'revision': revision, 'sha256': {path: hashlib.sha256(value.encode()).hexdigest() for path, value in originals.items()}, 'adaptation': 'Unchanged Markdown data-image resolver and Mercator helpers extracted from pinned beta. Inputs are prepared outside timings. Snapshot creation and networking are excluded from the projection microbenchmark.'}, indent=2) + '\n')
environment = dict(os.environ)
environment['CLANG_MODULE_CACHE_PATH'] = str(output / 'module-cache')
subprocess.run(['swiftc', '-O', '-Xfrontend', '-disable-reflection-metadata', '-module-cache-path', str(output / 'module-cache'), str(output / 'Benchmark.swift'), '-o', str(output / 'benchmark')], env=environment, check=True)
raise SystemExit(subprocess.run([str(output / 'benchmark'), str(output / 'metrics.json')], env=environment).returncode)
