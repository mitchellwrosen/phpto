#include "platform.h"
#include <sys/stat.h>
#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#import <Metal/Metal.h>
#include <string.h>

static NSWindow *g_window;
static BOOL g_quit_requested;
static BOOL g_focus_lost;

static int g_last_h;
static int g_last_w;

@interface PlatDelegate : NSObject <NSWindowDelegate>
@end

@implementation PlatDelegate
- (BOOL)windowShouldClose:(id)sender {
    g_quit_requested = YES;
    plat_wake();
    return NO;
}
- (void)windowDidResignKey:(NSNotification *)notification {
    g_focus_lost = YES;
    plat_wake();
}
@end

static PlatDelegate *g_delegate;

// ---- Metal ----

// Pictures of at least this many pixels get mipmaps, so that a photo shown much smaller than it is has its pixels
// averaged and not skipped. A thumbnail is shown at about its size and needs none.
#define MIPMAP_MIN_PIXELS (1 << 20)

static NSString *const kShaders =
    @"#include <metal_stdlib>\n"
     "using namespace metal;\n"
     "struct VOut { float4 pos [[position]]; float2 uv; };\n"
     "struct Rect { float4 rect; float2 window; };\n"
     "vertex VOut vmain(uint vid [[vertex_id]], constant Rect &r [[buffer(0)]]) {\n"
     "  float2 c = float2(vid & 1, vid >> 1);\n"
     "  float2 p = (r.rect.xy + c * r.rect.zw) / r.window;\n"
     "  VOut o; o.pos = float4(p.x * 2.0 - 1.0, 1.0 - p.y * 2.0, 0.0, 1.0); o.uv = c; return o;\n"
     "}\n"
     "fragment float4 fmain(VOut in [[stage_in]], texture2d<float> t [[texture(0)]], sampler s [[sampler(0)]]) {\n"
     "  return float4(t.sample(s, in.uv).rgb, 1.0);\n"
     "}\n"
     "kernel void convert(device const uchar *src [[buffer(0)]], constant uint2 &size [[buffer(1)]],\n"
     "                    texture2d<float, access::write> dst [[texture(0)]], uint2 gid [[thread_position_in_grid]]) {\n"
     "  if (gid.x >= size.x || gid.y >= size.y) return;\n"
     "  uint i = (gid.y * size.x + gid.x) * 3;\n"
     "  dst.write(float4(src[i], src[i + 1], src[i + 2], 255.0) / 255.0, gid);\n"
     "}\n";

static id<MTLDevice> g_device;
static id<MTLCommandQueue> g_queue;
static id<MTLRenderPipelineState> g_draw_pipeline;
static id<MTLComputePipelineState> g_convert_pipeline;
static id<MTLSamplerState> g_smooth;
static id<MTLSamplerState> g_nearest;
static CAMetalLayer *g_layer;

#define STAGING_BUFFERS 3
static id<MTLBuffer> g_staging[STAGING_BUFFERS];
static dispatch_semaphore_t g_staging_free[STAGING_BUFFERS];
static int g_next_staging;

// The graphics card, its queue and the programs for it are set up when first needed: the app makes some stickers before it
// opens the window.
static void metal_device(void) {
    if (g_device != nil)
        return;
    g_device = MTLCreateSystemDefaultDevice();
    for (int i = 0; i < STAGING_BUFFERS; i++)
        g_staging_free[i] = dispatch_semaphore_create(1);
    g_queue = [g_device newCommandQueue];
    NSError *error = nil;
    id<MTLLibrary> library = [g_device newLibraryWithSource:kShaders options:nil error:&error];
    if (library == nil) {
        NSLog(@"shaders: %@", error);
        exit(1);
    }
    MTLRenderPipelineDescriptor *pd = [[MTLRenderPipelineDescriptor alloc] init];
    pd.vertexFunction = [library newFunctionWithName:@"vmain"];
    pd.fragmentFunction = [library newFunctionWithName:@"fmain"];
    pd.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    g_draw_pipeline = [g_device newRenderPipelineStateWithDescriptor:pd error:&error];
    g_convert_pipeline = [g_device newComputePipelineStateWithFunction:[library newFunctionWithName:@"convert"]
                                                                 error:&error];
    if (g_draw_pipeline == nil || g_convert_pipeline == nil) {
        NSLog(@"pipelines: %@", error);
        exit(1);
    }

    MTLSamplerDescriptor *sd = [[MTLSamplerDescriptor alloc] init];
    sd.minFilter = MTLSamplerMinMagFilterLinear;
    sd.magFilter = MTLSamplerMinMagFilterLinear;
    sd.mipFilter = MTLSamplerMipFilterLinear;
    g_smooth = [g_device newSamplerStateWithDescriptor:sd];
    sd.minFilter = MTLSamplerMinMagFilterNearest;
    sd.magFilter = MTLSamplerMinMagFilterNearest;
    sd.mipFilter = MTLSamplerMipFilterNotMipmapped;
    g_nearest = [g_device newSamplerStateWithDescriptor:sd];
}

// Makes the window's view a Metal layer.
static void metal_layer(void) {
    metal_device();
    // The pictures are in sRGB, and the layer is told so, so that the compositor does the colour matching.
    g_layer = [CAMetalLayer layer];
    g_layer.device = g_device;
    g_layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
    g_layer.framebufferOnly = YES;
    g_layer.opaque = YES;
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    g_layer.colorspace = srgb;
    CGColorSpaceRelease(srgb);
    [[g_window contentView] setWantsLayer:YES];
    [[g_window contentView] setLayer:g_layer];
}

void plat_open_window(int w, int h, const char *title) {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];

    NSMenu *menubar = [[NSMenu alloc] init];
    NSMenuItem *app_item = [[NSMenuItem alloc] init];
    [menubar addItem:app_item];
    NSMenu *app_menu = [[NSMenu alloc] init];
    [app_menu addItemWithTitle:@"Quit" action:@selector(terminate:) keyEquivalent:@"q"];
    [app_item setSubmenu:app_menu];
    [NSApp setMainMenu:menubar];

    NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable |
                              NSWindowStyleMaskResizable;
    g_window = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, w, h)
                                           styleMask:style
                                             backing:NSBackingStoreBuffered
                                               defer:NO];
    g_delegate = [[PlatDelegate alloc] init];
    [g_window setDelegate:g_delegate];
    [g_window setTitle:[NSString stringWithUTF8String:title]];

    metal_layer();

    [g_window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    [NSApp finishLaunching];

    NSSize size = [[g_window contentView] frame].size;
    g_last_w = (int)size.width;
    g_last_h = (int)size.height;
}

static void mouse_pos(NSEvent *ev, int *x, int *y) {
    NSPoint p = [ev locationInWindow];
    *x = (int)p.x;
    *y = (int)([[g_window contentView] frame].size.height - p.y);
}

// Translate a macOS virtual key code (from NSEvent keyCode) to a PLAT_KEY_*.
static int translate_key(unsigned short code) {
    switch (code) {
    case 123:
        return PLAT_KEY_LEFT;
    case 124:
        return PLAT_KEY_RIGHT;
    case 53:
        return PLAT_KEY_ESCAPE;
    case 49:
        return PLAT_KEY_SPACE;
    case 126:
        return PLAT_KEY_UP;
    case 125:
        return PLAT_KEY_DOWN;
    default:
        return PLAT_KEY_UNKNOWN;
    }
}

int plat_poll_event(PlatEvent *out) {
    if (g_quit_requested) {
        g_quit_requested = NO;
        *out = (PlatEvent){PLAT_EVENT_QUIT, 0, 0, 0};
        return 1;
    }

    if (g_focus_lost) {
        g_focus_lost = NO;
        *out = (PlatEvent){PLAT_EVENT_FOCUS_LOST, 0, 0, 0};
        return 1;
    }

    for (;;) {
        NSEvent *ev = [NSApp nextEventMatchingMask:NSEventMaskAny
                                         untilDate:[NSDate distantPast]
                                            inMode:NSDefaultRunLoopMode
                                           dequeue:YES];
        if (ev == nil)
            break;

        switch ([ev type]) {
        case NSEventTypeKeyDown:
        case NSEventTypeKeyUp: {
            if ([ev modifierFlags] & NSEventModifierFlagCommand) {
                [NSApp sendEvent:ev];
                continue;
            }
            out->kind = [ev type] == NSEventTypeKeyDown ? PLAT_EVENT_KEY_DOWN : PLAT_EVENT_KEY_UP;
            out->key = translate_key([ev keyCode]);
            out->x = [ev type] == NSEventTypeKeyDown && [ev isARepeat] ? 1 : 0;
            out->y = 0;
            return 1;
        }
        case NSEventTypeMouseMoved:
        case NSEventTypeLeftMouseDragged:
            [NSApp sendEvent:ev];
            out->kind = PLAT_EVENT_MOUSE_MOVE;
            out->key = 0;
            mouse_pos(ev, &out->x, &out->y);
            return 1;
        case NSEventTypeLeftMouseDown:
            [NSApp sendEvent:ev];
            if ([ev window] == g_window) {
                NSPoint p = [ev locationInWindow];
                if (p.y <= [[g_window contentView] frame].size.height) {
                    out->kind = PLAT_EVENT_CLICK;
                    out->key = 0;
                    mouse_pos(ev, &out->x, &out->y);
                    return 1;
                }
            }
            continue;
        default:
            [NSApp sendEvent:ev];
            continue;
        }
    }

    NSSize size = [[g_window contentView] frame].size;
    if ((int)size.width != g_last_w || (int)size.height != g_last_h) {
        g_last_w = (int)size.width;
        g_last_h = (int)size.height;
        *out = (PlatEvent){PLAT_EVENT_RESIZE, 0, g_last_w, g_last_h};
        return 1;
    }
    return 0;
}

// Waits for something to look at: it returns when an event is pending, when `plat_wake` has been called (even before
// this), or after `timeout_ms`. The event is left where it is, for `plat_poll_event`.
void plat_wait(int timeout_ms) {
    if (g_quit_requested || g_focus_lost)
        return;
    [NSApp nextEventMatchingMask:NSEventMaskAny
                       untilDate:[NSDate dateWithTimeIntervalSinceNow:timeout_ms / 1000.0]
                          inMode:NSDefaultRunLoopMode
                         dequeue:NO];
}

// An event of no kind, which `plat_poll_event` drops. It is in the queue until then, so a wake before the wait is not lost.
void plat_wake(void) {
    if (NSApp == nil)
        return;
    [NSApp postEvent:[NSEvent otherEventWithType:NSEventTypeApplicationDefined
                                        location:NSZeroPoint
                                   modifierFlags:0
                                       timestamp:0
                                    windowNumber:0
                                         context:nil
                                         subtype:0
                                           data1:0
                                           data2:0]
             atStart:NO];
}

// ---- Stickers ----

// How many stickers can exist at once, and how many entries a plat_draw can have. A sticker for each of the 4096
// thumbnails of the app's store and some more; change them here if not.
#define MAX_STICKERS 8192
#define MAX_PLACEMENTS 1024

// A sticker is a texture in the graphics card's memory, made once from the picture handed over.
static id<MTLTexture> g_textures[MAX_STICKERS];

// The pixels are copied: the picture is the platform's from the moment this returns. They are
// turned from 3 bytes to 4 on the graphics card, which is not waited for.
int plat_upload(const unsigned char *rgb, int w, int h) {
    if (w <= 0 || h <= 0 || w > 16384 || h > 16384)
        return 0;
    metal_device();
    int slot = -1;
    for (int i = 0; i < MAX_STICKERS; i++) {
        if (g_textures[i] == nil) {
            slot = i;
            break;
        }
    }
    if (slot < 0)
        return 0;

    BOOL mipmapped = (long)w * h >= MIPMAP_MIN_PIXELS;
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                                                  width:w
                                                                                 height:h
                                                                              mipmapped:mipmapped];
    td.storageMode = MTLStorageModePrivate;
    td.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
    id<MTLTexture> texture = [g_device newTextureWithDescriptor:td];
    // The pixels go through a staging buffer that is kept for the next picture: a fresh 72 MB buffer costs more to get
    // than the copy does. There are three, so that a picture can be copied while the graphics card is still turning the
    // last into a texture.
    NSUInteger length = (NSUInteger)w * h * 3;
    int which = g_next_staging;
    g_next_staging = (g_next_staging + 1) % STAGING_BUFFERS;
    dispatch_semaphore_wait(g_staging_free[which], DISPATCH_TIME_FOREVER);
    if (g_staging[which] == nil || g_staging[which].length < length)
        g_staging[which] = [g_device newBufferWithLength:length options:MTLResourceStorageModeShared];
    id<MTLBuffer> source = g_staging[which];
    if (texture == nil || source == nil) {
        dispatch_semaphore_signal(g_staging_free[which]);
        return 0;
    }
    memcpy(source.contents, rgb, length);

    id<MTLCommandBuffer> commands = [g_queue commandBuffer];
    id<MTLComputeCommandEncoder> compute = [commands computeCommandEncoder];
    [compute setComputePipelineState:g_convert_pipeline];
    unsigned size[2] = {(unsigned)w, (unsigned)h};
    [compute setBuffer:source offset:0 atIndex:0];
    [compute setBytes:size length:sizeof size atIndex:1];
    [compute setTexture:texture atIndex:0];
    MTLSize group = MTLSizeMake(16, 16, 1);
    MTLSize groups = MTLSizeMake(((NSUInteger)w + 15) / 16, ((NSUInteger)h + 15) / 16, 1);
    [compute dispatchThreadgroups:groups threadsPerThreadgroup:group];
    [compute endEncoding];
    if (mipmapped) {
        id<MTLBlitCommandEncoder> blit = [commands blitCommandEncoder];
        [blit generateMipmapsForTexture:texture];
        [blit endEncoding];
    }
    [commands addCompletedHandler:^(id<MTLCommandBuffer> done) {
        dispatch_semaphore_signal(g_staging_free[which]);
    }];
    // Not waited for: the card does the commands in order, so the draw that follows has the texture when it runs.
    [commands commit];

    g_textures[slot] = texture;
    return slot + 1;
}

void plat_discard(int sticker) {
    if (sticker < 1 || sticker > MAX_STICKERS)
        return;
    g_textures[sticker - 1] = nil;
}

void plat_draw(const PlatPlacement *list, int count) {
    if (count > MAX_PLACEMENTS)
        count = MAX_PLACEMENTS;
    NSView *view = [g_window contentView];
    NSSize points = [view frame].size;
    CGFloat scale = [g_window backingScaleFactor];

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    g_layer.frame = [view bounds];
    g_layer.contentsScale = scale;
    g_layer.drawableSize = CGSizeMake(points.width * scale, points.height * scale);
    [CATransaction commit];

    id<CAMetalDrawable> drawable = [g_layer nextDrawable];
    if (drawable == nil)
        return;
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = drawable.texture;
    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;

    id<MTLCommandBuffer> commands = [g_queue commandBuffer];
    id<MTLRenderCommandEncoder> encoder = [commands renderCommandEncoderWithDescriptor:pass];
    [encoder setRenderPipelineState:g_draw_pipeline];
    for (int i = 0; i < count; i++) {
        const PlatPlacement *want = &list[i];
        if (want->sticker < 1 || want->sticker > MAX_STICKERS || g_textures[want->sticker - 1] == nil)
            continue;
        float uniforms[6] = {(float)want->x, (float)want->y, (float)want->w, (float)want->h, (float)points.width,
                             (float)points.height};
        [encoder setVertexBytes:uniforms length:sizeof uniforms atIndex:0];
        [encoder setFragmentTexture:g_textures[want->sticker - 1] atIndex:0];
        [encoder setFragmentSamplerState:want->filter == PLAT_FILTER_NEAREST ? g_nearest : g_smooth atIndex:0];
        [encoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
    }
    [encoder endEncoding];
    [commands presentDrawable:drawable];
    [commands commit];
    [commands waitUntilCompleted];
}

int plat_file_stamp(const char *path, long long *out) {
    struct stat st;
    if (stat(path, &st) != 0)
        return 0;
    out[0] = st.st_size;
    out[1] = (long long)st.st_mtimespec.tv_sec * 1000000000LL + st.st_mtimespec.tv_nsec;
    return 1;
}
