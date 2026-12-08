#!/usr/bin/env python3
"""Print pointer position, button mask and pressed keys on Xwayland displays.

Usage: xstate.py [DISPLAY ...]        (default: :0 :1)

Uses XQueryPointer and XQueryKeymap through ctypes on libX11. Note that on
Xwayland these reflect what gamescope delivered to that Xwayland (or what an
XTEST client injected into it); use watch-input.sh to see the source device.
"""
import ctypes
import ctypes.util
import sys

x11 = ctypes.CDLL(ctypes.util.find_library("X11") or "libX11.so.6")
x11.XOpenDisplay.restype = ctypes.c_void_p
x11.XOpenDisplay.argtypes = [ctypes.c_char_p]
x11.XDefaultRootWindow.restype = ctypes.c_ulong
x11.XDefaultRootWindow.argtypes = [ctypes.c_void_p]
x11.XKeycodeToKeysym.restype = ctypes.c_ulong
x11.XKeycodeToKeysym.argtypes = [ctypes.c_void_p, ctypes.c_ubyte, ctypes.c_int]
x11.XKeysymToString.restype = ctypes.c_char_p
x11.XKeysymToString.argtypes = [ctypes.c_ulong]
x11.XCloseDisplay.argtypes = [ctypes.c_void_p]
x11.XQueryPointer.argtypes = [ctypes.c_void_p, ctypes.c_ulong] + [ctypes.c_void_p] * 7
x11.XQueryKeymap.argtypes = [ctypes.c_void_p, ctypes.c_void_p]


def query(name):
    dpy = x11.XOpenDisplay(name.encode())
    if not dpy:
        return f"{name}: cannot open display"
    root = x11.XDefaultRootWindow(dpy)
    r, c = ctypes.c_ulong(), ctypes.c_ulong()
    rx, ry, wx, wy = (ctypes.c_int() for _ in range(4))
    mask = ctypes.c_uint()
    x11.XQueryPointer(dpy, root, ctypes.byref(r), ctypes.byref(c),
                      ctypes.byref(rx), ctypes.byref(ry),
                      ctypes.byref(wx), ctypes.byref(wy), ctypes.byref(mask))
    keys = (ctypes.c_char * 32)()
    x11.XQueryKeymap(dpy, keys)
    pressed = []
    for i in range(256):
        if keys.raw[i // 8] >> (i % 8) & 1:
            sym = x11.XKeysymToString(x11.XKeycodeToKeysym(dpy, i, 0))
            pressed.append(f"{i}({sym.decode() if sym else '?'})")
    x11.XCloseDisplay(dpy)
    return (f"{name}: pointer=({rx.value},{ry.value}) child=0x{c.value:x} "
            f"mask=0x{mask.value:x} keys=[{' '.join(pressed)}]")


for d in sys.argv[1:] or [":0", ":1"]:
    print(query(d))
