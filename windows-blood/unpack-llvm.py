"""Unpacks the part of an LLVM release for Windows that Blood builds with.

    python -I unpack-llvm.py <clang+llvm-….tar.zst> <folder>

The archive's compression window is larger than Windows' own tar accepts, and
all of it is several gigabytes. Needs Python 3.14 for its zstd module.
"""
import re
import sys
import tarfile
from compression import zstd

WANTED = re.compile(
    r"[^/]+/(bin/(clang|clang-cl|lld-link|llvm-lib|llvm-ar|llvm-rc|llvm-mt|llvm-profdata)\.exe"
    r"|bin/[^/]+\.dll|lib/clang/.*|LICENSE.*)"
)

archive, folder = sys.argv[1:3]
count = 0
options = {zstd.DecompressionParameter.window_log_max: 31}
with zstd.open(archive, "rb", options=options) as data, tarfile.open(fileobj=data, mode="r|") as tar:
    for member in tar:
        if WANTED.fullmatch(member.name):
            member.name = member.name.split("/", 1)[1]
            tar.extract(member, folder, filter="data")
            count += 1
if count == 0:
    sys.exit("Found nothing to unpack: is this an LLVM release for Windows?")
print(f"Unpacked {count} files")
