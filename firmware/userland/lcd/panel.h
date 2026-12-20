/* The factory timing and colour conversion of the 480 x 272 panel. */
#ifndef DOORVIEW_PANEL_H
#define DOORVIEW_PANEL_H

#include "gk_api_vo.h"

#define LCD_WIDTH 480
#define LCD_HEIGHT 272
#define LCD_VPSS_CHANNEL 2

#define LCD_ATTRIBUTES(bg)                                                                                             \
    {                                                                                                                  \
        .u32BgColor = (bg), .enIntfType = VO_INTF_LCD_8BIT, .enIntfSync = VO_OUTPUT_USER,                              \
        .stSyncInfo = {                                                                                                \
            .bSynm = GK_TRUE,                                                                                          \
            .bIop = GK_TRUE,                                                                                           \
            .u8Intfb = 1,                                                                                              \
            .u16Vact = LCD_HEIGHT,                                                                                     \
            .u16Vbb = 15,                                                                                              \
            .u16Vfb = 9,                                                                                               \
            .u16Hact = LCD_WIDTH,                                                                                      \
            .u16Hbb = 65,                                                                                              \
            .u16Hfb = 7,                                                                                               \
            .u16Hmid = 1,                                                                                              \
            .u16Bvact = LCD_HEIGHT,                                                                                    \
            .u16Bvbb = 14,                                                                                             \
            .u16Bvfb = 9,                                                                                              \
            .u16Hpw = 1,                                                                                               \
            .u16Vpw = 1,                                                                                               \
        },                                                                                                             \
    }

#define LCD_CLOCK                                                                                                      \
    {                                                                                                                  \
        .stUserIntfSyncAttr = { \
        .enClkSource = VO_CLK_SOURCE_LCDMCLK, \
        .u32LcdMClkDiv = 0x001ef73d, \
    }, \
    .u32PreDiv = 1, \
    .u32DevDiv = 3,                                                                                      \
    }

#define LCD_LAYER                                                                                                      \
    {                                                                                                                  \
        .stDispRect = { .u32Width = LCD_WIDTH, .u32Height = LCD_HEIGHT },                                              \
        .stImageSize = { .u32Width = LCD_WIDTH, .u32Height = LCD_HEIGHT }, .u32DispFrmRt = 30,                         \
        .enPixFormat = PIXEL_FORMAT_YVU_SEMIPLANAR_420, .enDstDynamicRange = DYNAMIC_RANGE_SDR8,                       \
    }

#define LCD_CSC                                                                                                        \
    {                                                                                                                  \
        .enCscMatrix = VO_CSC_MATRIX_BT601_TO_RGB_PC, .u32Luma = 50, .u32Contrast = 50, .u32Hue = 50,                  \
        .u32Satuature = 50,                                                                                            \
    }

#define LCD_CHANNEL                                                                                                    \
    {                                                                                                                  \
        .stRect = { .u32Width = LCD_WIDTH, .u32Height = LCD_HEIGHT },                                                  \
    }

#endif
