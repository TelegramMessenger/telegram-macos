#pragma once

#include "CallsRemoteVideo.hpp"
#include "modules/video_coding/include/video_error_codes.h"
#include <xpc/xpc.h>
#include <cmath>

namespace calls::video {

inline bool getReplyStatus(xpc_object_t reply, int32_t &status) {
    if (!reply || xpc_get_type(reply) != XPC_TYPE_DICTIONARY || xpc_dictionary_get_uint64(reply, "version") != 1) return false;
    auto value = xpc_dictionary_get_value(reply, "status");
    auto frame = xpc_dictionary_get_value(reply, "frame");
    if (!value || xpc_get_type(value) != XPC_TYPE_INT64 || !frame || xpc_get_type(frame) != XPC_TYPE_BOOL) return false;
    auto code = xpc_int64_get_value(value);
    switch (code) {
        case WEBRTC_VIDEO_CODEC_OK:
        case WEBRTC_VIDEO_CODEC_OK_REQUEST_KEYFRAME:
            if (!xpc_bool_get_value(frame)) return false;
            break;
        case WEBRTC_VIDEO_CODEC_NO_OUTPUT:
        case WEBRTC_VIDEO_CODEC_ERROR:
        case WEBRTC_VIDEO_CODEC_MEMORY:
        case WEBRTC_VIDEO_CODEC_ERR_PARAMETER:
        case WEBRTC_VIDEO_CODEC_TIMEOUT:
        case WEBRTC_VIDEO_CODEC_UNINITIALIZED:
            if (xpc_bool_get_value(frame)) return false;
            break;
        default:
            return false;
    }
    status = int32_t(code);
    return true;
}

inline void putColor(xpc_object_t object, const webrtc::ColorSpace *color) {
    if (!color) return;
    const uint8_t fields[] = {uint8_t(color->primaries()), uint8_t(color->transfer()), uint8_t(color->matrix()), uint8_t(color->range()), uint8_t(color->chroma_siting_horizontal()), uint8_t(color->chroma_siting_vertical())};
    xpc_dictionary_set_data(object, "color", fields, sizeof(fields));
    if (auto hdr = color->hdr_metadata()) {
        const double fields[] = {hdr->mastering_metadata.primary_r.x, hdr->mastering_metadata.primary_r.y, hdr->mastering_metadata.primary_g.x, hdr->mastering_metadata.primary_g.y, hdr->mastering_metadata.primary_b.x, hdr->mastering_metadata.primary_b.y, hdr->mastering_metadata.white_point.x, hdr->mastering_metadata.white_point.y, hdr->mastering_metadata.luminance_max, hdr->mastering_metadata.luminance_min, double(hdr->max_content_light_level), double(hdr->max_frame_average_light_level)};
        xpc_dictionary_set_data(object, "hdr", fields, sizeof(fields));
    }
}

inline bool getColor(xpc_object_t object, absl::optional<webrtc::ColorSpace> &color) {
    if (!xpc_dictionary_get_value(object, "color")) return true;
    size_t size = 0;
    auto fields = static_cast<const uint8_t *>(xpc_dictionary_get_data(object, "color", &size));
    if (!fields || size != 6) return false;
    webrtc::ColorSpace value;
    if (!value.set_primaries_from_uint8(fields[0]) || !value.set_transfer_from_uint8(fields[1]) || !value.set_matrix_from_uint8(fields[2]) || !value.set_range_from_uint8(fields[3]) || !value.set_chroma_siting_horizontal_from_uint8(fields[4]) || !value.set_chroma_siting_vertical_from_uint8(fields[5])) return false;
    if (xpc_dictionary_get_value(object, "hdr")) {
        auto data = xpc_dictionary_get_data(object, "hdr", &size);
        if (!data || size != 12 * sizeof(double)) return false;
        double h[12];
        memcpy(h, data, sizeof(h));
        for (double number : h) if (!std::isfinite(number) || number < 0 || number > 65535) return false;
        webrtc::HdrMetadata hdr;
        hdr.mastering_metadata.primary_r.x = h[0];
        hdr.mastering_metadata.primary_r.y = h[1];
        hdr.mastering_metadata.primary_g.x = h[2];
        hdr.mastering_metadata.primary_g.y = h[3];
        hdr.mastering_metadata.primary_b.x = h[4];
        hdr.mastering_metadata.primary_b.y = h[5];
        hdr.mastering_metadata.white_point.x = h[6];
        hdr.mastering_metadata.white_point.y = h[7];
        hdr.mastering_metadata.luminance_max = h[8];
        hdr.mastering_metadata.luminance_min = h[9];
        hdr.max_content_light_level = h[10];
        hdr.max_frame_average_light_level = h[11];
        if (!hdr.Validate()) return false;
        value.set_hdr_metadata(&hdr);
    }
    color = value;
    return true;
}

}
