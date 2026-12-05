"""Checks a built IPA: every binary that holds one of Lumigram's slot types also holds the Objective-C class whose
+load fills it, so no process runs a hook with nothing registered behind it.

Usage: check-registration.py IPA"""
import sys
import tempfile
import zipfile
from pathlib import Path

PAIRS = [
    (b"LumigramImplementation", b"LumigramCoreRegistration"),
    (b"LumigramUIImplementation", b"LumigramUIRegistration"),
]
MACH_O = {b"\xcf\xfa\xed\xfe", b"\xca\xfe\xba\xbe"}

with tempfile.TemporaryDirectory() as directory:
    with zipfile.ZipFile(sys.argv[1]) as ipa:
        ipa.extractall(directory)
    failures = []
    holders = {slot: [] for slot, _ in PAIRS}
    for path in sorted(Path(directory, "Payload").rglob("*")):
        if not path.is_file() or path.is_symlink():
            continue
        with path.open("rb") as file:
            if file.read(4) not in MACH_O:
                continue
        data = path.read_bytes()
        name = str(path.relative_to(Path(directory, "Payload")))
        for slot, registration in PAIRS:
            if slot in data:
                holders[slot].append(name)
                registered = registration in data
                print(f"{name}: {slot.decode()} {'registered' if registered else 'NOT REGISTERED'}")
                if not registered:
                    failures.append(name)
    for slot, names in holders.items():
        if not names:
            failures.append(f"no binary holds {slot.decode()}")
    if failures:
        sys.exit("Lumigram registration missing: " + ", ".join(failures))
