#include "platform.h"
#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>

static NSWindow *g_window;
static BOOL g_quit_requested;

static int g_last_h;
static int g_last_w;

@interface PlatDelegate : NSObject <NSWindowDelegate>
@end

@implementation PlatDelegate
- (BOOL)windowShouldClose:(id)sender {
    g_quit_requested = YES;
    return NO;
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
    [[[g_window contentView] layer] setContentsGravity:kCAGravityResizeAspect];
    [[[g_window contentView] layer] setBackgroundColor:CGColorGetConstantColor(kCGColorBlack)];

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
        *out = (PlatEvent){PLAT_EVENT_RESIZE, 0, g_last_w, g_last_h};
        return 1;
    }
    return 0;
}

void plat_present(const unsigned char *rgb, int w, int h) {
    CFDataRef data = CFDataCreateWithBytesNoCopy(NULL, rgb, (CFIndex)w * h * 3, kCFAllocatorNull);
    CGDataProviderRef provider = CGDataProviderCreateWithCFData(data);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef image =
        CGImageCreate(w, h, 8, 24, (size_t)w * 3, space, kCGImageAlphaNone | kCGBitmapByteOrderDefault, provider, NULL,
                      false, kCGRenderingIntentDefault);
    [[[g_window contentView] layer] setContents:(__bridge id)image];
    [CATransaction flush];

    CGImageRelease(image);
    CGColorSpaceRelease(space);
    CGDataProviderRelease(provider);
    CFRelease(data);
}
