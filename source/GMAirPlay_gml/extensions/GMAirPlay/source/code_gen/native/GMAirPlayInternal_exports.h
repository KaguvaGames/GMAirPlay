// ##### extgen :: Auto-generated file do not edit!! #####

#pragma once
#include "core/GMExtUtils.h"

// Internal function used for fetching dispatched function calls to GML
GMEXPORT double __EXT_NATIVE__GMAirPlay_invocation_handler(char* __ret_buffer, double __ret_buffer_length);

GMEXPORT char* __EXT_NATIVE____airplay_get_platform();
GMEXPORT double __EXT_NATIVE____airplay_is_supported();
GMEXPORT double __EXT_NATIVE____airplay_start(char* __arg_buffer, double __arg_buffer_length);
GMEXPORT double __EXT_NATIVE____airplay_command(double request, char* name, char* data);
GMEXPORT double __EXT_NATIVE____airplay_stop();
GMEXPORT double __EXT_NATIVE____airplay_submit(double width, double height, double fit);

