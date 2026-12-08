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
            if ([ev type] == NSEventTypeKeyDown && [ev isARepeat])
                continue;
            out->kind = [ev type] == NSEventTypeKeyDown ? PLAT_EVENT_KEY_DOWN : PLAT_EVENT_KEY_UP;
            out->key = translate_key([ev keyCode]);
            out->x = out->y = 0;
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
