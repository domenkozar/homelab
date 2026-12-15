"""Recover a failed Samsung M7 power negotiation once per USB-C attachment."""

from hashlib import sha256
from pathlib import Path
from time import monotonic, sleep


SYS = Path("/sys")
EDID = "b7fd7d50f696dae7da082aca629e0f7a23c1a95b557c76e4bc4450ba71ad8743"


def read(path):
    return path.read_text().strip()


def samsung_active():
    # DRM card numbers can change across boots.
    for dp in (SYS / "class/drm").glob("card*-DP-1"):
        if (
            read(dp / "status") == "connected"
            and read(dp / "enabled") == "enabled"
            and sha256((dp / "edid").read_bytes()).hexdigest() == EDID
        ):
            return True
    return False


def recover():
    typec = SYS / "class/typec"
    port = typec / "port0"
    partner = typec / "port0-partner"
    role = port / "power_role"
    ac = SYS / "class/power_supply/ADP0/online"
    if port.resolve() != SYS / "devices/platform/USBC000:00/typec/port0":
        return
    if not partner.exists():
        return
    attachment = partner.stat().st_ino

    def attached():
        return partner.exists() and partner.stat().st_ino == attachment

    def powered():
        return read(ac) == "1" and read(role) == "source [sink]"

    def failed():
        return (
            read(ac) == "0"
            and read(role) == "[source] sink"
            and read(port / "power_operation_mode") == "usb_power_delivery"
            and list(typec.glob("port*-partner")) == [partner]
            and samsung_active()
            and attached()
        )

    # PD and display detection can finish in either order. Give normal
    # negotiation time to settle, then recheck before writing to sysfs.
    deadline = monotonic() + 30
    since = None
    while monotonic() < deadline:
        if not attached() or powered():
            return
        if failed():
            if since is None:
                since = monotonic()
            elif monotonic() - since >= 3:
                with role.open("r+b", buffering=0) as control:
                    if not failed():
                        return
                    print("Samsung M7 connected without external power, requesting sink")
                    control.write(b"sink\n")
                break
        else:
            since = None
        sleep(0.5)
    else:
        return

    for _ in range(20):
        if not attached():
            return
        if powered():
            print("Samsung M7 external power restored")
            return
        sleep(0.5)
    raise SystemExit("External power not confirmed after the sink request")


if __name__ == "__main__":
    try:
        recover()
    except FileNotFoundError:
        # A device may have disappeared while its sysfs files were being read.
        pass
