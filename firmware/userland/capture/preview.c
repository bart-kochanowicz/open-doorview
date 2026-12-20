/* Included by first-snap. Channel 0 remains the noise reference, 1 supplies JPEGs, 2 feeds VO directly. */
static const MPP_CHN_S lcd_source = { .enModId = MOD_ID_VPSS, .s32DevId = VPSS_GROUP, .s32ChnId = LCD_VPSS_CHANNEL };
static const MPP_CHN_S lcd_destination = { .enModId = MOD_ID_VO, .s32DevId = 0, .s32ChnId = 0 };
static int lcd_scaler, lcd_device, lcd_video, lcd_output, lcd_bound;

static void stop_lcd(void)
{
    if (lcd_bound)
        step("unbind lcd", p_GK_API_SYS_UnBind(&lcd_source, &lcd_destination));
    if (lcd_output)
        step("disable lcd channel", GK_API_VO_DisableChn(0, 0));
    if (lcd_video)
        step("disable lcd layer", GK_API_VO_DisableVideoLayer(0));
    if (lcd_device)
        step("disable lcd device", GK_API_VO_Disable(0));
    if (lcd_scaler)
        step("disable lcd scaler", p_GK_API_VPSS_DisableChn(VPSS_GROUP, LCD_VPSS_CHANNEL));
}

static int start_lcd(void)
{
    /* Sensor startup overlaps the pin checks. Never drive the panel until the shell has verified every pin. */
    for (int wait = 0; syscall(__NR_access, "preview.pins", 0); ++wait) {
        if (wait >= 80 || !syscall(__NR_access, "preview.stop", 0))
            return 1;
        syscall(__NR_poll, NULL, 0, 10);
    }
    VPSS_CHN_ATTR_S channel = {
        .enChnMode = VPSS_CHN_MODE_USER,
        .u32Width = LCD_WIDTH,
        .u32Height = LCD_HEIGHT,
        .enVideoFormat = VIDEO_FORMAT_LINEAR,
        .enPixelFormat = PIXEL_FORMAT_YVU_SEMIPLANAR_420,
        .enDynamicRange = DYNAMIC_RANGE_SDR8,
        .enCompressMode = COMPRESS_MODE_NONE,
        .stFrameRate = { .s32SrcFrameRate = -1, .s32DstFrameRate = -1 },
    };
    static VO_PUB_ATTR_S lcd_attributes = LCD_ATTRIBUTES(0);
    static VO_USER_INTFSYNC_INFO_S lcd_clock = LCD_CLOCK;
    static const VO_VIDEO_LAYER_ATTR_S lcd_layer = LCD_LAYER;
    static const VO_CHN_ATTR_S lcd_channel = LCD_CHANNEL;
    VO_CSC_S colour = LCD_CSC;
    if (night)
        colour.u32Satuature = 0;
    long result;
    if ((result = p_GK_API_VPSS_SetChnAttr(VPSS_GROUP, LCD_VPSS_CHANNEL, &channel)) ||
        (result = p_GK_API_VPSS_EnableChn(VPSS_GROUP, LCD_VPSS_CHANNEL))) {
        step("lcd scaler", result);
        return 1;
    }
    lcd_scaler = 1;
    if ((result = GK_API_VO_SetPubAttr(0, &lcd_attributes)) || (result = GK_API_VO_SetDevFrameRate(0, 30)) ||
        (result = GK_API_VO_SetUserIntfSyncInfo(0, &lcd_clock)) || (result = GK_API_VO_Enable(0))) {
        step("lcd device", result);
        return 1;
    }
    lcd_device = 1;
    if ((result = GK_API_VO_SetVideoLayerAttr(0, &lcd_layer)) || (result = GK_API_VO_EnableVideoLayer(0))) {
        step("lcd layer", result);
        return 1;
    }
    lcd_video = 1;
    if ((result = GK_API_VO_SetVideoLayerCSC(0, &colour)) || (result = GK_API_VO_SetChnAttr(0, 0, &lcd_channel)) ||
        (result = GK_API_VO_EnableChn(0, 0))) {
        step("lcd channel", result);
        return 1;
    }
    lcd_output = 1;
    if ((result = GK_API_VO_ShowChn(0, 0)) || (result = p_GK_API_SYS_Bind(&lcd_source, &lcd_destination))) {
        step("bind lcd", result);
        return 1;
    }
    lcd_bound = 1;
    step("lcd bound", 0);
    return 0;
}

/* Once the light has settled there is no need to encode 30 JPEGs a second. VO keeps the full sensor rate. */
static void slow_jpeg(void)
{
    VENC_CHN_PARAM_S parameters;
    long result = p_GK_API_VENC_GetChnParam(VENC_CHANNEL, &parameters);
    if (!result) {
        parameters.stFrameRate.s32SrcFrmRate = fps;
        parameters.stFrameRate.s32DstFrmRate = 4;
        result = p_GK_API_VENC_SetChnParam(VENC_CHANNEL, &parameters);
    }
    step("jpeg rate", result);
}

/* The first picture needs a fast manual correction. Let AE follow changes during a longer view. */
static void follow_exposure(void)
{
    ISP_EXPOSURE_ATTR_S attributes;
    long result = p_GK_API_ISP_GetExposureAttr(VI_PIPE_ID, &attributes);
    if (!result) {
        attributes.enOpType = OP_TYPE_AUTO;
        result = p_GK_API_ISP_SetExposureAttr(VI_PIPE_ID, &attributes);
    }
    step("automatic exposure", result);
}

/* Same clock and 32-bit native millisecond count as sys_now_ms in doorview-mqtt. */
static int write_timestamp(int fd)
{
    struct timespec32 now;
    if (syscall(__NR_clock_gettime, CLOCK_MONOTONIC, &now))
        return 1;
    GK_U32 stamp = (GK_U32)now.seconds * 1000u + (GK_U32)now.nanoseconds / 1000000u;
    return syscall(__NR_write, fd, &stamp, sizeof(stamp)) != sizeof(stamp);
}
