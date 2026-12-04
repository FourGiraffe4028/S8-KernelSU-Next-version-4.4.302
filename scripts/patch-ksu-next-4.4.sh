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

# 4. Ensure manager is crowned during on_post_fs_data even before ksud is installed
boot_event = ksu_dir / "runtime/boot_event.c"
if boot_event.exists():
    ensure_include(boot_event, "manager/manager_identity.h")
    text = boot_event.read_text(encoding="utf-8")
    updated = text
    updated = updated.replace(
        '\tif (done) {\n\t\tpr_info("on_post_fs_data already done\\n");\n\t\treturn;\n\t}',
        '\tif (done) {\n\t\tpr_info("on_post_fs_data already done\\n");\n\t\tif (!ksu_is_manager_appid_valid())\n\t\t\ttrack_throne(false);\n\t\treturn;\n\t}',
        1,
    )
    if "\tksu_observer_init();\n\ttrack_throne(false);" not in updated:
        updated = updated.replace(
            "\tksu_observer_init();\n",
            "\tksu_observer_init();\n\ttrack_throne(false);\n",
            1,
        )
    updated = updated.replace(
        "track_throne(true);",
        "track_throne(ksu_is_manager_appid_valid());",
    )
    if updated != text:
        boot_event.write_text(updated, encoding="utf-8", newline="\n")
        print(f"[+] Patched throne tracking on boot in {boot_event}")

# 5. Fix Linux 4.4 AVC seqno mismatch in reset_avc_cache() and allow init -> ksud symlink
rules_c = ksu_dir / "selinux/rules.c"
if rules_c.exists():
    text = rules_c.read_text(encoding="utf-8")
    updated = text
    updated = updated.replace(
        "\tstatic u32 ksu_avc_seqno = 1;\n\tu32 seqno = ++ksu_avc_seqno;\n",
        "\tu32 seqno = 0;\n",
    )
    if 'ksu_allow(db, "init", "adb_data_file", "lnk_file", ALL);' not in updated:
        updated = updated.replace(
            '    ksu_allow(db, "init", "adb_data_file", "dir", ALL); // #1289\n',
            '    ksu_allow(db, "init", "adb_data_file", "dir", ALL); // #1289\n'
            '    ksu_allow(db, "init", "adb_data_file", "lnk_file", ALL);\n'
            '    ksu_allow(db, "init", "ksu_file", "file", ALL);\n',
            1,
        )
    if updated != text:
        rules_c.write_text(updated, encoding="utf-8", newline="\n")
        print(f"[+] Patched AVC seqno and init ksud rules in {rules_c}")
PY

echo "[+] Done applying 4.4 compatibility patches."
