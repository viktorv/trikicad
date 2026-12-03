import math
import struct
import unittest

from calibration import TableProfile
from trikicad import Tilt, decode, imu_frames


class MotionTests(unittest.TestCase):
    def test_fragmented_bluetooth_stream(self):
        frame = bytes([0x22, 1]) + struct.pack("<6h", 0, 0, -143, 0, 0, 2048)
        buffer = bytearray()
        self.assertEqual(list(imu_frames(buffer, b"noise" + frame[:1])), [])
        self.assertEqual(list(imu_frames(buffer, frame[1:] + frame)), [frame, frame])
        gyro, acceleration, held = decode(frame)
        self.assertAlmostEqual(gyro[2], -10, places=1)
        self.assertEqual(acceleration, (0, 0, 1))
        self.assertTrue(held)

    def test_alignment_preserves_grip_and_zoom(self):
        old = TableProfile((16, 0), (0, 18), 1, 2, 70, -1)
        angle = math.radians(45)
        forward = (-18 * math.sin(angle), 18 * math.cos(angle))
        right = (16 * math.cos(angle), 16 * math.sin(angle))
        profile = old.aligned_forward(forward)
        for angles, expected in [(forward, (0, -1)), (right, (1, 0))]:
            self.assertLess(math.dist(profile.response(angles, 0)[:2], expected), 1e-8)
        self.assertEqual(profile.response(forward, -45)[2], old.response(old.forward, -45)[2])

    def test_short_turns_have_consistent_zoom(self):
        tilt = Tilt(3, 460, gyro_deadzone=8)
        for seconds in (.25, .5, 1, 2):
            for direction in [-1, 1]:
                rate = direction * 45 / seconds
                self.assertAlmostEqual(tilt.twist_zoom_velocity(rate) * seconds, -12 * direction)
        self.assertEqual(tilt.twist_zoom_velocity(1), 0)
