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
    PLAT_EVENT_FOCUS_LOST, // the window is no longer the one keys go to; a key pressed in it may be let go of elsewhere
};

// Keys, named by physical position, not by the character they type.
enum {
    PLAT_KEY_UNKNOWN = 0,
    PLAT_KEY_LEFT,
    PLAT_KEY_RIGHT,
    PLAT_KEY_ESCAPE,
    PLAT_KEY_SPACE,
    PLAT_KEY_UP,
    PLAT_KEY_DOWN,
};

typedef struct {
    int kind; // PLAT_EVENT_*
    int key;  // key code, for key events
    int x, y; // mouse position, or new size for RESIZE; for KEY_DOWN, x is 1 if the key is repeating from being held
} PlatEvent;

void plat_open_window(int w, int h, const char *title);

// Returns 1 and fills *out if an event was pending, else 0. Never blocks.
int plat_poll_event(PlatEvent *out);

// Blocks until an event is pending (which it leaves for `plat_poll_event`), or `plat_wake` has been called, or
// `timeout_ms` has passed. A `plat_wake` that comes before the wait makes it return at once.
void plat_wait(int timeout_ms);

// Makes `plat_wait` return. It can be called from any thread, and before the window is open, when it does nothing.
void plat_wake(void);

// ---- Stickers: pixels are handed over once, and the window is described by a list. ----
//
// Positions and sizes are in points, with the origin at the top-left of the window and y growing downwards (as for
// mouse events).

enum {
    PLAT_FILTER_SMOOTH = 0,  // blend the pixels around; for pictures shown smaller or at their size
    PLAT_FILTER_NEAREST = 1, // take the closest pixel; for crisp blocks
};

// Takes a w*h RGB buffer (3 bytes per pixel, no alpha), and keeps its own copy: the buffer is the caller's again when
// this returns. Returns a number naming the sticker, or 0 if it could not be made. The numbers are the platform's to
// hand out, and a discarded number can come back.
int plat_upload(const unsigned char *rgb, int w, int h);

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

// The size in bytes and the time of last modification, in nanoseconds since 1970, of the file at the NUL-terminated
// `path`, put in out[0] and out[1]. Returns 1, or 0 if there is no such file.
int plat_file_stamp(const char *path, long long *out);

#endif
