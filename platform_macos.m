#include "platform.h"
#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>

static NSWindow *g_window;
static BOOL g_quit_requested;

static int g_last_h;
static int g_last_w;

// The photo fills the window above the strip.
static CALayer *g_main_layer;
static CALayer *g_strip_layer;
static int g_strip_h;

@interface PlatDelegate : NSObject <NSWindowDelegate>
@end

@implementation PlatDelegate
- (BOOL)windowShouldClose:(id)sender {
    g_quit_requested = YES;
    return NO;
}
@end

static PlatDelegate *g_delegate;

static void layout_layers(void) {
    NSSize size = [[g_window contentView] frame].size;
    CGFloat strip = g_strip_h;
    if (strip > size.height)
        strip = size.height;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [g_strip_layer setFrame:CGRectMake(0, 0, size.width, strip)];
    [g_main_layer setFrame:CGRectMake(0, strip, size.width, size.height - strip)];
    [CATransaction commit];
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

    [[g_window contentView] setWantsLayer:YES];
    CALayer *root = [[g_window contentView] layer];
    [root setBackgroundColor:CGColorGetConstantColor(kCGColorBlack)];
    g_main_layer = [CALayer layer];
    [g_main_layer setContentsGravity:kCAGravityResizeAspect];
    [g_main_layer setContentsScale:[g_window backingScaleFactor]];
    [root addSublayer:g_main_layer];
    g_strip_layer = [CALayer layer];
    [g_strip_layer setContentsGravity:kCAGravityBottomLeft];
    [g_strip_layer setMagnificationFilter:kCAFilterNearest];
    [root addSublayer:g_strip_layer];

    [g_window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    [NSApp finishLaunching];

    NSSize size = [[g_window contentView] frame].size;
    g_last_w = (int)size.width;
    g_last_h = (int)size.height;
    layout_layers();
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
        layout_layers();
        *out = (PlatEvent){PLAT_EVENT_RESIZE, 0, g_last_w, g_last_h};
        return 1;
    }
    return 0;
}

static CGImageRef make_image(CFDataRef data, int w, int h) {
    CGDataProviderRef provider = CGDataProviderCreateWithCFData(data);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef image =
        CGImageCreate(w, h, 8, 24, (size_t)w * 3, space, kCGImageAlphaNone | kCGBitmapByteOrderDefault, provider, NULL,
                      false, kCGRenderingIntentDefault);
    CGColorSpaceRelease(space);
    CGDataProviderRelease(provider);
    return image;
}

// Sets a layer's picture at once, with no fade from the one before.
static void set_picture(CALayer *layer, CGImageRef image) {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [layer setContents:(__bridge id)image];
    [CATransaction commit];
    [CATransaction flush];
}

void plat_present(const unsigned char *rgb, int w, int h) {
    CFDataRef data = CFDataCreateWithBytesNoCopy(NULL, rgb, (CFIndex)w * h * 3, kCFAllocatorNull);
    CGImageRef image = make_image(data, w, h);
    set_picture(g_main_layer, image);
    CGImageRelease(image);
    CFRelease(data);
}

void plat_present_strip(const unsigned char *rgb, int w, int h) {
    if (w <= 0 || h <= 0)
        return;
    CFDataRef data = CFDataCreate(NULL, rgb, (CFIndex)w * h * 3);
    CGImageRef image = make_image(data, w, h);
    g_strip_h = h;
    layout_layers();
    set_picture(g_strip_layer, image);
    CGImageRelease(image);
    CFRelease(data);
}

// ---- Stickers ----

// How many stickers can exist at once, and how many entries a plat_draw can have. Plenty for a grid of thumbnails of what
// is on screen; change them here if not.
#define MAX_STICKERS 4096
#define MAX_PLACEMENTS 1024

// A sticker is a picture. `generation` goes up with each upload to a slot, so that a layer can tell a slot's new picture
// from the old one, since a discarded number comes back.
static CGImageRef g_stickers[MAX_STICKERS];
static unsigned g_generation[MAX_STICKERS];

// What each layer showed after the last plat_draw: the layers are made as they are needed, the first for the back.
typedef struct {
    CALayer *layer;
    int sticker;
    unsigned generation;
    int x, y, w, h;
    CGFloat height; // of the window, which the frame was worked out from
    int filter;
} Shown;

static Shown g_shown[MAX_PLACEMENTS];
static int g_shown_count;

int plat_upload(const unsigned char *rgb, int w, int h, int flags) {
    if (w <= 0 || h <= 0)
        return 0;
    for (int slot = 0; slot < MAX_STICKERS; slot++) {
        if (g_stickers[slot] != NULL)
            continue;
        CFIndex length = (CFIndex)w * h * 3;
        CFDataRef data = flags == PLAT_UPLOAD_NO_COPY ? CFDataCreateWithBytesNoCopy(NULL, rgb, length, kCFAllocatorNull)
                                                      : CFDataCreate(NULL, rgb, length);
        g_stickers[slot] = make_image(data, w, h);
        CFRelease(data);
        g_generation[slot]++;
        return slot + 1;
    }
    return 0;
}

void plat_discard(int sticker) {
    if (sticker < 1 || sticker > MAX_STICKERS || g_stickers[sticker - 1] == NULL)
        return;
    CGImageRelease(g_stickers[sticker - 1]);
    g_stickers[sticker - 1] = NULL;
}

// Takes a layer off the window and lets go of its picture.
static void hide(Shown *shown) {
    [shown->layer setHidden:YES];
    [shown->layer setContents:nil];
    shown->sticker = 0;
}

void plat_draw(const PlatPlacement *list, int count) {
    if (count > MAX_PLACEMENTS)
        count = MAX_PLACEMENTS;
    CGFloat height = [[g_window contentView] frame].size.height;
    CALayer *root = [[g_window contentView] layer];

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (int i = 0; i < count; i++) {
        const PlatPlacement *want = &list[i];
        Shown *shown = &g_shown[i];
        if (want->sticker < 1 || want->sticker > MAX_STICKERS || g_stickers[want->sticker - 1] == NULL) {
            if (shown->layer != nil)
                hide(shown);
            continue;
        }
        if (shown->layer == nil) {
            shown->layer = [CALayer layer];
            [shown->layer setContentsGravity:kCAGravityResize];
            // Above the layers of plat_present, and the later ones in front.
            [shown->layer setZPosition:100 + i];
            [root addSublayer:shown->layer];
            shown->w = -1; // so that nothing is taken to be set already
            shown->filter = -1;
        }
        unsigned generation = g_generation[want->sticker - 1];
        if (shown->sticker != want->sticker || shown->generation != generation) {
            [shown->layer setContents:(__bridge id)g_stickers[want->sticker - 1]];
            shown->sticker = want->sticker;
            shown->generation = generation;
        }
        if (shown->x != want->x || shown->y != want->y || shown->w != want->w || shown->h != want->h ||
            shown->height != height) {
            // The layer's origin is its bottom-left; the list's is the top-left.
            [shown->layer setFrame:CGRectMake(want->x, height - want->y - want->h, want->w, want->h)];
            shown->x = want->x;
            shown->y = want->y;
            shown->w = want->w;
            shown->h = want->h;
            shown->height = height;
        }
        if (shown->filter != want->filter) {
            NSString *filter = want->filter == PLAT_FILTER_NEAREST ? kCAFilterNearest : kCAFilterLinear;
            [shown->layer setMagnificationFilter:filter];
            [shown->layer setMinificationFilter:filter];
            shown->filter = want->filter;
        }
        [shown->layer setHidden:NO];
    }
    // Take off what the list no longer has.
    for (int i = count; i < g_shown_count; i++)
        hide(&g_shown[i]);
    g_shown_count = count;
    [CATransaction commit];
    [CATransaction flush];
}
