import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from short_flac import write_short_flac


def run(build, fixtures):
    root = Path(__file__).resolve().parents[3]
    baseline = Path(os.environ["MEDIA_LAB_BASELINE_PACKAGE"])
    with tempfile.TemporaryDirectory(prefix="media-audio-parity-") as directory:
        scratch = Path(directory)
        buffering = scratch / "short-blocks.flac"
        write_short_flac(buffering)
        main = scratch / "main.swift"
        shutil.copyfile(Path(__file__).with_name("audio-parity.swift"), main)
        service = root / "packages/MediaDecodeXPC/Sources/MediaDecodeServer"
        source = (service / "MediaDecodeService.swift").read_text()
        method = source.split("    private func readAudioBatch(", 1)[1].split("    func releaseFrame(", 1)[0]
        reader = source[source.index("private final class MediaDecodeInputReader"):source.index("private final class MediaDecodeSession")].replace("private final class", "final class", 1)
        resources = (service / "MediaDecodeResources.swift").read_text().split("enum MediaDecodeAudioFormat", 1)[1]
        extracted = scratch / "ServiceAudioBatch.swift"
        extracted.write_text(Path(__file__).with_name("service-audio-batch-support.swift").read_text().replace("MEDIA_LAB_INPUT_READER", reader) + "    func readAudioBatch(" + method + "}\n\nenum MediaDecodeAudioFormat" + resources)
        lab = root / "packages/MediaDecodeXPC/Sources/MediaDecodeLab"
        factory = next(line for line in (lab / "main.swift").read_text().splitlines() if 'let videoSource = audio ? nil :' in line)
        with extracted.open('a') as stream:
            stream.write('\nimport MediaLabBeta\nfunc mediaLabVideoBaseline(path: String) -> SoftwareVideoSource? {\n    let audio = false\n' + factory + '\n    return videoSource\n}\n')
        command = ["xcrun", "swiftc", "-O", "-module-cache-path", str(scratch / "cache"), "-I", str(build / "Modules"), str(main), str(extracted)]
        for name in ("Measurements.swift", "SampleBuffers.swift", "Fixtures.swift"):
            command.append(str(root / "packages/MediaDecodeXPC/Sources/MediaDecodeLab" / name))
        for path in (baseline / "Sources/FFMpegBinding/Public", baseline / "Sources/YuvConversion/PublicHeaders"):
            command += ["-I", str(path)]
        for path in build.glob("*.build"):
            if (path / "module.modulemap").is_file():
                command += ["-I", str(path)]
        objects = (build / "MediaDecodeLab.product/Objects.LinkFileList").read_text().splitlines()
        command += [path for path in objects if "/MediaDecodeLab.build/" not in path]
        for name in ("avformat", "avcodec", "avutil", "swresample"):
            command.append(str(root / f"core-xprojects/FFmpeg/build/ffmpeg/lib/lib{name}.a"))
        for path in ("libvpx/build/libvpx/lib/libvpx.a", "libopus/build/libopus/lib/libopus.a", "dav1d/build/dav1d/lib/libdav1d.a"):
            command.append(str(root / "core-xprojects" / path))
        for name in ("Foundation", "CoreFoundation", "CoreMedia", "CoreVideo", "VideoToolbox", "AudioToolbox", "IOSurface", "Accelerate", "AppKit", "AVFoundation", "Security", "CoreImage"):
            command += ["-framework", name]
        binary = scratch / "audio-parity"
        command += ["-lz", "-lbz2", "-liconv", "-o", str(binary)]
        subprocess.run(command, check=True)
        return subprocess.run([str(binary), *[str(fixtures / name) for name in ("voice.ogg", "h264.mp4", "hevc.mp4")], str(buffering)], check=False).returncode


if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit("Usage: run_audio_parity.py RELEASE_BINARY_DIRECTORY FIXTURE_DIRECTORY")
    raise SystemExit(run(*map(Path, sys.argv[1:])))
