//
//  manifestutil-Bridging-Header.h
//  manifestutil
//
//  Created by Greg Neagle on 4/13/25.
//  Copyright 2025-2026 The Munki Project. All rights reserved.
//
#include "readline.h"
#include "readlinevariables.h"

static inline void munki_rl_set_readline_name(char *name) { rl_readline_name = name; }

/// Needs our own readline.h, where this variable has the right type
static inline void munki_rl_set_completion_entry_function(rl_compentry_func_t *function) {
    rl_completion_entry_function = function;
}

