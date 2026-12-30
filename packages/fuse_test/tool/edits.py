#!/usr/bin/env python3
"""Edits a copy of the fixture as a person would, runs `fuse-test test` after each edit,
and checks that errors show up when they exist and are gone once fixed. 25 generated
suites make the project large enough for an image of its own, which most edits keep. Then runs
only some of the tests.

    edits.py [FUSE_TEST]    (`flutter` in PATH)
"""

import os
import platform
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

package = Path(__file__).resolve().parent.parent
if len(sys.argv) > 1:
    runner = Path(sys.argv[1]).resolve()
else:
    system = {"Darwin": "macos", "Linux": "linux", "Windows": "windows"}[platform.system()]
    cpu = "arm64" if platform.machine().lower() in ("arm64", "aarch64") else "x64"
    runner = package / f"native/{system}_{cpu}" / ("fuse-test.exe" if os.name == "nt" else "fuse-test")
work = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
project = Path(work.name).resolve() / "fixture"
shutil.copytree(package / "tool/fixture", project)
lib, extra = project / "lib/main.dart", project / "lib/extra.dart"
test, new = project / "test/plain_test.dart", project / "test/new_test.dart"
LIB, TEST = lib.read_text(), test.read_text()
USES = "import 'extra.dart' as e;\n" + LIB + "\nint k() => e.w;\n"


UNIT = "int value() => %d;\n"
units = [project / f"lib/unit{i}.dart" for i in range(5)]
for i, unit in enumerate(units):
    unit.write_text(UNIT % i)
(project / "test/many").mkdir(exist_ok=True)
for i in range(25):
    (project / f"test/many/m{i}_test.dart").write_text(
        "import 'package:flutter_test/flutter_test.dart';\n"
        f"import '../../lib/unit{i % 5}.dart';\n"
        f"void main() => test('unit', () => expect(value(), {i % 5}));\n"
    )
first = project / "test/a_test.dart"  # Moves every other suite in the program.


def both(*writes):
    for path, text in writes:
        path.write_text(text)


# What is edited, how, and whether that leaves an error to report, or how many failures.
STEPS = [
    ("lib broken", lambda: lib.write_text(LIB + '\nint x = "a";\n'), True),
    ("nothing", lambda: None, True),
    ("fixed", lambda: lib.write_text(LIB), False),
    ("broken", lambda: lib.write_text(LIB + "\nint x() => 1; int x() => 2;\n"), True),
    ("broken otherwise", lambda: lib.write_text(LIB + '\nint y = "a";\n'), True),
    ("fixed", lambda: lib.write_text(LIB + "\n"), False),
    ("both broken", lambda: both((lib, LIB + '\nint x = "a";\n'), (test, TEST + '\nint z = "a";\n')), True),
    ("test fixed", lambda: test.write_text(TEST), True),
    ("lib fixed", lambda: lib.write_text(LIB), False),
    ("test broken", lambda: test.write_text(TEST + '\nint z = "a";\n'), True),
    ("lib edited", lambda: lib.write_text(LIB + "\nint q = 1;\n"), True),
    ("test fixed", lambda: test.write_text(TEST), False),
    ("new broken test", lambda: new.write_text(TEST + '\nint z = "a";\n'), True),
    ("new test deleted", lambda: new.unlink(), False),
    ("new lib", lambda: both((extra, "int w = 1;\n"), (lib, USES)), False),
    ("lib deleted", lambda: extra.unlink(), True),
    ("lib back", lambda: extra.write_text("int w = 2;\n"), False),
    ("lib unused and deleted", lambda: (lib.write_text(LIB), extra.unlink()), False),
    ("lib back and broken", lambda: both((extra, 'int w = "a";\n'), (lib, USES)), True),
    ("lib fixed", lambda: extra.write_text("int w = 3;\n"), False),
    ("test renamed", lambda: test.rename(new), False),
    ("test renamed back", lambda: new.rename(test), False),
    ("unit wrong", lambda: units[3].write_text(UNIT % 7), 5),
    ("new first test", lambda: first.write_text(TEST), 5),
    ("another unit wrong", lambda: units[1].write_text(UNIT % 7), 10),
    ("one right", lambda: units[3].write_text(UNIT % 3), 5),
    ("all right", lambda: units[1].write_text(UNIT % 1), 0),
    ("first test deleted", lambda: first.unlink(), False),
]


def run(*args):
    done = subprocess.run([runner, "test", *args], cwd=project, capture_output=True, text=True)
    total = done.stdout.strip().splitlines()[-1]
    failed = re.search(r"(\d+) failed", total)
    # `flutter test` taking over would hide what is checked here.
    alone = "instead" not in done.stderr
    return re.sub(r" in .*", "", total), int(failed[1]) if failed else 0, "Error:" in done.stdout, alone


base = run()
print("base", *base)
wrong = base[2] or not base[3]
for name, edit, broken in STEPS:
    edit()
    total, failed, errors, alone = run()
    if type(broken) is bool:
        ok = errors == broken and (broken or total == base[0])
    else:
        ok = not errors and failed == base[1] + broken
    notes = (project / ".dart_tool/fuse_test/notes.log").read_text()
    stale = re.search(r"^STALE (\d+)", notes, re.M)
    wrong |= not (ok and alone)
    print("ok   " if ok and alone else "WRONG", name, "|", total, "| without the image:", stale and stale[1], flush=True)

# What is chosen, by the command and by fuse_test.yaml, and how many tests that leaves.
spec = project / "specs/deep/cart_spec.dart"
spec.parent.mkdir(parents=True)
spec.write_text(
    "import 'package:flutter_test/flutter_test.dart';\n"
    "void main() {\n"
    "  group('cart', () => test('adds (2)', () {}));\n"
    "  test('other', () {});\n"
    "}\n"
)
SPECS = "paths: specs\nfilename: '*_spec.dart'\n"
CHOICES = [
    ("file", "", ["test/many/m3_test.dart"], 1),
    ("folder", "", ["test/many"], 25),
    ("name", "", ["--name=^un.t$"], 25),
    ("folder and file name", SPECS, [], 2),
    ("both folders", "paths: [specs, test/many]\nfilename: ['*_spec.dart', 'm?_test.dart']\n", [], 12),
    ("regular expression", SPECS, [r"--name=^cart adds \(\d\)$"], 1),
    ("two names", SPECS, ["--name=cart", "--plain-name=other"], 0),
]
for name, config, args, count in CHOICES:
    (project / "fuse_test.yaml").write_text(config)
    total, _, _, alone = run(*args)
    ok = alone and total.endswith(f" {count} passed")
    wrong |= not ok
    print("ok   " if ok else "WRONG", name, "|", total, flush=True)
sys.exit(wrong)
