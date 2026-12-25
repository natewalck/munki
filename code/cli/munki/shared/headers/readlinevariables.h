//
//  readlinevariables.h
//  munki
//
//  Copyright 2026 The Munki Project. All rights reserved.
//

#ifndef readlinevariables_h
#define readlinevariables_h

/// readline is controlled through global variables. Swift 6 doesn't let us use C's
/// global variables directly, since it can't tell if that is safe. We only use these
/// while readline is, or is about to be, waiting for input.
///
/// Include this after a readline header.

static inline char *munki_rl_line_buffer(void) { return rl_line_buffer; }
static inline int munki_rl_point(void) { return rl_point; }
static inline int munki_rl_end(void) { return rl_end; }

#endif /* readlinevariables_h */
