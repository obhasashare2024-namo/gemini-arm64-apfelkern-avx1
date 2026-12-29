#!/usr/bin/env python3
import os, socket, struct, sys, threading, time
import gi
gi.require_version("Gtk", "3.0")
from gi.repository import Gtk, Gdk, GdkPixbuf, GLib

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 27042
K_FRAME = 0x42464449
K_POINTER = 0x52504449
K_WHEEL = 0x52434449
K_KEY = 0x594B4449

def keyval_to_hid(kv):
    if 0x61 <= kv <= 0x7a: return 4 + (kv - 0x61)
    if 0x41 <= kv <= 0x5a: return 4 + (kv - 0x41)
    if 0x31 <= kv <= 0x39: return 30 + (kv - 0x31)
    if kv == 0x30: return 39
    table = {
        Gdk.KEY_Return: 40, Gdk.KEY_KP_Enter: 40, Gdk.KEY_Escape: 41,
        Gdk.KEY_BackSpace: 42, Gdk.KEY_Tab: 43, Gdk.KEY_space: 44,
        Gdk.KEY_minus: 45, Gdk.KEY_underscore: 45, Gdk.KEY_equal: 46, Gdk.KEY_plus: 46,
        Gdk.KEY_bracketleft: 47, Gdk.KEY_braceleft: 47,
        Gdk.KEY_bracketright: 48, Gdk.KEY_braceright: 48,
        Gdk.KEY_backslash: 49, Gdk.KEY_bar: 49,
        Gdk.KEY_semicolon: 51, Gdk.KEY_colon: 51,
        Gdk.KEY_apostrophe: 52, Gdk.KEY_quotedbl: 52,
        Gdk.KEY_grave: 53, Gdk.KEY_asciitilde: 53,
        Gdk.KEY_comma: 54, Gdk.KEY_less: 54,
        Gdk.KEY_period: 55, Gdk.KEY_greater: 55,
        Gdk.KEY_slash: 56, Gdk.KEY_question: 56,
        Gdk.KEY_Right: 79, Gdk.KEY_Left: 80, Gdk.KEY_Down: 81, Gdk.KEY_Up: 82,
        Gdk.KEY_Delete: 76, Gdk.KEY_Home: 74, Gdk.KEY_End: 77,
        Gdk.KEY_Page_Up: 75, Gdk.KEY_Page_Down: 78,
        Gdk.KEY_Shift_L: 225, Gdk.KEY_Shift_R: 229,
        Gdk.KEY_Control_L: 224, Gdk.KEY_Control_R: 228,
        Gdk.KEY_Alt_L: 226, Gdk.KEY_Alt_R: 230,
        Gdk.KEY_Super_L: 227, Gdk.KEY_Super_R: 231,
    }
    return table.get(kv, 0)

class MacPanelViewer(Gtk.Window):
    def __init__(self, port):
        super().__init__(title="macOS 26.6.2 (25G83) - Live AVX1 (Apfelkern :27042)")
        self.port = port
        self.set_default_size(1120, 700)
        self.sock = None
        self.lock = threading.Lock()
        self.fb_w = 1440
        self.fb_h = 900
        self.buttons = 0
        self.last_pb = None

        self.area = Gtk.DrawingArea()
        self.area.set_can_focus(True)
        self.area.add_events(
            Gdk.EventMask.POINTER_MOTION_MASK
            | Gdk.EventMask.BUTTON_PRESS_MASK
            | Gdk.EventMask.BUTTON_RELEASE_MASK
            | Gdk.EventMask.SCROLL_MASK
            | Gdk.EventMask.KEY_PRESS_MASK
            | Gdk.EventMask.KEY_RELEASE_MASK
        )
        self.area.connect("draw", self.on_draw)
        self.area.connect("motion-notify-event", self.on_motion)
        self.area.connect("button-press-event", self.on_btn)
        self.area.connect("button-release-event", self.on_btn)
        self.area.connect("scroll-event", self.on_scroll)
        self.area.connect("key-press-event", self.on_key, 1)
        self.area.connect("key-release-event", self.on_key, 0)
        self.add(self.area)
        self.connect("destroy", Gtk.main_quit)
        threading.Thread(target=self.recv_loop, daemon=True).start()

    def send(self, data):
        with self.lock:
            if self.sock:
                try:
                    self.sock.sendall(data)
                except OSError:
                    pass

    def _norm(self, ev):
        aw = max(1, self.area.get_allocated_width())
        ah = max(1, self.area.get_allocated_height())
        return max(0.0, min(1.0, ev.x / aw)), max(0.0, min(1.0, ev.y / ah))

    def on_motion(self, w, ev):
        x, y = self._norm(ev)
        self.send(struct.pack("<IffII", K_POINTER, x, y, self.buttons, 0))
        return True

    def on_btn(self, w, ev):
        self.area.grab_focus()
        mask = 1 if ev.button == 1 else (2 if ev.button == 3 else 4)
        if ev.type == Gdk.EventType.BUTTON_PRESS:
            self.buttons |= mask
        elif ev.type == Gdk.EventType.BUTTON_RELEASE:
            self.buttons &= ~mask
        x, y = self._norm(ev)
        self.send(struct.pack("<IffII", K_POINTER, x, y, self.buttons, 0))
        return True

    def on_scroll(self, w, ev):
        dy = 0.0
        if ev.direction == Gdk.ScrollDirection.UP: dy = -10.0
        elif ev.direction == Gdk.ScrollDirection.DOWN: dy = 10.0
        elif ev.direction == Gdk.ScrollDirection.SMOOTH:
            ok, dx, sdy = ev.get_scroll_deltas()
            if ok: dy = sdy * 15.0
        if dy != 0.0:
            self.send(struct.pack("<IfIII", K_WHEEL, dy, 0, 0, 0))
        return True

    def on_key(self, w, ev, down):
        hid = keyval_to_hid(ev.keyval)
        if hid:
            self.send(struct.pack("<IIIII", K_KEY, 7, hid, down, 0))
        return True

    def on_draw(self, w, cr):
        if not self.last_pb:
            return False
        aw = w.get_allocated_width()
        ah = w.get_allocated_height()
        pb = self.last_pb.scale_simple(aw, ah, GdkPixbuf.InterpType.BILINEAR)
        Gdk.cairo_set_source_pixbuf(cr, pb, 0, 0)
        cr.paint()
        return True

    def _rd(self, s, n):
        b = bytearray()
        while len(b) < n:
            c = s.recv(n - len(b))
            if not c:
                raise EOFError
            b.extend(c)
        return bytes(b)

    def recv_loop(self):
        while True:
            try:
                s = socket.create_connection(("127.0.0.1", self.port), timeout=5)
                s.settimeout(None)
                with self.lock:
                    self.sock = s
                print(f"CONNECTED :{self.port}", flush=True)
                while True:
                    magic, w, h, seq = struct.unpack("<4I", self._rd(s, 16))
                    if magic != K_FRAME:
                        continue
                    px = self._rd(s, w * h * 4)
                    # RGBX -> make alpha 255
                    arr = bytearray(px)
                    arr[3::4] = b"\xff" * (w * h)
                    pb = GdkPixbuf.Pixbuf.new_from_bytes(
                        GLib.Bytes.new(bytes(arr)), GdkPixbuf.Colorspace.RGB, True, 8, w, h, w * 4
                    )
                    GLib.idle_add(self._set_pb, pb, w, h)
            except Exception as e:
                print(f"RECV_ERR {e}", flush=True)
                time.sleep(1)

    def _set_pb(self, pb, w, h):
        self.last_pb = pb
        self.fb_w, self.fb_h = w, h
        self.area.queue_draw()
        return False

if __name__ == "__main__":
    win = MacPanelViewer(PORT)
    win.show_all()
    Gtk.main()
