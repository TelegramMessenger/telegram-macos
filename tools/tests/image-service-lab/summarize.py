import hashlib
import json
from pathlib import Path
import re
import sys

from prepare_local_head import REVISION


root = Path(sys.argv[1])
arguments = set(sys.argv[2:])
requested_samples = int(sys.argv[sys.argv.index("--samples") + 1]) if "--samples" in arguments else 20


def read(name):
    path = root / f"{name}.txt"
    return path.read_text(errors="replace") if path.exists() else ""


def number(pattern, source):
    match = re.search(pattern, source, re.MULTILINE)
    return float(match[1]) if match else None


def screens(source):
    result = {}
    for match in re.finditer(r"^SCREEN (\S+) p50=([\d.]+)ms p95=([\d.]+)ms max=([\d.]+)ms n=(\d+) decodeReady p50=([\d.]+)ms p95=([\d.]+)ms.* firstReady p50=([\d.]+)ms", source, re.MULTILINE):
        name, p50, p95, maximum, count, ready, ready_p95, first = match.groups()
        reported_main_block = number(rf"^PHASE screen-{re.escape(name)} mainBlockMax=([\d.]+)ms", source)
        wake_interval = number(rf"^MAINPATH {re.escape(name)} .*\bwakeIntervalMax=([\d.]+)ms", source)
        exit_block = number(rf"^MAINPATH {re.escape(name)} .*\bexitObserverMax=([\d.]+)ms", source)
        blocks = [value for value in (reported_main_block, wake_interval, exit_block) if value is not None]
        result[name] = dict(p50=float(p50), p95=float(p95), maximum=float(maximum), samples=int(count), decode_ready_p50=float(ready), decode_ready_p95=float(ready_p95), first_ready_p50=float(first), reported_main_block=reported_main_block, main_block=max(blocks) if reported_main_block is not None else None)
    return result


def latencies(source):
    return {match[1]: dict(p50=float(match[2]), p95=float(match[3])) for match in re.finditer(r"^LAT (\S+) p50=([\d.]+)ms p95=([\d.]+)ms", source, re.MULTILINE)}


def publications(source):
    return {match[1]: dict(turns=int(match[2]), callbacks=int(match[3]), maximum_per_turn=int(match[4])) for match in re.finditer(r"^PUBLICATION (\S+) mainTurns=(\d+) callbacks=(\d+) maxCallbacksPerTurn=(\d+)", source, re.MULTILINE)}


def deliveries(source):
    result = {}
    for match in re.finditer(r"^DELIVERY (\S+) queueDelay p50=([\d.]+)ms p95=([\d.]+)ms max=([\d.]+)ms n=(\d+) screenTail p50=([\d.]+)ms p95=([\d.]+)ms max=([\d.]+)ms n=(\d+)", source, re.MULTILINE):
        name, queue_p50, queue_p95, queue_maximum, queue_count, tail_p50, tail_p95, tail_maximum, tail_count = match.groups()
        result[name] = dict(
            queue_delay=dict(p50=float(queue_p50), p95=float(queue_p95), maximum=float(queue_maximum), samples=int(queue_count)),
            screen_tail=dict(p50=float(tail_p50), p95=float(tail_p95), maximum=float(tail_maximum), samples=int(tail_count)),
        )
    return result


def profiles(source, prefix):
    result = {}
    for match in re.finditer(rf"^{prefix} (\S+) (.+)$", source, re.MULTILINE):
        values = dict(re.findall(r"(\w+)=([\d.]+)(?:ms)?", match[2]))
        result[match[1]] = {key: float(value) for key, value in values.items()}
        result[match[1]]["prepare_display"] = "prepareDisplay=yes" in match[2]
    return result


def connection_errors(source):
    expected = 0
    unexpected = 0
    crash_active = False
    explicit_window = False
    for line in source.splitlines():
        if line.startswith("CRASH killing "):
            crash_active = True
            explicit_window = True
        elif line.startswith("killed svc pid "):
            crash_active = True
        elif line.startswith("CRASH recovered "):
            crash_active = False
            explicit_window = False
        elif line.startswith("CRASH allCompleted=") and not explicit_window:
            crash_active = False
        if "ImageDecodeService connection failed:" not in line:
            continue
        labelled = line.startswith("CLIENT phase=crash expected=yes reason=deliberate-SIGKILL ")
        historical = line.startswith("client-log: ")
        if crash_active and (labelled or historical):
            expected += 1
        else:
            unexpected += 1
    return dict(expected=expected, unexpected=unexpected)


def memory(source):
    return {match[1]: dict(host_mb=float(match[2]), service_mb=float(match[3])) for match in re.finditer(r"^MEM (\S+) host=([\d.]+)MB svc=([\d.]+)MB", source, re.MULTILINE)}


service = read("service")
local = read("local")
framework_checks = re.findall(r"^SERVICE frameworks AppKitLoaded=(yes|no) pid=\d+", service, re.MULTILINE)
report = dict(
    cold_ms=number(r"firstDecode=([\d.]+)ms", read("cold")),
    cold_since_launch_ms=number(r"sinceLaunch=([\d.]+)ms", read("cold")),
    prewarmed_ms=number(r"firstDecode=([\d.]+)ms", read("prewarm")),
    local_cold_ms=number(r"firstDecode=([\d.]+)ms", read("local-cold")),
    service=screens(service),
    local=screens(local),
    service_latency=latencies(service),
    local_latency=latencies(local),
    service_transport=profiles(service, "TRANSPORT"),
    local_transport=profiles(local, "TRANSPORT"),
    service_main_path=profiles(service, "MAINPATH"),
    local_main_path=profiles(local, "MAINPATH"),
    connection_errors={name: connection_errors(read(name)) for name in ("cold", "prewarm", "local-cold", "service", "local")},
    service_publication=publications(service),
    local_publication=publications(local),
    service_delivery=deliveries(service),
    local_delivery=deliveries(local),
    service_memory=memory(service),
    local_memory=memory(local),
    service_throughput_failures=number(r"^TPUT n=500 .* failures=(\d+)$", service),
    local_throughput_failures=number(r"^TPUT n=500 .* failures=(\d+)$", local),
    crash_all_done_ms=number(r"killToAllDone=([\d.]+)ms", service),
    crash_first_completion_ms=number(r"firstCompletionAfterKill=([\d.]+)ms", service),
    crash_probe_ms=number(r"killToProbe=([\d.]+)ms", service),
    idle_seconds=number(r"exitAfter=([\d.]+)s", service),
    idle_restart_ms=number(r"restartDecode=([\d.]+)ms", service),
    retained_surface_pixels="retainedSurfacePixels=PASS" in service,
    retained_surface_draw="retainedImageDraw=PASS" in service,
    framework_checks=framework_checks,
    appkit_absent=len(framework_checks) >= 2 and all(value == "no" for value in framework_checks),
    svg_warning_absent="Inconsistent set of values to create NSBitmapImageRep" not in service + local,
)
print("Historical signed M5 Pro baseline: cold 84 ms (first launch 286 ms), local cold 16 ms;")
print("screen per-image 13.3/10.7 ms vs local 11.0/9.3 ms; batch p95 16–17 ms;")
print("main block 3.5–4.9 ms per-image / 7–8 ms batch vs local 2.3 ms; crash recovery 380–1400 ms.")
print("Current signed run:")
print(f"cold={report['cold_ms']} ms prewarmed={report['prewarmed_ms']} ms localCold={report['local_cold_ms']} ms")
print("warm class              service/local p50 ms     service/local p95 ms")
for name, values in report["service_latency"].items():
    if name in report["local_latency"]:
        baseline = report["local_latency"][name]
        print(f"{name:23} {values['p50']:8.3f}/{baseline['p50']:8.3f}         {values['p95']:8.3f}/{baseline['p95']:8.3f}")
print("variant                 p50 ms   p95 ms   max main ms   p50/head    p95/head")
head = report["service"].get("local-head")
report["budget_control"] = "local-head"
report["wall_ratio_limit"] = 1.10
report["main_block_floor_ms"] = 0.5
report["main_block_limit_ms"] = max(head["main_block"], report["main_block_floor_ms"]) if head and head["main_block"] is not None else None
for name, values in report["service"].items():
    if head:
        values["p50_to_head"] = values["p50"] / head["p50"]
        values["p95_to_head"] = values["p95"] / head["p95"]
        values["decode_ready_to_head"] = values["decode_ready_p50"] / head["decode_ready_p50"]
        values["meets_budget"] = values["p50_to_head"] <= report["wall_ratio_limit"] and values["p95_to_head"] <= report["wall_ratio_limit"] and values["main_block"] is not None and report["main_block_limit_ms"] is not None and values["main_block"] <= report["main_block_limit_ms"]
    print(f"{name:23} {values['p50']:7.3f}  {values['p95']:7.3f}   {str(values['main_block']):>10}   {values.get('p50_to_head', 0):8.3f}x   {values.get('p95_to_head', 0):8.3f}x")
print(f"Wall p50/p95 must be <=1.10x local-head and main block <=max(local-head, 0.5 ms) in the same host run; main limit={report['main_block_limit_ms']} ms. local-app and local-coalesced are separate display-profile diagnostics. decodeReady excludes main publication; wall includes it.")
report["local_comparisons"] = {}
for mode in ("service", "local"):
    baseline = report[mode].get("local-head")
    display = report[mode].get("local-app")
    if baseline and display:
        comparison = dict(
            control="local-head",
            variant="local-app",
            p50_to_head=display["p50"] / baseline["p50"],
            p95_to_head=display["p95"] / baseline["p95"],
            decode_ready_p50_to_head=display["decode_ready_p50"] / baseline["decode_ready_p50"],
            decode_ready_p95_to_head=display["decode_ready_p95"] / baseline["decode_ready_p95"],
            head_main_block_ms=baseline["main_block"],
            display_main_block_ms=display["main_block"],
        )
        report["local_comparisons"][mode] = comparison
        print(f"LOCALCOMPARISON mode={mode} variant=local-app control=local-head informational=yes wallP50ToHead={comparison['p50_to_head']:.3f}x wallP95ToHead={comparison['p95_to_head']:.3f}x decodeReadyP50ToHead={comparison['decode_ready_p50_to_head']:.3f}x decodeReadyP95ToHead={comparison['decode_ready_p95_to_head']:.3f}x localHeadMainBlock={baseline['main_block']}ms displayMainBlock={display['main_block']}ms")
native_coalesced = report["service"].get("local-coalesced")
if native_coalesced:
    for name in ("service-stream", "service-default"):
        if name in report["service"]:
            values = report["service"][name]
            values["p50_to_native_coalesced"] = values["p50"] / native_coalesced["p50"]
            values["p95_to_native_coalesced"] = values["p95"] / native_coalesced["p95"]
            print(f"DIAGNOSTIC {name} coalescedNativeP50Ratio={values['p50_to_native_coalesced']:.3f}x coalescedNativeP95Ratio={values['p95_to_native_coalesced']:.3f}x")
for line in service.splitlines():
    if line.startswith(("LOCALHEAD ", "PRODUCTION ", "SCREENWORKLOAD ", "BUDGET ", "PUBLICATION ", "DELIVERY ", "MAINPATH ", "TRANSPORT ", "CONNECTION ", "MIXED ", "CRASH ", "VISIBLE ", "IDLE ", "SERVICE ", "MEM ", "VMMAP ")):
        print(line)
complete = bool(head and report["local"].get("local-head") and report["appkit_absent"] and report["svg_warning_absent"] and all(report[key] is not None for key in ("cold_ms", "prewarmed_ms", "local_cold_ms")))
complete = complete and all(value["unexpected"] == 0 for value in report["connection_errors"].values())
for mode, names in (("service", ("local-head", "local-app", "local-coalesced", "service-stream", "service-default", "service-aggregate", "service-perimage", "local-4w")), ("local", ("local-head", "local-app", "local-coalesced", "local-4w"))):
    complete = complete and all(report[mode].get(name, {}).get("samples") == requested_samples and report[mode + "_publication"].get(name, {}).get("callbacks") == requested_samples * 60 for name in names)
if "--screen-only" not in arguments:
    classes = {"av64", "av160", "th320", "ph1280", "ph2560", "ph2560to640", "st512", "svgPattern"}
    complete = complete and all(classes <= report[mode + "_latency"].keys() and report[mode + "_throughput_failures"] == 0 for mode in ("service", "local"))
    complete = complete and re.search(r"^MIXED defaults=66 invalid=1 callbacks=67\b", service, re.MULTILINE) is not None
    complete = complete and re.search(r"^CRASH allCompleted=yes .* nilResults=0\b", service, re.MULTILINE) is not None
    complete = complete and all(report[key] is not None for key in ("crash_all_done_ms", "crash_first_completion_ms", "crash_probe_ms"))
    if "--skip-idle" not in arguments:
        complete = complete and report["retained_surface_pixels"] and report["retained_surface_draw"]
        complete = complete and report["idle_seconds"] is not None and 28 <= report["idle_seconds"] <= 35 and report["idle_restart_ms"] is not None
        complete = complete and re.search(r"^VISIBLE held=[\d.]+s serviceAlive=yes\b", service, re.MULTILINE) is not None
report["complete"] = complete
head_revisions = {mode: re.findall(r"^LOCALHEAD revision=([0-9a-f]{40})(?:\s|$)", source, re.MULTILINE) for mode, source in (("service", service), ("local", local))}
report["local_head_provenance"] = dict(expected_revision=REVISION, **head_revisions, valid=all(values == [REVISION] for values in head_revisions.values()))
expected_workload = "SCREENWORKLOAD thumbnails=complete-upright-no-corners avatars=circular avatarComposition=worker-before-ready caCommit=implicit"
screen_workloads = {mode: [line for line in source.splitlines() if line.startswith("SCREENWORKLOAD ")] for mode, source in (("service", service), ("local", local))}
report["screen_workload"] = dict(expected=expected_workload, **screen_workloads, valid=all(values == [expected_workload] for values in screen_workloads.values()))
def production_provenance():
    try:
        directory = root / "production"
        manifest = json.loads((directory / "manifest.json").read_text())
        fingerprint = hashlib.sha256(json.dumps(manifest["sources"], sort_keys=True).encode()).hexdigest()
        valid = bool(manifest["sources"]) and fingerprint == manifest["source_sha256"]
        valid = valid and hashlib.sha256((directory / "Production.generated.swift").read_bytes()).hexdigest() == manifest["generated_sha256"]
        valid = valid and all(hashlib.sha256((directory / "sources" / path).read_bytes()).hexdigest() == digest for path, digest in manifest["sources"].items())
        valid = valid and manifest["thumbnail_workers"] == "ThreadPool(threadCount: 2, threadPriority: 0.3)" and manifest["avatar_workers"] == "ThreadPool(threadCount: 5, threadPriority: 1)" and manifest["request_display_profile"] is False
        expected = f"PRODUCTION sourceSHA256={fingerprint} requestDisplayProfile=none thumbnailWorkers=2 avatarWorkers=5 hostDraw=yes displayConversion=vImage readyAfter=render"
        markers = {mode: [line for line in source.splitlines() if line.startswith("PRODUCTION ")] for mode, source in (("service", service), ("local", local))}
        valid = valid and all(values == [expected] for values in markers.values())
        return dict(valid=valid, source_sha256=fingerprint, markers=markers)
    except (OSError, ValueError, KeyError, TypeError):
        return dict(valid=False)


report["production_rendering"] = production_provenance()
report["production_transport_valid"] = all(
    report["service_transport"].get(name, {}).get("replies") == requested_samples * 60
    and report["service_transport"].get(name, {}).get("repliesOnMain") == 0
    and report["service_transport"].get(name, {}).get("surfaceReplies") == requested_samples * 60
    and report["service_transport"].get(name, {}).get("pixelReplies") == 0
    for name in ("service-stream", "service-default")
)
report["production_budgets_valid"] = bool(head and report["local"].get("local-head") and report["local_head_provenance"]["valid"] and report["screen_workload"]["valid"] and report["production_rendering"]["valid"] and report["production_transport_valid"] and "--prepare-display" not in arguments and not any(value["prepare_display"] for value in report["service_main_path"].values()))
report["host_budget_failures"] = re.findall(r"^BUDGET (service-stream|service-default) .* verdict=FAIL$", service, re.MULTILINE)
report["budgets_pass"] = report["production_budgets_valid"] and not report["host_budget_failures"] and all(report["service"].get(name, {}).get("meets_budget", False) for name in ("service-stream", "service-default"))
(root / "summary.json").write_text(json.dumps(report, indent=2) + "\n")
print(f"ProductionRenderingValid={report['production_rendering']['valid']} ProductionTransportValid={report['production_transport_valid']}")
print(f"ProductionBudgetsValid={report['production_budgets_valid']}")
print(f"LocalHeadProvenanceValid={report['local_head_provenance']['valid']} expectedRevision={REVISION}")
print(f"ScreenWorkloadValid={report['screen_workload']['valid']}")
print(f"Complete={report['complete']} budgetsPass={report['budgets_pass']} JSON={root / 'summary.json'}")
if not complete or ("--assert-budgets" in arguments and not report["budgets_pass"]):
    sys.exit(3)
