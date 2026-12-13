#!/usr/bin/env bash

ABK_STORAGE_ROLLBACK_RESOLVED_TARGET_TAG=""
ABK_STORAGE_ROLLBACK_RESOLVED_KERNEL_BRANCH=""

abk_storage_rollback_common_dir() {
  local common_dir root_dir

  root_dir="$KERNEL_ROOT"
  common_dir="$root_dir/common"

  if [ -d "$common_dir" ]; then
    printf '%s\n' "$common_dir"
    return 0
  fi

  printf '%s\n' "$root_dir"
}

abk_storage_rollback_kernel_version_key() {
  local version patchlevel

  version="$(abk_kernel_make_value VERSION)"
  patchlevel="$(abk_kernel_make_value PATCHLEVEL)"
  printf '%s.%s\n' "$version" "$patchlevel"
}

abk_storage_rollback_kernel_branch() {
  local key

  if [ -n "$ABK_STORAGE_ROLLBACK_RESOLVED_KERNEL_BRANCH" ]; then
    printf '%s\n' "$ABK_STORAGE_ROLLBACK_RESOLVED_KERNEL_BRANCH"
    return 0
  fi

  key="$(abk_storage_rollback_kernel_version_key)"
  case "$key" in
    5.15)
      ABK_STORAGE_ROLLBACK_RESOLVED_KERNEL_BRANCH='android13-5.15'
      ;;
    6.1)
      ABK_STORAGE_ROLLBACK_RESOLVED_KERNEL_BRANCH='android14-6.1'
      ;;
    *)
      return 1
      ;;
  esac

  printf '%s\n' "$ABK_STORAGE_ROLLBACK_RESOLVED_KERNEL_BRANCH"
}

abk_storage_rollback_resolve_target_tag() {
  local line sublevel month
  line="$(abk_storage_rollback_kernel_branch)" || abk_die "unsupported kernel branch"
  sublevel="$(abk_kernel_sublevel)"
  month="${ABK_BUILD_OS_PATCH_LEVEL:-${ABK_INPUT_OS_PATCH_LEVEL:-}}"
  if [ -n "${ABK_BUILD_SUB_LEVEL:-}" ] && [ "$ABK_BUILD_SUB_LEVEL" != "$sublevel" ]; then
    abk_die "kernel SUBLEVEL mismatch: $ABK_BUILD_SUB_LEVEL vs $sublevel"
  fi
  python3 - "$MODULE_DIR/patchpack.json" "$line" "$sublevel" "$month" <<'PYTHON'
import json
import sys
path, line, sublevel, month = sys.argv[1:]
with open(path, encoding="utf-8") as f:
    targets = json.load(f)["targets"].get(line, {})
matches = [tag for tag, levels in targets.items()
           if int(sublevel) in levels and (not month or tag.startswith(f"{line}-{month}_"))]
if len(matches) != 1:
    sys.exit(f"Unsupported or ambiguous target: {line}.{sublevel}, month={month or 'missing'}")
print(matches[0])
PYTHON
}

abk_storage_rollback_probe_patch_file() {
  local patch_file="$1"
  local target_dir="$2"

  (
    cd "$target_dir" || exit
    if git apply --reverse --check --allow-empty "$patch_file" >/dev/null 2>&1; then
      printf '%s\n' "reverse|$patch_file"
      exit 0
    fi

    if git apply --check --allow-empty "$patch_file" >/dev/null 2>&1; then
      printf '%s\n' "already|$patch_file"
      exit 0
    fi
  )
}

abk_storage_rollback_select_patch() {
  local patch_subdir="$1"
  local target_dir="$2"
  local patch_file
  patch_file="$MODULE_DIR/patches/$patch_subdir/$ABK_STORAGE_ROLLBACK_RESOLVED_TARGET_TAG.patch"
  abk_require_file "$patch_file"
  abk_storage_rollback_probe_patch_file "$patch_file" "$target_dir"
}

abk_storage_rollback_apply_selected_patch() {
  local patch_subdir="$1"
  local target_dir="$2"
  local result mode patch_file

  result="$(abk_storage_rollback_select_patch "$patch_subdir" "$target_dir")" || return 1
  mode="${result%%|*}"
  patch_file="${result#*|}"

  case "$mode" in
    reverse)
      (
        cd "$target_dir" || exit
        git apply --reverse --allow-empty "$patch_file"
      )
      abk_log "applied rollback patch: $patch_file"
      ;;
    already)
      abk_log "rollback patch already applied: $patch_file"
      ;;
    *)
      return 1
      ;;
  esac
}

abk_storage_rollback_patch() {
  local patch_subdir="$1"
  local common_dir

  common_dir="$(abk_storage_rollback_common_dir)"
  abk_require_dir "$common_dir"

  abk_storage_rollback_apply_selected_patch "$patch_subdir" "$common_dir" ||
    abk_die "rollback patch does not match current kernel tree: $(abk_storage_rollback_resolve_target_tag)"
}

abk_storage_rollback_fix_is_dot_dotdot_conflict() {
  local common_dir f2fs_header fs_header

  common_dir="$(abk_storage_rollback_common_dir)"
  f2fs_header="$common_dir/fs/f2fs/f2fs.h"
  fs_header="$common_dir/include/linux/fs.h"

  abk_require_file "$f2fs_header"
  abk_require_file "$fs_header"

  python3 - "$f2fs_header" "$fs_header" <<'PY'
from pathlib import Path
import sys

f2fs_header = Path(sys.argv[1])
fs_header = Path(sys.argv[2])
text = f2fs_header.read_text()
fs_text = fs_header.read_text()

if "static inline bool is_dot_dotdot(const char *name, size_t len)" not in fs_text:
    raise SystemExit(0)

block = """static inline bool is_dot_dotdot(const u8 *name, size_t len)
{
\tif (len == 1 && name[0] == '.')
\t\treturn true;

\tif (len == 2 && name[0] == '.' && name[1] == '.')
\t\treturn true;

\treturn false;
}

"""

if block in text:
    f2fs_header.write_text(text.replace(block, "", 1))
PY
}

abk_storage_rollback_apply_common_fixups() {
  local common_dir f2fs_header trace_header super_c data_c node_c

  common_dir="$(abk_storage_rollback_common_dir)"
  f2fs_header="$common_dir/fs/f2fs/f2fs.h"
  trace_header="$common_dir/include/trace/events/f2fs.h"
  super_c="$common_dir/fs/f2fs/super.c"
  data_c="$common_dir/fs/f2fs/data.c"
  node_c="$common_dir/fs/f2fs/node.c"

  abk_require_file "$f2fs_header"
  abk_require_file "$trace_header"
  abk_require_file "$super_c"
  abk_require_file "$data_c"
  abk_require_file "$node_c"

  python3 - "$f2fs_header" "$trace_header" "$super_c" "$data_c" "$node_c" <<'PY'
from pathlib import Path
import re
import sys

f2fs_header = Path(sys.argv[1])
trace_header = Path(sys.argv[2])
super_c = Path(sys.argv[3])
data_c = Path(sys.argv[4])
node_c = Path(sys.argv[5])

f2fs_text = f2fs_header.read_text()
trace_text = trace_header.read_text()
super_text = super_c.read_text()
data_text = data_c.read_text()
node_text = node_c.read_text()

changed = False

if "CP_XATTR_DIR" not in f2fs_text and "CP_XATTR_DIR" in trace_text:
    lines = trace_text.splitlines()
    for index, line in enumerate(lines[:-1]):
        if "CP_RECOVER_DIR" not in line:
            continue
        if "CP_XATTR_DIR" not in lines[index + 1]:
            continue
        lines[index] = re.sub(r",\s*\\\s*$", "", line.rstrip()) + ")"
        del lines[index + 1]
        trace_header.write_text("\n".join(lines) + "\n")
        changed = True
        break

if "PAGE_SIZE(%lu) != %d\\n" in super_text:
    super_text = super_text.replace("PAGE_SIZE(%lu) != %d\\n", "PAGE_SIZE(%lu) != %lu\\n", 1)
    super_text = super_text.replace(
        "PAGE_SIZE, F2FS_BLKSIZE);",
        "PAGE_SIZE, (unsigned long)F2FS_BLKSIZE);",
        1,
    )
    super_c.write_text(super_text)
    changed = True

if "fallocate(%u * N)" in data_text:
    data_text = data_text.replace("fallocate(%u * N)", "fallocate(%lu * N)", 1)
    data_text = data_text.replace(
        "not_aligned, blks_per_sec * F2FS_BLKSIZE);",
        "not_aligned, (unsigned long)(blks_per_sec * F2FS_BLKSIZE));",
        1,
    )
    data_c.write_text(data_text)
    changed = True

if "end = min(end, NIDS_PER_BLOCK);" in node_text:
    node_text = node_text.replace(
        "end = min(end, NIDS_PER_BLOCK);",
        "end = min(end, (int)NIDS_PER_BLOCK);",
        1,
    )
    node_c.write_text(node_text)
    changed = True

print("updated" if changed else "unchanged")
PY
}

abk_storage_rollback_apply_child() {
  local child_id="$1"

  case "$child_id" in
    storage_ufs_rollback)
      local common_dir ufs_dir

      abk_log "apply child: $child_id"
      common_dir="$(abk_storage_rollback_common_dir)"
      case "$(abk_storage_rollback_kernel_branch)" in
        android13-5.15) ufs_dir="$common_dir/drivers/scsi/ufs" ;;
        android14-6.1) ufs_dir="$common_dir/drivers/ufs" ;;
        *) abk_die "unsupported kernel branch for UFS rollback" ;;
      esac
      abk_require_dir "$ufs_dir"
      abk_storage_rollback_patch "storage_ufs_rollback"
      ;;
    storage_block_rollback)
      abk_log "apply child: $child_id"
      abk_require_dir "$(abk_storage_rollback_common_dir)/block"
      abk_storage_rollback_patch "storage_block_rollback"
      ;;
    storage_dm_core_crypto_rollback)
      abk_log "apply child: $child_id"
      abk_require_dir "$(abk_storage_rollback_common_dir)/drivers/md"
      abk_storage_rollback_patch "storage_dm_core_crypto_rollback"
      ;;
    storage_f2fs_rollback)
      abk_log "apply child: $child_id"
      abk_require_dir "$(abk_storage_rollback_common_dir)/fs/f2fs"
      abk_storage_rollback_patch "storage_f2fs_rollback"
      abk_storage_rollback_fix_is_dot_dotdot_conflict
      ;;
    storage_common_fixups)
      abk_log "apply child: $child_id"
      abk_storage_rollback_apply_common_fixups
      ;;
    *)
      abk_die "unsupported ABK module-set child id: $child_id"
      ;;
  esac
}

abk_storage_rollback_suite_apply_selected() {
  local child_id="${ABK_MODULE_CHILD_ID:-}"
  ABK_STORAGE_ROLLBACK_RESOLVED_TARGET_TAG="$(abk_storage_rollback_resolve_target_tag)" || abk_die "unsupported storage target"
  abk_log "target: $ABK_STORAGE_ROLLBACK_RESOLVED_TARGET_TAG"

  if [ -n "$child_id" ]; then
    abk_storage_rollback_apply_child "$child_id"
    return 0
  fi

  abk_log "no ABK_MODULE_CHILD_ID provided; apply all storage rollback children"
  abk_storage_rollback_apply_child "storage_ufs_rollback"
  abk_storage_rollback_apply_child "storage_block_rollback"
  abk_storage_rollback_apply_child "storage_f2fs_rollback"
  abk_storage_rollback_apply_child "storage_common_fixups"
}
