#include "platform.h"
#include <stdio.h>
#include <stdlib.h>

enum { W = 640, H = 400 };

int main(void) {
    plat_open_window(800, 600, "phpto");

    unsigned char *pixels = malloc(W * H * 4);
    for (int y = 0; y < H; y++)
        for (int x = 0; x < W; x++) {
            unsigned char *p = pixels + (y * W + x) * 4;
            p[0] = x * 255 / W;
            p[1] = y * 255 / H;
            p[2] = 128;
            p[3] = 255;
        }
    plat_present(pixels, W, H);

    for (;;) {
        PlatEvent e;
        while (plat_poll_event(&e)) {
            if (e.kind != PLAT_EVENT_MOUSE_MOVE)
                printf("event kind=%d key=%d x=%d y=%d\n", e.kind, e.key, e.x, e.y);
            if (e.kind == PLAT_EVENT_QUIT ||
                (e.kind == PLAT_EVENT_KEY_DOWN && e.key == PLAT_KEY_ESCAPE))
                return 0;
        }
    }
}
