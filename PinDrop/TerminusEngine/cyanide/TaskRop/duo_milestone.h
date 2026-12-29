#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>
#include <sys/types.h>
#define KRWDuoSessionLossRestarted 1
static inline bool krw_duo_general_session_active(void) { return false; }
static inline int krw_duo_general_session_loss(void) { return 0; }
#define krw_duo_general_run_loop(...) (-1)
static inline pid_t krw_duo_general_session_pid(void) { return 0; }
static inline uint64_t krw_duo_general_session_generation(void) { return 0; }
static inline int krw_duo_general_call_name(const char *name, ...) { (void)name; return -1; }
static inline int krw_duo_general_call_address(uint64_t addr, ...) { (void)addr; return -1; }
#define krw_duo_general_read(...) (-1)
#define krw_duo_general_write(...) (-1)
