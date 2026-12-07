// SPDX-License-Identifier: GPL-2.0
/*
 * Heliodor SoC DMA engine: a dmaengine provider for memcpy.
 *
 * The engine runs a linked list of 64-byte descriptors per channel, fetched
 * through the I/O path (behind the IOMMU when there is one, so descriptor,
 * source and destination addresses are all IOVAs). The driver gives each
 * transfer one descriptor and runs one at a time per channel; the channel's
 * wire interrupt (IE && (DONE || ERR)) completes it. A copy needs the
 * source, destination and length to be multiples of 8 bytes.
 */

#include <linux/bitfield.h>
#include <linux/dma-mapping.h>
#include <linux/dmaengine.h>
#include <linux/dmapool.h>
#include <linux/interrupt.h>
#include <linux/io.h>
#include <linux/iommu.h>
#include <linux/iopoll.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/of_dma.h>
#include <linux/platform_device.h>
#include <linux/slab.h>

#include "dmaengine.h"
#include "virt-dma.h"

#define HDMA_NCH		2
#define HDMA_CH_BASE(c)		((c) * 0x100)

#define HDMA_CTRL		0x00
#define  HDMA_CTRL_START	BIT(0)
#define  HDMA_CTRL_IE		BIT(1)
#define HDMA_STATUS		0x08
#define  HDMA_STATUS_BUSY	BIT(0)
#define  HDMA_STATUS_DONE	BIT(1)
#define  HDMA_STATUS_ERR	BIT(2)
#define  HDMA_STATUS_RESP	GENMASK(5, 4)
#define  HDMA_STATUS_PLACE	GENMASK(10, 8)
#define HDMA_DESC		0x10
#define HDMA_ERRADDR		0x30
#define HDMA_BYTES		0x40
#define HDMA_CYCLES		0x48
#define HDMA_XWAIT		0x68

#define HDMA_PLACE_READ		1
#define HDMA_PLACE_WRITE	2

#define HDMA_OP_COPY		0
#define HDMA_ALIGN		8

struct hdma_hw_desc {
	__le64 next;
	__le64 ctrl;
	__le64 src;
	__le64 dst;
	__le64 len;
	__le64 stride;
	__le64 pattern;
	__le64 seed;
};

struct hdma_desc {
	struct virt_dma_desc vd;
	struct hdma_hw_desc *hw;
	dma_addr_t hw_dma;
};

struct hdma_chan {
	struct virt_dma_chan vc;
	void __iomem *regs;
	struct hdma_desc *cur;
	/* Totals over the completed transfers; the engine clears its counters at each start. */
	u64 bytes;
	u64 cycles;
	u64 xwait;
};

struct hdma_dev {
	struct dma_device dma;
	struct dma_pool *pool;
	struct hdma_chan ch[HDMA_NCH];
};

static struct hdma_chan *to_hdma_chan(struct dma_chan *chan)
{
	return container_of(to_virt_chan(chan), struct hdma_chan, vc);
}

static struct hdma_desc *to_hdma_desc(struct virt_dma_desc *vd)
{
	return container_of(vd, struct hdma_desc, vd);
}

static struct hdma_dev *to_hdma_dev(struct dma_device *dma)
{
	return container_of(dma, struct hdma_dev, dma);
}

static void hdma_desc_free(struct virt_dma_desc *vd)
{
	struct hdma_dev *hd = to_hdma_dev(vd->tx.chan->device);
	struct hdma_desc *d = to_hdma_desc(vd);

	dma_pool_free(hd->pool, d->hw, d->hw_dma);
	kfree(d);
}

/* Called with vc.lock held and the channel idle. */
static void hdma_start_next(struct hdma_chan *c)
{
	struct virt_dma_desc *vd = vchan_next_desc(&c->vc);

	c->cur = NULL;
	if (!vd)
		return;

	list_del(&vd->node);
	c->cur = to_hdma_desc(vd);
	/* writeq orders the descriptor stores before the doorbell. */
	writeq(c->cur->hw_dma, c->regs + HDMA_DESC);
	writeq(HDMA_CTRL_START | HDMA_CTRL_IE, c->regs + HDMA_CTRL);
}

static struct dma_async_tx_descriptor *
hdma_prep_memcpy(struct dma_chan *chan, dma_addr_t dst, dma_addr_t src,
		 size_t len, unsigned long flags)
{
	struct hdma_dev *hd = to_hdma_dev(chan->device);
	struct hdma_chan *c = to_hdma_chan(chan);
	struct hdma_desc *d;

	if (!len || !IS_ALIGNED(dst | src | len, HDMA_ALIGN))
		return NULL;

	d = kzalloc_obj(*d, GFP_NOWAIT);
	if (!d)
		return NULL;

	d->hw = dma_pool_zalloc(hd->pool, GFP_NOWAIT, &d->hw_dma);
	if (!d->hw) {
		kfree(d);
		return NULL;
	}

	d->hw->ctrl = cpu_to_le64(HDMA_OP_COPY);
	d->hw->src = cpu_to_le64(src);
	d->hw->dst = cpu_to_le64(dst);
	d->hw->len = cpu_to_le64(len);

	return vchan_tx_prep(&c->vc, &d->vd, flags);
}

static void hdma_issue_pending(struct dma_chan *chan)
{
	struct hdma_chan *c = to_hdma_chan(chan);
	unsigned long flags;

	spin_lock_irqsave(&c->vc.lock, flags);
	if (vchan_issue_pending(&c->vc) && !c->cur)
		hdma_start_next(c);
	spin_unlock_irqrestore(&c->vc.lock, flags);
}

static enum dma_status hdma_tx_status(struct dma_chan *chan,
				      dma_cookie_t cookie,
				      struct dma_tx_state *txstate)
{
	return dma_cookie_status(chan, cookie, txstate);
}

static irqreturn_t hdma_irq(int irq, void *data)
{
	struct hdma_chan *c = data;
	struct device *dev = c->vc.chan.device->dev;
	struct hdma_desc *d;
	u64 st;

	spin_lock(&c->vc.lock);

	st = readq(c->regs + HDMA_STATUS);
	if (!(st & (HDMA_STATUS_DONE | HDMA_STATUS_ERR))) {
		spin_unlock(&c->vc.lock);
		return IRQ_NONE;
	}
	writeq(st & (HDMA_STATUS_DONE | HDMA_STATUS_ERR), c->regs + HDMA_STATUS);

	c->bytes += readq(c->regs + HDMA_BYTES);
	c->cycles += readq(c->regs + HDMA_CYCLES);
	c->xwait += readq(c->regs + HDMA_XWAIT);

	d = c->cur;
	if (d) {
		if (st & HDMA_STATUS_ERR) {
			unsigned int place = FIELD_GET(HDMA_STATUS_PLACE, st);

			dev_err_ratelimited(dev,
					    "%s: error, place %u resp %lu addr 0x%llx\n",
					    dma_chan_name(&c->vc.chan), place,
					    FIELD_GET(HDMA_STATUS_RESP, st),
					    readq(c->regs + HDMA_ERRADDR));
			if (place == HDMA_PLACE_READ)
				d->vd.tx_result.result = DMA_TRANS_READ_FAILED;
			else if (place == HDMA_PLACE_WRITE)
				d->vd.tx_result.result = DMA_TRANS_WRITE_FAILED;
			else
				d->vd.tx_result.result = DMA_TRANS_ABORTED;
		}
		vchan_cookie_complete(&d->vd);
	}
	hdma_start_next(c);

	spin_unlock(&c->vc.lock);

	return IRQ_HANDLED;
}

static int hdma_terminate_all(struct dma_chan *chan)
{
	struct hdma_chan *c = to_hdma_chan(chan);
	unsigned long flags;
	LIST_HEAD(head);
	u64 st;

	spin_lock_irqsave(&c->vc.lock, flags);
	if (c->cur) {
		/* The engine cannot abort a list: let the running one finish. */
		if (readq_poll_timeout_atomic(c->regs + HDMA_STATUS, st,
					      !(st & HDMA_STATUS_BUSY), 1,
					      USEC_PER_SEC))
			dev_err(chan->device->dev, "%s: stuck busy\n",
				dma_chan_name(chan));
		writeq(HDMA_STATUS_DONE | HDMA_STATUS_ERR, c->regs + HDMA_STATUS);
		vchan_terminate_vdesc(&c->cur->vd);
		c->cur = NULL;
	}
	vchan_get_all_descriptors(&c->vc, &head);
	spin_unlock_irqrestore(&c->vc.lock, flags);

	vchan_dma_desc_free_list(&c->vc, &head);

	return 0;
}

static void hdma_synchronize(struct dma_chan *chan)
{
	vchan_synchronize(&to_hdma_chan(chan)->vc);
}

static void hdma_free_chan_resources(struct dma_chan *chan)
{
	vchan_free_chan_resources(&to_hdma_chan(chan)->vc);
}

static const char *hdma_domain_str(struct device *dev)
{
	struct iommu_domain *dom = iommu_get_domain_for_dev(dev);

	if (!dom)
		return "no IOMMU";
	if (iommu_is_dma_domain(dom))
		return "IOMMU DMA domain";
	if (dom->type == IOMMU_DOMAIN_IDENTITY)
		return "IOMMU identity domain";
	return "IOMMU domain";
}

static int hdma_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct hdma_dev *hd;
	void __iomem *regs;
	int i, irq, ret;

	hd = devm_kzalloc(dev, sizeof(*hd), GFP_KERNEL);
	if (!hd)
		return -ENOMEM;

	regs = devm_platform_ioremap_resource(pdev, 0);
	if (IS_ERR(regs))
		return PTR_ERR(regs);

	ret = dma_set_mask_and_coherent(dev, DMA_BIT_MASK(40));
	if (ret)
		return ret;

	hd->pool = dmam_pool_create(dev_name(dev), dev,
				    sizeof(struct hdma_hw_desc),
				    sizeof(struct hdma_hw_desc), 0);
	if (!hd->pool)
		return -ENOMEM;

	INIT_LIST_HEAD(&hd->dma.channels);
	for (i = 0; i < HDMA_NCH; i++) {
		struct hdma_chan *c = &hd->ch[i];

		c->regs = regs + HDMA_CH_BASE(i);
		writeq(0, c->regs + HDMA_CTRL);
		writeq(HDMA_STATUS_DONE | HDMA_STATUS_ERR, c->regs + HDMA_STATUS);
		c->vc.desc_free = hdma_desc_free;
		vchan_init(&c->vc, &hd->dma);

		irq = platform_get_irq(pdev, i);
		if (irq < 0)
			return irq;
		ret = devm_request_irq(dev, irq, hdma_irq, 0, dev_name(dev), c);
		if (ret)
			return ret;
	}

	dma_cap_set(DMA_MEMCPY, hd->dma.cap_mask);
	hd->dma.dev = dev;
	hd->dma.copy_align = DMAENGINE_ALIGN_8_BYTES;
	hd->dma.src_addr_widths = BIT(DMA_SLAVE_BUSWIDTH_8_BYTES);
	hd->dma.dst_addr_widths = BIT(DMA_SLAVE_BUSWIDTH_8_BYTES);
	hd->dma.directions = BIT(DMA_MEM_TO_MEM);
	hd->dma.residue_granularity = DMA_RESIDUE_GRANULARITY_DESCRIPTOR;
	hd->dma.device_prep_dma_memcpy = hdma_prep_memcpy;
	hd->dma.device_issue_pending = hdma_issue_pending;
	hd->dma.device_tx_status = hdma_tx_status;
	hd->dma.device_terminate_all = hdma_terminate_all;
	hd->dma.device_synchronize = hdma_synchronize;
	hd->dma.device_free_chan_resources = hdma_free_chan_resources;

	ret = dmaenginem_async_device_register(&hd->dma);
	if (ret)
		return ret;

	ret = of_dma_controller_register(dev->of_node, of_dma_xlate_by_chan_id,
					 &hd->dma);
	if (ret)
		return ret;

	platform_set_drvdata(pdev, hd);
	dev_info(dev, "%d channels, %s\n", HDMA_NCH, hdma_domain_str(dev));

	return 0;
}

static void hdma_remove(struct platform_device *pdev)
{
	of_dma_controller_free(pdev->dev.of_node);
}

/* The totals tell whether the transfers went through IOMMU translation. */
static void hdma_shutdown(struct platform_device *pdev)
{
	struct hdma_dev *hd = platform_get_drvdata(pdev);
	int i;

	for (i = 0; i < HDMA_NCH; i++)
		dev_info(&pdev->dev, "ch%d: %llu bytes, %llu cycles, %llu xwait\n",
			 i, hd->ch[i].bytes, hd->ch[i].cycles, hd->ch[i].xwait);
}

static const struct of_device_id hdma_of_match[] = {
	{ .compatible = "heliodor,dma" },
	{}
};
MODULE_DEVICE_TABLE(of, hdma_of_match);

static struct platform_driver hdma_driver = {
	.probe = hdma_probe,
	.remove = hdma_remove,
	.shutdown = hdma_shutdown,
	.driver = {
		.name = "heliodor-dma",
		.of_match_table = hdma_of_match,
	},
};
module_platform_driver(hdma_driver);

MODULE_DESCRIPTION("Heliodor SoC DMA engine driver");
MODULE_LICENSE("GPL");
