#pragma once

/// The chip's own instructions, for `Bytes.swift`. Swift has no official way to reach them other than through C.
/// This compiles to the same machine code as Swift's undocumented module for them.
#include <arm_neon.h>
