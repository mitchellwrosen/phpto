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

// ---- Stickers: pixels are handed over once, and the window is described by a list. ----
//
// Positions and sizes are in points, with the origin at the top-left of the window and y growing downwards (as for
// mouse events).

enum {
    PLAT_UPLOAD_COPY = 0,    // the platform keeps its own copy of the pixels
    PLAT_UPLOAD_NO_COPY = 1, // the platform reads the caller's buffer, which must stay as it is until the sticker is
                             // discarded
};

enum {
    PLAT_FILTER_SMOOTH = 0,  // blend the pixels around; for pictures shown smaller or at their size
    PLAT_FILTER_NEAREST = 1, // take the closest pixel; for crisp blocks
};

// Takes a w*h RGB buffer (3 bytes per pixel, no alpha). Returns a number naming the sticker, or 0 if it could not be
// made. The numbers are the platform's to hand out, and a discarded number can come back.
int plat_upload(const unsigned char *rgb, int w, int h, int flags);

// Frees a sticker. It must not be in the list of any later plat_draw.
void plat_discard(int sticker);

// One entry of what is to be on the window: `sticker` stretched to the rectangle (x, y, w, h), with `filter`. Six ints
// to an entry, in this order, so that a caller can pass an array of ints.
typedef struct {
    int sticker;
    int x, y, w, h;
    int filter; // PLAT_FILTER_*
} PlatPlacement;

// Makes the window show these, the first at the back and the last in front. Whatever the last call showed and this one
// does not is taken off. Nothing is remembered about the order of calls: the list is the whole scene.
void plat_draw(const PlatPlacement *list, int count);

#endif
