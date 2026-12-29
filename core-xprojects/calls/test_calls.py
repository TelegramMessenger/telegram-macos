import hashlib
import io
import os
import subprocess
import shlex
import shutil
import sys
import tarfile
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import calls

SIGNATURES = """// loop.h
void pw_loop_destroy(pw_loop *loop);
pw_loop * pw_loop_new(const spa_dict *props);
void pw_init(int *argc, char **argv[]);
const char* pw_get_library_version();
int pw_stream_connect(pw_stream *stream, enum pw_direction direction, const spa_pod **params);
"""


class CallsTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)

    def known(self, arch, machine="x86_64"):
        with patch.object(calls.platform, "machine", return_value=machine), patch.object(calls.shutil, "which", side_effect=lambda name: f"/usr/bin/{name}"):
            return calls.values(arch, 8, self.folder)

    def archive(self):
        path = self.folder / "lib-1.2.tar.gz"
        with tarfile.open(path, "w:gz") as contents:
            member = tarfile.TarInfo("lib-1.2/lib.c")
            member.size = 5
            contents.addfile(member, io.BytesIO(b"int a"))
        return path, hashlib.sha256(path.read_bytes()).hexdigest()

    @unittest.skipUnless(sys.platform.startswith("linux") and all(shutil.which(tool) for tool in ("cmake", "pkg-config", "cc", "ar")), "Linux calls toolchain required")
    def test_link_system_libraries_from_pkg_config_prefix(self):
        version = subprocess.check_output(["cmake", "--version"], text=True).split()[2]
        if tuple(map(int, version.split(".")[:2])) < (3, 25):
            self.skipTest("CMake 3.25 required")
        sdk = self.folder / "calls sdk"
        sdk.mkdir()
        optional = self.folder / "optional"
        optional.mkdir()
        bundled = self.folder / "lib"
        bundled.mkdir()
        libraries = {"gio-unix-2.0": "gio-2.0 gobject-2.0 glib-2.0", "gbm": "gbm", "libdrm": "drm"}
        modules = "alsa libpulse libpipewire-0.3 egl gl x11 xcomposite xdamage xext xfixes xrandr xtst"
        for module in [*modules.split(), *libraries]:
            directory = sdk if module in libraries else optional
            names = libraries.get(module, module).split()
            flags = " ".join(f"-l{name}" for name in names)
            (self.folder / f"{module}.pc").write_text(
                f"Name: {module}\nDescription: {module}\nVersion: 1\nLibs: -L{shlex.quote(str(directory))} {flags}\n"
            )
        (self.folder / "main.c").write_text("int buffer(void); int codec(void); int main(void) { return buffer() + codec(); }")
        for directory, name, symbol in ((sdk, "gbm", "buffer"), (bundled, "opus", "codec")):
            subprocess.run(["cc", "-shared", "-x", "c", "-", "-o", f"lib{name}.so"], cwd=directory,
                           input=f"int {symbol}(void) {{ return 0; }}", text=True, check=True)
        for name in ("gio-2.0", "gobject-2.0", "glib-2.0", "drm", "z", "opus"):
            subprocess.run(["ar", "rcs", f"lib{name}.a"], cwd=sdk, check=True)
        subprocess.run(["ar", "rcs", "libgbm.a"], cwd=optional, check=True)
        (self.folder / "CMakeLists.txt").write_text(f"""
cmake_minimum_required(VERSION 3.25)
project(test_calls C)
set(CALLS_OUTPUT "${{CMAKE_CURRENT_SOURCE_DIR}}")
include("{calls.HERE}/linux.cmake")
add_executable(probe main.c)
add_library(call_engine SHARED main.c)
foreach(target probe call_engine)
    target_link_directories(${{target}} PRIVATE ${{CALLS_OUTPUT}}/lib)
    target_link_options(${{target}} PRIVATE -Wl,-z,defs)
    target_link_libraries(${{target}} PRIVATE opus ${{platform_libraries}})
endforeach()
""")
        environment = dict(os.environ, PKG_CONFIG_LIBDIR=str(self.folder), PKG_CONFIG_PATH="")
        environment.pop("LIBRARY_PATH", None)
        environment.pop("PKG_CONFIG_SYSROOT_DIR", None)
        for args in (["-S", ".", "-B", "build"], ["--build", "build"]):
            result = subprocess.run(["cmake", *args], cwd=self.folder, env=environment, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_version_and_checksum_come_from_the_script_for_macos(self):
        script = self.folder / "build.sh"
        script.write_text('SCRIPT_DIR="$1"\nMINIMUM="10.13"\nLIB_VERSION="1.2.3"\nSOURCE_ARCHIVE="lib-${LIB_VERSION}.tar.gz"\nSOURCE_ARCHIVE_SHA256="ab12"\n')
        with patch.dict(calls.PINS, {"openssl": script}):
            self.assertEqual(calls.pinned("openssl"), ("1.2.3", "ab12"))
        version, checksum = calls.pinned("openssl")
        self.assertEqual(hashlib.sha256((calls.DOWNLOADS["openssl"] / f"openssl-{version}.tar.gz").read_bytes()).hexdigest(), checksum)

    def test_a_folder_with_a_space_is_refused_before_the_first_library(self):
        output = self.folder / "my calls"
        with patch.object(calls.sys, "platform", "linux"), patch.object(calls.sys, "argv", ["calls.py", str(output)]), patch.object(calls, "check"), patch.object(calls, "build", side_effect=AssertionError("building")):
            with self.assertRaisesRegex(SystemExit, "without spaces"):
                calls.main()
        self.assertFalse(output.exists())

    @unittest.skipUnless(sys.platform == "linux", "the Linux codec builder")
    def test_ffmpeg_refuses_a_spaced_output_before_building(self):
        output = self.folder / "my ffmpeg"
        result = subprocess.run([sys.executable, "-B", str(Path(calls.__file__)), str(output), "--ffmpeg"],
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 1)
        self.assertIn("choose an output folder without spaces", result.stderr)
        self.assertFalse(output.exists())

    @unittest.skipUnless(sys.platform == "linux", "the Linux codec builder")
    def test_ffmpeg_output_with_hash_is_refused_before_building(self):
        output = self.folder / "codec#cache"
        for flags in ([], ["--ffmpeg"]):
            with self.subTest(flags=flags):
                result = subprocess.run([sys.executable, "-B", str(Path(calls.__file__)), str(output), *flags],
                                        capture_output=True, text=True)
                self.assertEqual(result.returncode, 1)
                self.assertIn("without '#'", result.stderr)
                self.assertFalse(output.exists())

    def test_both_call_builders_refuse_invalid_jobs_before_creating_output(self):
        for script, flags in (("calls.py", []), ("calls.py", ["--ffmpeg"]), ("calls_windows.py", [])):
            for jobs in ("0", "-1", "1.5"):
                with self.subTest(script=script, flags=flags, jobs=jobs):
                    output = self.folder / "result"
                    command = [sys.executable, "-B", str(calls.HERE / script), str(output), "--jobs", jobs, *flags]
                    result = subprocess.run(command, capture_output=True, text=True)
                    self.assertEqual(result.returncode, 2)
                    self.assertIn("argument --jobs", result.stderr)
                    self.assertFalse(output.exists())

    def test_the_checkout_path_is_one_pkg_config_argument(self):
        for folder in ("my code", "Jean's code"):
            directory = Path("/") / folder / "core-xprojects/calls"
            with self.subTest(folder=folder), patch.object(calls, "HERE", directory):
                known = self.known("x64")
                self.assertEqual(calls.commands("ffmpeg", known)[0], ["cp", str(directory / "pkg-config"), "codecs-pkg-config"])

    def test_unpacks_only_the_pinned_archive(self):
        archive, checksum = self.archive()
        with self.assertRaisesRegex(SystemExit, "lib-1.2.tar.gz is not the archive"):
            calls.unpack(archive, "0" * 64, self.folder / "lib")
        self.assertFalse((self.folder / "lib").exists())
        calls.unpack(archive, checksum, self.folder / "lib")
        self.assertEqual((self.folder / "lib/lib.c").read_bytes(), b"int a")

    def test_commands_are_complete_for_both_architectures(self):
        for arch, machine in calls.MACHINES.items():
            known = self.known(arch)
            for name in calls.RECIPES:
                for command in calls.commands(name, known):
                    self.assertFalse([part for part in command if "{" in part or "None" in part], command)
            self.assertIn(f"CC=clang-18 --target={machine}-linux-gnu", calls.commands("openh264", known)[0])
            self.assertIn(f"-DCMAKE_C_COMPILER_TARGET={machine}-linux-gnu", calls.commands("jpeg", known)[0])
            self.assertIn(f"--cc=clang-18 --target={machine}-linux-gnu", calls.commands("ffmpeg", known)[1])

    def test_ffmpeg_reads_the_formats_of_the_mac(self):
        script = self.folder / "build.sh"
        script.write_text('FF_VERSION="8.1"\nCONFIGURE_FLAGS="--enable-cross-compile --enable-avcodec --enable-libdav1d \\\n --enable-audiotoolbox --enable-decoder=hevc,alac_at,libopus \\\n --enable-encoder=aac_at --enable-hwaccel=hevc_videotoolbox"\n')
        with patch.dict(calls.PINS, {"ffmpeg": script}):
            flags = calls.ffmpeg_formats().split()
        self.assertEqual([flag for flag in flags if "decoder" in flag], ["--enable-decoder=hevc,alac,libopus"])
        self.assertEqual([flag for flag in flags if "encoder" in flag], ["--enable-encoder=aac", "--enable-encoder=libopenh264"])
        self.assertIn("--enable-libdav1d", flags)
        self.assertFalse([flag for flag in flags if "toolbox" in flag or "cross" in flag])
        self.assertIn("hevc", calls.ffmpeg_formats())

    @unittest.skipIf(sys.platform == "win32", "a shell script")
    def test_ffmpeg_finds_the_codecs_that_were_built(self):
        def answer(*question):
            return subprocess.run([calls.HERE / "pkg-config", *question], env={"CALLS_CXX_LIBRARIES": "-lstdc++"}, check=True, capture_output=True, text=True).stdout.strip()
        self.assertEqual(answer("--cflags", "dav1d >= 0.5.0"), "-I../../build/dav1d/include")
        self.assertEqual(answer("--libs", "vpx >= 1.4.0"), "-L../../lib -lvpx -lm")
        self.assertEqual(answer("--libs", "openh264"), "-L../../lib -lopenh264 -lstdc++ -lm")
        self.assertEqual(answer("--cflags", "zlib"), "")

    def test_tde2e_preserves_an_apostrophe_in_the_output_path(self):
        for folder in ("output", "output's"):
            with self.subTest(folder=folder):
                output = self.folder / folder
                configure = calls.commands("tde2e", self.known("x64") | {"output": output})[2]
                self.assertIn(f"-DOPENSSL_INCLUDE_DIR={output}/build/openssl/include", configure)
                self.assertIn("-DTDUTILS_MIME_TYPE=OFF", configure)
                flags = next(arg.removeprefix("-DCMAKE_CXX_FLAGS=") for arg in configure if arg.startswith("-DCMAKE_CXX_FLAGS="))
                self.assertEqual(shlex.split(flags), [f"-ffile-prefix-map={output}=."])

    def test_only_a_foreign_architecture_needs_the_emulator(self):
        for arch, machine, emulator in (("x64", "x86_64", ""), ("arm64", "x86_64", "/usr/bin/qemu-aarch64-static"), ("arm64", "aarch64", ""), ("x64", "aarch64", "/usr/bin/qemu-x86_64-static")):
            command = calls.commands("jpeg", self.known(arch, machine))[0]
            self.assertIn(f"-DCMAKE_CROSSCOMPILING_EMULATOR={emulator}", command)

    def test_opus_sets_build_triplet_only_for_cross_compiling(self):
        for arch, machine in (("x64", "x86_64"), ("arm64", "x86_64"), ("arm64", "aarch64"), ("x64", "aarch64")):
            with self.subTest(arch=arch, machine=machine), patch.object(calls.platform, "machine", return_value=machine):
                configure = calls.commands("opus", self.known(arch, machine))[0]
                target = calls.MACHINES[arch]
                self.assertIn(f"--host={target}-linux-gnu", configure)
                build = [arg for arg in configure if arg.startswith("--build=")]
                self.assertEqual(build, [] if target == machine else [f"--build={machine}-linux-gnu"])

    def test_flags_of_the_caller_stay_out(self):
        with patch.dict(os.environ, {"PATH": "/bin", "CFLAGS": "-g", "MAKEFLAGS": "-n", "SOURCE_DATE_EPOCH": "0"}, clear=True):
            environment = calls.clean_environment(self.folder, self.known("arm64"))
        self.assertEqual(environment["PATH"], "/bin")
        self.assertFalse({"CFLAGS", "MAKEFLAGS"} & set(environment))
        self.assertGreater(int(environment["SOURCE_DATE_EPOCH"]), 0)
        self.assertEqual(environment["PKG_CONFIG_LIBDIR"], "/usr/lib/aarch64-linux-gnu/pkgconfig:/usr/share/pkgconfig")

    def test_names_the_missing_packages(self):
        missing = {"nasm", "ld.lld-18", "qemu-aarch64-static", "qemu-x86_64-static"}
        with patch.object(calls.platform, "machine", return_value="x86_64"), patch.object(calls.shutil, "which", side_effect=lambda name: None if name in missing else name):
            for arch, packages in (("x64", "install lld-18 nasm$"), ("arm64", "install lld-18 qemu-user-static$")):
                with self.assertRaisesRegex(SystemExit, packages):
                    calls.check(arch)
        with patch.object(calls.platform, "machine", return_value="x86_64"), patch.object(calls.shutil, "which", side_effect=lambda name: None if name in {"cmake", "gperf", "make"} else name):
            with self.assertRaisesRegex(SystemExit, "install make$"):
                calls.check("x64", calls.FFMPEG)

    def test_ffmpeg_requires_nasm_only_for_x64(self):
        missing = {"nasm", "ld.lld-18"}
        with patch.object(calls.shutil, "which", side_effect=lambda name: None if name in missing else name):
            with self.assertRaisesRegex(SystemExit, "install lld-18$"):
                calls.check("arm64", calls.FFMPEG)
            with self.assertRaisesRegex(SystemExit, "install lld-18 nasm$"):
                calls.check("x64", calls.FFMPEG)

    def test_ffmpeg_cross_preflight_does_not_require_qemu(self):
        opus = self.folder / "opus"
        opus.mkdir()
        with patch.object(calls.platform, "machine", return_value="x86_64"), patch.object(calls.shutil, "which", side_effect=lambda name: None if name == "qemu-aarch64-static" else name), patch.dict(calls.DOWNLOADS, {"opus": opus}):
            calls.check("arm64", calls.FFMPEG)
            with self.assertRaisesRegex(SystemExit, "missing programs: qemu-aarch64-static; install qemu-user-static$"):
                calls.check("arm64")

    def test_refuses_missing_submodules_and_other_commits(self):
        with patch.dict(calls.DOWNLOADS, {"opus": self.folder / "opus"}), patch.dict(calls.TREES, {"tde2e": self.folder / "td"}), patch.object(calls.shutil, "which", return_value="tool"), patch.object(calls, "run") as run:
            run.return_value.stdout = " cb21 submodules/tg_owt (cb21)\n 15d8 submodules/tgcalls (15d8)\n"
            with self.assertRaisesRegex(SystemExit, "check out submodules/telegram-ios"):
                calls.check("x64")
            (self.folder / "opus").mkdir()
            (self.folder / "td").mkdir()
            with self.assertRaisesRegex(SystemExit, "git -C submodules/telegram-ios submodule update --init -- third-party/td/td$"):
                calls.check("x64")
            (self.folder / "td/CMakeLists.txt").touch()
            calls.check("x64")
            (self.folder / "td/CMakeLists.txt").unlink()
            calls.check("x64", calls.FFMPEG)
            for state in "+-":
                run.return_value.stdout = f" cb21 submodules/tg_owt (cb21)\n{state}15d8 submodules/tgcalls\n"
                with self.assertRaisesRegex(SystemExit, "git submodule update --init -- submodules/tg_owt submodules/tgcalls"):
                    calls.check("x64")

    def test_pipewire_is_called_through_pointers(self):
        text = calls.stubs("pipewire_stubs.cc", SIGNATURES)
        self.assertNotIn("@", text)
        self.assertEqual(text.count("load(library, "), 5)
        self.assertEqual(text.count(" &&\n"), 4)
        self.assertIn("pw_loop * (*pw_loop_new_pointer)(const spa_dict *props);\n", text)
        self.assertIn("void pw_init(int *argc, char **argv[]) {\n    return pw_init_pointer(argc, argv);\n}\n", text)
        self.assertIn("const char* pw_get_library_version() {\n    return pw_get_library_version_pointer();\n}\n", text)
        self.assertIn("    return pw_stream_connect_pointer(stream, direction, params);\n", text)
        self.assertIn('load(library, "pw_stream_connect", pw_stream_connect_pointer);', text)

    def test_x11_is_loaded_when_a_display_is_opened(self):
        text = calls.stubs("x11_stubs.cc", "// libX11.so.6\nint XFlush(Display *display);\n// libXfixes.so.3\nvoid XFixesDestroyRegion(Display *display, XserverRegion region);\n")
        self.assertNotIn("@", text)
        for library, soname in (("libX11", "libX11.so.6"), ("libXfixes", "libXfixes.so.3")):
            self.assertIn(f'void *{library} = dlopen("{soname}", RTLD_LAZY | RTLD_GLOBAL);\n', text)
        self.assertIn('load(libX11, "XFlush", XFlush_pointer) &&\n        load(libXfixes, "XFixesDestroyRegion", XFixesDestroyRegion_pointer);\n', text)
        self.assertIn("void XFixesDestroyRegion(Display *display, XserverRegion region) {\n    return XFixesDestroyRegion_pointer(display, region);\n}\n", text)
        self.assertIn("return started ? openDisplay(name) : nullptr;", text)

    def test_every_x11_signature_becomes_a_stand_in(self):
        signatures = (calls.HERE / "x11.sigs").read_text()
        functions = [line for line in signatures.splitlines() if not line.startswith("//")]
        self.assertEqual(calls.stubs("x11_stubs.cc", signatures).count("    return X"), len(functions))

    @unittest.skipIf(sys.platform == "win32", "links need a privilege on Windows")
    def test_a_finished_build_can_be_moved(self):
        for target in calls.HEADERS.values():
            (self.folder / "one/build" / target).mkdir(parents=True, exist_ok=True)
        calls.publish_headers(self.folder / "one")
        (self.folder / "one").rename(self.folder / "two")
        for name in calls.HEADERS:
            self.assertTrue((self.folder / "two/include" / name).is_dir(), name)

    def test_ffmpeg_headers_outlive_the_build_directory(self):
        output = self.folder / "ffmpeg"
        for header in ("libavformat/avformat.h", "libavutil/pixdesc.h", "libavutil/pixfmt.h"):
            source = output / "build/ffmpeg" / header
            source.parent.mkdir(parents=True, exist_ok=True)
            source.write_text(header)
        (output / "build/ffmpeg/libavformat/avformat.o").touch()
        calls.publish_headers(output, standalone=True)
        (output / "build").rename(self.folder / "removed-build")
        self.assertTrue(calls.ffmpeg_headers_present(output))
        self.assertFalse((output / "include/libavformat/avformat.o").exists())
        self.assertEqual((output / "include/libavformat/avformat.h").read_text(), "libavformat/avformat.h")
        for header in ("pixdesc.h", "pixfmt.h"):
            path = output / "include/libavutil" / header
            content = path.read_text()
            path.unlink()
            self.assertFalse(calls.ffmpeg_headers_present(output), header)
            path.write_text(content)

    def test_a_failed_library_names_its_log(self):
        (self.folder / "source").mkdir()
        (self.folder / "build").mkdir()
        with patch.dict(calls.TREES, {"vpx": self.folder / "source"}), patch.object(calls, "run", side_effect=subprocess.CalledProcessError(1, "make")):
            with self.assertRaisesRegex(SystemExit, "vpx failed, see .*vpx.log$"):
                calls.build("vpx", self.folder, self.known("x64"), {})


if __name__ == "__main__":
    unittest.main()
