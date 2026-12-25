extern "C" void playback_h264_weigh(uint8_t *pixels, const uint8_t *other, int32_t stride, int32_t width, int32_t height, int32_t weight, int32_t other_weight, int32_t round, int32_t shift, int32_t offset);
extern "C" void playback_h264_average(uint8_t *pixels, const uint8_t *other, int32_t stride, int32_t width, int32_t height);

static void WeightPrediction (PDqLayer layer, sMCRefMember* block, int32_t list, int32_t reference, int32_t width, int32_t height) {
    const auto &table = *layer->pPredWeightTable;
    const auto &weights = table.sPredList[list];
    const int32_t luma = table.uiLumaLog2WeightDenom, chroma = table.uiChromaLog2WeightDenom;
    playback_h264_weigh(block->pDstY, block->pDstY, block->iDstLineLuma, width, height, weights.iLumaWeight[reference], 0, 1 << luma >> 1, luma, weights.iLumaOffset[reference]);
    for (int plane = 0; plane < 2; plane++) {
        uint8_t *pixels = plane ? block->pDstV : block->pDstU;
        playback_h264_weigh(pixels, pixels, block->iDstLineChroma, width / 2, height / 2, weights.iChromaWeight[reference][plane], 0, 1 << chroma >> 1, chroma, weights.iChromaOffset[reference][plane]);
    }
}

static void BiWeightPrediction (PDqLayer layer, sMCRefMember* block, sMCRefMember* other, int32_t reference, int32_t other_reference, bool is_explicit, int32_t width, int32_t height) {
    const auto &table = *layer->pPredWeightTable;
    const auto &weights = table.sPredList[LIST_0], &other_weights = table.sPredList[LIST_1];
    const int32_t luma = table.uiLumaLog2WeightDenom, chroma = table.uiChromaLog2WeightDenom;
    int32_t weight = 0, other_weight = 0, offset = 0;
    if (is_explicit) {
        weight = weights.iLumaWeight[reference];
        other_weight = other_weights.iLumaWeight[other_reference];
        offset = (weights.iLumaOffset[reference] + other_weights.iLumaOffset[other_reference] + 1) >> 1;
    } else {
        weight = table.iImplicitWeight[reference][other_reference];
        other_weight = 64 - weight;
    }
    playback_h264_weigh(block->pDstY, other->pDstY, block->iDstLineLuma, width, height, weight, other_weight, 1 << luma, luma + 1, offset);
    for (int plane = 0; plane < 2; plane++) {
        if (is_explicit) {
            weight = weights.iChromaWeight[reference][plane];
            other_weight = other_weights.iChromaWeight[other_reference][plane];
            offset = (weights.iChromaOffset[reference][plane] + other_weights.iChromaOffset[other_reference][plane] + 1) >> 1;
        }
        playback_h264_weigh(plane ? block->pDstV : block->pDstU, plane ? other->pDstV : other->pDstU, block->iDstLineChroma, width / 2, height / 2, weight, other_weight, 1 << chroma, chroma + 1, offset);
    }
}

static void BiPrediction (PDqLayer, sMCRefMember* block, sMCRefMember* other, int32_t width, int32_t height) {
    playback_h264_average(block->pDstY, other->pDstY, block->iDstLineLuma, width, height);
    playback_h264_average(block->pDstU, other->pDstU, block->iDstLineChroma, width / 2, height / 2);
    playback_h264_average(block->pDstV, other->pDstV, block->iDstLineChroma, width / 2, height / 2);
}
