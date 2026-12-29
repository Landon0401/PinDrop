#pragma once
#include <stdbool.h>
static inline bool settings_krw_idle_detach_allowed(void) { return false; }
static inline bool settings_krw_reattach_suppressed(void) { return false; }
#define kSettingsA18ExploitPath @"kSettingsA18ExploitPath"
#define kSettingsA18Interleave @"kSettingsA18Interleave"
#define kSettingsA18MemoryShaping @"kSettingsA18MemoryShaping"
#define kSettingsA18BoundedSearch @"kSettingsA18BoundedSearch"
