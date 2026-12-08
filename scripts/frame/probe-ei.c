/* Throwaway probe: connect to the EIS socket named by LIBEI_SOCKET (no portal),
 * then send pointer motion (+100,+50 in 10 steps), a Shift tap and one scroll
 * notch down.  Build on the Frame: gcc -o probe-ei probe-ei.c $(pkg-config --cflags --libs libei-1.0) */
#include <libei.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <linux/input-event-codes.h>

static void msleep(int ms) { struct timespec t = {0, ms * 1000000L}; nanosleep(&t, NULL); }

int main(void) {
    struct ei *ei = ei_new_sender(NULL);
    ei_configure_name(ei, "lan-mouse-ei-probe");
    int rc = ei_setup_backend_socket(ei, NULL);
    if (rc) { fprintf(stderr, "ei_setup_backend_socket: %d\n", rc); return 1; }
    printf("connected to EIS via LIBEI_SOCKET=%s\n", getenv("LIBEI_SOCKET"));
    struct ei_device *ptr = NULL, *kbd = NULL;
    uint32_t seq = 1;
    struct pollfd p = { ei_get_fd(ei), POLLIN, 0 };
    time_t start = time(NULL);
    while (time(NULL) - start < 5 && !(ptr && kbd)) {
        poll(&p, 1, 200);
        ei_dispatch(ei);
        struct ei_event *e;
        while ((e = ei_get_event(ei))) {
            enum ei_event_type t = ei_event_get_type(e);
            printf("event: %s\n", ei_event_type_to_string(t));
            if (t == EI_EVENT_SEAT_ADDED) {
                ei_seat_bind_capabilities(ei_event_get_seat(e), EI_DEVICE_CAP_POINTER,
                    EI_DEVICE_CAP_KEYBOARD, EI_DEVICE_CAP_BUTTON, EI_DEVICE_CAP_SCROLL, NULL);
            } else if (t == EI_EVENT_DEVICE_RESUMED) {
                struct ei_device *d = ei_event_get_device(e);
                printf("  device resumed: %s ptr=%d kbd=%d scroll=%d\n", ei_device_get_name(d),
                    ei_device_has_capability(d, EI_DEVICE_CAP_POINTER),
                    ei_device_has_capability(d, EI_DEVICE_CAP_KEYBOARD),
                    ei_device_has_capability(d, EI_DEVICE_CAP_SCROLL));
                if (ei_device_has_capability(d, EI_DEVICE_CAP_POINTER) && !ptr) ptr = ei_device_ref(d);
                if (ei_device_has_capability(d, EI_DEVICE_CAP_KEYBOARD) && !kbd) kbd = ei_device_ref(d);
                ei_device_start_emulating(d, seq++);
            } else if (t == EI_EVENT_DISCONNECT) { printf("disconnected\n"); return 1; }
            ei_event_unref(e);
        }
    }
    if (!ptr) { printf("no pointer device\n"); return 1; }
    for (int i = 0; i < 10; i++) {
        ei_device_pointer_motion(ptr, 10, 5); ei_device_frame(ptr, ei_now(ei)); ei_dispatch(ei); msleep(20);
    }
    if (ei_device_has_capability(ptr, EI_DEVICE_CAP_SCROLL)) {
        ei_device_scroll_discrete(ptr, 0, 120); ei_device_frame(ptr, ei_now(ei)); ei_dispatch(ei);
        printf("sent scroll\n");
    }
    if (kbd) {
        ei_device_keyboard_key(kbd, KEY_LEFTSHIFT, true); ei_device_frame(kbd, ei_now(ei)); ei_dispatch(ei); msleep(50);
        ei_device_keyboard_key(kbd, KEY_LEFTSHIFT, false); ei_device_frame(kbd, ei_now(ei)); ei_dispatch(ei);
        printf("sent shift tap\n");
    }
    msleep(200);
    ei_dispatch(ei);
    printf("sent motion +100,+50\n");
    ei_unref(ei);
    return 0;
}
