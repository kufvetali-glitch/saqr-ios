#pragma once
#include <stdbool.h>
#include <stdint.h>
#include "media.h"

/// Starts Python once. Returns NULL, or a reason that must be freed.
char *saqr_python_start(const char *home, const char *engine, const char *cache);
/// Sends one JSON request to saqr_engine.py and returns its JSON answer, which must be freed. Safe from any thread with a large stack.
char *saqr_python_call(const char *json);
/// Called while yt-dlp fetches. Returning true stops it.
typedef bool (*saqr_progress_fn)(const char *id, int64_t done, int64_t total);
extern saqr_progress_fn saqr_on_progress;
