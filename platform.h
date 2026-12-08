#ifndef PLATFORM_H
#define PLATFORM_H

enum {
    PLAT_EVENT_NONE = 0,
    PLAT_EVENT_KEY_DOWN,
    PLAT_EVENT_KEY_UP,
    PLAT_EVENT_MOUSE_MOVE,
    PLAT_EVENT_CLICK,
    PLAT_EVENT_RESIZE,
    PLAT_EVENT_QUIT,
};

// Keys, named by physical position, not by the character they type.
enum {
    PLAT_KEY_UNKNOWN = 0,
    PLAT_KEY_LEFT,
    PLAT_KEY_RIGHT,
    PLAT_KEY_ESCAPE,
    PLAT_KEY_SPACE,
};

typedef struct {
    int kind; // PLAT_EVENT_*
    int key;  // key code, for key events
    int x, y; // mouse position, or new size for RESIZE; for KEY_DOWN, x is 1 if the key is repeating from being held
} PlatEvent;

void plat_open_window(int w, int h, const char *title);

// Returns 1 and fills *out if an event was pending, else 0. Never blocks.
int plat_poll_event(PlatEvent *out);

// Show a w*h RGB (3 bytes per pixel, no alpha) buffer in the window. The buffer is not copied: it must stay as it is
// until the next call, or the end of the program.
void plat_present(const unsigned char *rgb, int w, int h);

// Show a w*h RGB buffer (same layout as above) in a strip along the bottom of the window: h pixels high, one pixel to a
// point, at the left. The picture from plat_present gets the rest of the window above it. The buffer is copied.
void plat_present_strip(const unsigned char *rgb, int w, int h);

#endif
