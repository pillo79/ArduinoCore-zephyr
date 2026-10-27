# OTA updates through MCUboot

This note explains how network updates work on boards that boot through
MCUboot, how they coexist with USB DFU, and the configuration a variant needs
to turn them on.

## Mechanism overview

A board with MCUboot has two independent ways to install a new firmware
image, both writing into the MCUboot secondary slot (`slot1_partition`):

- **USB DFU**: the loader's `complete_image` and `sketch` alternates
  (`loader/dfu_flash_updates.c`), or MCUboot's own USB DFU recovery. This
  update is **permanent**: MCUboot replaces the primary slot for good, with
  no revert.
- **Network OTA**: the `libraries/OTA` API with the `OTA_BACKEND_MCUBOOT`
  backend (`loader/ota/ota_mcuboot.c`). This update is a **test**: the new
  image is swapped in on the next boot, and if the sketch does not call
  `ota_confirm()` within a time window, a watchdog-driven reboot swaps the
  previous image back.

Both paths coexist in the same firmware: `boot_image_check_hook()` in
`loader/mcuboot_hooks/boot_hooks.c` lets the MCUboot bootstrap logic tell a
permanent pending update (USB) from a test pending update (OTA), and treats
each one accordingly instead of always doing a revertible swap.

For this, MCUboot runs in `MCUBOOT_MODE_SWAP_USING_OFFSET` rather than
`MCUBOOT_MODE_OVERWRITE_ONLY`. That mode reserves the first erase block of
`slot1_partition` for the swap status, so the staged image starts one erase
block into slot1 (`boot_get_image_start_offset()`); the USB DFU writers and
the OTA backend both write at that offset and erase a stale trailer first
(`loader/slot1_trailer.{c,h}`).

A watchdog, started by MCUboot and fed by `loader/watchdog_feed_thread.c`, is
the safety net: while the running image is not confirmed, the feed thread
counts `CONFIG_LOADER_TRIAL_WINDOW_MS`; if it expires (or the sketch crashes,
with `CONFIG_RESET_ON_FATAL_ERROR=y`) before `ota_confirm()` is called, it
reboots and MCUboot reverts the swap.

## Components

- `loader/slot1_trailer.{c,h}`: erase a stale MCUboot trailer in slot1 before
  a new permanent or test update is staged.
- `loader/ota/ota_mcuboot.c`: the `OTA_BACKEND_MCUBOOT` backend, next to the
  filesystem backend.
- `libraries/OTA`: the sketch API, including `ota_confirm()`.
- `loader/Kconfig`: `CONFIG_LOADER_TRIAL_WINDOW_MS` (60 s by default in
  swap-using-offset mode).
- `loader/watchdog_feed_thread.c`: the confirm/revert trial window.
- `loader/dfu_flash_updates.c`: both USB DFU alternates write at the slot1
  image offset and clear a stale trailer when
  `CONFIG_MCUBOOT_BOOTLOADER_MODE_SWAP_USING_OFFSET` is set; otherwise they
  write at offset 0.

## Enabling OTA on a board

Enabling OTA is one configuration change across three files of the variant.
Doing only part of it leaves the board inconsistent (for example, switching
the swap mode without the hooks makes USB DFU revertible instead of
permanent).

1. `sysbuild.conf`:
   ```
   SB_CONFIG_MCUBOOT_MODE_SWAP_USING_OFFSET=y
   SB_CONFIG_BOOT_WATCHDOG_TIMEOUT_MS=20000   # or whatever is appropriate
   ```

2. `mcuboot.conf`:
   ```
   CONFIG_BOOT_BOOTSTRAP=y
   CONFIG_BOOT_IMAGE_ACCESS_HOOKS=y
   CONFIG_UPDATEABLE_IMAGE_NUMBER=1
   ```
   `CONFIG_BOOT_IMAGE_ACCESS_HOOKS=y` activates `boot_hooks.c`. Review the
   slot and sector sizing (`CONFIG_BOOT_MAX_IMG_SECTORS`) for the board's
   flash and partition layout.

3. The variant `.conf`:
   ```
   CONFIG_OTA=y
   CONFIG_RESET_ON_FATAL_ERROR=y
   ```
   `CONFIG_OTA_BACKEND_MCUBOOT` is selected by default since
   `CONFIG_BOOTLOADER_MCUBOOT=y` is set.

Then verify:
- USB DFU (the loader's `complete_image` and `sketch` alternates and MCUboot's
  own USB DFU) still installs permanently, through the hooks.
- A network OTA update requires the sketch to call `ota_confirm()` within
  `CONFIG_LOADER_TRIAL_WINDOW_MS`, or it is reverted on the next boot.
- With `CONFIG_USE_LOADER_AND_BINARY_SQUASHED`, the sketch-only DFU alternate
  still lands the sketch at the right place, one erase block into slot1.

## Arduino Mezza

The Mezza variant already runs MCUboot in swap-using-offset mode, with
`CONFIG_BOOT_BOOTSTRAP` and the image access hooks (steps 1 and 2, the image
number being 1 by default). To turn OTA on, set
`SB_CONFIG_BOOT_WATCHDOG_TIMEOUT_MS` in its `sysbuild.conf` and add
`CONFIG_OTA=y` and `CONFIG_RESET_ON_FATAL_ERROR=y` to
`arduino_mezza_stm32h5f5xx.conf`.
