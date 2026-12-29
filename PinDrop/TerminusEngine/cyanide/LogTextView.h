#pragma once
#include <stdbool.h>
static inline bool log_verbose_enabled(void) { return false; }
#define log_user(...) do {} while (0)
static inline void log_session_flush(void) {}
