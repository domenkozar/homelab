"""Exercise the recovery policy against a temporary sysfs tree."""

import tempfile
import unittest
from hashlib import sha256
from pathlib import Path
from unittest.mock import patch

import monitor_power as power


class MonitorPowerTest(unittest.TestCase):
    def setUp(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.typec = root / "class/typec"
        self.typec.mkdir(parents=True)
        port = root / "devices/platform/USBC000:00/typec/port0"
        port.mkdir(parents=True)
        (self.typec / "port0").symlink_to(port)
        self.partner = self.typec / "port0-partner"
        self.partner.mkdir()
        self.role = port / "power_role"
        self.role.write_text("[source] sink")
        self.mode = port / "power_operation_mode"
        self.mode.write_text("usb_power_delivery")
        self.ac = root / "class/power_supply/ADP0/online"
        self.ac.parent.mkdir(parents=True)
        self.ac.write_text("0")
        self.dp = root / "class/drm/card2-DP-1"
        self.dp.mkdir(parents=True)
        (self.dp / "status").write_text("connected")
        (self.dp / "enabled").write_text("enabled")
        (self.dp / "edid").write_bytes(b"Samsung")
        self.now = 0
        self.requests = []
        self.enterContext(patch.multiple(
            power, SYS=root, EDID=sha256(b"Samsung").hexdigest(),
            monotonic=lambda: self.now, sleep=self.advance,
        ))

    def advance(self, seconds):
        if self.role.read_text().startswith("sink\n"):
            self.requests.append(self.now)
            self.role.write_text("source [sink]")
            self.ac.write_text("1")
        self.now += seconds
        self.on_tick(self.now)

    def on_tick(self, now):
        pass

    def test_delayed_display(self):
        (self.dp / "enabled").write_text("disabled")
        self.on_tick = lambda now: now == 5 and (self.dp / "enabled").write_text("enabled")
        power.recover()
        self.assertEqual(self.requests, [8])

    def test_power_returns_during_negotiation(self):
        self.on_tick = lambda now: now == 2 and self.ac.write_text("1")
        power.recover()
        self.assertEqual(self.requests, [])

    def test_different_display(self):
        (self.dp / "edid").write_bytes(b"other")
        power.recover()
        self.assertEqual(self.requests, [])

    def test_second_partner(self):
        (self.typec / "port1-partner").mkdir()
        power.recover()
        self.assertEqual(self.requests, [])

    def test_no_pd_contract(self):
        self.mode.write_text("default")
        power.recover()
        self.assertEqual(self.requests, [])

    def test_healthy_sink(self):
        self.role.write_text("source [sink]")
        self.ac.write_text("1")
        power.recover()
        self.assertEqual(self.now, 0)
        self.assertEqual(self.role.read_text(), "source [sink]")

    def test_replaced_partner(self):
        def reconnect(now):
            if now == 2:
                self.partner.rename(self.typec / "previous")
                self.partner.mkdir()

        self.on_tick = reconnect
        power.recover()
        self.assertEqual(self.requests, [])


if __name__ == "__main__":
    unittest.main()
