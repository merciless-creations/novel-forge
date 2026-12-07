#!/usr/bin/env bash
# Archive fixtures for intake tests.
#
# Built with Python's zipfile rather than the zip(1) CLI: zip refuses to store
# absolute paths, traversal paths, and some symlink shapes, which are exactly
# the inputs these tests need. python3 is present on every supported platform
# and on both CI runners; its absence fails the suite rather than skipping it.

nf_require_python3() {
  command -v python3 > /dev/null 2>&1 && return 0
  printf 'tests require python3 to build archive fixtures\n' >&2
  return 1
}

nf_fixture() {
  local kind="$1"
  local out="$2"

  nf_require_python3 || return 1
  mkdir -p "$(dirname "$out")"
  NF_FIXTURE_KIND="$kind" NF_FIXTURE_OUT="$out" python3 - <<'PY'
import os
import stat
import zipfile

kind = os.environ["NF_FIXTURE_KIND"]
out = os.environ["NF_FIXTURE_OUT"]


def symlink_info(name):
    info = zipfile.ZipInfo(name)
    info.create_system = 3
    info.external_attr = (stat.S_IFLNK | 0o777) << 16
    return info


if kind == "benign":
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("chapter one.docx", "first chapter\n")
        z.writestr("sub dir/chapter two.docx", "second chapter\n")
        z.writestr("notes/\u00e9mile \u2014 r\u00e9sum\u00e9.md", "unicode notes\n")
elif kind == "traversal":
    with zipfile.ZipFile(out, "w") as z:
        z.writestr("chapter one.docx", "ok\n")
        z.writestr("../../my notes/evil.docx", "escaped\n")
elif kind == "absolute":
    with zipfile.ZipFile(out, "w") as z:
        z.writestr("/etc/novel.docx", "escaped\n")
elif kind == "backslash":
    with zipfile.ZipFile(out, "w") as z:
        z.writestr("..\\..\\windows\\evil.docx", "escaped\n")
elif kind == "symlink":
    with zipfile.ZipFile(out, "w") as z:
        z.writestr("chapter one.docx", "ok\n")
        z.writestr(symlink_info("link-to-secrets"), "/etc/passwd")
elif kind == "symlink-buried":
    # The symlink comes first and a long tail follows, so a reader that stops
    # at the first match leaves unzip writing into a closed pipe. Shrinking
    # the tail makes the archive small enough to be read whole and the test
    # passes whether or not the guard works.
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr(symlink_info("evil-link"), "../../../../etc/passwd")
        for i in range(2500):
            z.writestr("chapters/chapter-%05d.md" % i, "paragraph\n" * 5)
elif kind == "bomb":
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("big.txt", "A" * 2_000_000)
elif kind == "slow":
    # Enough entries that extraction is still running when the test kills it.
    # unzip writes the first entry almost immediately, so the test's wait for
    # partial output wins the race long before the archive finishes.
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        for i in range(4000):
            z.writestr("chapters/chapter-%04d.md" % i, "paragraph\n" * 20)
elif kind == "empty":
    with zipfile.ZipFile(out, "w"):
        pass
elif kind == "corrupt":
    with open(out, "wb") as f:
        f.write(b"this is not a zip file at all\n")
else:
    raise SystemExit("unknown fixture kind: %s" % kind)
PY
}

nf_drop_fixture() {
  local kind="$1"
  local filename="$2"

  mkdir -p "$NF_DROPZONE"
  nf_fixture "$kind" "${NF_DROPZONE}/${filename}"
}

nf_drop_file() {
  local filename="$1"
  local content="${2:-placeholder content}"

  mkdir -p "$NF_DROPZONE"
  printf '%s\n' "$content" > "${NF_DROPZONE}/${filename}"
}

# Returns 3, rather than failing, when the filesystem refuses the byte sequence
# outright. APFS enforces UTF-8 filenames and rejects these names with EILSEQ,
# so a caller has to tell that platform limit apart from a broken fixture.
nf_drop_file_with_hex_name() {
  local filename_hex="$1"
  local content="${2:-placeholder content}"

  mkdir -p "$NF_DROPZONE"
  NF_FIXTURE_NAME_HEX="$filename_hex" NF_FIXTURE_CONTENT="$content" \
    NF_FIXTURE_DROPZONE="$NF_DROPZONE" python3 -c '
import errno, os, sys

path = os.path.join(
    os.fsencode(os.environ["NF_FIXTURE_DROPZONE"]),
    bytes.fromhex(os.environ["NF_FIXTURE_NAME_HEX"]),
)
try:
    with open(path, "wb") as handle:
        handle.write(os.environ["NF_FIXTURE_CONTENT"].encode("utf-8") + b"\n")
except OSError as error:
    if error.errno == errno.EILSEQ:
        sys.exit(3)
    raise
'
}
