// SPDX-License-Identifier: GPL-2.0-only
/*
 * Copyright (c) 2026, Prince of Giri & Nura OS Community.
 * DRM Panel Driver for TXD ILI9883C 720x1600 DSI Video Mode (Motorola Moto G34 5G).
 */

#include <linux/backlight.h>
#include <linux/delay.h>
#include <linux/gpio/consumer.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/regulator/consumer.h>

#include <video/mipi_display.h>

#include <drm/drm_mipi_dsi.h>
#include <drm/drm_modes.h>
#include <drm/drm_panel.h>

struct ili9883c_panel {
	struct drm_panel panel;
	struct mipi_dsi_device *dsi;
	struct regulator_bulk_data supplies[3];
	struct gpio_desc *reset_gpio;
	bool prepared;
	bool initialized;
};

static inline struct ili9883c_panel *to_ili9883c_panel(struct drm_panel *panel)
{
	return container_of(panel, struct ili9883c_panel, panel);
}

static int ili9883c_dcs_write_long(struct mipi_dsi_device *dsi, const void *data, size_t len)
{
	const struct mipi_dsi_host_ops *ops = dsi->host->ops;
	struct mipi_dsi_msg msg = {
		.channel = dsi->channel,
		.type = MIPI_DSI_DCS_LONG_WRITE,
		.tx_buf = data,
		.tx_len = len,
		.flags = MIPI_DSI_MSG_USE_LPM,
	};

	if (!ops || !ops->transfer)
		return -ENOSYS;

	return ops->transfer(dsi->host, &msg);
}

#define ili9883c_write_seq(dsi, seq...) \
	do { \
		static const u8 d[] = { seq }; \
		int ret = mipi_dsi_dcs_write_buffer(dsi, d, sizeof(d)); \
		if (ret < 0) { \
			pr_err("panel-mot-txd-ili9883c: write 0x%02x failed: %d\n", d[0], ret); \
			return ret; \
		} \
	} while (0)

static void ili9883c_reset(struct ili9883c_panel *ctx)
{
	/* Keep MIPI DSI lanes in LP-11 state before lcm_reset pin is pulled high */
	mipi_dsi_dcs_nop(ctx->dsi);
	usleep_range(1000, 2000);

	gpiod_set_value_cansleep(ctx->reset_gpio, 0);
	msleep(10);
	gpiod_set_value_cansleep(ctx->reset_gpio, 1);
	msleep(10);
	gpiod_set_value_cansleep(ctx->reset_gpio, 0);
	msleep(20);
}

static int ili9883c_on(struct ili9883c_panel *ctx)
{
	struct mipi_dsi_device *dsi = ctx->dsi;
	int ret;

	/*
	 * TXD ILI9883C Initialization Sequence
	 * Downstream Motorola Moto G34 5G (fogos) explicitly specifies DSI
	 * DCS Long Write (packet type 0x39) for all register configuration packets.
	 */

	/* Ensure clean Sleep-IN state (0x0A=0x08) before vendor Page 3/6/0 init */
	{
		u8 pr0 = 0;
		mipi_dsi_dcs_read(dsi, MIPI_DCS_GET_POWER_MODE, &pr0, 1);
		pr_info("panel-mot-txd-ili9883c: post-reset: 0x0A=%02x\n", pr0);
		if (pr0 != 0x08) {
			mipi_dsi_dcs_soft_reset(dsi);
			msleep(120);
			mipi_dsi_dcs_read(dsi, MIPI_DCS_GET_POWER_MODE, &pr0, 1);
			pr_info("panel-mot-txd-ili9883c: post-soft-reset: 0x0A=%02x\n", pr0);
		}
	}

	/* Page 3 */
	ili9883c_write_seq(dsi, 0xff, 0x98, 0x83, 0x03);
	ili9883c_write_seq(dsi, 0x8c, 0xd2);
	{
		u8 r8c = 0;
		int rr = mipi_dsi_dcs_read(dsi, 0x8c, &r8c, 1);
		pr_info("panel-mot-txd-ili9883c: Page3 0x8c readback=%02x(%d)\n", r8c, rr);
	}
	ili9883c_write_seq(dsi, 0x8d, 0xd6);
	ili9883c_write_seq(dsi, 0x8e, 0xda);
	ili9883c_write_seq(dsi, 0x8f, 0xde);
	ili9883c_write_seq(dsi, 0x90, 0xdf);
	ili9883c_write_seq(dsi, 0x91, 0xe6);
	ili9883c_write_seq(dsi, 0x92, 0xe9);
	ili9883c_write_seq(dsi, 0x93, 0xed);
	ili9883c_write_seq(dsi, 0x94, 0xf0);
	ili9883c_write_seq(dsi, 0x95, 0xff);
	ili9883c_write_seq(dsi, 0x96, 0xb5);
	ili9883c_write_seq(dsi, 0x97, 0xba);
	ili9883c_write_seq(dsi, 0x98, 0xbf);
	ili9883c_write_seq(dsi, 0x99, 0xc4);
	ili9883c_write_seq(dsi, 0x9a, 0xc9);
	ili9883c_write_seq(dsi, 0x9b, 0xcd);
	ili9883c_write_seq(dsi, 0x9c, 0xd5);
	ili9883c_write_seq(dsi, 0x9d, 0xe6);
	ili9883c_write_seq(dsi, 0x9e, 0xf6);
	ili9883c_write_seq(dsi, 0x9f, 0xfb);
	ili9883c_write_seq(dsi, 0x87, 0x4d);

	/* Page 6 */
	ili9883c_write_seq(dsi, 0xff, 0x98, 0x83, 0x06);
	ili9883c_write_seq(dsi, 0x06, 0xa4);
	ili9883c_write_seq(dsi, 0x3e, 0xe2);

	/* Page 3 */
	ili9883c_write_seq(dsi, 0xff, 0x98, 0x83, 0x03);
	ili9883c_write_seq(dsi, 0xc6, 0x14);
	ili9883c_write_seq(dsi, 0x80, 0x04);
	ili9883c_write_seq(dsi, 0x81, 0x04);
	ili9883c_write_seq(dsi, 0x82, 0x04);
	ili9883c_write_seq(dsi, 0x83, 0xb8);
	ili9883c_write_seq(dsi, 0x84, 0x00);
	ili9883c_write_seq(dsi, 0xaf, 0x18);

	/* Page 0 */
	ili9883c_write_seq(dsi, 0xff, 0x98, 0x83, 0x00);
	ili9883c_write_seq(dsi, 0x68, 0x05);
	ili9883c_write_seq(dsi, 0x35, 0x00);
	/* Write Display Control: Backlight ON, Dimming ON, Control Block ON */
	ili9883c_write_seq(dsi, 0x53, 0x2c);
	/* CABC Control: UI mode */
	ili9883c_write_seq(dsi, 0x55, 0x02);

	{
		u8 p0 = 0, c0 = 0;
		mipi_dsi_dcs_read(dsi, MIPI_DCS_GET_POWER_MODE, &p0, 1);
		mipi_dsi_dcs_read(dsi, MIPI_DCS_GET_CONTROL_DISPLAY, &c0, 1);
		pr_info("panel-mot-txd-ili9883c: pre-sleep-out: 0x0A=%02x 0x54=%02x\n", p0, c0);
	}

	/* Sleep Out (Type 0x05 Short Write) */
	ret = mipi_dsi_dcs_exit_sleep_mode(dsi);
	if (ret < 0) {
		pr_err("panel-mot-txd-ili9883c: exit_sleep_mode failed: %d\n", ret);
		return ret;
	}
	{
		u8 p_0 = 0, p_20 = 0, p_120 = 0, c_120 = 0;
		mipi_dsi_dcs_read(dsi, MIPI_DCS_GET_POWER_MODE, &p_0, 1);
		msleep(20);
		mipi_dsi_dcs_read(dsi, MIPI_DCS_GET_POWER_MODE, &p_20, 1);
		msleep(100);
		mipi_dsi_dcs_read(dsi, MIPI_DCS_GET_POWER_MODE, &p_120, 1);
		mipi_dsi_dcs_read(dsi, MIPI_DCS_GET_CONTROL_DISPLAY, &c_120, 1);
		pr_info("panel-mot-txd-ili9883c: post-sleep-out: 0ms=%02x 20ms=%02x 120ms=%02x 0x54=%02x\n",
			p_0, p_20, p_120, c_120);
		if (p_120 == 0x08) {
			mipi_dsi_dcs_exit_sleep_mode(dsi);
			msleep(120);
			mipi_dsi_dcs_read(dsi, MIPI_DCS_GET_POWER_MODE, &p_120, 1);
			pr_info("panel-mot-txd-ili9883c: retry-sleep-out: 0x0A=%02x\n", p_120);
		}
	}

	/* Display On (Type 0x05 Short Write, downstream Pkt 40) */
	ret = mipi_dsi_dcs_set_display_on(dsi);
	if (ret < 0) {
		pr_err("panel-mot-txd-ili9883c: set_display_on in on-seq failed: %d\n", ret);
		return ret;
	}
	msleep(20);

	/* Set initial brightness to max standard (1430) after Display On */
	ret = mipi_dsi_dcs_set_display_brightness_large(dsi, 1430);
	if (ret < 0)
		pr_warn("panel-mot-txd-ili9883c: initial brightness set failed: %d\n", ret);

	/* Diagnostic BTA readback: check Power Mode (0x0A, expects 0x9C) & registers */
	{
		u8 pwr = 0, bl_rb[2] = {0}, ctrl = 0, cabc = 0, id[3] = {0};
		int r1 = mipi_dsi_dcs_read(dsi, MIPI_DCS_GET_POWER_MODE, &pwr, 1);
		int r2 = mipi_dsi_dcs_read(dsi, MIPI_DCS_GET_DISPLAY_BRIGHTNESS, bl_rb, 2);
		int r3 = mipi_dsi_dcs_read(dsi, MIPI_DCS_GET_CONTROL_DISPLAY, &ctrl, 1);
		int r4 = mipi_dsi_dcs_read(dsi, MIPI_DCS_GET_CABC_MIN_BRIGHTNESS, &cabc, 1);
		int r5 = mipi_dsi_dcs_read(dsi, MIPI_DCS_GET_DISPLAY_ID, id, 3);
		pr_info("panel-mot-txd-ili9883c: on-seq readback: 0x0A=%02x(%d) 0x52=%02x%02x(%d) 0x54=%02x(%d) 0x56=%02x(%d) ID=%02x%02x%02x(%d)\n",
			pwr, r1, bl_rb[0], bl_rb[1], r2, ctrl, r3, cabc, r4, id[0], id[1], id[2], r5);

		/* Test 0x15 Short Write with Param for 0x53 0x2C and 0x39 Long Write for 0x53 0x2C */
		{
			u8 test_53_2c[2] = { 0x53, 0x2c };
			u8 test_53_00[2] = { 0x53, 0x00 };
			u8 ctrl2 = 0, ctrl3 = 0, ctrl4 = 0;
			int w = mipi_dsi_dcs_write_buffer(dsi, test_53_2c, 2);
			int r = mipi_dsi_dcs_read(dsi, MIPI_DCS_GET_CONTROL_DISPLAY, &ctrl2, 1);
			mipi_dsi_dcs_write_buffer(dsi, test_53_00, 2);
			mipi_dsi_dcs_read(dsi, MIPI_DCS_GET_CONTROL_DISPLAY, &ctrl3, 1);
			int wl = ili9883c_dcs_write_long(dsi, test_53_2c, 2);
			int rl = mipi_dsi_dcs_read(dsi, MIPI_DCS_GET_CONTROL_DISPLAY, &ctrl4, 1);
			pr_info("panel-mot-txd-ili9883c: 0x15 vs 0x39 test: w15=%d 0x54=%02x(%d), clr=%02x, w39=%d 0x54=%02x(%d)\n",
				w, ctrl2, r, ctrl3, wl, ctrl4, rl);
		}
	}

	pr_info("panel-mot-txd-ili9883c: on-sequence complete (brightness initialized to 1430)\n");
	return 0;
}

static int ili9883c_off(struct ili9883c_panel *ctx)
{
	struct mipi_dsi_device *dsi = ctx->dsi;

	ili9883c_write_seq(dsi, 0xff, 0x98, 0x83, 0x00);
	mipi_dsi_dcs_set_display_off(dsi);
	msleep(20);

	mipi_dsi_dcs_enter_sleep_mode(dsi);
	msleep(85);

	return 0;
}

static int ili9883c_prepare(struct drm_panel *panel)
{
	struct ili9883c_panel *ctx = to_ili9883c_panel(panel);
	int ret;

	if (ctx->prepared)
		return 0;

	pr_info("panel-mot-txd-ili9883c: preparing panel...\n");

	ret = regulator_bulk_enable(ARRAY_SIZE(ctx->supplies), ctx->supplies);
	if (ret < 0) {
		pr_err("panel-mot-txd-ili9883c: failed to enable supplies: %d\n", ret);
		return ret;
	}

	ili9883c_reset(ctx);

	ret = ili9883c_on(ctx);
	if (ret < 0) {
		pr_err("panel-mot-txd-ili9883c: on-seq failed: %d\n", ret);
		return ret;
	}

	ctx->initialized = true;
	ctx->prepared = true;
	pr_info("panel-mot-txd-ili9883c: panel successfully prepared\n");
	return 0;
}

static int ili9883c_enable(struct drm_panel *panel)
{
	struct ili9883c_panel *ctx = to_ili9883c_panel(panel);
	struct mipi_dsi_device *dsi = ctx->dsi;
	int ret;

	if (!ctx->prepared)
		return -EINVAL;

	/* Re-assert Page 0 */
	ili9883c_write_seq(dsi, 0xff, 0x98, 0x83, 0x00);

	/* Re-assert backlight control block and CABC in active video mode */
	ili9883c_write_seq(dsi, 0x53, 0x2c);
	ili9883c_write_seq(dsi, 0x55, 0x02);

	/* Send display on again to ensure display is active after video stream start */
	ret = mipi_dsi_dcs_set_display_on(dsi);
	if (ret < 0)
		pr_warn("panel-mot-txd-ili9883c: enable set_display_on: %d\n", ret);

	{
		u8 bl_msb[3] = { 0x51, 0x05, 0x96 };
		ret = ili9883c_dcs_write_long(dsi, bl_msb, sizeof(bl_msb));
		if (ret < 0)
			pr_warn("panel-mot-txd-ili9883c: enable brightness set failed: %d\n", ret);
	}

	{
		u8 epwr = 0, ectrl = 0, ebl[2] = {0};
		u8 r0b = 0, r0c = 0, r0d = 0, r0e = 0;
		mipi_dsi_dcs_read(dsi, MIPI_DCS_GET_POWER_MODE, &epwr, 1);
		mipi_dsi_dcs_read(dsi, MIPI_DCS_GET_CONTROL_DISPLAY, &ectrl, 1);
		mipi_dsi_dcs_read(dsi, MIPI_DCS_GET_DISPLAY_BRIGHTNESS, ebl, 2);
		mipi_dsi_dcs_read(dsi, 0x0b, &r0b, 1);
		mipi_dsi_dcs_read(dsi, 0x0c, &r0c, 1);
		mipi_dsi_dcs_read(dsi, 0x0d, &r0d, 1);
		mipi_dsi_dcs_read(dsi, 0x0e, &r0e, 1);
		pr_info("panel-mot-txd-ili9883c: enable readback: 0x0A=%02x 0x52=%02x%02x 0x54=%02x 0B=%02x 0C=%02x 0D=%02x 0E=%02x\n",
			epwr, ebl[0], ebl[1], ectrl, r0b, r0c, r0d, r0e);
	}

	pr_info("panel-mot-txd-ili9883c: panel enabled and active (brightness 1430)\n");
	return 0;
}

static int ili9883c_disable(struct drm_panel *panel)
{
	struct ili9883c_panel *ctx = to_ili9883c_panel(panel);

	return ili9883c_off(ctx);
}

static int ili9883c_unprepare(struct drm_panel *panel)
{
	struct ili9883c_panel *ctx = to_ili9883c_panel(panel);

	if (!ctx->prepared)
		return 0;

	gpiod_set_value_cansleep(ctx->reset_gpio, 1);
	regulator_bulk_disable(ARRAY_SIZE(ctx->supplies), ctx->supplies);

	ctx->initialized = false;
	ctx->prepared = false;
	return 0;
}

static const struct drm_display_mode ili9883c_mode_120hz = {
	.clock = 199506,
	.hdisplay = 720,
	.hsync_start = 720 + 26,
	.hsync_end = 720 + 26 + 8,
	.htotal = 720 + 26 + 8 + 20,
	.vdisplay = 1600,
	.vsync_start = 1600 + 516,
	.vsync_end = 1600 + 516 + 2,
	.vtotal = 1600 + 516 + 2 + 30,
	.width_mm = 68,
	.height_mm = 151,
	.type = DRM_MODE_TYPE_DRIVER | DRM_MODE_TYPE_PREFERRED,
};

static const struct drm_display_mode ili9883c_mode_60hz = {
	.clock = 78111,
	.hdisplay = 720,
	.hsync_start = 720 + 26,
	.hsync_end = 720 + 26 + 8,
	.htotal = 720 + 26 + 8 + 20,
	.vdisplay = 1600,
	.vsync_start = 1600 + 50,
	.vsync_end = 1600 + 50 + 2,
	.vtotal = 1600 + 50 + 2 + 30,
	.width_mm = 68,
	.height_mm = 151,
	.type = DRM_MODE_TYPE_DRIVER,
};

static int ili9883c_get_modes(struct drm_panel *panel, struct drm_connector *connector)
{
	struct drm_display_mode *mode;

	mode = drm_mode_duplicate(connector->dev, &ili9883c_mode_120hz);
	if (!mode)
		return -ENOMEM;
	drm_mode_set_name(mode);
	drm_mode_probed_add(connector, mode);

	mode = drm_mode_duplicate(connector->dev, &ili9883c_mode_60hz);
	if (!mode)
		return -ENOMEM;
	drm_mode_set_name(mode);
	drm_mode_probed_add(connector, mode);

	connector->display_info.width_mm = ili9883c_mode_120hz.width_mm;
	connector->display_info.height_mm = ili9883c_mode_120hz.height_mm;
	connector->display_info.bpc = 8;

	return 2;
}

static const struct drm_panel_funcs ili9883c_funcs = {
	.prepare = ili9883c_prepare,
	.enable = ili9883c_enable,
	.disable = ili9883c_disable,
	.unprepare = ili9883c_unprepare,
	.get_modes = ili9883c_get_modes,
};

static int ili9883c_bl_update_status(struct backlight_device *bl)
{
	struct mipi_dsi_device *dsi = bl_get_data(bl);
	struct ili9883c_panel *ctx = mipi_dsi_get_drvdata(dsi);
	u16 brightness = backlight_get_brightness(bl);
	int ret;

	if (!ctx || !ctx->prepared)
		return 0;

	if (bl->props.power || (bl->props.state & (BL_CORE_SUSPENDED | BL_CORE_FBBLANK)))
		brightness = 0;

	/*
	 * mipi_dsi_dcs_set_display_brightness_large sends 16-bit brightness
	 * (DCS 0x51 MSB LSB) via mipi_dsi_device_transfer with MIPI_DSI_MSG_USE_LPM,
	 * preventing DSI FIFO errors (status=4) during video streaming.
	 */
	ret = mipi_dsi_dcs_set_display_brightness_large(dsi, brightness);
	if (ret < 0) {
		pr_err("panel-mot-txd-ili9883c: bl_update_status failed: %d\n", ret);
		return ret;
	}

	return 0;
}

static int ili9883c_bl_get_brightness(struct backlight_device *bl)
{
	return bl->props.brightness;
}

static const struct backlight_ops ili9883c_bl_ops = {
	.update_status = ili9883c_bl_update_status,
	.get_brightness = ili9883c_bl_get_brightness,
};

static struct backlight_device *
ili9883c_create_backlight(struct mipi_dsi_device *dsi)
{
	struct device *dev = &dsi->dev;
	struct backlight_properties props;

	memset(&props, 0, sizeof(props));
	props.type = BACKLIGHT_RAW;
	props.brightness = 1430;
	props.max_brightness = 1430;

	return devm_backlight_device_register(dev, dev_name(dev), dev, dsi,
					      &ili9883c_bl_ops, &props);
}

static int ili9883c_probe(struct mipi_dsi_device *dsi)
{
	struct device *dev = &dsi->dev;
	struct ili9883c_panel *ctx;
	int ret;

	ctx = devm_kzalloc(dev, sizeof(*ctx), GFP_KERNEL);
	if (!ctx)
		return -ENOMEM;

	ctx->dsi = dsi;
	mipi_dsi_set_drvdata(dsi, ctx);

	ctx->supplies[0].supply = "vddio";
	ctx->supplies[1].supply = "avdd";
	ctx->supplies[2].supply = "avee";
	ret = devm_regulator_bulk_get(dev, ARRAY_SIZE(ctx->supplies), ctx->supplies);
	if (ret < 0)
		return dev_err_probe(dev, ret, "Failed to get panel supplies\n");

	ctx->reset_gpio = devm_gpiod_get(dev, "reset", GPIOD_OUT_HIGH);
	if (IS_ERR(ctx->reset_gpio))
		return dev_err_probe(dev, PTR_ERR(ctx->reset_gpio), "Failed to get reset GPIO\n");

	dsi->lanes = 4;
	dsi->format = MIPI_DSI_FMT_RGB888;
	dsi->mode_flags = MIPI_DSI_MODE_VIDEO | MIPI_DSI_MODE_VIDEO_BURST |
			  MIPI_DSI_MODE_LPM;

	drm_panel_init(&ctx->panel, dev, &ili9883c_funcs, DRM_MODE_CONNECTOR_DSI);
	ctx->panel.prepare_prev_first = true;

	ret = drm_panel_of_backlight(&ctx->panel);
	if (ret)
		return ret;

	if (!ctx->panel.backlight) {
		ctx->panel.backlight = ili9883c_create_backlight(dsi);
		if (IS_ERR(ctx->panel.backlight))
			return dev_err_probe(dev, PTR_ERR(ctx->panel.backlight),
					     "Failed to create DCS backlight\n");
	}

	drm_panel_add(&ctx->panel);

	ret = mipi_dsi_attach(dsi);
	if (ret < 0) {
		drm_panel_remove(&ctx->panel);
		return dev_err_probe(dev, ret, "Failed to attach DSI device\n");
	}

	return 0;
}

static void ili9883c_remove(struct mipi_dsi_device *dsi)
{
	struct ili9883c_panel *ctx = mipi_dsi_get_drvdata(dsi);

	mipi_dsi_detach(dsi);
	drm_panel_remove(&ctx->panel);
}

static const struct of_device_id ili9883c_of_match[] = {
	{ .compatible = "mot,txd-ili9883c" },
	{ .compatible = "motorola,fogos-ili9883c" },
	{ /* sentinel */ }
};
MODULE_DEVICE_TABLE(of, ili9883c_of_match);

static struct mipi_dsi_driver ili9883c_driver = {
	.probe = ili9883c_probe,
	.remove = ili9883c_remove,
	.driver = {
		.name = "panel-mot-txd-ili9883c",
		.of_match_table = ili9883c_of_match,
	},
};
module_mipi_dsi_driver(ili9883c_driver);

MODULE_AUTHOR("Prince of Giri & Nura OS Community");
MODULE_DESCRIPTION("DRM Panel Driver for TXD ILI9883C on Motorola Moto G34 5G");
MODULE_LICENSE("GPL");
