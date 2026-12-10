// SPDX-License-Identifier: GPL-2.0
/*
 * Heliodor SoC RAS error records: the RERI 1.0 error banks.
 *
 * The window holds one 4 KiB page per bank (the memory system's, then one
 * per hart); a page whose bank_info reads 0 has no bank. At probe every
 * record is set to log and to raise the low-priority RAS signal for every
 * class (CE, UED and UEC), so all errors reach S-mode as one level-triggered
 * wire interrupt; nothing is signalled as an RNMI. The handler logs each
 * valid record and invalidates it, which drops the signal.
 *
 * sysfs: ce_count and ue_count count the records handled; writing
 * "<bank> <record> <ce|ued|uec>" to inject sets up an invalid record of that
 * class and lets the record's eid counter make it valid.
 */

#include <linux/atomic.h>
#include <linux/bitfield.h>
#include <linux/interrupt.h>
#include <linux/io.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/sysfs.h>

#define RERI_PAGE		0x1000
#define RERI_MAX_BANKS		16
#define RERI_BANK_INFO		0x08
#define RERI_VALID_SUMMARY	0x10
#define RERI_REC(r)		(0x40 * ((r) + 1))
#define RERI_CONTROL		0x00
#define RERI_STATUS		0x08
#define RERI_ADDR		0x10
#define RERI_INFO		0x18

#define BANK_INFO_VERSION	GENMASK_ULL(63, 56)
#define BANK_INFO_N_RECS	GENMASK_ULL(21, 16)

#define CTL_ELSE		BIT_ULL(0)
#define CTL_CES			GENMASK_ULL(3, 2)
#define CTL_UEDS		GENMASK_ULL(5, 4)
#define CTL_UECS		GENMASK_ULL(7, 6)
#define CTL_EID			GENMASK_ULL(47, 32)
#define CTL_SINV		BIT_ULL(48)
#define CTL_SRDP		BIT_ULL(49)
#define SIG_LOW			1

#define ST_V			BIT_ULL(0)
#define ST_CE			BIT_ULL(1)
#define ST_UED			BIT_ULL(2)
#define ST_UEC			BIT_ULL(3)
#define ST_MO			BIT_ULL(6)
#define ST_RDIP			BIT_ULL(23)
#define ST_EC			GENMASK_ULL(31, 24)

/* "other unspecified error", the class of an injected record */
#define EC_INJECT		1

struct reri_bank {
	void __iomem *base;
	unsigned int n_recs;
};

struct reri {
	struct device *dev;
	struct reri_bank bank[RERI_MAX_BANKS];
	unsigned int n_banks;
	atomic_t ce_count;
	atomic_t ue_count;
};

static u64 reri_ctl_on(void)
{
	return CTL_ELSE | FIELD_PREP(CTL_CES, SIG_LOW) |
	       FIELD_PREP(CTL_UEDS, SIG_LOW) | FIELD_PREP(CTL_UECS, SIG_LOW);
}

static void reri_handle_rec(struct reri *re, unsigned int b, unsigned int r)
{
	void __iomem *rec = re->bank[b].base + RERI_REC(r);
	int tries;

	/* A report that lands while the record is read clears rdip, so sinv
	 * does nothing; srdp then claims the new contents for the next read. */
	for (tries = 0; tries < 4; tries++) {
		u64 st = readq(rec + RERI_STATUS);
		u64 addr = readq(rec + RERI_ADDR);
		u64 info = readq(rec + RERI_INFO);

		if (!(st & ST_V))
			return;
		if (st & (ST_UED | ST_UEC))
			atomic_inc(&re->ue_count);
		else
			atomic_inc(&re->ce_count);
		dev_warn(re->dev,
			 "bank %u record %u: %s ec %llu status %#llx addr %#llx info %#llx%s\n",
			 b, r, st & ST_UEC ? "UEC" : st & ST_UED ? "UED" : "CE",
			 FIELD_GET(ST_EC, st), st, addr, info,
			 st & ST_MO ? " (overwritten)" : "");
		writeq(reri_ctl_on() | CTL_SINV, rec + RERI_CONTROL);
		if (!(readq(rec + RERI_STATUS) & ST_V))
			return;
		writeq(reri_ctl_on() | CTL_SRDP, rec + RERI_CONTROL);
	}
	dev_err(re->dev, "bank %u record %u: cannot invalidate\n", b, r);
}

static irqreturn_t reri_irq(int irq, void *data)
{
	struct reri *re = data;
	irqreturn_t ret = IRQ_NONE;
	unsigned int b, r;

	for (b = 0; b < re->n_banks; b++) {
		u64 vs = readq(re->bank[b].base + RERI_VALID_SUMMARY);

		for (r = 0; r < re->bank[b].n_recs; r++) {
			if (vs & BIT_ULL(r + 1)) {
				reri_handle_rec(re, b, r);
				ret = IRQ_HANDLED;
			}
		}
	}
	return ret;
}

static ssize_t ce_count_show(struct device *dev, struct device_attribute *attr, char *buf)
{
	struct reri *re = dev_get_drvdata(dev);

	return sysfs_emit(buf, "%d\n", atomic_read(&re->ce_count));
}
static DEVICE_ATTR_RO(ce_count);

static ssize_t ue_count_show(struct device *dev, struct device_attribute *attr, char *buf)
{
	struct reri *re = dev_get_drvdata(dev);

	return sysfs_emit(buf, "%d\n", atomic_read(&re->ue_count));
}
static DEVICE_ATTR_RO(ue_count);

static ssize_t inject_store(struct device *dev, struct device_attribute *attr,
			    const char *buf, size_t count)
{
	struct reri *re = dev_get_drvdata(dev);
	unsigned int b, r;
	char cls[4];
	void __iomem *rec;
	u64 st;

	if (sscanf(buf, "%u %u %3s", &b, &r, cls) != 3 ||
	    b >= re->n_banks || r >= re->bank[b].n_recs)
		return -EINVAL;
	if (!strcmp(cls, "ce"))
		st = ST_CE;
	else if (!strcmp(cls, "ued"))
		st = ST_UED;
	else if (!strcmp(cls, "uec"))
		st = ST_UEC;
	else
		return -EINVAL;

	rec = re->bank[b].base + RERI_REC(r);
	if (readq(rec + RERI_STATUS) & ST_V)
		return -EBUSY;
	writeq(st | FIELD_PREP(ST_EC, EC_INJECT), rec + RERI_STATUS);
	writeq(reri_ctl_on() | FIELD_PREP(CTL_EID, 1), rec + RERI_CONTROL);
	return count;
}
static DEVICE_ATTR_WO(inject);

static struct attribute *reri_attrs[] = {
	&dev_attr_ce_count.attr,
	&dev_attr_ue_count.attr,
	&dev_attr_inject.attr,
	NULL,
};
ATTRIBUTE_GROUPS(reri);

static int reri_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct resource *res;
	void __iomem *regs;
	struct reri *re;
	unsigned int b, r, pages;
	int irq, ret;

	re = devm_kzalloc(dev, sizeof(*re), GFP_KERNEL);
	if (!re)
		return -ENOMEM;
	re->dev = dev;

	regs = devm_platform_get_and_ioremap_resource(pdev, 0, &res);
	if (IS_ERR(regs))
		return PTR_ERR(regs);
	pages = min_t(resource_size_t, resource_size(res) / RERI_PAGE, RERI_MAX_BANKS);

	for (b = 0; b < pages; b++) {
		void __iomem *base = regs + b * RERI_PAGE;
		u64 bi = readq(base + RERI_BANK_INFO);

		if (!FIELD_GET(BANK_INFO_VERSION, bi))
			break;
		re->bank[b].base = base;
		re->bank[b].n_recs = FIELD_GET(BANK_INFO_N_RECS, bi);
		re->n_banks = b + 1;
	}
	if (!re->n_banks)
		return dev_err_probe(dev, -ENODEV, "no RERI bank\n");

	platform_set_drvdata(pdev, re);

	irq = platform_get_irq(pdev, 0);
	if (irq < 0)
		return irq;
	ret = devm_request_irq(dev, irq, reri_irq, 0, dev_name(dev), re);
	if (ret)
		return ret;

	for (b = 0; b < re->n_banks; b++)
		for (r = 0; r < re->bank[b].n_recs; r++)
			writeq(reri_ctl_on(), re->bank[b].base + RERI_REC(r) + RERI_CONTROL);
	/* Reset leaves logging on with no signal, so errors from before probe
	 * sit in valid records that never interrupt. */
	disable_irq(irq);
	reri_irq(irq, re);
	enable_irq(irq);

	dev_info(dev, "%u RERI banks\n", re->n_banks);
	return 0;
}

static const struct of_device_id reri_of_match[] = {
	{ .compatible = "heliodor,reri" },
	{}
};
MODULE_DEVICE_TABLE(of, reri_of_match);

static struct platform_driver reri_driver = {
	.probe = reri_probe,
	.driver = {
		.name = "heliodor-reri",
		.of_match_table = reri_of_match,
		.dev_groups = reri_groups,
	},
};
module_platform_driver(reri_driver);

MODULE_DESCRIPTION("Heliodor SoC RERI error record driver");
MODULE_LICENSE("GPL");
