/*
 * Copyright (c) Arduino s.r.l. and/or its affiliated companies
 *
 * SPDX-License-Identifier: Apache-2.0
 *
 * USB DFU after a watchdog reset, built into MCUboot only. Firmware that keeps
 * tripping the watchdog started by MCUboot can still be replaced: a reset
 * caused by the watchdog sets the bootloader boot mode, which dfu_boot_mode.c
 * turns into USB DFU.
 */

#include <zephyr/init.h>
#include <zephyr/drivers/hwinfo.h>
#include <zephyr/retention/bootmode.h>

#include "bootutil/bootutil_log.h"

BOOT_LOG_MODULE_DECLARE(mcuboot);

/*
 * Before double_tap_check() and before main(), where dfu_boot_mode.c reads the
 * boot mode. The reset cause is cleared so that the next reset boots the
 * application, and so that a watchdog reset does not wait for a double tap.
 */
static int watchdog_reset_to_dfu(void) {
	uint32_t cause;
	int ret;

	if (hwinfo_get_reset_cause(&cause) != 0 || (cause & RESET_WATCHDOG) == 0) {
		return 0;
	}

	BOOT_LOG_WRN("Watchdog reset, entering USB DFU");
	(void)hwinfo_clear_reset_cause();

	ret = bootmode_set(BOOT_MODE_TYPE_BOOTLOADER);
	if (ret < 0) {
		BOOT_LOG_ERR("Unable to set the boot mode (%d)", ret);
	}

	return 0;
}

SYS_INIT(watchdog_reset_to_dfu, APPLICATION, 0);
