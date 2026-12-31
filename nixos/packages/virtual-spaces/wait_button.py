"""Wait until X11 reports a mouse button as released."""

import ctypes
import os
import sys
import time


def wait_for_release(button: int) -> None:
    x = ctypes.CDLL(os.environ.get("VIRTUAL_SPACES_LIBX11", "libX11.so.6"))
    x.XOpenDisplay.restype = ctypes.c_void_p
    x.XDefaultRootWindow.restype = ctypes.c_ulong
    screen = ctypes.c_void_p(x.XOpenDisplay(None))
    if not screen:
        sys.exit("cannot open the screen to check the click")
    root = ctypes.c_ulong(x.XDefaultRootWindow(screen))
    windows = [ctypes.c_ulong(), ctypes.c_ulong()]
    places = [ctypes.c_int() for _ in range(4)]
    mask = ctypes.c_uint()
    while x.XQueryPointer(screen, root, *map(ctypes.byref, (*windows, *places, mask))):
        if not mask.value & (1 << (7 + button)):
            return
        time.sleep(0.01)
    sys.exit("the pointer is on another screen")


if __name__ == "__main__":
    wait_for_release(int(sys.argv[1]))
