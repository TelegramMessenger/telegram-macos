from pathlib import Path
import runpy

runpy.run_path(str(Path(__file__).with_name('test_phase1_scope.py')), run_name='__main__')
