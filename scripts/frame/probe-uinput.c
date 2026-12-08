/* Throwaway probe: create a virtual mouse+keyboard through /dev/uinput, wait
 * for the compositor to pick it up, then send motion (+100,+50 in 10 steps),
 * one scroll notch down and a Shift tap.  Build: gcc -o probe-uinput probe-uinput.c */
#include <fcntl.h>
#include <linux/uinput.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>
#include <stdlib.h>

static int fd;
static void emit(int type, int code, int val) {
    struct input_event ie = {0};
    ie.type = type; ie.code = code; ie.value = val;
    if (write(fd, &ie, sizeof ie) != sizeof ie) perror("write");
}
static void syn(void) { emit(EV_SYN, SYN_REPORT, 0); }

int main(int argc, char **argv) {
    int settle = argc > 1 ? atoi(argv[1]) : 1000;
    fd = open("/dev/uinput", O_WRONLY | O_NONBLOCK);
    if (fd < 0) { perror("open /dev/uinput"); return 1; }
    ioctl(fd, UI_SET_EVBIT, EV_KEY);
    ioctl(fd, UI_SET_EVBIT, EV_REL);
    ioctl(fd, UI_SET_RELBIT, REL_X);
    ioctl(fd, UI_SET_RELBIT, REL_Y);
    ioctl(fd, UI_SET_RELBIT, REL_WHEEL);
    ioctl(fd, UI_SET_RELBIT, REL_HWHEEL);
    ioctl(fd, UI_SET_RELBIT, REL_WHEEL_HI_RES);
    ioctl(fd, UI_SET_RELBIT, REL_HWHEEL_HI_RES);
    for (int k = BTN_LEFT; k <= BTN_TASK; k++) ioctl(fd, UI_SET_KEYBIT, k);
    for (int k = 1; k < 249; k++) ioctl(fd, UI_SET_KEYBIT, k);
    struct uinput_setup us = {0};
    us.id.bustype = BUS_VIRTUAL; us.id.vendor = 0x1d6b; us.id.product = 0x4c4d;
    strcpy(us.name, "lan-mouse uinput probe");
    if (ioctl(fd, UI_DEV_SETUP, &us) || ioctl(fd, UI_DEV_CREATE)) { perror("uinput setup"); return 1; }
    char sys[64] = "?"; ioctl(fd, UI_GET_SYSNAME(sizeof sys), sys);
    printf("created /sys/devices/virtual/input/%s, settling %d ms\n", sys, settle);
    usleep(settle * 1000);
    for (int i = 0; i < 10; i++) { emit(EV_REL, REL_X, 10); emit(EV_REL, REL_Y, 5); syn(); usleep(20000); }
    emit(EV_REL, REL_WHEEL, -1); emit(EV_REL, REL_WHEEL_HI_RES, -120); syn();
    usleep(50000);
    emit(EV_KEY, KEY_LEFTSHIFT, 1); syn(); usleep(50000);
    emit(EV_KEY, KEY_LEFTSHIFT, 0); syn();
    usleep(300000);
    printf("sent motion +100,+50, scroll down, shift tap\n");
    ioctl(fd, UI_DEV_DESTROY);
    close(fd);
    return 0;
}
