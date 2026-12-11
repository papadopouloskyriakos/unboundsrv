// SPDX-License-Identifier: GPL-2.0
/*
 * p3s (Galaxy S21 Ultra, Exynos 2100): make power-off stay off.
 *
 * Mainline only drops PS_HOLD (syscon-poweroff). The vendor 5.4 kernel does more before that
 * (rtc-s2mps23.c shutdown hook, exynos-reboot.c, s2mps23_regulator.c):
 *   - clears WTSR_EN and SMPL_EN in the S2MPS23 RTC block; with either set, the PMIC treats the
 *     falling PS_HOLD as a fault and powers the phone on again,
 *   - waits until the power key is released,
 *   - on PMIC revision EVT1 and later, programs the power-off sequence registers.
 * This module does the same from the power-off "prepare" stage (process context, so the ACPM
 * mailbox can sleep) and logs the power-on/off reason registers when it loads.
 */
#include <linux/delay.h>
#include <linux/firmware/samsung/exynos-acpm-protocol.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/reboot.h>

#define CHAN		2	/* ACPM channel of the main PMIC, as in s2mps23_acpm_key.c */
#define SPEEDY		0
#define T_COMMON	0
#define T_PMIC		1
#define T_RTC		2

#define COMMON_PMICID	0x0d
#define PMIC_STATUS1	0x0e
#define PMIC_PWRONSRC	0x10
#define PMIC_OFFSRC1	0x11
#define PMIC_OFFSRC2	0x12
#define PMIC_CTRL1	0x15
#define PMIC_CTRL3	0x17
#define PMIC_OFF_CTRL1	0xbb
#define PMIC_CFG_PM3	0xd8
#define RTC_WTSR_SMPL	0x01
#define WTSR_EN		BIT(6)
#define SMPL_EN		BIT(7)

static bool off_seq = true;
module_param(off_seq, bool, 0644);
MODULE_PARM_DESC(off_seq, "program the vendor power-off sequence registers (EVT1+ PMIC)");
static bool clear_offsrc;
module_param(clear_offsrc, bool, 0444);
MODULE_PARM_DESC(clear_offsrc, "clear the OFFSRC registers after logging them at load");

struct p3s_poweroff {
	struct device *dev;
	struct acpm_handle *acpm;
	u8 rev;
};

static int rd(struct p3s_poweroff *p, u8 type, u8 reg, u8 *val)
{
	return p->acpm->ops->pmic.read_reg(p->acpm, CHAN, type, reg, SPEEDY, val);
}

static int wr(struct p3s_poweroff *p, u8 type, u8 reg, u8 val)
{
	return p->acpm->ops->pmic.write_reg(p->acpm, CHAN, type, reg, SPEEDY, val);
}

static int upd(struct p3s_poweroff *p, u8 type, u8 reg, u8 val, u8 mask)
{
	u8 cur;
	int ret = rd(p, type, reg, &cur);

	if (ret)
		return ret;
	return wr(p, type, reg, (cur & ~mask) | (val & mask));
}

static int p3s_poweroff_prepare(struct sys_off_data *data)
{
	struct p3s_poweroff *p = data->cb_data;
	u8 v = 0, st = 0;
	int ret, i;

	ret = upd(p, T_RTC, RTC_WTSR_SMPL, 0, WTSR_EN | SMPL_EN);
	rd(p, T_RTC, RTC_WTSR_SMPL, &v);
	dev_emerg(p->dev, "power off: WTSR/SMPL cleared (ret %d, reg now 0x%02x)\n", ret, v);

	/* A held power key at the moment PS_HOLD drops switches the phone on again. */
	for (i = 0; i < 100; i++) {
		if (rd(p, T_PMIC, PMIC_STATUS1, &st) || !(st & BIT(0)))
			break;
		if (i == 0)
			dev_emerg(p->dev, "power off: waiting for the power key to be released\n");
		msleep(100);
	}

	if (off_seq && p->rev) {
		/* s2mps23_power_off_seq_wa() from the vendor kernel, unchanged */
		if (!rd(p, T_PMIC, PMIC_CTRL3, &v) && !(v & 0x10)) {
			upd(p, T_PMIC, PMIC_CTRL1, 0x10, 0x1f);
			upd(p, T_PMIC, PMIC_CTRL3, 0x20, 0x20);
			upd(p, T_PMIC, PMIC_CFG_PM3, 0x04, 0x04);
		}
		ret = wr(p, T_PMIC, PMIC_OFF_CTRL1, 0x81);
		ret |= wr(p, T_PMIC, PMIC_OFF_CTRL1 + 1, 0x00);
		ret |= wr(p, T_PMIC, PMIC_OFF_CTRL1 + 2, 0xa0);
		ret |= wr(p, T_PMIC, PMIC_OFF_CTRL1 + 3, 0x50);
		msleep(50);
		dev_emerg(p->dev, "power off: off sequence programmed (ret %d)\n", ret);
	}
	return NOTIFY_DONE;
}

static int p3s_poweroff_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct device_node *np;
	struct p3s_poweroff *p;
	u8 id = 0, st = 0, on = 0, off[2] = {}, ws = 0, c1 = 0, c3 = 0, oc[4] = {};
	int ret, i;

	p = devm_kzalloc(dev, sizeof(*p), GFP_KERNEL);
	if (!p)
		return -ENOMEM;
	p->dev = dev;

	np = of_find_compatible_node(NULL, NULL, "samsung,exynos2100-acpm-ipc");
	if (!np)
		return -ENODEV;
	p->acpm = devm_acpm_get_by_node(dev, np);
	of_node_put(np);
	if (IS_ERR(p->acpm))
		return dev_err_probe(dev, PTR_ERR(p->acpm), "failed to get ACPM\n");

	ret = rd(p, T_COMMON, COMMON_PMICID, &id);
	if (ret)
		return dev_err_probe(dev, ret, "PMIC not answering\n");
	p->rev = id & 0x0f;
	rd(p, T_PMIC, PMIC_STATUS1, &st);
	rd(p, T_PMIC, PMIC_PWRONSRC, &on);
	rd(p, T_PMIC, PMIC_OFFSRC1, &off[0]);
	rd(p, T_PMIC, PMIC_OFFSRC2, &off[1]);
	rd(p, T_PMIC, PMIC_CTRL1, &c1);
	rd(p, T_PMIC, PMIC_CTRL3, &c3);
	for (i = 0; i < 4; i++)
		rd(p, T_PMIC, PMIC_OFF_CTRL1 + i, &oc[i]);
	rd(p, T_RTC, RTC_WTSR_SMPL, &ws);
	dev_info(dev, "pmic id 0x%02x rev %u, STATUS1 0x%02x, PWRONSRC 0x%02x, OFFSRC 0x%02x 0x%02x\n",
		 id, p->rev, st, on, off[0], off[1]);
	dev_info(dev, "RTC WTSR_SMPL 0x%02x (WTSR %s, SMPL %s), CTRL1 0x%02x, CTRL3 0x%02x, OFF_CTRL %4ph\n",
		 ws, ws & WTSR_EN ? "on" : "off", ws & SMPL_EN ? "on" : "off", c1, c3, oc);
	if (clear_offsrc) {
		wr(p, T_PMIC, PMIC_OFFSRC1, 0);
		wr(p, T_PMIC, PMIC_OFFSRC2, 0);
	}

	return devm_register_sys_off_handler(dev, SYS_OFF_MODE_POWER_OFF_PREPARE,
					     SYS_OFF_PRIO_DEFAULT, p3s_poweroff_prepare, p);
}

static struct platform_driver p3s_poweroff_driver = {
	.probe = p3s_poweroff_probe,
	.driver = { .name = "p3s-poweroff" },
};

static struct platform_device *p3s_poweroff_pdev;

static int __init p3s_poweroff_init(void)
{
	int ret = platform_driver_register(&p3s_poweroff_driver);

	if (ret)
		return ret;
	p3s_poweroff_pdev = platform_device_register_simple("p3s-poweroff", -1, NULL, 0);
	if (IS_ERR(p3s_poweroff_pdev)) {
		platform_driver_unregister(&p3s_poweroff_driver);
		return PTR_ERR(p3s_poweroff_pdev);
	}
	return 0;
}

static void __exit p3s_poweroff_exit(void)
{
	platform_device_unregister(p3s_poweroff_pdev);
	platform_driver_unregister(&p3s_poweroff_driver);
}

module_init(p3s_poweroff_init);
module_exit(p3s_poweroff_exit);
MODULE_DESCRIPTION("p3s: S2MPS23 power-off preparation (WTSR/SMPL off, key release, off sequence)");
MODULE_LICENSE("GPL");
