#!/usr/bin/env bash
set -euo pipefail

KSU_DIR="KernelSU-Next/kernel"

if [ ! -d "$KSU_DIR" ]; then
  echo "[ERROR] $KSU_DIR not found. Run setup.sh first." >&2
  exit 1
fi

echo "[+] Applying Linux 4.4 compatibility patches to $KSU_DIR..."

python3 - "$KSU_DIR" <<'PY'
import pathlib
import sys

ksu_dir = pathlib.Path(sys.argv[1])

def ensure_include(path: pathlib.Path, header: str) -> None:
    text = path.read_text(encoding="utf-8")
    inc = f'#include "{header}"'
    if inc in text:
        return
    lines = text.splitlines(keepends=True)
    insert_at = 0
    for idx, line in enumerate(lines):
        if line.startswith("#include "):
            insert_at = idx + 1
    lines.insert(insert_at, inc + "\n")
    path.write_text("".join(lines), encoding="utf-8", newline="\n")

# 1. Convert 4.14+ 4-arg kernel_read(fp, buf, count, &pos) calls to ksu_kernel_read_compat(...)
read_targets = [
    (ksu_dir / "manager/apk_sign.c", False),
    (ksu_dir / "manager/throne_tracker.c", True),
    (ksu_dir / "policy/allowlist.c", False),
    (ksu_dir / "runtime/ksud_integration.c", False),
]

for file_path, needs_inc in read_targets:
    if not file_path.exists():
        continue
    if needs_inc:
        ensure_include(file_path, "compat/kernel_compat.h")
    text = file_path.read_text(encoding="utf-8")
    updated = text.replace("kernel_read(", "ksu_kernel_read_compat(")
    if updated != text:
        file_path.write_text(updated, encoding="utf-8", newline="\n")
        print(f"[+] Patched kernel_read -> ksu_kernel_read_compat in {file_path}")

# 2. Convert 4.14+ 4-arg kernel_write(fp, buf, count, &pos) calls to ksu_kernel_write_compat(...)
write_targets = [
    (ksu_dir / "preinit/preinit.c", True),
]

for file_path, needs_inc in write_targets:
    if not file_path.exists():
        continue
    if needs_inc:
        ensure_include(file_path, "compat/kernel_compat.h")
    text = file_path.read_text(encoding="utf-8")
    updated = text.replace("kernel_write(", "ksu_kernel_write_compat(")
    if updated != text:
        file_path.write_text(updated, encoding="utf-8", newline="\n")
        print(f"[+] Patched kernel_write -> ksu_kernel_write_compat in {file_path}")

# 3. Align UAPI version to 5 to match official KernelSU-Next v3.4.2 release Manager APK
uapi_header = ksu_dir.parent / "uapi/supercall.h"
if uapi_header.exists():
    text = uapi_header.read_text(encoding="utf-8")
    updated = text.replace("#define KERNEL_SU_UAPI_VERSION 6", "#define KERNEL_SU_UAPI_VERSION 5")
    if updated != text:
        uapi_header.write_text(updated, encoding="utf-8", newline="\n")
        print(f"[+] Aligned KERNEL_SU_UAPI_VERSION to 5 in {uapi_header}")
PY

echo "[+] Done applying 4.4 compatibility patches."
