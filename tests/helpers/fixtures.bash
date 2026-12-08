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

# A deterministic stand-in for the manuscript-processor skill's Step 3: builds
# a staged chapter source from the fenced rendering at
# untrusted/<entry>.untrusted.txt using the same awk extraction the skill
# documents. Deliberately never reads content/<entry> — a future edit that
# reaches into content/ here would reintroduce the fence bypass this fixture
# exists to catch.
nf_fixture_stage_entry_from_untrusted() {
  local job_dir="$1"
  local entry="$2"
  local output="$3"

  mkdir -p "$(dirname "$output")"
  awk '
    NR <= 5 { next }
    /^<<<END-NOVEL-FORGE-UNTRUSTED-DOCUMENT / { exit }
    { buf[++n] = $0 }
    END {
      if (n > 0 && buf[n] == "") n--
      for (i = 1; i <= n; i++) print buf[i]
    }
  ' "${job_dir}/untrusted/${entry}.untrusted.txt" > "$output"
}

# A deterministic stand-in for the model-driven manuscript processor. It
# exercises the on-disk closure protocol without depending on a model provider.
nf_fixture_process_ready_job() {
  local job_dir="$1"
  local staging_dir="$2"
  local process_log="$3"

  nf_require_python3 || return 1
  NF_FIXTURE_JOB_DIR="$job_dir" NF_FIXTURE_STAGING_DIR="$staging_dir" \
    NF_FIXTURE_PROCESS_LOG="$process_log" python3 - <<'PY'
import datetime
import json
import os
import pathlib
import sys

job_dir = pathlib.Path(os.environ["NF_FIXTURE_JOB_DIR"])
staging_dir = pathlib.Path(os.environ["NF_FIXTURE_STAGING_DIR"])
process_log = pathlib.Path(os.environ["NF_FIXTURE_PROCESS_LOG"])
record_path = job_dir / "processed.json"
job_id = job_dir.name

if not record_path.is_file():
    raise SystemExit(3)

manifest = json.loads((job_dir / "manifest.json").read_text(encoding="utf-8"))
if record_path.stat().st_size:
    try:
        record = json.loads(record_path.read_text(encoding="utf-8"))
    except json.JSONDecodeError:
        raise SystemExit(2)
    valid = (
        isinstance(record, dict)
        and record.get("schema") == 1
        and isinstance(record.get("job_id"), str)
        and record.get("job_id") == job_id == manifest.get("job_id")
        and isinstance(record.get("processed_at"), str)
        and isinstance(record.get("report_path"), str)
        and isinstance(record.get("staged_sources"), list)
        and all(isinstance(path, str) for path in record["staged_sources"])
        and (record.get("artefact_id") is None or isinstance(record.get("artefact_id"), str))
    )
    raise SystemExit(0 if valid else 2)

staged_source = staging_dir / job_id / "chapter.md"
staged_source.parent.mkdir(parents=True, exist_ok=True)
staged_source.write_text("staged chapter\n", encoding="utf-8")
with process_log.open("a", encoding="utf-8") as handle:
    handle.write(job_id + "\n")

record = {
    "schema": 1,
    "job_id": job_id,
    "processed_at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "report_path": str(staging_dir / job_id / "report.md"),
    "staged_sources": [str(staged_source)],
    "artefact_id": None,
}
with record_path.open("r+", encoding="utf-8") as handle:
    json.dump(record, handle, indent=2)
    handle.write("\n")
    handle.truncate()
PY
}
