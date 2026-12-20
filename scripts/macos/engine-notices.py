"""Create redistributable notices from package metadata and CPython's pinned build."""
import hashlib
from importlib import metadata
import os
from pathlib import Path
import platform
import ssl
import subprocess
import sys
import tarfile

# python-build-standalone 20261215. The install-only distribution omits the
# native libraries' full license texts. Read just the notices from its sources.
REVISION = "e71e6429170678ded6b7c5033cb9a71254df6260"
DIGEST = "aac4c770bdc0cb225ef78ad2766f6b56e0a727288c90be93c483dd646bce6fd3"
ARCHIVE = "https://codeload.github.com/astral-sh/python-build-standalone/tar.gz/" + REVISION
COMPONENTS = ("bzip2", "expat", "libedit", "libffi", "liblzma", "libuuid", "mpdecimal",
              "ncurses", "openssl-3", "sqlite", "zlib", "zlib-ng", "zstd")


def notices(build):
    yield "MessageBridge · Python engine, dependencies and build tools"
    yield ("This file includes the licenses supplied with the runtime and its build tools. "
           "Some components are used only during packaging.\n"
           "Unmodified certificate bundle source: "
           f"https://pypi.org/project/certifi/{metadata.version('certifi')}/#files")
    yield f"CPython {platform.python_version()}\n{ssl.OPENSSL_VERSION}"
    yield (Path(sys.base_prefix) / "lib/python3.13/LICENSE.txt").read_text()
    tar = build / "python-licenses.tar.gz"
    if not tar.exists():
        partial = tar.with_suffix(".part")
        subprocess.run(["/usr/bin/curl", "-fsSL", "--retry", "2", "--max-time", "90",
                        ARCHIVE, "-o", str(partial)], check=True)
        if hashlib.sha256(partial.read_bytes()).hexdigest() != DIGEST:
            raise SystemExit("Unexpected download. Verify the pinned Python license archive.")
        partial.replace(tar)
    if hashlib.sha256(tar.read_bytes()).hexdigest() != DIGEST:
        raise SystemExit("Unexpected Python license archive digest. Verify the pinned upstream source.")
    yield "Python Build Standalone\nhttps://github.com/astral-sh/python-build-standalone/tree/" + REVISION
    with tarfile.open(tar) as src:
        for name in ["LICENSE", *(f"LICENSE.{component}.txt" for component in COMPONENTS)]:
            yield name + "\n" + src.extractfile(f"python-build-standalone-{REVISION}/{name}").read().decode()
    for dist in sorted(metadata.distributions(), key=lambda d: d.name.lower()):
        yield (f"{dist.name} {dist.version}\n"
               f"https://pypi.org/project/{dist.name}/{dist.version}/#files")
        files = sorted(f for f in dist.files or [] if f.parts[0].endswith(".dist-info") and
                       f.name.upper().startswith(("LICENSE", "LICENCE", "COPYING", "NOTICE")))
        if not files:
            raise SystemExit(f"No packaged notices for {dist.name}")
        for file in files:
            yield file.as_posix() + "\n" + dist.locate_file(file).read_text(encoding="utf-8")


if __name__ == "__main__":
    contents = "\n\n".join(section.strip() for section in notices(Path(sys.argv[1])))
    target = Path(sys.argv[2])
    staged = target.with_suffix(f".{os.getpid()}.tmp")
    staged.write_text(contents + "\n", encoding="utf-8")
    staged.replace(target)
