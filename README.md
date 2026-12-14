# ABK F2FS / Storage Rollback Suite

This ABK external module set rolls back the Android 13 / Linux 5.15 and
Android 14 / Linux 6.1 storage paths for the supported ranges:

- `drivers/ufs`
- `block`
- `fs/f2fs`
- minimal compatibility fixups required after the partial rollback

Rollback source baseline:

- 5.15 target behavior: `android13-5.15-2024-08_r6`
- 6.1 target behavior: `android14-6.1-2024-01_r24`

Supported target window:

- `android13-5.15-2024-09_r8` (`SUBLEVEL=153`)
- ...
- `android13-5.15-2026-03_r12` (`SUBLEVEL=197`)
- `android14-6.1-2024-09_r14` (`SUBLEVEL=93`)
- ...
- `android14-6.1-2026-03_r15` (`SUBLEVEL=162`)

## NyaSU SDK

在 ABK 的 `codex/abk-ui-build-flow` 分支将本仓库 URL 填入构建模块列表。可选择任意 Root 方案（包括 None）。具体月份和子版本必须匹配 patchpack.json 的 targets。
SDK 按 `patchpack.json` 中的明确映射核对 Android 分支、内核 Makefile 和补丁月份。
上述起止版本之间存在空档，只有列入映射的版本受支持。6.1.145 必须指定
2025-08 或 2025-09。未列入、月份不匹配或无法唯一定位时在应用补丁前失败。
只反向应用对应月份的补丁，绝不尝试相邻月份。

The SDK reads the source Makefile and ABK_INPUT_OS_PATCH_LEVEL. Only the
listed targets in patchpack.json are supported. An ambiguous or unsupported
target fails before patching. The legacy setup.sh uses the same target list.
The empty UFS delta for android13-5.15-2024-09_r8 is intentionally skipped.

Legacy setup.sh runs at `after_patch`. The SDK runs the set in one worktree. If `ABK_MODULE_CHILD_ID` is not
set, the default children are applied in this order:

1. `storage_ufs_rollback`
2. `storage_block_rollback`
3. `storage_f2fs_rollback`
4. `storage_common_fixups`

Optional child kept out of default apply-all:

- `storage_dm_core_crypto_rollback`
  This preserves the low-risk dm core + fs/crypto/fname rollback experiment without changing the suite's default behavior.

For the SDK, set `ABK_MODULE_STORAGE_DM_CRYPTO=1` to include the optional dm/core + fscrypt rollback.

## Legacy integration

```bash
export USE_CUSTOM_EXTERNAL_MODULES="true"
export CUSTOM_EXTERNAL_MODULES="https://github.com/xingguangcuican6666/ABK_F2FS_FIX_MODULE.git;after_patch"
```

For a local checkout:

```bash
export USE_CUSTOM_EXTERNAL_MODULES="true"
export CUSTOM_EXTERNAL_MODULES="/run/media/xingguangcuican/Project/testa/ABK_F2FS_FIX_MODULE;after_patch"
```

## Magisk Runtime Policy

The existing Magisk-side dependency is preserved:

- name: `ABK Storage Runtime Policy`
- file: `files/abk_storage_runtime_policy_module.zip`

The ABK metadata exposes the Magisk zip URL for each child entry so frontends
can keep the dependency relationship.
