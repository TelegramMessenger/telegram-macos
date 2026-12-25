struct CabacSteps {
    SWelsCabacCtx next[2][128];
    uint8_t shifts[512];

    CabacSteps() {
        for (int symbol = 0; symbol < 128; symbol++) {
            const uint8_t state = symbol & 63, likely = symbol >> 6;
            next[0][symbol] = {g_kuiStateTransTable[state][1], likely};
            next[1][symbol] = {g_kuiStateTransTable[state][0], (uint8_t)(state ? likely : !likely)};
        }
        for (int range = 0; range < 512; range++) shifts[range] = range < 256 ? g_kRenormTable256[range] : 0;
    }
};

static const CabacSteps cabac_steps;

struct CabacReader {
    const PWelsCabacDecEngine engine;
    uint64_t offset;
    uint32_t range;
    int32_t left;
    int32_t error = ERR_NONE;

    explicit CabacReader(PWelsCabacDecEngine engine) : engine(engine), offset(engine->uiOffset), range((uint32_t)engine->uiRange), left(engine->iBitsLeft) {}

    int32_t finish() {
        engine->uiOffset = offset;
        engine->uiRange = range;
        engine->iBitsLeft = left;
        return error;
    }

    void refill() {
        uint32_t value = 0;
        int32_t count = 0;
        const int32_t result = Read32BitsCabac(engine, value, count);
        offset = offset << count | value;
        left += count;
        if (result != ERR_NONE) {
            error = result;
            offset = 0;
            left = 32;
        }
    }

    uint32_t bin(SWelsCabacCtx &context) {
        const uint32_t state = context.uiState, likely = context.uiMPS, low = g_kuiCabacRangeLps[state][range >> 6 & 3], high = range - low;
        const uint64_t rest = offset - ((uint64_t)high << left), is_high = 0 - (rest >> 63);
        offset = rest + (((uint64_t)high << left) & is_high);
        range = low + ((high - low) & (uint32_t)is_high);
        const uint32_t is_low = (uint32_t)is_high + 1;
        context = cabac_steps.next[is_low][state | likely << 6];
        const int32_t shift = cabac_steps.shifts[range];
        range <<= shift;
        left -= shift;
        if (left < 0) refill();
        return likely ^ is_low;
    }

    uint32_t bypass() {
        if (left <= 0) refill();
        left--;
        const uint64_t bound = (uint64_t)range << left, rest = offset - bound, is_high = 0 - (rest >> 63);
        offset = rest + (bound & is_high);
        return (uint32_t)is_high + 1;
    }

    int32_t unary(SWelsCabacCtx &first, SWelsCabacCtx &next) {
        int32_t ones = 0;
        while (error == ERR_NONE && bin(ones > 0 ? next : first)) ones++;
        return ones;
    }

    int32_t beyond(int32_t most, int32_t width) {
        int32_t prefix = 0, suffix = 0;
        while (width < 16 && bypass()) prefix += 1 << width++;
        if (width == 16) {
            error = error != ERR_NONE ? error : GENERATE_ERROR_NO(ERR_LEVEL_MB_DATA, ERR_CABAC_UNEXPECTED_VALUE);
            return 0;
        }
        while (width-- > 0) suffix = suffix << 1 | (int32_t)bypass();
        return most + prefix + suffix;
    }

    int32_t level(SWelsCabacCtx &context) {
        int32_t ones = 0;
        while (ones < 13 && bin(context)) ones++;
        return ones < 13 ? ones : beyond(13, 0);
    }

    int32_t motion(PWelsCabacCtx contexts) {
        int32_t ones = 0;
        while (ones < 8 && bin(contexts[ones < 3 ? ones : 3])) ones++;
        return ones < 8 ? ones : beyond(8, 3);
    }
};

static int32_t ReadBinCabac (PWelsCabacDecEngine engine, PWelsCabacCtx context, uint32_t &value) {
    CabacReader reader(engine);
    value = reader.bin(*context);
    return reader.finish();
}

static int32_t ReadUnaryCabac (PWelsCabacDecEngine engine, PWelsCabacCtx contexts, int32_t next, uint32_t &value) {
    CabacReader reader(engine);
    value = (uint32_t)reader.unary(contexts[0], contexts[next]);
    return reader.finish();
}

static int32_t ReadMotionCabac (PWelsCabacDecEngine engine, PWelsCabacCtx contexts, uint32_t, uint32_t &value) {
    CabacReader reader(engine);
    value = (uint32_t)reader.motion(contexts);
    return reader.finish();
}

template <bool is_large>
static int32_t read_coefficients(CabacReader &reader, PWelsCabacCtx contexts, int32_t property, int32_t *places, int32_t *levels) {
    const PWelsCabacCtx map = contexts + (is_large ? NEW_CTX_OFFSET_MAP_8x8 : NEW_CTX_OFFSET_MAP) + g_kBlockCat2CtxOffsetMap[property];
    const PWelsCabacCtx last = contexts + (is_large ? NEW_CTX_OFFSET_LAST_8x8 : NEW_CTX_OFFSET_LAST) + g_kBlockCat2CtxOffsetLast[property];
    const PWelsCabacCtx one = contexts + (is_large ? NEW_CTX_OFFSET_ONE_8x8 : NEW_CTX_OFFSET_ONE) + g_kBlockCat2CtxOffsetOne[property];
    const PWelsCabacCtx more = contexts + (is_large ? NEW_CTX_OFFSET_ABS_8x8 : NEW_CTX_OFFSET_ABS) + g_kBlockCat2CtxOffsetAbs[property];
    const int32_t end = g_kMaxPos[property], most_large = g_kMaxC2[property];
    int32_t count = 0, place = 0;
    for (; place < end; place++) {
        if (!reader.bin(map[is_large ? g_kuiIdx2CtxSignificantCoeffFlag8x8[place] : place])) continue;
        places[count++] = place;
        if (reader.bin(last[is_large ? g_kuiIdx2CtxLastSignificantCoeffFlag8x8[place] : place])) break;
    }
    if (place == end) places[count++] = end;
    int32_t ones = 1, large = 0;
    for (int32_t index = count - 1; index >= 0; index--) {
        int32_t level = 1;
        if (reader.bin(one[ones])) {
            level = 2 + reader.level(more[large]);
            large = WELS_MIN(large + 1, most_large);
            ones = 0;
        } else if (ones > 0) {
            ones = WELS_MIN(ones + 1, 4);
        }
        levels[index] = reader.bypass() ? -level : level;
    }
    return count;
}

static bool has_coefficients(CabacReader &reader, PWelsNeighAvail neighbours, const uint8_t *counts, int32_t block, int32_t property, PWelsDecoderContext context) {
    const PDqLayer layer = context->pCurDqLayer;
    const uint32_t *types = layer->pDec->pMbType;
    const int32_t current = layer->iMbXyIndex, above = current - layer->iMbWidth, before = current - 1;
    const bool is_intra = !!IS_INTRA(types[current]);
    bool top = is_intra, left = is_intra;
    const PWelsCabacCtx flags = context->pCabacCtx + NEW_CTX_OFFSET_CBF + g_kBlockCat2CtxOffsetCBF[property];
    if (property == I16_LUMA_DC || property == CHROMA_DC_U || property == CHROMA_DC_V) {
        uint16_t *coded = layer->pCbfDc;
        if (neighbours->iTopAvail) top = types[above] == MB_TYPE_INTRA_PCM || (coded[above] >> property & 1);
        if (neighbours->iLeftAvail) left = types[before] == MB_TYPE_INTRA_PCM || (coded[before] >> property & 1);
        const bool has = reader.bin(flags[left + 2 * top]);
        coded[current] |= has << property;
        return has;
    }
    const uint8_t *count = counts + g_kCacheNzcScanIdx[block];
    if (count[-8] != 0xff) top = count[-8] > 0;
    if (count[-1] != 0xff) left = count[-1] > 0;
    return reader.bin(flags[left + 2 * top]);
}

int32_t ParseResidualBlockCabac8x8 (PWelsNeighAvail, uint8_t *counts, SBitStringAux *, int32_t block, int32_t, const uint8_t *scan, int32_t property, short *coefficients, uint8_t scale, PWelsDecoderContext context) {
    int32_t matrix = 0, places[64], levels[64];
    GetMbResProperty(&matrix, &property, false);
    const uint16_t *factors = context->bUseScalingList ? context->pDequant_coeff8x8[matrix - 6][scale] : g_kuiDequantCoeff8x8[scale];
    CabacReader reader(context->pCabacDecEngine);
    const int32_t count = read_coefficients<true>(reader, context->pCabacCtx, property, places, levels);
    WELS_READ_VERIFY(reader.finish());
    for (int corner = 0; corner < 4; corner++) counts[g_kCacheNzcScanIdx[block + corner]] = (uint8_t)count;
    const int32_t up = scale / 6 - 6, down = -up, round = down > 0 ? 1 << (down - 1) : 0;
    for (int32_t index = 0; index < count; index++) {
        const int32_t place = scan[places[index]], product = levels[index] * factors[place];
        coefficients[place] = (int16_t)(down > 0 ? (product + round) >> down : product * (1 << up));
    }
    return ERR_NONE;
}

int32_t ParseResidualBlockCabac (PWelsNeighAvail neighbours, uint8_t *counts, SBitStringAux *, int32_t block, int32_t, const uint8_t *scan, int32_t property, short *coefficients, uint8_t scale, PWelsDecoderContext context) {
    int32_t matrix = 0, places[16], levels[16], count = 0;
    GetMbResProperty(&matrix, &property, false);
    CabacReader reader(context->pCabacDecEngine);
    if (has_coefficients(reader, neighbours, counts, block, property, context)) count = read_coefficients<false>(reader, context->pCabacCtx, property, places, levels);
    WELS_READ_VERIFY(reader.finish());
    counts[g_kCacheNzcScanIdx[block]] = (uint8_t)count;
    if (count == 0) return ERR_NONE;
    const bool has_lists = context->bUseScalingList;
    const uint16_t *factors = has_lists ? context->pDequant_coeff4x4[matrix][scale] : g_kuiDequantCoeff[scale];
    if (property == I16_LUMA_DC) {
        for (int32_t index = 0; index < count; index++) coefficients[scan[places[index]]] = (int16_t)levels[index];
        WelsLumaDcDequantIdct(coefficients, scale, context);
    } else if (property == CHROMA_DC_U || property == CHROMA_DC_V) {
        for (int32_t index = 0; index < count; index++) coefficients[scan[places[index]]] = (int16_t)levels[index];
        WelsChromaDcIdct(coefficients);
        for (int32_t index = 0; index < 4; index++) {
            int16_t &value = coefficients[scan[index]];
            value = (int16_t)(has_lists ? value * ((int64_t)factors[0] << scale / 6) >> 5 : (int64_t)value * factors[0] >> 1);
        }
    } else if (has_lists) {
        for (int32_t index = 0; index < count; index++) {
            const int32_t place = scan[places[index]];
            coefficients[place] = (int16_t)((levels[index] * ((int64_t)factors[place] << scale / 6) + 8) >> 4);
        }
    } else {
        for (int32_t index = 0; index < count; index++) {
            const int32_t place = scan[places[index]];
            coefficients[place] = (int16_t)(levels[index] * factors[place & 7]);
        }
    }
    return ERR_NONE;
}
