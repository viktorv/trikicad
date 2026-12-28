"""Tests the Blender add-on in Blender itself, as the Python module `bpy`.

    pip install bpy        (needs the Python version that Blender ships with)
    python tests/blender_test.py
"""
import json
import math
import os
import socket
import sys
import time

import bpy
from mathutils import Vector

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "blender"))
import palm_blender as palm  # noqa: E402


def camera(yaw, pitch, roll):
    """What the app means on screen right, up and toward the user (see Flight.swift)."""
    back = Vector((-math.sin(yaw) * math.cos(pitch), -math.cos(yaw) * math.cos(pitch), math.sin(pitch)))
    flat = Vector((math.cos(yaw), -math.sin(yaw), 0))
    above = back.cross(flat)
    return (flat * math.cos(roll) + above * math.sin(roll), above * math.cos(roll) - flat * math.sin(roll), back)


def shown(view):
    q = view.view_rotation
    return tuple(q @ Vector(a) for a in ((1, 0, 0), (0, 1, 0), (0, 0, 1)))


def near(a, b, within=1e-4):
    return all((x - y).length < within for x, y in zip(a, b))


view = palm.viewport()[3]


def look(yaw, pitch, roll):
    palm.apply({"t": "look", "yaw": yaw, "pitch": pitch, "roll": roll})


# The view is the one asked for, poles and roll included.
look(0, 0, 0)
assert near(shown(view), (Vector((1, 0, 0)), Vector((0, 0, 1)), Vector((0, -1, 0)))), shown(view)
for angles in [(0, math.pi / 2, 0), (math.pi / 2, 0, 0), (0.3, -0.7, 2.5), (3.0, 1.2, -1.1), (-2.5, -math.pi / 2, 0.4)]:
    look(*angles)
    assert near(shown(view), camera(*angles)), (angles, shown(view))

# A camera view would not show the change.
view.view_perspective = "CAMERA"
look(0, 0, 0)
assert view.view_perspective == "PERSP"

# Drag right turns the model counterclockwise seen from above; drag down brings its top forward.
look(0, 0, 0)
palm.apply({"t": "axis", "x": 100, "y": 0})
right, up, back = shown(view)
assert back.x < -0.5 and abs(back.z) < 1e-4 and abs(math.acos(-back.y) - 0.8) < 1e-3, back
look(0, 0, 0)
palm.apply({"t": "axis", "x": 0, "y": 100})
right, up, back = shown(view)
assert back.z > 0.5 and abs(back.x) < 1e-4, back

# In pan mode the content follows the drag and the view does not turn.
palm.apply({"t": "mode", "mode": "pan", "on": True})
look(0, 0, 0)
view.view_location = (0, 0, 0)
turned = shown(view)
palm.apply({"t": "axis", "x": 100, "y": 0})
assert view.view_location.x < -0.1 and abs(view.view_location.z) < 1e-6, view.view_location
palm.apply({"t": "axis", "x": 0, "y": 100})
assert view.view_location.z > 0.1, view.view_location
assert near(shown(view), turned)
palm.apply({"t": "mode", "mode": "pan", "on": False})

# Forward zooms in.
view.view_distance = 10
palm.apply({"t": "zoom", "d": 5})
closer = view.view_distance
assert closer < 8, closer
palm.apply({"t": "zoom", "d": -5})
assert abs(view.view_distance - 10) < 1e-4

# Fit runs; nonsense is ignored.
palm.apply({"t": "view", "name": "fit"})
for nonsense in [{"t": "nonsense"}, {"t": "axis", "x": "a"}, {"t": "look"}, {"t": "zoom", "d": None}, {}]:
    palm.apply(nonsense)

# The link to the app: it says who it is, keeps only the latest view, and comes back after a break.
server = socket.socket()
server.bind(("127.0.0.1", 0))
server.listen()
server.settimeout(6)
link = palm.Link(server.getsockname()[1])
link.start()
client, _ = server.accept()
client.settimeout(3)
assert json.loads(client.makefile().readline()) == {"t": "hello", "app": "blender"}
client.sendall(b'{"t":"hello","server":"TrikiCAD"}\n{"t":"look","yaw":1,"pitch":0,"roll":0}\n'
               b'{"t":"zoom","d":1}\nnot json\n[1]\n{"t":"look","yaw":0.5,"pitch":0,"roll":0}\n')


def wait(what, done):
    start = time.time()
    while not done():
        assert time.time() - start < 6, what
        time.sleep(0.01)


wait("the messages", lambda: link.waiting() == 2)
assert link.connected
assert [m["t"] for m in link.take()] == ["zoom", "look"] and link.take() == []
client.close()
client, _ = server.accept()
assert not link.connected
link.stop()
link.join(3)
assert not link.is_alive()
client.close()
server.close()

palm.register()
assert bpy.app.timers.is_registered(palm.tick)
assert palm.tick() > 0
palm.unregister()
assert not bpy.app.timers.is_registered(palm.tick)
print("PASS blender %s: view set, orbit, pan, zoom, link, register" % bpy.app.version_string)
