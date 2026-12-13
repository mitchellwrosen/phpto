#include "platform.h"
#include <sys/stat.h>
#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>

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

// ---- Stickers ----

// How many stickers can exist at once, and how many entries a plat_draw can have. A sticker for each of the 4096
// thumbnails of the app's store and some more; change them here if not.
#define MAX_STICKERS 8192
#define MAX_PLACEMENTS 1024

// A layer of Core Animation and what it was last given, so that a draw sets only what is different.
typedef struct {
    CALayer *layer; // nil until it is first needed
    CGImageRef contents;
    int x, y, w, h;
    CGFloat height; // of the window, which the frame was worked out from
    int z;
    int filter;
    BOOL visible;
    unsigned epoch; // the plat_draw that last used it
} Shown;

// A sticker is a picture, and the layer that shows it: it is given the picture once and the draw only moves it.
typedef struct {
    CGImageRef image; // NULL when the slot is free
    Shown shown;
} Sticker;

static Sticker g_stickers[MAX_STICKERS];

// A sticker that is in the list twice shows in the first place with its own layer, and in the others with these, which
// are given their picture each time it differs.
static Shown g_extras[MAX_PLACEMENTS];

// The layers the last draw used, for taking off those that this one does not.
static Shown *g_previous[MAX_PLACEMENTS];
static int g_previous_count;
static unsigned g_epoch;

int plat_upload(const unsigned char *rgb, int w, int h) {
    if (w <= 0 || h <= 0)
        return 0;
    for (int slot = 0; slot < MAX_STICKERS; slot++) {
        if (g_stickers[slot].image != NULL)
            continue;
        CFIndex length = (CFIndex)w * h * 3;
        CFDataRef data = CFDataCreate(NULL, rgb, length);
        g_stickers[slot].image = make_image(data, w, h);
        CFRelease(data);
        return slot + 1;
    }
    return 0;
}

void plat_discard(int sticker) {
    if (sticker < 1 || sticker > MAX_STICKERS || g_stickers[sticker - 1].image == NULL)
        return;
    Sticker *s = &g_stickers[sticker - 1];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [s->shown.layer removeFromSuperlayer];
    [CATransaction commit];
    CGImageRelease(s->image);
    *s = (Sticker){0};
}

// Puts a layer where the entry says, setting only what is different from what it has.
static void place(Shown *shown, CALayer *root, CGImageRef image, const PlatPlacement *want, int z, CGFloat height) {
    if (shown->layer == nil) {
        shown->layer = [CALayer layer];
        [shown->layer setContentsGravity:kCAGravityResize];
        [shown->layer setHidden:YES];
        [root addSublayer:shown->layer];
        shown->w = -1; // so that nothing is taken to be set already
        shown->filter = -1;
        shown->z = -1;
    }
    if (shown->contents != image) {
        [shown->layer setContents:(__bridge id)image];
        shown->contents = image;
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
    if (shown->z != z) {
        [shown->layer setZPosition:z];
        shown->z = z;
    }
    if (shown->filter != want->filter) {
        NSString *filter = want->filter == PLAT_FILTER_NEAREST ? kCAFilterNearest : kCAFilterLinear;
        [shown->layer setMagnificationFilter:filter];
        [shown->layer setMinificationFilter:filter];
        shown->filter = want->filter;
    }
    if (!shown->visible) {
        [shown->layer setHidden:NO];
        shown->visible = YES;
    }
}

static void take_off(Shown *shown, BOOL is_extra) {
    if (shown->layer == nil || !shown->visible)
        return;
    [shown->layer setHidden:YES];
    shown->visible = NO;
    if (is_extra) {
        // An extra layer is not left holding a picture that may be discarded.
        [shown->layer setContents:nil];
        shown->contents = NULL;
    }
}

void plat_draw(const PlatPlacement *list, int count) {
    if (count > MAX_PLACEMENTS)
        count = MAX_PLACEMENTS;
    CGFloat height = [[g_window contentView] frame].size.height;
    CALayer *root = [[g_window contentView] layer];
    unsigned epoch = ++g_epoch;
    Shown *used[MAX_PLACEMENTS];
    int used_count = 0;
    int extras = 0;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (int i = 0; i < count; i++) {
        const PlatPlacement *want = &list[i];
        if (want->sticker < 1 || want->sticker > MAX_STICKERS || g_stickers[want->sticker - 1].image == NULL)
            continue;
        Sticker *sticker = &g_stickers[want->sticker - 1];
        Shown *shown = &sticker->shown;
        BOOL is_extra = shown->epoch == epoch;
        if (is_extra)
            shown = &g_extras[extras++];
        shown->epoch = epoch;
        place(shown, root, sticker->image, want, i, height);
        used[used_count++] = shown;
    }
    // Take off what the list no longer has.
    for (int i = 0; i < g_previous_count; i++) {
        if (g_previous[i]->epoch != epoch)
            take_off(g_previous[i], g_previous[i] >= g_extras && g_previous[i] < g_extras + MAX_PLACEMENTS);
    }
    for (int i = 0; i < used_count; i++)
        g_previous[i] = used[i];
    g_previous_count = used_count;
    [CATransaction commit];
    [CATransaction flush];
}

int plat_file_stamp(const char *path, long long *out) {
    struct stat st;
    if (stat(path, &st) != 0)
        return 0;
    out[0] = st.st_size;
    out[1] = (long long)st.st_mtimespec.tv_sec * 1000000000LL + st.st_mtimespec.tv_nsec;
    return 1;
}
