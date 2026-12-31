// The two jobs that FFmpeg's command line does in the Windows and Android versions, written on FFmpeg's libraries,
// because an iPhone app cannot start a separate ffmpeg program.
#include "media.h"
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/audio_fifo.h>
#include <libavutil/channel_layout.h>
#include <libavutil/opt.h>
#include <libswresample/swresample.h>
#include <stdio.h>

#define TRY(x) do { if ((r = (x)) < 0) goto end; } while (0)

static int finish(int r, char *err, int n) {
    if (r >= 0) return 0;
    if (r == AVERROR(ENOSPC)) snprintf(err, n, "No space left on device");
    else av_strerror(r, err, n);
    return -1;
}

static void tag(AVFormatContext *o, const char *title, const char *artist) {
    if (title && *title) av_dict_set(&o->metadata, "title", title, 0);
    if (artist && *artist) av_dict_set(&o->metadata, "artist", artist, 0);
}

static int open_in(AVFormatContext **c, const char *path) {
    int r = avformat_open_input(c, path, NULL, NULL);
    return r < 0 ? r : avformat_find_stream_info(*c, NULL);
}

typedef struct { AVFormatContext *in; int from, to; AVPacket *p; int64_t at; int over; } Source;

static int pull(Source *s, AVFormatContext *o) {
    int r;
    while ((r = av_read_frame(s->in, s->p)) >= 0) {
        if (s->p->stream_index != s->from) { av_packet_unref(s->p); continue; }
        AVStream *a = s->in->streams[s->from];
        // Streams cut out of a longer broadcast do not start at zero.
        int64_t start = s->in->start_time == AV_NOPTS_VALUE ? 0 : av_rescale_q(s->in->start_time, AV_TIME_BASE_Q, a->time_base);
        if (s->p->pts != AV_NOPTS_VALUE) s->p->pts -= start;
        if (s->p->dts != AV_NOPTS_VALUE) s->p->dts -= start;
        int64_t t = s->p->dts != AV_NOPTS_VALUE ? s->p->dts : s->p->pts;
        if (t != AV_NOPTS_VALUE) s->at = av_rescale_q(t, a->time_base, AV_TIME_BASE_Q);
        av_packet_rescale_ts(s->p, a->time_base, o->streams[s->to]->time_base);
        s->p->stream_index = s->to; s->p->pos = -1;
        return 0;
    }
    s->over = 1;
    return r == AVERROR_EOF ? 0 : r;
}

static int add(AVFormatContext *o, AVStream *from) {
    AVStream *s = avformat_new_stream(o, NULL);
    if (!s) return AVERROR(ENOMEM);
    int r = avcodec_parameters_copy(s->codecpar, from->codecpar);
    if (r < 0) return r;
    // Apple's players only accept HEVC under this name.
    s->codecpar->codec_tag = from->codecpar->codec_id == AV_CODEC_ID_HEVC && strcmp(o->oformat->name, "mp4") == 0 ? MKTAG('h', 'v', 'c', '1') : 0;
    s->time_base = from->time_base;
    return s->index;
}

int saqr_mux(const char *video, const char *audio, const char *out, const char *title, const char *artist, char *err, int errlen) {
    AVFormatContext *a = NULL, *b = NULL, *o = NULL; AVDictionary *opt = NULL;
    Source s[2] = {{0}}; int n = 0, r;
    TRY(open_in(&a, video));
    if (audio) TRY(open_in(&b, audio));
    TRY(avformat_alloc_output_context2(&o, NULL, NULL, out));
    int v; TRY(v = av_find_best_stream(a, AVMEDIA_TYPE_VIDEO, -1, -1, NULL, 0));
    s[n].in = a; s[n].from = v; TRY(s[n].to = add(o, a->streams[v])); n++;
    AVFormatContext *sound = b ? b : a;
    int w = av_find_best_stream(sound, AVMEDIA_TYPE_AUDIO, -1, -1, NULL, 0);
    if (w < 0 && b) { r = w; goto end; }
    if (w >= 0) {
        // Both tracks of one file need their own reader, so each can run at its own pace.
        if (!b) { TRY(open_in(&b, video)); }
        s[n].in = b; s[n].from = w; TRY(s[n].to = add(o, b->streams[w])); n++;
    }
    tag(o, title, artist);
    TRY(avio_open(&o->pb, out, AVIO_FLAG_WRITE));
    av_dict_set(&opt, "movflags", "+faststart", 0);
    TRY(avformat_write_header(o, &opt));
    for (int i = 0; i < n; i++) { if (!(s[i].p = av_packet_alloc())) { r = AVERROR(ENOMEM); goto end; } TRY(pull(&s[i], o)); }
    while (1) {
        Source *next = NULL;
        for (int i = 0; i < n; i++) if (!s[i].over && (!next || s[i].at < next->at)) next = &s[i];
        if (!next) break;
        TRY(av_interleaved_write_frame(o, next->p));
        TRY(pull(next, o));
    }
    TRY(av_write_trailer(o));
end:
    for (int i = 0; i < 2; i++) av_packet_free(&s[i].p);
    if (o && o->pb) { int c = avio_closep(&o->pb); if (r >= 0 && c < 0) r = c; }
    av_dict_free(&opt); avformat_free_context(o); avformat_close_input(&a); avformat_close_input(&b);
    return finish(r, err, errlen);
}

static int drain(AVCodecContext *enc, const AVFrame *f, AVFormatContext *o, AVPacket *p) {
    int r = avcodec_send_frame(enc, f);
    while (r >= 0) {
        r = avcodec_receive_packet(enc, p);
        if (r == AVERROR(EAGAIN) || r == AVERROR_EOF) return 0;
        if (r < 0) return r;
        av_packet_rescale_ts(p, enc->time_base, o->streams[0]->time_base);
        p->stream_index = 0;
        r = av_interleaved_write_frame(o, p);
    }
    return r;
}

int saqr_audio(const char *in, const char *out, int mode, const char *title, const char *artist, char *err, int errlen) {
    AVFormatContext *a = NULL, *o = NULL; AVCodecContext *dec = NULL, *enc = NULL; SwrContext *swr = NULL; AVAudioFifo *fifo = NULL;
    AVPacket *p = av_packet_alloc(); AVFrame *f = av_frame_alloc(), *g = NULL; int r, at; int64_t pts = 0;
    TRY(open_in(&a, in));
    TRY(at = av_find_best_stream(a, AVMEDIA_TYPE_AUDIO, -1, -1, NULL, 0));
    TRY(avformat_alloc_output_context2(&o, NULL, mode == SAQR_MP3 ? "mp3" : "ipod", out));
    tag(o, title, artist);
    AVStream *src = a->streams[at];

    if (mode == SAQR_COPY) {
        Source s = { .in = a, .from = at, .p = p };
        TRY(s.to = add(o, src));
        TRY(avio_open(&o->pb, out, AVIO_FLAG_WRITE));
        TRY(avformat_write_header(o, NULL));
        while (1) { TRY(pull(&s, o)); if (s.over) break; TRY(av_interleaved_write_frame(o, p)); }
        TRY(av_write_trailer(o));
        goto end;
    }

    const AVCodec *dc = avcodec_find_decoder(src->codecpar->codec_id), *ec = mode == SAQR_MP3 ? avcodec_find_encoder_by_name("libmp3lame") : avcodec_find_encoder(AV_CODEC_ID_AAC);
    if (!dc) { r = AVERROR_DECODER_NOT_FOUND; goto end; }
    if (!ec) { r = AVERROR_ENCODER_NOT_FOUND; goto end; }
    dec = avcodec_alloc_context3(dc);
    TRY(avcodec_parameters_to_context(dec, src->codecpar));
    dec->pkt_timebase = src->time_base;
    TRY(avcodec_open2(dec, dc, NULL));
    enc = avcodec_alloc_context3(ec);
    enc->sample_rate = dec->sample_rate == 44100 ? 44100 : 48000;
    enc->sample_fmt = AV_SAMPLE_FMT_FLTP;
    av_channel_layout_default(&enc->ch_layout, dec->ch_layout.nb_channels == 1 ? 1 : 2);
    enc->time_base = (AVRational){1, enc->sample_rate};
    if (mode == SAQR_MP3) { enc->flags |= AV_CODEC_FLAG_QSCALE; enc->global_quality = 0; } else enc->bit_rate = 192000;
    if (o->oformat->flags & AVFMT_GLOBALHEADER) enc->flags |= AV_CODEC_FLAG_GLOBAL_HEADER;
    TRY(avcodec_open2(enc, ec, NULL));
    AVStream *dst = avformat_new_stream(o, NULL);
    if (!dst) { r = AVERROR(ENOMEM); goto end; }
    dst->time_base = enc->time_base;
    TRY(avcodec_parameters_from_context(dst->codecpar, enc));
    TRY(avio_open(&o->pb, out, AVIO_FLAG_WRITE));
    TRY(avformat_write_header(o, NULL));
    if (dec->ch_layout.order == AV_CHANNEL_ORDER_UNSPEC) av_channel_layout_default(&dec->ch_layout, dec->ch_layout.nb_channels);
    TRY(swr_alloc_set_opts2(&swr, &enc->ch_layout, enc->sample_fmt, enc->sample_rate, &dec->ch_layout, dec->sample_fmt, dec->sample_rate, 0, NULL));
    TRY(swr_init(swr));
    if (!(fifo = av_audio_fifo_alloc(enc->sample_fmt, enc->ch_layout.nb_channels, 8192))) { r = AVERROR(ENOMEM); goto end; }
    int size = enc->frame_size > 0 ? enc->frame_size : 1152, last = 0;
    while (!last) {
        r = av_read_frame(a, p);
        if (r >= 0 && p->stream_index != at) { av_packet_unref(p); continue; }
        if (r < 0 && r != AVERROR_EOF) goto end;
        last = r < 0;
        r = avcodec_send_packet(dec, last ? NULL : p);
        av_packet_unref(p);
        if (r < 0 && r != AVERROR_INVALIDDATA) goto end; // One damaged packet is a click, not a failed song.
        while (1) {
            int got = avcodec_receive_frame(dec, f);
            if (got < 0 && !(got == AVERROR_EOF && last)) break;
            int room = swr_get_out_samples(swr, got < 0 ? 0 : f->nb_samples);
            if (room > 0) {
                uint8_t *buf[8] = {0};
                TRY(av_samples_alloc(buf, NULL, enc->ch_layout.nb_channels, room, enc->sample_fmt, 0));
                int k = swr_convert(swr, buf, room, got < 0 ? NULL : (const uint8_t **)f->extended_data, got < 0 ? 0 : f->nb_samples);
                r = k > 0 ? av_audio_fifo_write(fifo, (void **)buf, k) : k;
                av_freep(&buf[0]);
                if (r < 0) goto end;
            }
            av_frame_unref(f);
            if (got < 0) break;
        }
        while (av_audio_fifo_size(fifo) >= size || (last && av_audio_fifo_size(fifo) > 0)) {
            if (!(g = av_frame_alloc())) { r = AVERROR(ENOMEM); goto end; }
            g->nb_samples = FFMIN(size, av_audio_fifo_size(fifo)); g->format = enc->sample_fmt; g->sample_rate = enc->sample_rate;
            TRY(av_channel_layout_copy(&g->ch_layout, &enc->ch_layout));
            TRY(av_frame_get_buffer(g, 0));
            TRY(av_audio_fifo_read(fifo, (void **)g->data, g->nb_samples));
            g->pts = pts; pts += g->nb_samples;
            TRY(drain(enc, g, o, p));
            av_frame_free(&g);
        }
    }
    TRY(drain(enc, NULL, o, p));
    TRY(av_write_trailer(o));
end:
    if (o && o->pb) { int c = avio_closep(&o->pb); if (r >= 0 && c < 0) r = c; }
    av_frame_free(&g); av_frame_free(&f); av_packet_free(&p); if (fifo) av_audio_fifo_free(fifo); swr_free(&swr);
    avcodec_free_context(&dec); avcodec_free_context(&enc); avformat_free_context(o); avformat_close_input(&a);
    return finish(r, err, errlen);
}
