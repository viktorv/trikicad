# SPDX-License-Identifier: MIT
"""Lets the PALM app turn, move and zoom Blender's 3D view.

Install: Edit > Preferences > Add-ons > the arrow menu > Install from Disk, pick this file,
then tick "PALM controller". The add-on connects to PALM on 127.0.0.1:8765 and only ever
changes the view, never the scene.
"""
import json
import math
import socket
import threading

import bpy
from mathutils import Matrix, Quaternion, Vector

bl_info = {
    "name": "PALM controller",
    "author": "TrikiCAD",
    "version": (0, 1, 0),
    "blender": (4, 2, 0),
    "location": "3D Viewport",
    "description": "Turn, move and zoom the view with the PALM app",
    "category": "3D View",
}

PORT = 8765
# The same amounts as SolidCraft, so PALM's speeds feel alike in both.
TURN_PER_POINT = 0.008  # radians
PAN_PER_POINT = 0.0015  # of the distance to the view's centre
ZOOM_PER_STEP = 0.08


class Link(threading.Thread):
    """Reads what PALM asks for, off the main thread. Blender's data is not touched here."""

    def __init__(self, port=PORT):
        super().__init__(daemon=True)
        self.port = port
        self.connected = False
        self._lock = threading.Lock()
        self._queue = []
        self._done = threading.Event()
        self._socket = None

    def run(self):
        while not self._done.is_set():
            try:
                with socket.create_connection(("127.0.0.1", self.port), timeout=2) as line:
                    self._socket = line
                    line.sendall(b'{"t":"hello","app":"blender"}\n')
                    line.settimeout(None)
                    buffer = b""
                    while not self._done.is_set() and len(buffer) < 65536:
                        chunk = line.recv(4096)
                        if not chunk:
                            break
                        *lines, buffer = (buffer + chunk).split(b"\n")
                        for text in lines:
                            self._put(text)
            except OSError:
                pass  # PALM is not running
            self.connected = False
            self._done.wait(2)

    def _put(self, text):
        try:
            message = json.loads(text)
            kind = message["t"]
        except (ValueError, KeyError, TypeError):
            return
        if kind == "hello":
            self.connected = True
            return
        with self._lock:
            if kind == "look":  # only the latest view matters
                self._queue = [m for m in self._queue if m["t"] != "look"]
            self._queue.append(message)
            del self._queue[:-200]  # while Blender is busy, old movements are dropped

    def waiting(self):
        with self._lock:
            return len(self._queue)

    def take(self):
        with self._lock:
            messages, self._queue = self._queue, []
        return messages

    def stop(self):
        self._done.set()
        if self._socket:
            try:
                self._socket.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass


_link = None
_pan = False


def viewport():
    """The largest 3D view: its window, area, main region and view."""
    best = None
    for window in bpy.context.window_manager.windows:
        for area in window.screen.areas:
            if area.type == "VIEW_3D" and (best is None or area.width * area.height > best[1].width * best[1].height):
                region = next((r for r in area.regions if r.type == "WINDOW"), None)
                best = (window, area, region, area.spaces.active.region_3d)
    return best


def _look(view, yaw, pitch, roll):
    """Radians turned, then the top toward the user, then rolled clockwise, as PALM counts them."""
    back = Vector((-math.sin(yaw) * math.cos(pitch), -math.cos(yaw) * math.cos(pitch), math.sin(pitch)))
    flat = Vector((math.cos(yaw), -math.sin(yaw), 0))
    above = back.cross(flat)
    right = flat * math.cos(roll) + above * math.sin(roll)
    up = above * math.cos(roll) - flat * math.sin(roll)
    view.view_rotation = Matrix((right, up, back)).transposed().to_quaternion()


def _drag(view, x, y):
    """A drag of so many points right and down, as with the mouse."""
    if _pan:
        right = view.view_rotation @ Vector((1, 0, 0))
        up = view.view_rotation @ Vector((0, 1, 0))
        view.view_location += (up * y - right * x) * (view.view_distance * PAN_PER_POINT)
    else:  # turntable: about the scene's vertical, then about the view's own side axis
        around = Quaternion((0, 0, 1), -x * TURN_PER_POINT)
        over = Quaternion((1, 0, 0), -y * TURN_PER_POINT)
        view.view_rotation = around @ view.view_rotation @ over


def apply(message):
    """Does one thing PALM asked for. What makes no sense is ignored."""
    global _pan
    try:
        kind = message["t"]
        if kind == "mode":
            if message["mode"] == "pan":
                _pan = bool(message["on"])
            return
        target = viewport()
        if target is None:
            return
        window, area, region, view = target
        if kind == "look":
            angles = [float(message[name]) for name in ("yaw", "pitch", "roll")]
            _leave_camera(view)
            _look(view, *angles)
        elif kind == "axis":
            x, y = float(message["x"]), float(message["y"])
            _leave_camera(view)
            _drag(view, x, y)
        elif kind == "zoom":
            step = float(message["d"])
            _leave_camera(view)
            view.view_distance = max(0.01, view.view_distance * math.exp(-step * ZOOM_PER_STEP))
        elif kind == "view" and message["name"] == "fit":
            with bpy.context.temp_override(window=window, area=area, region=region):
                bpy.ops.view3d.view_all()
        area.tag_redraw()
    except (KeyError, TypeError, ValueError, RuntimeError):
        pass


def _leave_camera(view):
    """Through a camera the view would not move."""
    if view.view_perspective == "CAMERA":
        view.view_perspective = "PERSP"


def tick():
    if _link:
        for message in _link.take():
            apply(message)
    return 1 / 120


def register():
    global _link
    _link = Link()
    _link.start()
    bpy.app.timers.register(tick, persistent=True)


def unregister():
    global _link
    if bpy.app.timers.is_registered(tick):
        bpy.app.timers.unregister(tick)
    if _link:
        _link.stop()
        _link = None
