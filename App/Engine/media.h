#pragma once
/// Joins a picture stream and a sound stream into one file without re-encoding. `audio` may be NULL. Returns 0, or -1 with a reason in `err`.
int saqr_mux(const char *video, const char *audio, const char *out, const char *title, const char *artist, char *err, int errlen);

enum { SAQR_COPY = 0, SAQR_MP3 = 1, SAQR_AAC = 2 };
/// Writes only the sound of `in`, copied or converted.
int saqr_audio(const char *in, const char *out, int mode, const char *title, const char *artist, char *err, int errlen);
