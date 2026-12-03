#!/usr/bin/env python3
"""Use one Triki to orbit and zoom a 3D camera."""
import argparse
import asyncio
from collections import deque
import json
import math
import platform
import re
import signal
import struct
import sys

from calibration import active_twist_rate

SERVICE = "6e400001-b5a3-f393-e0a9-e50e24dcca9e"
RX = "6e400002-b5a3-f393-e0a9-e50e24dcca9e"
TX = "6e400003-b5a3-f393-e0a9-e50e24dcca9e"
START = bytes.fromhex("20 10 00 D0 07 68 00 03")
PERIOD = 0.02
SENSOR_TIMEOUT = 0.25
BUTTON_DEBOUNCE = 0.03
DEFAULT_ZOOM_STEPS_45 = 12.0
TWIST_GAIN = 6.0  # Camera points per degree of physical rotation.
ZOOM_STEPS_PER_SECOND = 6.0  # At full forward or backward tilt.
SCROLL_PIXELS_PER_STEP = 10  # SculptForge receives macOS precise wheel deltas via SDL.
FRAME_SIZE = 14
FRAME_HEADER = re.compile(rb"\x22[\x00\x01]")


def option_key_reader():
    if sys.platform != "darwin":
        raise RuntimeError("Зум через Option требует macOS.")

    import ctypes

    core_graphics = ctypes.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
    flags_state = core_graphics.CGEventSourceFlagsState
    flags_state.argtypes = (ctypes.c_int32,)
    flags_state.restype = ctypes.c_uint64
    hid_system_state = 1  # kCGEventSourceStateHIDSystemState
    option_mask = 0x00080000  # kCGEventFlagMaskAlternate
    return lambda: bool(flags_state(hid_system_state) & option_mask)


def decode(data):
    if len(data) != FRAME_SIZE or not FRAME_HEADER.match(data):
        return None
    gx, gy, gz, ax, ay, az = struct.unpack_from("<6h", data, 2)
    return (tuple(v / 14.286 for v in (gx, gy, gz)),
            tuple(v / 2048 for v in (ax, ay, az)), bool(data[1]))


def imu_frames(buffer, data):
    buffer.extend(data)
    while buffer:
        header = FRAME_HEADER.search(buffer)
        if header is None:
            # A notification can end between the opcode and the button byte.
            buffer[:] = b"\x22" if buffer[-1] == 0x22 else b""
            return
        del buffer[:header.start()]
        if len(buffer) < FRAME_SIZE:
            return
        frame = bytes(buffer[:FRAME_SIZE])
        del buffer[:FRAME_SIZE]
        yield frame


def dot(a, b):
    return sum(x * y for x, y in zip(a, b))


def unit(vector):
    length = math.sqrt(dot(vector, vector))
    return tuple(value / length for value in vector)


class Tilt:
    def __init__(self, deadzone, speed, swap=False, invert_x=False, invert_y=False,
                 gyro_deadzone=2.0):
        self.deadzone = deadzone
        self.speed = speed
        self.gyro_deadzone = gyro_deadzone
        self.swap = swap
        self.signs = (-1 if invert_x else 1, -1 if invert_y else 1)
        self.reset()

    def reset(self):
        self.samples = deque()
        self.basis = None
        self.gravity = None
        self.last = None
        self.last_gyro = None
        self.gyro_bias = None
        self.gyro_peak = 0.0
        self.twist = 0.0
        self.button_held = False
        self.button_since = None
        self.stable_button = None
        self.press_started = None
        self.released_duration = None
        self.zoom_mode = False

    def update(self, packet, now):
        sample = decode(packet)
        if sample is None:
            return
        gyro, acceleration, button_held = sample
        previous_gyro = self.last_gyro
        if previous_gyro is not None and now - previous_gyro > 0.5:
            self.reset()
            previous_gyro = None
        self.last_gyro = now
        self.update_button(button_held, now)

        magnitude = math.sqrt(dot(acceleration, acceleration))
        if not 0.8 <= magnitude <= 1.2:
            if self.basis is None:
                self.samples.clear()
            else:
                self.update_twist(gyro, now - previous_gyro)
            return
        direction = unit(acceleration)
        if self.basis is None:
            if max(map(abs, gyro)) > 12:
                self.samples.clear()
                self.last = now
                return
            if self.samples and dot(self.samples[0][1], direction) < math.cos(math.radians(3)):
                self.samples.clear()
            self.samples.append((now, direction, gyro))
            if len(self.samples) >= 20 and now - self.samples[0][0] >= 0.9:
                normal = unit(tuple(sum(axis) for axis in zip(*(v for _, v, _ in self.samples))))
                if abs(normal[2]) < 0.75:
                    self.samples.clear()
                    self.last = now
                    return
                self.set_level(normal)
                self.gyro_bias = tuple(sum(axis) / len(self.samples)
                                       for axis in zip(*(g for _, _, g in self.samples)))
                self.samples.clear()
        else:
            interval = max(0.004, now - self.last)
            weight = 1 - math.exp(-interval / 0.09)
            self.gravity = unit(tuple(a + weight * (b - a) for a, b in zip(self.gravity, direction)))
            self.update_twist(gyro, now - previous_gyro)
        self.last = now

    def set_level(self, normal):
        horizontal = unit(tuple(t - normal[0] * n for t, n in zip((1, 0, 0), normal)))
        x, y, z = normal
        a, b, c = horizontal
        vertical = (y * c - z * b, z * a - x * c, x * b - y * a)
        if vertical[1] < 0:
            vertical = tuple(-v for v in vertical)
        self.basis = (horizontal, vertical, normal)
        self.gravity = normal

    def update_button(self, held, now):
        if self.button_since is None or held != self.button_held:
            self.button_held = held
            self.button_since = now
            return
        if held == self.stable_button or now - self.button_since < BUTTON_DEBOUNCE:
            return
        if held:
            # A press that wakes the device must not switch modes on release.
            self.press_started = self.button_since if self.stable_button is False and self.basis is not None else None
        elif self.press_started is not None:
            self.released_duration = self.button_since - self.press_started
            self.zoom_mode = not self.zoom_mode
            self.press_started = None
        self.stable_button = held

    def update_twist(self, gyro, interval):
        # Projection onto gravity keeps the turn axis vertical even if Triki is tilted.
        corrected = tuple(value - bias for value, bias in zip(gyro, self.gyro_bias))
        self.gyro_peak = max(map(abs, corrected))
        rate = dot(corrected, self.gravity)
        weight = 1 - math.exp(-max(.001, interval) / 0.095)
        self.twist += weight * (rate - self.twist)

    def twist_rate(self, now):
        if self.basis is None or now - self.last_gyro > SENSOR_TIMEOUT:
            return 0.0
        return self.twist

    def turn_velocity(self, rate):
        rate = math.copysign(max(0.0, abs(rate) - self.gyro_deadzone), rate)
        speed = max(-self.speed, min(self.speed, rate * TWIST_GAIN))
        axis = int(self.swap)
        speed *= self.signs[axis]
        return (0.0, speed) if self.swap else (speed, 0.0)

    def twist_zoom_velocity(self, rate, steps_45=DEFAULT_ZOOM_STEPS_45):
        # Clockwise, viewed from above, has negative rate around world up.
        return -active_twist_rate(rate, self.gyro_deadzone) * steps_45 / 45

    def side_pose(self, now):
        if self.basis is None or now - self.last > SENSOR_TIMEOUT:
            return None
        x, y, normal = self.basis
        if self.swap:
            x, y = y, x
        side = dot(self.gravity, x)
        depth = dot(self.gravity, normal)
        roll = math.degrees(math.atan2(side, depth))
        pitch = math.degrees(math.atan2(dot(self.gravity, y), math.hypot(side, depth)))
        return roll, pitch * self.signs[1]

    def angles(self, now):
        if self.basis is None or now - self.last > SENSOR_TIMEOUT:
            return None
        x, y, normal = self.basis
        depth = dot(self.gravity, normal)
        if depth < 0.5:
            return None
        angles = (math.degrees(math.atan2(dot(self.gravity, x), depth)),
                  math.degrees(math.atan2(dot(self.gravity, y), depth)))
        if self.swap:
            angles = angles[::-1]
        return tuple(angle * sign for angle, sign in zip(angles, self.signs))

    def velocity(self, angles):
        if angles is None:
            return 0.0, 0.0
        x, y = angles
        radius = math.hypot(x, y)
        if radius <= self.deadzone:
            return 0.0, 0.0
        rate = self.speed * min(1, (radius - self.deadzone) / (18 - self.deadzone))
        return x / radius * rate, y / radius * rate

    def zoom_velocity(self, pitch):
        _, velocity = self.velocity((0.0, -pitch))
        return velocity / self.speed * ZOOM_STEPS_PER_SECOND


class FlipPan:
    """Hold the inverted puck, then level it to change the tabletop action once."""
    def __init__(self):
        self.pan = False
        self.rest_sample = None
        self.inverted_since = None
        self.pending = False
        self.returning = False

    def update(self, tilt, now, neutral):
        fresh = tilt.basis is not None and now - tilt.last <= SENSOR_TIMEOUT
        # A quick inversion remains the pan switch. Resting flat on the other
        # face establishes a new tabletop neutral without toggling that switch.
        if fresh and dot(tilt.gravity, tilt.basis[2]) < -0.99 and tilt.gyro_peak < 6.0:
            if self.rest_sample is None or dot(self.rest_sample[0], tilt.gravity) < math.cos(math.radians(2)):
                self.rest_sample = tilt.gravity, now
            elif now - self.rest_sample[1] >= 2.0:
                tilt.set_level(tilt.gravity)
                self.rest_sample = None
                self.inverted_since = None
                self.returning = self.pending = False
                print("Новая сторона на столе — нейтраль восстановлена.", flush=True)
                return True
        else:
            self.rest_sample = None
        if not fresh:
            self.inverted_since = None
            self.pending = False
            if tilt.basis is None:
                self.pan = False
            self.returning = True
        elif neutral:
            if self.pending:
                self.pan = not self.pan
            self.inverted_since = None
            self.returning = self.pending = False
        elif dot(tilt.gravity, tilt.basis[2]) < -0.91:
            self.returning = True
            if self.inverted_since is None:
                self.inverted_since = now
            if now - self.inverted_since >= 0.45:
                self.pending = True
        else:
            self.inverted_since = None
        return self.returning


def cross(a, b):
    return (a[1] * b[2] - a[2] * b[1],
            a[2] * b[0] - a[0] * b[2],
            a[0] * b[1] - a[1] * b[0])


class EdgeGesture:
    """Track one tabletop -> edge -> tabletop gesture using the calibrated gravity frame."""

    def __init__(self):
        self.state = "return"
        self.anchor = None
        self.wrist_axis = None
        self.clockwise = None

    def update(self, pose, neutral, now):
        if pose is None:
            self.state = "return"
            self.anchor = None
            self.wrist_axis = None
            self.clockwise = None
            return self.state, 0.0
        roll, pitch = pose
        if neutral:
            self.state = "table"
            self.anchor = None
        elif self.state == "table" and max(abs(roll), abs(pitch)) > 22:
            self.state = "enter"
        # Express gravity in the calibrated puck frame. The total lean stays
        # well-defined even when one Euler angle changes rapidly near vertical.
        r, p = map(math.radians, pose)
        direction = (math.sin(r) * math.cos(p), math.sin(p), math.cos(r) * math.cos(p))
        depth = direction[2]
        if self.state == "enter":
            if math.cos(math.radians(112)) <= depth <= math.cos(math.radians(68)):
                if self.anchor is None or dot(direction, self.anchor[0]) < math.cos(math.radians(6)):
                    self.anchor = direction, now
                elif now - self.anchor[1] >= 0.35:
                    self.state = "edge"
                    self.clockwise = None
                    if self.wrist_axis is not None:
                        tangent = cross(self.wrist_axis, direction)
                        if dot(tangent, tangent) > 0.25:
                            self.clockwise = unit(tangent)
                    self.anchor = direction, now
            else:
                self.anchor = None
        if self.state == "edge":
            alignment = dot(direction, self.anchor[0])
            if not math.cos(math.radians(135)) <= depth <= math.cos(math.radians(40)) or alignment < 0.5:
                self.state = "enter"
                self.anchor = None
            else:
                center = self.anchor[0]
                if self.clockwise is None:
                    # The first deliberate clockwise turn teaches the signed
                    # forearm axis regardless of how the token sits in the fist.
                    if alignment > math.cos(math.radians(8)):
                        return self.state, 0.0
                    self.wrist_axis = unit(cross(center, direction))
                    self.clockwise = unit(cross(self.wrist_axis, center))
                return self.state, math.degrees(math.atan2(dot(direction, self.clockwise), alignment))
        return self.state, 0.0


def message(**fields):
    return (json.dumps(fields, separators=(",", ":")) + "\n").encode()


class SolidCraft:
    def __init__(self):
        self.clients = set()
        self.panning = False

    async def accept(self, reader, writer):
        try:
            raw = await asyncio.wait_for(reader.readline(), 3)
            greeting = json.loads(raw)
            if not isinstance(greeting, dict) or greeting.get("t") != "hello" or greeting.get("app") != "solidcraft":
                return
            writer.write(message(t="hello", server="TrikiCAD", device="Triki"))
            await asyncio.wait_for(writer.drain(), 2)
            if self.panning:
                writer.write(message(t="mode", mode="pan", on=True))
            self.clients.add(writer)
            print("SolidCraft подключён.", flush=True)
            while await reader.read(4096):
                pass
        except (OSError, ValueError, TimeoutError):
            pass
        finally:
            self.clients.discard(writer)
            writer.close()

    def set_pan(self, active):
        if active != self.panning:
            self.panning = active
            self.send(message(t="mode", mode="pan", on=active))
            print("На столе — " + ("сдвиг." if active else "орбита."), flush=True)

    def navigate(self, dx, dy, steps):
        if dx or dy:
            self.send(message(t="axis", x=round(dx, 4), y=round(dy, 4)))

        if steps:
            self.send(message(t="zoom", d=round(steps, 4)))

    def send(self, packet):
        for writer in tuple(self.clients):
            if writer.is_closing() or writer.transport.get_write_buffer_size() > 4096:
                self.clients.discard(writer)
                writer.close()
            else:
                writer.write(packet)

    def close(self):
        for writer in tuple(self.clients):
            writer.close()


class SculptForge:
    def __init__(self):
        import AppKit
        import CoreFoundation
        import objc
        import Quartz

        self.cf = CoreFoundation
        self.q = Quartz
        self.pool = objc.autorelease_pool
        self.workspace = AppKit.NSWorkspace.sharedWorkspace()
        self.source = Quartz.CGEventSourceCreate(Quartz.kCGEventSourceStatePrivate)
        self.pid = None
        self.ready = False
        self.remainder = (0.0, 0.0)
        self.scroll_remainder = 0.0

    def frontmost(self):
        with self.pool():
            # asyncio does not pump Cocoa's run loop, which delivers changes to app focus.
            self.cf.CFRunLoopRunInMode(self.cf.kCFRunLoopDefaultMode, 0.0005, False)
            app = self.workspace.frontmostApplication()
            if app is None:
                return None
            values = (app.localizedName(), app.bundleIdentifier())
            if any("sculptforge" in str(value).lower().replace(" ", "") for value in values):
                return int(app.processIdentifier())
        return None

    def cursor(self):
        point = self.q.CGEventGetLocation(self.q.CGEventCreate(None))
        return point.x, point.y

    def pressed(self):
        q = self.q
        buttons = (q.kCGMouseButtonLeft, q.kCGMouseButtonCenter, q.kCGMouseButtonRight)
        return any(q.CGEventSourceButtonState(q.kCGEventSourceStateHIDSystemState, button) for button in buttons)

    def mouse_event(self, kind, position, dx=0, dy=0):
        q = self.q
        event = q.CGEventCreateMouseEvent(self.source, kind, position, q.kCGMouseButtonRight)
        if event is None:
            return None
        q.CGEventSetFlags(event, 0)
        q.CGEventSetIntegerValueField(event, q.kCGMouseEventClickState, 1)
        q.CGEventSetIntegerValueField(event, q.kCGMouseEventDeltaX, dx)
        q.CGEventSetIntegerValueField(event, q.kCGMouseEventDeltaY, dy)
        return event

    def drag(self, dx, dy):
        q = self.q
        anchor = x, y = self.cursor()
        destination = x + dx, y + dy
        distance = math.hypot(dx, dy)
        # A short right drag opens the Quick Menu. Cross its threshold, then
        # compensate within the same drag to deliver the requested movement.
        steps = [(q.kCGEventRightMouseDown, anchor)]
        if distance < 6:
            first_x = round(dx * 7 / distance)
            first_y = round(dy * 7 / distance)
            steps.append((q.kCGEventRightMouseDragged, (x + first_x, y + first_y), first_x, first_y))
            dx, dy = dx - first_x, dy - first_y
        steps.extend(((q.kCGEventRightMouseDragged, destination, dx, dy),
                      (q.kCGEventRightMouseUp, destination),
                      (q.kCGEventMouseMoved, anchor)))
        # Queue the full gesture together so the cursor returns before the next frame.
        with self.pool():
            events = [self.mouse_event(*step) for step in steps]
            if all(event is not None for event in events):
                for event in events:
                    q.CGEventPost(q.kCGSessionEventTap, event)

    def can_move(self, neutral):
        front = self.frontmost()
        if self.pid != front:
            self.pause()
            self.pid = front
        if front is None or self.pressed():
            self.pause()
            return False
        if neutral:
            self.remainder = (0.0, 0.0)
            self.scroll_remainder = 0.0
            self.ready = True
        return self.ready and not neutral

    def navigate(self, dx, dy, steps):
        if not self.can_move(not (dx or dy or steps)):
            return
        if dx or dy:
            total_x = dx + self.remainder[0]
            total_y = dy + self.remainder[1]
            ix, iy = round(total_x), round(total_y)
            self.remainder = (total_x - ix, total_y - iy)
            if ix or iy:
                self.drag(ix, iy)
        else:
            self.remainder = (0.0, 0.0)
        if not steps:
            self.scroll_remainder = 0.0
            return
        pixels = self.scroll_remainder + steps * SCROLL_PIXELS_PER_STEP
        delta = round(pixels)
        self.scroll_remainder = pixels - delta
        if delta:
            q = self.q
            with self.pool():
                event = q.CGEventCreateScrollWheelEvent2(self.source, q.kCGScrollEventUnitPixel, 1, delta, 0, 0)
                if event is not None:
                    q.CGEventSetLocation(event, self.cursor())
                    q.CGEventSetFlags(event, 0)
                    q.CGEventPost(q.kCGSessionEventTap, event)

    def pause(self):
        self.ready = False
        self.remainder = (0.0, 0.0)
        self.scroll_remainder = 0.0

    def close(self):
        self.pause()


async def scan_and_stream(tilt, name_filter, stop):
    from bleak import BleakClient, BleakScanner
    from bleak.exc import BleakError

    loop = asyncio.get_running_loop()
    needle = name_filter.casefold()
    needs_service = platform.mac_ver()[0].split(".")[:2] in (["12", "0"], ["12", "1"], ["12", "2"])
    while not stop.is_set():
        print("Ищу Triki по Bluetooth…", flush=True)
        try:
            device = await BleakScanner.find_device_by_filter(
                lambda device, adv: any(
                    name and name.casefold().startswith("triki") and needle in name.casefold()
                    for name in (adv.local_name, device.name)
                ),
                timeout=8,
                service_uuids=[SERVICE] if needs_service else None,
            )
            if device is not None:
                tilt.reset()
                disconnected = asyncio.Event()
                last_packet = None
                buffer = bytearray()
                notification_count = 0

                def on_packet(_, data):
                    nonlocal last_packet, notification_count
                    notification_count += 1
                    now = loop.time()
                    for frame in imu_frames(buffer, data):
                        if last_packet is None:
                            print("Данные датчиков поступают. Держи Triki горизонтально и неподвижно около секунды.",
                                  flush=True)
                        last_packet = now
                        tilt.update(frame, now)

                async with BleakClient(device, disconnected_callback=lambda _: disconnected.set()) as client:
                    await client.start_notify(TX, on_packet)
                    await client.write_gatt_char(RX, START, response=True)
                    if last_packet is None:
                        print("Triki подключён. Жду данные датчиков…", flush=True)
                    while not stop.is_set() and not disconnected.is_set():
                        try:
                            await asyncio.wait_for(disconnected.wait(), 5)
                        except TimeoutError:
                            if last_packet is None:
                                if notification_count:
                                    print(f"Получено уведомлений BLE: {notification_count}. Кадры датчиков не распознаны.",
                                          flush=True)
                                else:
                                    print("Triki не прислал уведомлений BLE после команды запуска датчиков.", flush=True)
                                break
                            if loop.time() - last_packet >= 5:
                                print("Поток данных датчиков остановился.", flush=True)
                                break
                    if not stop.is_set():
                        if disconnected.is_set():
                            print("Соединение Bluetooth разорвано.", flush=True)
                        print("Переподключаю Triki.", flush=True)
            else:
                print("Triki не найден. Закрой веб-контроллер и поднеси Triki к Mac.", flush=True)
        except (BleakError, OSError, TimeoutError) as error:
            print(f"Bluetooth: {error}", flush=True)
        finally:
            tilt.reset()
        if not stop.is_set():
            try:
                await asyncio.wait_for(stop.wait(), 2)
            except TimeoutError:
                pass


async def run(args):
    loop = asyncio.get_running_loop()
    stop = asyncio.Event()
    for sig in (signal.SIGINT, signal.SIGTERM):
        loop.add_signal_handler(sig, stop.set)
    tilt = Tilt(args.deadzone, args.speed, args.swap_axes, args.invert_x, args.invert_y,
                args.gyro_deadzone or (8.0 if args.zoom_control == "twist" else 2.0))
    from calibration import CalibrationWindow, MountAlignment, load_profile, save_profile, tabletop_axes
    profile = load_profile()
    calibration = None
    alignment = None
    alignment_until = 0.0
    zoom_steps_45 = getattr(args, "zoom_steps_45", DEFAULT_ZOOM_STEPS_45)

    def open_calibration():
        nonlocal calibration
        if gesture != "twist" or args.demo:
            print("Для калибровки выбери настольный режим с настоящим Triki.", flush=True)
            return
        if calibration is None:
            try:
                calibration = CalibrationWindow()
                print("Калибровка открыта. Управление камерой приостановлено.", flush=True)
            except (ImportError, RuntimeError) as error:
                print(f"Окно калибровки недоступно: {error}", flush=True)

    gesture = args.zoom_control
    edge = EdgeGesture()
    flip = FlipPan()
    switch_pending = False
    listening = False
    fit_due = None

    def select_gesture():
        nonlocal gesture, switch_pending, edge, listening, fit_due
        nonlocal alignment, alignment_until
        line = sys.stdin.readline()
        if not line:
            loop.remove_reader(sys.stdin)
            listening = False
            return
        key = line.strip().lower()
        if alignment is not None:
            if key == "r":
                alignment = None
                switch_pending = True
                print("Выравнивание отменено. Верни шайбу в нейтраль.", flush=True)
            return
        if key == "r" and calibration is None and gesture == "twist" and not args.demo:
            if profile is None:
                print("Сначала запиши исходный профиль в калибровке C + Enter.", flush=True)
                return
            alignment = MountAlignment()
            alignment_until = loop.time() + 15
            fit_due = None
            print("Возьми шайбу как удобно (метка может смотреть вправо на 45°). Наклони к экрану, подняв ближний к себе край, и удержи секунду. R — отмена.", flush=True)
            return
        if key == "c":
            open_calibration()
            return
        if calibration is not None:
            return
        if line.strip().lower() == "f" and isinstance(output, SolidCraft):
            fit_due = loop.time() + 3.0
            print("Переключись в окно модели. Через 3 секунды SolidCraft впишет модель в кадр.", flush=True)
            return
        selected = {"1": "twist", "2": "edge"}.get(line.strip())
        if selected and selected != gesture:
            gesture = selected
            edge = EdgeGesture()
            switch_pending = True
            tilt.gyro_deadzone = args.gyro_deadzone or (8.0 if gesture == "twist" else 2.0)
            label = "плашмя" if gesture == "twist" else "на ребре"
            print(f"Зум {label}. Положи шайбу ровно и останови её.", flush=True)

    uses_option = args.zoom_control == "option"
    read_option = option_key_reader() if uses_option and not args.demo else None
    output = None
    server = None
    bluetooth = None
    if args.profile == "solidcraft":
        output = SolidCraft()
        server = await asyncio.start_server(output.accept, "127.0.0.1", args.port, limit=4096)
        print(f"SolidCraft → Navigate with a device app on this computer → порт {args.port}", flush=True)
    elif args.profile == "sculptforge":
        if sys.platform != "darwin":
            raise RuntimeError("Режим SculptForge требует macOS.")
        output = SculptForge()
        if not output.q.CGPreflightPostEventAccess():
            raise RuntimeError("Разреши Terminal в System Settings → Privacy & Security → Accessibility, затем запусти снова.")
        print("Открой окно SculptForge и наведи курсор в середину 3D-вида. "
              "После переключения сначала удержи Triki в нейтрали.", flush=True)

    try:
        if not args.demo:
            bluetooth = asyncio.create_task(scan_and_stream(tilt, args.name, stop))
        origin = previous = next_status = loop.time()
        last_status = None
        is_ready = False
        previous_zoom_mode = False
        wait_for_neutral = False
        if gesture in ("twist", "edge") and sys.stdin.isatty():
            loop.add_reader(sys.stdin, select_gesture)
            listening = True
            print("В этом Terminal введи 1 + Enter для зума плашмя или 2 + Enter для зума на ребре.", flush=True)
        if args.profile in ("solidcraft", "monitor") and gesture in ("twist", "edge"):
            print("Для смены орбиты и сдвига переверни Triki, задержи полсекунды и верни в нейтраль.", flush=True)
            if args.profile == "solidcraft" and listening:
                print("F + Enter в терминале — вписать модель в окно.", flush=True)
        if getattr(args, "calibrate", False):
            open_calibration()
        if gesture == "edge":
            print("На столе — орбита. Для зума поверни шайбу набок и задержи, первый поворот сделай по часовой стрелке. Центр — стоп.", flush=True)
        elif gesture == "twist":
            print("R + Enter — выровнять стороны после установки. C + Enter — полная калибровка.", flush=True)
            print("Наклон — орбита. Одновременно крути шайбу по часовой для приближения или против для отдаления.", flush=True)
            if args.profile in ("monitor", "solidcraft"):
                print("Клик — сдвиг или орбита. Удержи кнопку секунду и отпусти — вписать модель.", flush=True)
        elif uses_option:
            print("Для зума удерживай Option на клавиатуре.", flush=True)
        print("Остановка — Ctrl+C в этом окне.", flush=True)
        while not stop.is_set():
            if bluetooth is not None and bluetooth.done():
                await bluetooth
                break
            now = loop.time()
            if fit_due is not None and now >= fit_due:
                output.send(message(t="view", name="fit"))
                fit_due = None
            interval = min(0.05, now - previous)
            previous = now
            angles = tilt.angles(now)
            clicked = tilt.released_duration
            tilt.released_duration = None
            button_held = tilt.button_held or tilt.stable_button is True
            zoom_mode = read_option() if read_option is not None else tilt.zoom_mode
            rate = tilt.twist_rate(now) if angles is not None else 0.0
            if alignment is not None:
                direction = alignment.observe(angles, rate, tilt.last)
                if direction is not None or now >= alignment_until:
                    if direction is None:
                        print("Устойчивого наклона не было. Повтори R + Enter.", flush=True)
                    else:
                        updated = profile.aligned_forward(direction)
                        try:
                            save_profile(updated)
                        except OSError as error:
                            print(f"Не удалось сохранить направление: {error}", flush=True)
                        else:
                            profile = updated
                            print("Направление к экрану сохранено. Верни шайбу на стол.", flush=True)
                    alignment = None
                    switch_pending = True
                await asyncio.sleep(PERIOD)
                continue
            if calibration is not None:
                calibration.tick(angles, rate, tilt.last, now)
                if calibration.closed:
                    if calibration.applied is not None:
                        profile = calibration.applied
                    calibration = None
                    switch_pending = True
                    print("Камера активна. Верни шайбу в нейтраль.", flush=True)
                await asyncio.sleep(PERIOD)
                continue
            pose = tilt.side_pose(now) if gesture == "edge" else None
            if args.demo:
                phase = (now - origin) % 19
                button_held = 12 <= phase < 12.25 or 16.75 <= phase < 17
                zoom_mode = 12.25 <= phase < 17
                if 3 <= phase < 6:
                    angles = (10.0, 0.0)
                elif 8 <= phase < 11 or 12.5 <= phase < 14.5:
                    angles = (0.0, -10.0)
                elif 15 <= phase < 17.5:
                    angles = (0.0, 10.0)
                else:
                    angles = (0.0, 0.0)
                if gesture == "edge":
                    pose = angles
                    if 12 <= phase < 17.5:
                        roll = 90.0
                        if 13 <= phase < 14.5:
                            roll = 105.0
                        elif 15 <= phase < 17:
                            roll = 75.0
                        pose = (roll, 0.0)
                        angles = None
                if gesture == "twist" and phase >= 12:
                    angles = (0.0, 0.0)
                    button_held = False
                    if 12.5 <= phase < 14.5:
                        rate = -30.0
                    elif 15 <= phase < 17:
                        rate = 30.0
            elif tilt.basis is not None and not is_ready:
                print("Нейтраль откалибрована.", flush=True)
            is_ready = tilt.basis is not None
            tilt_x, tilt_y = tilt.velocity(angles)
            valid = angles is not None
            gesture_status = None
            if gesture in ("twist", "edge"):
                custom = profile if gesture == "twist" else None
                rest_angle = custom.dead if custom else max(0.5, tilt.deadzone)
                rest_rate = custom.twist_dead if custom else tilt.gyro_deadzone
                at_rest = valid and math.hypot(*angles) <= rest_angle and abs(rate) <= rest_rate
                if valid and math.hypot(*angles) <= max(rest_angle, 2.0) and abs(rate) <= rest_rate:
                    switch_pending = False
                vx, vy = tilt_x, tilt_y
                turn_x = turn_y = zoom_velocity = 0.0
                if gesture == "edge":
                    valid = pose is not None
                    state, wrist_angle = edge.update(pose, at_rest, now)
                    if state == "table":
                        turn_x, turn_y = tilt.turn_velocity(rate)
                        if not flip.pan:
                            vx, vy = vx + turn_x, vy + turn_y
                    else:
                        vx = vy = 0.0
                        if state == "edge":
                            zoom_velocity = tilt.zoom_velocity(-wrist_angle)
                            if not zoom_velocity:
                                gesture_status = ("ЗУМ НА РЕБРЕ В НЕЙТРАЛИ" if edge.clockwise is not None
                                                  else "ЦЕНТР — ПЕРВЫЙ ПОВОРОТ ПО ЧАСОВОЙ")
                        else:
                            gesture_status = "УДЕРЖИ НА РЕБРЕ" if state == "enter" else "ВЕРНИ НА СТОЛ"
                elif custom is not None and valid:
                    u, v, z = custom.response(angles, rate)
                    vx, vy = u * tilt.speed, v * tilt.speed
                    zoom_velocity = z * custom.twist_full * zoom_steps_45 / (45 * .55)
                else:
                    vx, vy = tabletop_axes(vx, vy)
                    zoom_velocity = tilt.twist_zoom_velocity(rate, zoom_steps_45)
                if args.profile in ("monitor", "solidcraft") and not args.demo:
                    previous_basis = tilt.basis
                    holding = flip.update(tilt, now, at_rest)
                    if tilt.basis is not previous_basis:
                        edge = EdgeGesture()
                    if gesture == "twist" and valid and not holding:
                        if clicked is not None:
                            if clicked >= 0.8:
                                if isinstance(output, SolidCraft):
                                    output.send(message(t="view", name="fit"))
                                print("Вписать модель в окно.", flush=True)
                            else:
                                flip.pan = not flip.pan
                        if button_held or clicked is not None:
                            switch_pending = True
                    if isinstance(output, SolidCraft):
                        output.set_pan(flip.pan)
                    if holding:
                        vx = vy = zoom_velocity = 0.0
                        gesture_status = "ВЕРНИ НА СТОЛ" if flip.pending else "ПЕРЕХОД"
                    elif flip.pan and (vx or vy):
                        gesture_status = "СДВИГ"
                if switch_pending:
                    vx = vy = zoom_velocity = 0.0
                    gesture_status = "ВЕРНИ НА СТОЛ"
                zoom_mode = bool(zoom_velocity)
            else:
                turn_x, turn_y = tilt.turn_velocity(rate)
                neutral = not (tilt_x or tilt_y or turn_x or turn_y)
                if zoom_mode != previous_zoom_mode:
                    print(f"Режим камеры — {'ЗУМ' if zoom_mode else 'ОРБИТА'}.", flush=True)
                    wait_for_neutral = True
                    previous_zoom_mode = zoom_mode
                if button_held and not uses_option:
                    wait_for_neutral = True
                elif angles is not None and neutral:
                    wait_for_neutral = False
                zoom_velocity = tilt.zoom_velocity(angles[1]) if zoom_mode and angles is not None else 0.0
                vx, vy = tilt_x + turn_x, tilt_y + turn_y
            speed = math.hypot(vx, vy)
            if speed > args.speed:
                vx, vy = vx * args.speed / speed, vy * args.speed / speed
            if wait_for_neutral:
                vx = vy = zoom_velocity = 0.0
            elif zoom_mode and gesture != "twist":
                vx = vy = 0.0
            if isinstance(output, SculptForge) and not valid:
                output.pause()
            elif output is not None:
                output.navigate(vx * interval, vy * interval, zoom_velocity * interval)
            if (args.profile == "monitor" or args.demo or getattr(args, "log_motion", False)) and valid:
                if gesture_status:
                    status = gesture_status
                elif button_held and args.zoom_control == "button":
                    status = "ПЕРЕКЛЮЧЕНИЕ"
                elif wait_for_neutral:
                    status = "ВЕРНИ TRIKI В НЕЙТРАЛЬ"
                elif zoom_mode:
                    status = ("ПРИБЛИЖЕНИЕ" if zoom_velocity > 0 else
                              "ОТДАЛЕНИЕ" if zoom_velocity < 0 else "ЗУМ В НЕЙТРАЛИ")
                elif turn_x or turn_y:
                    status = "ВРАЩЕНИЕ + НАКЛОН" if tilt_x or tilt_y else "ВРАЩЕНИЕ"
                else:
                    status = "НАКЛОН" if tilt_x or tilt_y else "НЕЙТРАЛЬ"
                if gesture == "twist" and zoom_velocity and (vx or vy):
                    action = "СДВИГ" if flip.pan else "ОРБИТА"
                    status = action + (" + ПРИБЛИЖЕНИЕ" if zoom_velocity > 0 else " + ОТДАЛЕНИЕ")
                if status != last_status or now >= next_status:
                    x, y = pose if gesture == "edge" else angles
                    print(f"X {x:+5.1f}°  Y {y:+5.1f}°  "
                          f"Поворот {rate:+6.1f}°/с  "
                          f"Кнопка {'нажата' if button_held else 'отпущена'}  {status}", flush=True)
                    last_status = status
                    next_status = now + 0.35
            else:
                last_status = None
            await asyncio.sleep(PERIOD)
    finally:
        if calibration is not None and not calibration.closed:
            calibration.close()
        if listening:
            loop.remove_reader(sys.stdin)
        if output is not None:
            output.close()
        if server is not None:
            server.close()
            await server.wait_closed()
        if bluetooth is not None:
            bluetooth.cancel()
            await asyncio.gather(bluetooth, return_exceptions=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("profile", choices=("monitor", "solidcraft", "sculptforge"), nargs="?", default="monitor")
    parser.add_argument("--calibrate", action="store_true", help="open the live tabletop target trainer")
    parser.add_argument("--log-motion", action="store_true", help="print live gesture and angle diagnostics")
    parser.add_argument("--demo", action="store_true", help="generate simulated orbit and zoom, without Bluetooth")
    parser.add_argument("--zoom-control", choices=("button", "option", "twist", "edge"), default="button",
                        help="zoom with a button click, held Option key flat twist or on-edge tilt")
    parser.add_argument("--name", default="", help="substring of the Triki name, e.g. its serial number")
    parser.add_argument("--deadzone", type=float, default=3, help="degrees, default: 3")
    parser.add_argument("--zoom-steps-45", type=float, default=DEFAULT_ZOOM_STEPS_45,
                        help="tabletop zoom steps per 45 degrees at medium gain (default: 12)")
    parser.add_argument("--gyro-deadzone", type=float,
                        help="turn deadzone, deg/s (default: 8 for twist zoom, otherwise 2)")
    parser.add_argument("--speed", type=float, default=460, help="max points per second, default: 460")
    parser.add_argument("--port", type=int, default=8765, help="SolidCraft port, default: 8765")
    parser.add_argument("--swap-axes", action="store_true")
    parser.add_argument("--invert-x", action="store_true")
    parser.add_argument("--invert-y", action="store_true")
    args = parser.parse_args()
    if not 0 <= args.deadzone <= 10 or not 1 <= args.speed <= 1500 or not 1 <= args.port <= 65535:
        parser.error("expected 0 <= deadzone <= 10, 1 <= speed <= 1500, and 1 <= port <= 65535")
    if not 1 <= args.zoom_steps_45 <= 60:
        parser.error("expected 1 <= zoom-steps-45 <= 60")
    if args.gyro_deadzone is not None and not 0 < args.gyro_deadzone <= 45:
        parser.error("expected 0 < gyro-deadzone <= 45")
    try:
        asyncio.run(run(args))
    except (OSError, RuntimeError, ImportError) as error:
        print(f"TrikiCAD: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
