from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
with tempfile.TemporaryDirectory(prefix='svg-allocation-') as directory:
    executable = Path(directory) / 'allocation-tests'
    subprocess.run(['clang', '-std=c11', '-fsanitize=address,undefined', '-fno-omit-frame-pointer', '-g',
                    '-I', str(root / 'packages/Svg/Sources'), str(Path(__file__).with_name('AllocationTests.c')),
                    '-o', str(executable)], check=True)
    raise SystemExit(subprocess.run([str(executable)]).returncode)
