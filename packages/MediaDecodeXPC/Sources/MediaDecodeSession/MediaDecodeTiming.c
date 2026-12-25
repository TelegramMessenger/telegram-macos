#include "MediaDecodeInput.h"
#include <libavutil/avstring.h>
#include <libavformat/avformat.h>
#include <math.h>
#include <string.h>
#if !defined(_WIN32)
#include <sys/stat.h>
#endif

typedef struct {
    int fd;
    int64_t size;
    int64_t offset;
    void *context;
    MDInputRead read;
} MDTimingInput;

static int timing_read(void *opaque, uint8_t *buffer, int count) {
    MDTimingInput *input = opaque;
    if (count <= 0 || input->offset >= input->size) return AVERROR_EOF;
    if (count > input->size - input->offset) count = (int)(input->size - input->offset);
    int result;
#if !defined(_WIN32)
    if (!input->read) {
        result = MDFileReadBytes(input->fd, input->offset, buffer, count);
        if (result < 0) return result;
    } else
#endif
    {
        result = MDInputReadBytes(input->read, input->context, input->offset, buffer, FFMIN(count, 512 * 1024));
        if (result < 0 || result > count) return AVERROR(EIO);
    }
    if (result == 0) return AVERROR_EOF;
    input->offset += result;
    return result;
}

static int64_t timing_seek(void *opaque, int64_t offset, int whence) {
    MDTimingInput *input = opaque;
    if (whence == AVSEEK_SIZE) return input->size;
    whence &= ~AVSEEK_FORCE;
    int64_t base;
    if (whence == SEEK_SET) base = 0;
    else if (whence == SEEK_CUR) base = input->offset;
    else if (whence == SEEK_END) base = input->size;
    else return AVERROR(EINVAL);
    int64_t next;
    if (__builtin_add_overflow(base, offset, &next) || next < 0 || next > input->size) return AVERROR(EINVAL);
    input->offset = next;
    return next;
}

static int timing_refuse_io(AVFormatContext *format, AVIOContext **io, const char *url, int flags, AVDictionary **options) {
    (void)format; (void)io; (void)url; (void)flags; (void)options;
    return AVERROR(EPERM);
}

static int32_t timing_codec(enum AVCodecID codec) {
    switch (codec) {
        case AV_CODEC_ID_MPEG4: return 1;
        case AV_CODEC_ID_H264: return 2;
        case AV_CODEC_ID_HEVC: return 3;
        case AV_CODEC_ID_AV1: return 4;
        case AV_CODEC_ID_VP9: return 5;
        case AV_CODEC_ID_VP8: return 6;
        default: return 0;
    }
}

static void read_size(AVFormatContext *format, AVStream *stream, MDMediaFacts *facts) {
    MDMediaInfo shown = {0};
    MDReadDisplay(format, stream, &shown);
    double width = stream->codecpar->width * shown.sampleAspectRatio, height = stream->codecpar->height;
    if (shown.sampleAspectRatio > 100 || width < 1 || width > 32768) width = stream->codecpar->width;
    facts->width = fabs(width * shown.transformA + height * shown.transformC);
    facts->height = fabs(width * shown.transformB + height * shown.transformD);
    if (fabs(shown.transformA * shown.transformD - shown.transformB * shown.transformC) > 0.000000000001 &&
        facts->width >= 1 && facts->height >= 1 && facts->width <= 32768 && facts->height <= 32768) return;
    facts->width = width;
    facts->height = height;
}

static bool has_track_times(const AVFormatContext *format) {
    if (format->iformat != av_find_input_format("mov") || !format->nb_streams) return false;
    for (unsigned int i = 0; i < format->nb_streams; i++) {
        const AVStream *stream = format->streams[i];
        if (stream->disposition & AV_DISPOSITION_ATTACHED_PIC) continue;
        if (stream->codecpar->codec_type != AVMEDIA_TYPE_AUDIO && stream->codecpar->codec_type != AVMEDIA_TYPE_VIDEO) return false;
        if (stream->codecpar->codec_id == AV_CODEC_ID_NONE || stream->time_base.num <= 0 || stream->time_base.den <= 0 ||
            stream->start_time == AV_NOPTS_VALUE || stream->duration <= 0 || stream->nb_frames <= 0) return false;
    }
    return true;
}

static void read_tag(const AVFormatContext *format, const char *const *names, char *text, size_t capacity) {
    const AVDictionaryEntry *found = NULL;
    for (; *names && !found; names++) {
        found = av_dict_get(format->metadata, *names, NULL, 0);
        for (unsigned int i = 0; i < format->nb_streams && !found; i++) {
            if (format->streams[i]->codecpar->codec_type == AVMEDIA_TYPE_AUDIO) found = av_dict_get(format->streams[i]->metadata, *names, NULL, 0);
        }
    }
    av_strlcpy(text, found ? found->value : "", capacity);
}

static bool probe_input(MDTimingInput input, MDMediaFacts *facts, char *title, char *performer, size_t capacity, uint8_t *artwork, int64_t *artworkSize) {
    MDMediaTiming *result = &facts->timing;
    memset(facts, 0, sizeof(*facts));
    AVFormatContext *format = avformat_alloc_context();
    AVIOContext *io = NULL;
    AVDictionary *options = NULL;
    AVDictionary *probe[32] = {0};
    bool success = false;
    uint8_t *buffer = av_malloc(65536);
    if (!format || !buffer) { av_free(buffer); goto done; }
    io = avio_alloc_context(buffer, 65536, 0, &input, timing_read, NULL, timing_seek);
    if (!io) { av_free(buffer); goto done; }
    format->pb = io;
    format->flags |= AVFMT_FLAG_CUSTOM_IO;
    format->io_open = timing_refuse_io;
    format->max_streams = 32;
    if (!MDInputOptions(&options, false)) goto done;
    if (avformat_open_input(&format, NULL, NULL, &options) < 0) goto done;
    if (artwork) {
        for (unsigned int i = 0; i < format->nb_streams && !success; i++) {
            const AVPacket *picture = &format->streams[i]->attached_pic;
            if (!(format->streams[i]->disposition & AV_DISPOSITION_ATTACHED_PIC) || picture->size <= 0 || (size_t)picture->size > capacity) continue;
            memcpy(artwork, picture->data, (size_t)picture->size);
            *artworkSize = picture->size;
            success = true;
        }
        goto done;
    }
    if (capacity || !has_track_times(format)) {
        for (int i = 0; i < 32; i++) {
            av_dict_set(&probe[i], "threads", "1", 0);
            av_dict_set(&probe[i], "thread_type", "0", 0);
        }
        if (avformat_find_stream_info(format, probe) < 0) goto done;
    }
    for (unsigned int i = 0; i < format->nb_streams; i++) {
        AVStream *stream = format->streams[i];
        if ((stream->disposition & AV_DISPOSITION_ATTACHED_PIC) || stream->time_base.num <= 0 || stream->time_base.den <= 0) continue;
        double start = stream->start_time == AV_NOPTS_VALUE ? 0 : stream->start_time * av_q2d(stream->time_base);
        double duration = stream->duration == AV_NOPTS_VALUE ? 0 : fmax(0, stream->duration * av_q2d(stream->time_base));
        if (!isfinite(start) || !isfinite(duration)) continue;
        if (stream->codecpar->codec_type == AVMEDIA_TYPE_AUDIO && !result->hasAudio) {
            result->hasAudio = true;
            result->audioStart = start;
            result->audioDuration = duration;
        } else if (stream->codecpar->codec_type == AVMEDIA_TYPE_VIDEO && !result->hasVideo) {
            result->hasVideo = true;
            result->videoStart = start;
            result->videoDuration = duration;
            result->videoCodec = timing_codec(stream->codecpar->codec_id);
            if (!capacity) continue;
            read_size(format, stream, facts);
            AVRational rate = av_guess_frame_rate(format, stream, NULL);
            if (rate.den > 0) facts->frameRate = av_q2d(rate);
        }
    }
    if (format->duration > 0) facts->duration = (double)format->duration / AV_TIME_BASE;
    if (capacity) {
        read_tag(format, (const char *const[]){"title", NULL}, title, capacity);
        read_tag(format, (const char *const[]){"artist", "album_artist", "composer", NULL}, performer, capacity);
    }
    success = result->hasAudio || result->hasVideo;
done:
    for (int i = 0; i < 32; i++) av_dict_free(&probe[i]);
    av_dict_free(&options);
    avformat_close_input(&format);
    if (io) av_freep(&io->buffer);
    avio_context_free(&io);
    return success;
}

static bool probe_timing(MDTimingInput input, MDMediaTiming *result) {
    MDMediaFacts facts;
    bool success = probe_input(input, &facts, NULL, NULL, 0, NULL, NULL);
    *result = facts.timing;
    return success;
}

#if !defined(_WIN32)
bool MDProbeTiming(int fd, MDMediaTiming *result) {
    struct stat info;
    if (!result || fd < 0 || fstat(fd, &info) != 0 || !S_ISREG(info.st_mode) || info.st_size <= 0 || info.st_size > 68719476736LL) return false;
    return probe_timing((MDTimingInput){.fd = fd, .size = info.st_size}, result);
}
#endif

bool MDProbeInputTiming(void *context, int64_t size, MDInputRead read, MDMediaTiming *result) {
    if (!context || !read || !result || size <= 0 || size > INT64_C(68719476736)) return false;
    return probe_timing((MDTimingInput){.fd = -1, .size = size, .context = context, .read = read}, result);
}

bool MDProbeInput(void *context, int64_t size, MDInputRead read, MDMediaFacts *result, char *title, char *performer, size_t capacity) {
    if (!context || !read || !result || !title || !performer || !capacity || size <= 0 || size > INT64_C(68719476736)) return false;
    return probe_input((MDTimingInput){.fd = -1, .size = size, .context = context, .read = read}, result, title, performer, capacity, NULL, NULL);
}

int64_t MDProbeArtwork(void *context, int64_t size, MDInputRead read, uint8_t *destination, size_t capacity) {
    if (!context || !read || !destination || !capacity || size <= 0 || size > INT64_C(68719476736)) return 0;
    MDMediaFacts facts;
    int64_t count = 0;
    return probe_input((MDTimingInput){.fd = -1, .size = size, .context = context, .read = read}, &facts, NULL, NULL, capacity, destination, &count) ? count : 0;
}
