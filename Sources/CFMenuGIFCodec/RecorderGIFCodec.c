// SPDX-License-Identifier: PolyForm-Strict-1.0.0
// Copyright (c) 2026 ClankerFarm

#include "include/RecorderGIFCodec.h"
#include "vendor/cgif/cgif_raw.h"
#include <stdlib.h>
#include <string.h>

typedef struct {
    uint8_t *data;
    size_t length;
    size_t capacity;
} RecorderGIFBuffer;

static int recorder_gif_write(void *context, const uint8_t *bytes, const size_t count) {
    RecorderGIFBuffer *buf = (RecorderGIFBuffer *)context;
    if (count == 0) return 0;
    if (buf->length + count > buf->capacity) {
        size_t next = buf->capacity ? buf->capacity * 2 : 16384;
        while (next < buf->length + count) next *= 2;
        uint8_t *grown = (uint8_t *)realloc(buf->data, next);
        if (!grown) return -1;
        buf->data = grown;
        buf->capacity = next;
    }
    memcpy(buf->data + buf->length, bytes, count);
    buf->length += count;
    return 0;
}

uint8_t *RecorderGIFCodecEncode(const uint8_t *pixels, const uint8_t *previous,
    size_t pixelCount, uint32_t width, uint32_t height,
    const uint8_t *palette, size_t paletteBytes, size_t *outputLength) {
    if (!pixels || !palette || !outputLength || width == 0 || height == 0 ||
        width > UINT16_MAX || height > UINT16_MAX || paletteBytes < 3 || paletteBytes % 3 != 0) {
        return NULL;
    }

    size_t colorCount = paletteBytes / 3;
    if (colorCount > 255) return NULL;
    uint16_t tableSize = 2;
    size_t neededColors = previous ? colorCount + 1 : colorCount;
    while (tableSize < neededColors && tableSize < 256) tableSize *= 2;
    if (tableSize < neededColors) return NULL;

    uint8_t *lct = (uint8_t *)calloc((size_t)tableSize, 3);
    if (!lct) return NULL;
    memcpy(lct, palette, paletteBytes);

    uint8_t *framePixels = (uint8_t *)malloc(pixelCount);
    if (!framePixels) {
        free(lct);
        return NULL;
    }

    uint8_t transIndex = (uint8_t)colorCount;
    if (previous) {
        for (size_t i = 0; i < pixelCount; ++i) {
            framePixels[i] = (pixels[i] == previous[i]) ? transIndex : pixels[i];
        }
    } else {
        memcpy(framePixels, pixels, pixelCount);
    }

    RecorderGIFBuffer out = { NULL, 0, 0 };
    CGIFRaw_Config cfg;
    memset(&cfg, 0, sizeof(cfg));
    cfg.pWriteFn = recorder_gif_write;
    cfg.pContext = &out;
    cfg.pGCT = lct;
    cfg.sizeGCT = tableSize;
    cfg.width = (uint16_t)width;
    cfg.height = (uint16_t)height;
    cfg.attrFlags = CGIF_RAW_ATTR_IS_ANIMATED;

    CGIFRaw *gif = cgif_raw_newgif(&cfg);
    if (!gif) {
        free(framePixels);
        free(lct);
        free(out.data);
        return NULL;
    }

    CGIFRaw_FrameConfig fcfg;
    memset(&fcfg, 0, sizeof(fcfg));
    fcfg.pImageData = framePixels;
    fcfg.width = (uint16_t)width;
    fcfg.height = (uint16_t)height;
    fcfg.disposalMethod = DISPOSAL_METHOD_LEAVE;
    if (previous) {
        fcfg.attrFlags = CGIF_RAW_FRAME_ATTR_HAS_TRANS;
        fcfg.transIndex = transIndex;
    }

    cgif_result addRes = cgif_raw_addframe(gif, &fcfg);
    cgif_result closeRes = cgif_raw_close(gif);
    free(framePixels);
    free(lct);

    if (addRes != CGIF_OK || closeRes != CGIF_OK || out.length == 0) {
        free(out.data);
        return NULL;
    }
    *outputLength = out.length;
    return out.data;
}
