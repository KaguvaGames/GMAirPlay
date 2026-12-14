// Copies the surface GameMaker is drawing on into a picture the second screen's layer can show, on the GPU.
#pragma once
#import <CoreMedia/CoreMedia.h>

namespace airplay {

// The colour texture of the bound framebuffer (a surface), as a sample to enqueue; the caller releases it. nullptr with the
// reason in *error (a const string) when it can't. GameMaker's OpenGL state is as before afterwards.
CMSampleBufferRef copy_target(int width, int height, const char** error);

// The colour of one pixel of the last picture, 0xRRGGBB, counted from the top left; -1 if there is none. For the tests.
int last_pixel(int x, int y);

void release_frames();

} // namespace airplay
