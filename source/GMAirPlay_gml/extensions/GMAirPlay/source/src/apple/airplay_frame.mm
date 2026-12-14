#import "airplay_frame.h"
#import <CoreVideo/CoreVideo.h>
#import <QuartzCore/QuartzCore.h>
#import <TargetConditionals.h>
#include <string>
#include <vector>

#if TARGET_OS_IPHONE
#  import <OpenGLES/EAGL.h>
#  import <OpenGLES/ES2/gl.h>
#  import <OpenGLES/ES2/glext.h>
#  import <CoreVideo/CVOpenGLESTextureCache.h>
#  define TARGET_KIND GL_TEXTURE_2D
#else
#  import <OpenGL/OpenGL.h>
#  import <OpenGL/gl.h>
#  import <OpenGL/glext.h>
#  import <OpenGL/CGLIOSurface.h>
#  import <IOSurface/IOSurface.h>
#  define TARGET_KIND GL_TEXTURE_RECTANGLE_ARB
#endif

namespace airplay {
namespace {

GLuint g_program = 0, g_quad = 0, g_fbo = 0;
CVPixelBufferPoolRef g_pool = nullptr;
int g_pool_w = 0, g_pool_h = 0;
CVPixelBufferRef g_last = nullptr;
std::string g_error;
#if TARGET_OS_IPHONE
CVOpenGLESTextureCacheRef g_cache = nullptr;
bool g_read = false; // sharing has failed once: don't try it for every picture
#endif

const char* const VERTEX = "attribute vec2 p;\nvarying vec2 t;\nvoid main() { t = p * 0.5 + 0.5; gl_Position = vec4(p, 0.0, 1.0); }\n";
const char* const FRAGMENT =
#if TARGET_OS_IPHONE
    "precision highp float;\n"
#endif
    "varying vec2 t;\nuniform sampler2D T;\nvoid main() { gl_FragColor = vec4(texture2D(T, t).rgb, 1.0); }\n";

bool fail(const char** error, const std::string& text) {
    g_error = text;
    if (error) *error = g_error.c_str();
    return false;
}

GLint get(GLenum what) {
    GLint v = 0;
    glGetIntegerv(what, &v);
    return v;
}

void drop_errors() { // bounded: without a context glGetError never says "none"
    for (int i = 0; i < 8 && glGetError() != GL_NO_ERROR; i++) {}
}

// What copy_target touches, put back as it was: GameMaker remembers what it set and would not set it again
struct State {
    GLint program, active, buffer, fbo, texture, viewport[4];
    GLboolean on[5], color[4];
    GLint at_on = 0, at_size = 4, at_type = GL_FLOAT, at_norm = 0, at_stride = 0, at_buffer = 0, others[7];
    GLvoid* at_pointer = nullptr;
    static constexpr GLenum CAPS[5] = {GL_BLEND, GL_DEPTH_TEST, GL_CULL_FACE, GL_SCISSOR_TEST, GL_STENCIL_TEST};

    State() {
        program = get(GL_CURRENT_PROGRAM);
        active = get(GL_ACTIVE_TEXTURE);
        buffer = get(GL_ARRAY_BUFFER_BINDING);
        fbo = get(GL_FRAMEBUFFER_BINDING);
        glGetIntegerv(GL_VIEWPORT, viewport);
        glActiveTexture(GL_TEXTURE0);
        texture = get(GL_TEXTURE_BINDING_2D);
        for (int i = 0; i < 5; i++) {
            on[i] = glIsEnabled(CAPS[i]);
            if (on[i]) glDisable(CAPS[i]);
        }
        glGetBooleanv(GL_COLOR_WRITEMASK, color);
        glGetVertexAttribiv(0, GL_VERTEX_ATTRIB_ARRAY_ENABLED, &at_on);
        glGetVertexAttribiv(0, GL_VERTEX_ATTRIB_ARRAY_SIZE, &at_size);
        glGetVertexAttribiv(0, GL_VERTEX_ATTRIB_ARRAY_TYPE, &at_type);
        glGetVertexAttribiv(0, GL_VERTEX_ATTRIB_ARRAY_NORMALIZED, &at_norm);
        glGetVertexAttribiv(0, GL_VERTEX_ATTRIB_ARRAY_STRIDE, &at_stride);
        glGetVertexAttribiv(0, GL_VERTEX_ATTRIB_ARRAY_BUFFER_BINDING, &at_buffer);
        glGetVertexAttribPointerv(0, GL_VERTEX_ATTRIB_ARRAY_POINTER, &at_pointer);
        for (GLuint i = 0; i < 7; i++) {
            glGetVertexAttribiv(i + 1, GL_VERTEX_ATTRIB_ARRAY_ENABLED, &others[i]);
            if (others[i]) glDisableVertexAttribArray(i + 1);
        }
#if !TARGET_OS_IPHONE
        alpha_test = glIsEnabled(GL_ALPHA_TEST);
        if (alpha_test) glDisable(GL_ALPHA_TEST);
#endif
    }
    ~State() {
        // attribute 0 first: its pointer belongs to the array buffer that is bound while it is set
        glBindBuffer(GL_ARRAY_BUFFER, static_cast<GLuint>(at_buffer));
        glVertexAttribPointer(0, at_size, static_cast<GLenum>(at_type), static_cast<GLboolean>(at_norm), at_stride, at_pointer);
        if (at_on) glEnableVertexAttribArray(0);
        else glDisableVertexAttribArray(0);
        for (GLuint i = 0; i < 7; i++)
            if (others[i]) glEnableVertexAttribArray(i + 1);
        glBindBuffer(GL_ARRAY_BUFFER, static_cast<GLuint>(buffer));
        glActiveTexture(GL_TEXTURE0);
        glBindTexture(GL_TEXTURE_2D, static_cast<GLuint>(texture));
        glActiveTexture(static_cast<GLenum>(active));
        glUseProgram(static_cast<GLuint>(program));
        glBindFramebuffer(GL_FRAMEBUFFER, static_cast<GLuint>(fbo));
        glViewport(viewport[0], viewport[1], viewport[2], viewport[3]);
        for (int i = 0; i < 5; i++)
            if (on[i]) glEnable(CAPS[i]);
        glColorMask(color[0], color[1], color[2], color[3]);
#if !TARGET_OS_IPHONE
        if (alpha_test) glEnable(GL_ALPHA_TEST);
#endif
        drop_errors(); // none of ours may reach GameMaker's own checks
    }
    State(const State&) = delete;
    State& operator=(const State&) = delete;
#if !TARGET_OS_IPHONE
    GLboolean alpha_test = GL_FALSE;
#endif
};
constexpr GLenum State::CAPS[5];

GLuint compile(GLenum type, const char* source) {
    const GLuint s = glCreateShader(type);
    glShaderSource(s, 1, &source, nullptr);
    glCompileShader(s);
    GLint ok = 0;
    glGetShaderiv(s, GL_COMPILE_STATUS, &ok);
    if (ok) return s;
    char log[512] = {};
    glGetShaderInfoLog(s, sizeof(log) - 1, nullptr, log);
    g_error = std::string("the copy shader did not compile: ") + log;
    glDeleteShader(s);
    return 0;
}

bool ready() {
    if (g_program && glIsProgram(g_program)) return true; // it goes away with the context
    g_program = 0;
    const GLuint vs = compile(GL_VERTEX_SHADER, VERTEX), fs = vs ? compile(GL_FRAGMENT_SHADER, FRAGMENT) : 0;
    if (vs && fs) {
        g_program = glCreateProgram();
        glAttachShader(g_program, vs);
        glAttachShader(g_program, fs);
        glBindAttribLocation(g_program, 0, "p");
        glLinkProgram(g_program);
        GLint ok = 0;
        glGetProgramiv(g_program, GL_LINK_STATUS, &ok);
        if (!ok) {
            g_error = "the copy shader did not link";
            glDeleteProgram(g_program);
            g_program = 0;
        }
    }
    if (vs) glDeleteShader(vs);
    if (fs) glDeleteShader(fs);
    return g_program != 0;
}

CVPixelBufferRef new_buffer(int w, int h) {
    if (!g_pool || g_pool_w != w || g_pool_h != h) {
        if (g_pool) CVPixelBufferPoolRelease(g_pool);
        g_pool = nullptr;
        NSDictionary* a = @{
            (id)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_32BGRA),
            (id)kCVPixelBufferWidthKey : @(w),
            (id)kCVPixelBufferHeightKey : @(h),
            (id)kCVPixelBufferIOSurfacePropertiesKey : @{},
#if TARGET_OS_IPHONE
            (id)kCVPixelBufferOpenGLESCompatibilityKey : @YES,
#else
            (id)kCVPixelBufferOpenGLCompatibilityKey : @YES,
#endif
        };
        if (CVPixelBufferPoolCreate(nullptr, nullptr, (__bridge CFDictionaryRef)a, &g_pool) != kCVReturnSuccess) return nullptr;
        g_pool_w = w;
        g_pool_h = h;
    }
    CVPixelBufferRef b = nullptr;
    // at most 6 pictures at a time: if the layer does not give them back, frames are dropped, not memory eaten
    NSDictionary* limit = @{(id)kCVPixelBufferPoolAllocationThresholdKey : @6};
    return CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nullptr, g_pool, (__bridge CFDictionaryRef)limit, &b) == kCVReturnSuccess ? b : nullptr;
}

// Draws texture over all of the pixel buffer. Both have their first row in memory on top, so nothing is flipped.
bool draw(GLuint texture, CVPixelBufferRef buffer, int w, int h, const char** error) {
    State state;
    if (!ready()) return fail(error, g_error);
    GLuint target = 0;
#if TARGET_OS_IPHONE
    if (!g_cache && CVOpenGLESTextureCacheCreate(nullptr, nullptr, EAGLContext.currentContext, nullptr, &g_cache) != kCVReturnSuccess)
        return fail(error, "no texture cache");
    CVOpenGLESTextureRef shared = nullptr;
    const CVReturn made = CVOpenGLESTextureCacheCreateTextureFromImage(nullptr, g_cache, buffer, nullptr, GL_TEXTURE_2D, GL_RGBA, w, h, GL_BGRA_EXT,
                                                                       GL_UNSIGNED_BYTE, 0, &shared);
    if (made != kCVReturnSuccess || !shared) {
        g_read = true;
        return fail(error, "no shared texture: " + std::to_string(made));
    }
    target = CVOpenGLESTextureGetName(shared);
    glBindTexture(GL_TEXTURE_2D, target);
#else
    const GLint rectangle = get(GL_TEXTURE_BINDING_RECTANGLE_ARB);
    glGenTextures(1, &target);
    glBindTexture(GL_TEXTURE_RECTANGLE_ARB, target);
    const CGLError made = CGLTexImageIOSurface2D(CGLGetCurrentContext(), GL_TEXTURE_RECTANGLE_ARB, GL_RGBA8, w, h, GL_BGRA, GL_UNSIGNED_INT_8_8_8_8_REV,
                                                 CVPixelBufferGetIOSurface(buffer), 0);
#endif
    glTexParameteri(TARGET_KIND, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(TARGET_KIND, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    glTexParameteri(TARGET_KIND, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    glTexParameteri(TARGET_KIND, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    if (!g_fbo || !glIsFramebuffer(g_fbo)) glGenFramebuffers(1, &g_fbo);
    glBindFramebuffer(GL_FRAMEBUFFER, g_fbo);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, TARGET_KIND, target, 0);
    const GLenum complete = glCheckFramebufferStatus(GL_FRAMEBUFFER);
    bool ok = complete == GL_FRAMEBUFFER_COMPLETE;
    if (ok) {
        if (!g_quad || !glIsBuffer(g_quad)) {
            static const GLfloat corners[8] = {-1, -1, 1, -1, -1, 1, 1, 1};
            glGenBuffers(1, &g_quad);
            glBindBuffer(GL_ARRAY_BUFFER, g_quad);
            glBufferData(GL_ARRAY_BUFFER, sizeof(corners), corners, GL_STATIC_DRAW);
        }
        glViewport(0, 0, w, h);
        glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
        glBindTexture(GL_TEXTURE_2D, texture);
        GLint filter[2], wrap[2];
        glGetTexParameteriv(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, &filter[0]);
        glGetTexParameteriv(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, &filter[1]);
        glGetTexParameteriv(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, &wrap[0]);
        glGetTexParameteriv(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, &wrap[1]);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
        glUseProgram(g_program);
        glUniform1i(glGetUniformLocation(g_program, "T"), 0);
        glBindBuffer(GL_ARRAY_BUFFER, g_quad);
        glEnableVertexAttribArray(0);
        glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, nullptr);
        glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, filter[0]);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, filter[1]);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, wrap[0]);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, wrap[1]);
        const GLenum e = glGetError();
        ok = e == GL_NO_ERROR;
        if (!ok) fail(error, "OpenGL error " + std::to_string(e));
        glFlush(); // before the layer may read it
    } else fail(error, "the shared picture can't be drawn on: " + std::to_string(complete) + ", " + std::to_string(static_cast<int>(made)));
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, TARGET_KIND, 0, 0);
#if TARGET_OS_IPHONE
    CFRelease(shared);
    CVOpenGLESTextureCacheFlush(g_cache, 0);
#else
    glBindTexture(GL_TEXTURE_RECTANGLE_ARB, static_cast<GLuint>(rectangle));
    glDeleteTextures(1, &target);
#endif
    return ok;
}

#if TARGET_OS_IPHONE
// The simulator's OpenGL can't draw on a pixel buffer (-6683): read the render target, which is bound, into it. Slow, but it works
bool read(CVPixelBufferRef buffer, int w, int h, const char** error) {
    if (CVPixelBufferLockBaseAddress(buffer, 0) != kCVReturnSuccess) return fail(error, "the picture can't be written");
    auto* const base = static_cast<unsigned char*>(CVPixelBufferGetBaseAddress(buffer));
    const size_t stride = CVPixelBufferGetBytesPerRow(buffer), row = static_cast<size_t>(w) * 4;
    std::vector<unsigned char> rgba(row * static_cast<size_t>(h));
    const GLint align = get(GL_PACK_ALIGNMENT);
    drop_errors();
    glPixelStorei(GL_PACK_ALIGNMENT, 1);
    glReadPixels(0, 0, w, h, GL_RGBA, GL_UNSIGNED_BYTE, rgba.data());
    glPixelStorei(GL_PACK_ALIGNMENT, align);
    const GLenum e = glGetError();
    for (int y = 0; e == GL_NO_ERROR && y < h; y++) {
        const unsigned char* from = rgba.data() + row * static_cast<size_t>(y);
        unsigned char* to = base + stride * static_cast<size_t>(y);
        for (int x = 0; x < w; x++, from += 4, to += 4) {
            to[0] = from[2];
            to[1] = from[1];
            to[2] = from[0];
            to[3] = 255;
        }
    }
    CVPixelBufferUnlockBaseAddress(buffer, 0);
    return e == GL_NO_ERROR || fail(error, "OpenGL error " + std::to_string(e));
}
#endif

} // namespace

CMSampleBufferRef copy_target(int w, int h, const char** error) {
#if TARGET_OS_IPHONE
    if (!EAGLContext.currentContext) { fail(error, "no OpenGL context"); return nullptr; }
#else
    if (!CGLGetCurrentContext()) { fail(error, "no OpenGL context"); return nullptr; }
#endif
    if (w <= 0 || h <= 0 || w > 8192 || h > 8192) { fail(error, "the surface has no usable size"); return nullptr; }
    if (get(GL_FRAMEBUFFER_BINDING) == 0) { fail(error, "no surface is the render target"); return nullptr; }
    GLint type = 0, texture = 0;
    glGetFramebufferAttachmentParameteriv(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE, &type);
    if (type != GL_TEXTURE) { fail(error, "the render target is not a texture"); return nullptr; }
    glGetFramebufferAttachmentParameteriv(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_FRAMEBUFFER_ATTACHMENT_OBJECT_NAME, &texture);

    CVPixelBufferRef buffer = new_buffer(w, h);
    if (!buffer) { fail(error, "the second screen is behind: picture dropped"); return nullptr; }
#if TARGET_OS_IPHONE
    bool ok = !g_read && draw(static_cast<GLuint>(texture), buffer, w, h, error);
    if (!ok && g_read) ok = read(buffer, w, h, error);
#else
    const bool ok = draw(static_cast<GLuint>(texture), buffer, w, h, error);
#endif
    if (!ok) {
        CVPixelBufferRelease(buffer);
        return nullptr;
    }
    if (g_last) CVPixelBufferRelease(g_last);
    g_last = CVPixelBufferRetain(buffer);

    CMVideoFormatDescriptionRef format = nullptr;
    CMVideoFormatDescriptionCreateForImageBuffer(nullptr, buffer, &format);
    CMSampleTimingInfo timing = {kCMTimeInvalid, CMTimeMakeWithSeconds(CACurrentMediaTime(), 1000000), kCMTimeInvalid};
    CMSampleBufferRef sample = nullptr;
    if (format) CMSampleBufferCreateReadyWithImageBuffer(nullptr, buffer, format, &timing, &sample);
    if (format) CFRelease(format);
    CVPixelBufferRelease(buffer);
    if (!sample) { fail(error, "no sample buffer"); return nullptr; }
    CFArrayRef all = CMSampleBufferGetSampleAttachmentsArray(sample, true);
    if (all && CFArrayGetCount(all) > 0)
        CFDictionarySetValue((CFMutableDictionaryRef)CFArrayGetValueAtIndex(all, 0), kCMSampleAttachmentKey_DisplayImmediately, kCFBooleanTrue);
    return sample;
}

int last_pixel(int x, int y) {
    if (!g_last || x < 0 || y < 0 || x >= static_cast<int>(CVPixelBufferGetWidth(g_last)) || y >= static_cast<int>(CVPixelBufferGetHeight(g_last))) return -1;
    if (CVPixelBufferLockBaseAddress(g_last, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) return -1;
    const auto* p = static_cast<const unsigned char*>(CVPixelBufferGetBaseAddress(g_last)) + static_cast<size_t>(y) * CVPixelBufferGetBytesPerRow(g_last) + x * 4;
    const int colour = p[2] << 16 | p[1] << 8 | p[0];
    CVPixelBufferUnlockBaseAddress(g_last, kCVPixelBufferLock_ReadOnly);
    return colour;
}

void release_frames() {
    if (g_last) CVPixelBufferRelease(g_last);
    g_last = nullptr;
    if (g_pool) CVPixelBufferPoolRelease(g_pool);
    g_pool = nullptr;
}

} // namespace airplay
