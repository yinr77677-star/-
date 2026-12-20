"""Cross-platform offline tests. Run with the engine's interpreter and -I -B."""
from pathlib import Path
import sys
import unittest

engine = Path(__file__).resolve().parents[1] / "engine"
sys.path.insert(0, str(engine))
tests = unittest.defaultTestLoader.discover(str(engine / "tests"), pattern="test_*.py")
if not tests.countTestCases():
    raise SystemExit("No engine tests discovered")
result = unittest.TextTestRunner(verbosity=2).run(tests)
sys.exit(0 if result.wasSuccessful() and not result.skipped else 1)
