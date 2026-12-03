"""Guided tabletop calibration. The driver owns Bluetooth and supplies fresh samples."""
import json
import math
import os
import statistics
import tempfile
import time
from dataclasses import asdict, dataclass, replace
from pathlib import Path

PROFILE = Path(__file__).with_name("tabletop-profile.json")


def quantile(values, q):
    ordered = sorted(values)
    return ordered[round((len(ordered) - 1) * q)]


def active_twist_rate(rate, dead):
    """Suppress idle noise, then retain degrees of rotation at normal wrist speeds."""
    ramp = max(0.0, min(1.0, (abs(rate) - dead) / dead))
    return rate * ramp


class MountAlignment:
    """Collect a short stationary forward tilt from distinct, uninterrupted samples."""
    def __init__(self):
        self.samples = []
        self.last = None

    def observe(self, angles, rate, stamp):
        if angles is None or abs(rate) > 5 or not 6 <= math.hypot(*angles) <= 30:
            self.samples.clear()
            self.last = None
            return None
        if stamp == self.last:
            return None
        if (self.last is None or stamp - self.last > .15 or
                math.dist(self.samples[0][1], angles) > 1.0):
            self.samples.clear()
        self.last = stamp
        self.samples.append((stamp, angles))
        if len(self.samples) >= 10 and stamp - self.samples[0][0] >= .6:
            return tuple(statistics.median(axis) for axis in zip(*(a for _, a in self.samples)))
        return None


@dataclass
class TableProfile:
    right: tuple
    forward: tuple
    dead: float
    twist_dead: float
    twist_full: float
    clockwise_sign: int
    curve: float = 1.65
    zoom_gain: float = .55

    def __post_init__(self):
        for v in (self.right, self.forward):
            if len(v) != 2 or not 4 <= math.hypot(*v) <= 30:
                raise ValueError("Choose a comfortable tilt between 4° and 30°.")
        if abs(self.det) < 0.6 * math.hypot(*self.right) * math.hypot(*self.forward):
            raise ValueError("The two directions are too close. Tilt toward the screen at a right angle to your first tilt.")
        if not (0.5 <= self.dead <= 3 and 1 <= self.twist_dead <= 15
                and self.twist_dead + 4 <= self.twist_full <= 300
                and self.clockwise_sign in (-1, 1) and 1 <= self.curve <= 2.5
                and .25 <= self.zoom_gain <= 1):
            raise ValueError("The readings are outside the calibration range.")

    @property
    def det(self):
        return self.right[0] * self.forward[1] - self.forward[0] * self.right[1]

    def aligned_forward(self, measured):
        delta = math.atan2(measured[1], measured[0]) - math.atan2(self.forward[1], self.forward[0])
        c, s = math.cos(delta), math.sin(delta)
        def rotate(vector):
            x, y = vector
            return c*x - s*y, s*x + c*y
        return replace(self, right=rotate(self.right), forward=rotate(self.forward))

    def response(self, angles, rate):
        x, y = angles
        rx, ry = self.right
        fx, fy = self.forward
        u = (fy*x - fx*y) / self.det
        v = (ry*x - rx*y) / self.det  # Screen Y points down.
        radius = math.hypot(u, v)
        length = math.hypot(x, y)
        if length <= self.dead:
            u = v = 0.0
        else:
            full_angle = length / radius
            strength = min(1.0, (length-self.dead) / max(0.5, full_angle-self.dead)) ** self.curve
            u, v = u * strength / radius, v * strength / radius
        z = active_twist_rate(rate, self.twist_dead) * self.clockwise_sign / self.twist_full
        return u, v, self.zoom_gain * z


def tabletop_axes(x, y):
    """Match the default tabletop grip before the user's axes are recorded."""
    return -x, y


def load_profile():
    try:
        return TableProfile(**json.loads(PROFILE.read_text()))
    except FileNotFoundError:
        return None
    except (OSError, ValueError, TypeError, OverflowError) as error:
        print(f"Using default settings because the profile could not be read ({error}).", flush=True)
        return None


def save_profile(profile):
    with tempfile.NamedTemporaryFile(mode="w", dir=PROFILE.parent, delete=False) as f:
        name = f.name
        try:
            json.dump(asdict(profile), f, indent=2, allow_nan=False)
            f.flush()
            os.fsync(f.fileno())
        except BaseException:
            os.unlink(name)
            raise
    try:
        os.replace(name, PROFILE)
    finally:
        Path(name).unlink(missing_ok=True)


class CalibrationWindow:
    steps = [
        ("Rest", "Rest the puck in your usual left-hand grip. The mark can point 45° to the right."),
        ("Tilt right", "Lift the left edge so the right edge dips. Hold the tilt."),
        ("Tilt toward the screen", "Lift the edge closest to you so the far edge tilts toward the screen. Hold it there."),
        ("Twist clockwise", "Start recording with your right hand. Turn the puck smoothly clockwise over one second."),
    ]
    targets = [(0.48, 0, 0), (0, -0.5, 0), (-0.4, -0.35, 0), (0, 0, .32), (.35, 0, -.26)]
    tasks = ["Tilt right", "Tilt toward the screen", "Tilt diagonally", "Twist to zoom in", "Tilt right and zoom out"]

    def __init__(self):
        import tkinter as tk
        from tkinter import ttk
        try:
            self.root = tk.Tk()
        except tk.TclError as error:
            raise RuntimeError(str(error)) from error
        self.root.title("TrikiCAD · Calibration")
        self.root.configure(bg="#f5f4ed")
        self.root.resizable(False, False)
        self.closed = False
        self.applied = None
        self.root.protocol("WM_DELETE_WINDOW", self.close)
        self.step = self.target = 0
        self.profile = None
        self.samples = []
        self.end = self.dwell = self.last_packet = None
        self.connected = False
        self.last_frame = None
        self.next_log = 0.0
        self.zoom_position = 0.0
        self.last_tick = None
        self.captures = []
        frame = tk.Frame(self.root, bg="#f5f4ed", padx=24, pady=17)
        frame.pack()
        def label(size, color, bold=False):
            widget = tk.Label(frame, anchor="w", bg="#f5f4ed", fg=color,
                              font=("Helvetica Neue", size, "bold" if bold else "normal"))
            widget.pack(fill="x")
            return widget
        self.title = label(23, "#123c38", True)
        self.prompt = label(14, "#294d47")
        self.board = tk.Canvas(frame, width=620, height=290, bg="#162f30", highlightthickness=0)
        self.board.pack(pady=(13, 8))
        self.info = label(13, "#1c5650")
        self.options = ttk.Frame(frame)
        self.options.pack(fill="x")
        ttk.Label(self.options, text="Small tilts").grid(row=0, column=0, sticky="w")
        self.curve = tk.DoubleVar(value=1.65)
        for column, (label_text, value) in enumerate(
                [("Faster", 1.2), ("Medium", 1.65), ("Softer", 2.2)], 1):
            ttk.Radiobutton(self.options, text=label_text, variable=self.curve,
                            value=value).grid(row=0, column=column, sticky="w")
        ttk.Label(self.options, text="Zoom speed").grid(row=1, column=0, sticky="w")
        self.zoom_gain = tk.DoubleVar(value=.55)
        for column, (label_text, value) in enumerate(
                [("Slow", .28), ("Medium", .55), ("Fast", .85)], 1):
            ttk.Radiobutton(self.options, text=label_text, variable=self.zoom_gain,
                            value=value).grid(row=1, column=column, sticky="w")
        ttk.Button(self.options, text="↕ Reverse vertical", command=self.reverse_forward).grid(row=2, column=0)
        ttk.Button(self.options, text="↔ Reverse horizontal", command=self.reverse_right).grid(row=2, column=1)
        ttk.Button(self.options, text="Reset zoom scale", command=self.reset_zoom).grid(row=2, column=2, columnspan=2)
        self.options.pack_forget()
        row = ttk.Frame(frame)
        row.pack(fill="x", pady=(8, 0))
        self.action = ttk.Button(row, text="Record one second", command=self.start)
        self.action.pack(side="left")
        self.restart = ttk.Button(row, text="Start over", command=self.reset)
        self.restart.pack(side="left", padx=8)
        ttk.Button(row, text="Close without saving", command=self.close).pack(side="right")
        self.refresh_text()
        self.root.lift()
        self.root.focus_force()

    def reverse_forward(self):
        self.profile.forward = tuple(-value for value in self.profile.forward)
        self.target = 0
        self.reset_zoom()
        self.refresh_text()

    def reverse_right(self):
        self.profile.right = tuple(-value for value in self.profile.right)
        self.target = 0
        self.reset_zoom()
        self.refresh_text()

    def reset_zoom(self):
        self.zoom_position = 0.0
        self.dwell = None

    def refresh_text(self):
        if self.profile:
            done = self.target == len(self.targets)
            self.title.config(text="Practice complete" if done else self.tasks[self.target])
            self.prompt.config(text="Save your settings or repeat calibration." if done else
                               ("Turn in small increments. Stop at the yellow zone."
                                if self.targets[self.target][2] else
                                "Tilt the puck toward the yellow target to check the direction."))
        else:
            title, prompt = self.steps[self.step]
            self.title.config(text=f"{self.step+1} / 4    {title}")
            self.prompt.config(text=prompt)

    def start(self):
        if self.profile:
            try:
                self.profile.curve = self.curve.get()
                self.profile.zoom_gain = self.zoom_gain.get()
                save_profile(self.profile)
            except OSError as error:
                self.info.config(text=f"Could not save settings: {error}")
                return
            self.applied = self.profile
            print(f"Calibration saved. Targets reached: {self.target}/{len(self.targets)}. Profile: {asdict(self.profile)}", flush=True)
            self.close()
        elif self.connected:
            self.samples = []
            self.end = self.now + 1.0
            self.info.config(text="Recording…")
            self.action.config(state="disabled")

    def reset(self):
        self.step = self.target = 0
        self.captures.clear()
        self.profile = self.end = self.dwell = None
        self.options.pack_forget()
        self.reset_zoom()
        self.action.config(text="Record one second")
        self.info.config(text="Start with the puck at rest.")
        self.refresh_text()

    def finish_capture(self):
        if len(self.samples) < 12:
            raise ValueError("Too few samples. Record again.")
        xs, ys, rates = zip(*self.samples)
        x, y = statistics.median(xs), statistics.median(ys)
        if self.step == 0:
            rest = quantile([math.hypot(i,j) for i,j in zip(xs,ys)], .95)
            noise = quantile([abs(r) for r in rates], .95)
            if rest > 2.5 or noise > 8:
                raise ValueError("Lay the puck flat and repeat the resting measurement.")
            value = max(.7, rest+.5), max(2, noise+1.5)
        elif self.step in (1, 2):
            spread = quantile([math.hypot(i-x,j-y) for i,j in zip(xs,ys)], .85)
            if spread > 2 or not 4 <= math.hypot(x,y) <= 30:
                raise ValueError("Hold a comfortable tilt between 4° and 30° and record again.")
            value = x, y
            if self.step == 2:
                TableProfile(self.captures[1], value, *self.captures[0], 60, 1)
        else:
            dead, twist_dead = self.captures[0]
            moving = [r for r in rates if abs(r) > twist_dead + 4]
            if len(moving) < len(rates)*.2:
                raise ValueError("Turn the puck while recording.")
            sign = 1 if statistics.median(moving) > 0 else -1
            if sum(r*sign > 0 for r in moving) < .85*len(moving):
                raise ValueError("Keep turning clockwise throughout the recording.")
            full = min(300, max(35, quantile([abs(r) for r in moving], .85)))
            self.profile = TableProfile(self.captures[1], self.captures[2], dead, twist_dead, full, sign)
            self.options.pack(fill="x", after=self.info)
            self.reset_zoom()
            self.action.config(text="Apply profile")
            self.info.config(text="Softer reduces the response to small tilts. Zoom speed is set separately.")
            self.refresh_text()
            return
        print(f"Calibration: {self.steps[self.step][0]} — {value}", flush=True)
        self.captures.append(value)
        self.step += 1
        self.info.config(text="Recorded. Prepare for the next gesture.")
        self.refresh_text()

    def draw(self, u, v, z):
        c = self.board
        c.delete("all")
        cx, cy, radius = 260, 145, 117
        for frac in (.5, 1):
            r = radius*frac
            c.create_oval(cx-r,cy-r,cx+r,cy+r,outline="#436365")
        c.create_line(cx-radius,cy,cx+radius,cy,fill="#436365")
        c.create_line(cx,cy-radius,cx,cy+radius,fill="#436365")
        c.create_text(46,27,text="TILT",fill="#b1ccbf")
        c.create_text(520,27,text="ZOOM",fill="#b1ccbf")
        c.create_line(520,62,520,228,fill="#527273",width=5)
        c.create_line(505,145,535,145,fill="#759191")
        c.create_text(550,62,text="+",fill="#cdddd6")
        c.create_text(550,228,text="−",fill="#cdddd6")
        if self.profile and self.target < len(self.targets):
            tx, ty, tz = self.targets[self.target]
            x,y = cx+radius*tx, cy+radius*ty
            c.create_oval(x-12,y-12,x+12,y+12,outline="#ffd166",width=3)
            if tz:
                c.create_rectangle(507,145-83*(tz+.10),533,145-83*(tz-.10),
                                   outline="#ffd166",width=2)
        if self.connected:
            x,y = cx+radius*u,cy+radius*v
            c.create_oval(x-6,y-6,x+6,y+6,fill="#78edcc",outline="")
            c.create_oval(514,139-83*z,526,151-83*z,fill="#78edcc",outline="")
        else:
            c.create_text(cx,cy,text="Waiting for Triki in its working position",fill="#f4f4e9",font=("Helvetica Neue",15))

    def tick(self, angles, rate, stamp, now):
        elapsed = min(.05, now-self.last_tick) if self.last_tick is not None else 0
        self.last_tick = self.now = now
        live = angles is not None
        if live != self.connected:
            print("Calibration is receiving motion data." if live else "Calibration is waiting for Triki in its working position.", flush=True)
        self.connected = live
        if not self.connected:
            self.dwell = None
            if self.end is not None:
                self.end = None
                self.info.config(text="Recording interrupted. Return the puck to its working position.")
        if self.end is not None and self.connected:
            if self.last_packet is not None and stamp - self.last_packet > .25:
                self.end = None
                self.info.config(text="Sensor data interrupted. Record again.")
            elif stamp != self.last_packet:
                self.samples.append((*angles, rate))
            if self.end is not None and now >= self.end:
                self.end = None
                try:
                    self.finish_capture()
                except ValueError as error:
                    self.info.config(text=str(error))
        self.last_packet = stamp
        state = "normal" if self.connected and self.end is None else "disabled"
        if str(self.action.cget("state")) != state:
            self.action.config(state=state)
        if self.connected and self.profile:
            self.profile.curve = self.curve.get()
            self.profile.zoom_gain = self.zoom_gain.get()
            u, v, zoom_rate = self.profile.response(angles, rate)
            self.zoom_position = max(-1, min(1, self.zoom_position + zoom_rate * elapsed * 1.8))
            z = self.zoom_position
            if self.target < len(self.targets):
                tx,ty,tz = self.targets[self.target]
                if now >= self.next_log:
                    print(f"Target {self.target+1}/5 {self.tasks[self.target]}: goal ({tx:.2f}, {ty:.2f}, {tz:.2f}), "
                          f"response ({u:.2f}, {v:.2f}, {z:.2f})", flush=True)
                    self.next_log = now + 2.0
                hit = math.hypot(u-tx,v-ty) <= .11 and (not tz or abs(z-tz) <= .10 and abs(zoom_rate) < .06)
                if hit and self.dwell is None:
                    self.dwell = now
                elif hit and now-self.dwell >= .2:
                    self.target += 1
                    self.reset_zoom()
                    print(f"Calibration: reached target {self.target}/{len(self.targets)}",flush=True)
                    self.refresh_text()
                elif not hit:
                    self.dwell = None
        elif self.connected:
            u,v = (max(-1,min(1,a/18)) for a in tabletop_axes(*angles))
            z = 0.0
        else:
            u = v = z = 0
        frame = (round(u, 2), round(v, 2), round(z, 2), self.connected, bool(self.profile), self.target)
        if frame != self.last_frame:
            self.draw(u, v, z)
            self.last_frame = frame
        # A macOS Tk update can keep draining native events indefinitely.
        # Bound UI work per sample so CoreBluetooth and asyncio keep running.
        import _tkinter
        deadline = time.monotonic() + 0.006
        while not self.closed and time.monotonic() < deadline:
            if not self.root.tk.dooneevent(_tkinter.DONT_WAIT):
                break

    def close(self):
        self.closed = True
        self.root.destroy()
