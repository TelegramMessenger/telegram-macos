import math


def validate_production_scenarios(report):
    failures = []
    if not isinstance(report, dict):
        return ['Missing production scenarios for media-p3']
    for field in ['source_verified', 'baseline_verified']:
        if report.get(field) is not True:
            failures.append('Production scenarios: ' + field + ' was not verified')
    memory = report.get('memory')
    if not isinstance(memory, dict) or memory.get('passed') is not True or not 0 < memory.get('peak_combined_rss_kib', 0) <= 512 * 1024 or memory.get('samples', 0) <= 0:
        failures.append('Production scenarios: service memory was not measured within the 512 MiB limit')
    scenarios = report.get('scenarios', [])
    if not isinstance(scenarios, list):
        return failures + ['Malformed production scenarios']
    for name in ['hls-1080p', 'chat-20-videos', 'media-grid-scroll']:
        cases = [case for case in scenarios if isinstance(case, dict) and case.get('name') == name]
        if len(cases) != 1:
            failures.append(name + ': require exactly one production scenario')
            continue
        samples = cases[0].get('samples', [])
        if not isinstance(samples, list) or len(samples) < 3:
            failures.append(name + ': require three paired production samples')
            continue
        for index, sample in enumerate(samples):
            prefix = f'{name} sample {index}'
            baseline = sample.get('baseline', {})
            isolated = sample.get('isolated', {})
            for side, value in [('baseline', baseline), ('isolated', isolated)]:
                if value.get('error'):
                    failures.append(f'{prefix} {side}: {value["error"]}')
                for field in ['first_frame_ms', 'total_ms']:
                    number = value.get(field)
                    if not isinstance(number, (int, float)) or not math.isfinite(number) or number <= 0:
                        failures.append(f'{prefix} {side}: invalid {field}')
                if name == 'hls-1080p':
                    if value.get('audio_renderer_present') is not True:
                        failures.append(f'{prefix} {side}: production audio renderer is missing')
                    if value.get('duration_seconds', 0) < 60 or value.get('presented_frames', 0) <= 0:
                        failures.append(f'{prefix} {side}: require 60 seconds of presented HLS video')
                    for field in ['seek_forward', 'seek_backward', 'quality_switch']:
                        if value.get(field) is not True:
                            failures.append(f'{prefix} {side}: {field} failed')
                    sync = value.get('av_sync_error_ms')
                    if not isinstance(sync, (int, float)) or not math.isfinite(sync) or not 0 <= sync <= 50:
                        failures.append(f'{prefix} {side}: audio is out of sync')
                elif value.get('requested', 0) < 20 or value.get('completed') != value.get('requested'):
                    failures.append(f'{prefix} {side}: valid previews are missing')
            for field in (['video_stalls', 'audio_underruns'] if name == 'hls-1080p' else ['main_thread_stalls']):
                left, right = baseline.get(field), isolated.get(field)
                if not isinstance(left, int) or not isinstance(right, int) or left < 0 or right < 0 or right > left:
                    failures.append(f'{prefix}: extra {field}')
            for field in (['first_frame_ms'] if name == 'hls-1080p' else ['first_frame_ms', 'total_ms']):
                left, right = baseline.get(field), isolated.get(field)
                if isinstance(left, (int, float)) and isinstance(right, (int, float)):
                    allowance = 50 if name == 'hls-1080p' else 1000 / 60
                    if right > left + allowance:
                        failures.append(f'{prefix}: {field} exceeds baseline by {right - left:.2f} ms')
    return failures
