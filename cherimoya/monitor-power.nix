{ pkgs, ... }:

let
  # systemd-escape --path --suffix=device on the Yoga's first UCSI port partner
  partner = "sys-devices-platform-USBC000:00-typec-port0-port0\\x2dpartner.device";
in
{
  # The Yoga rejects SET_PDR with bit 25 set. Let the normal power_role
  # interface retry without it instead of sending raw commands via debugfs.
  boot.kernelPatches = [
    {
      name = "ucsi-set-pdr-retry";
      patch = ./ucsi-set-pdr-retry.patch;
    }
  ];

  services.udev.extraRules = ''
    SUBSYSTEM=="typec", DEVPATH=="/devices/platform/USBC000:00/typec/port0/port0-partner", TAG+="systemd", ENV{SYSTEMD_WANTS}+="samsung-monitor-power.service"
  '';

  systemd.services.samsung-monitor-power = {
    description = "Recover USB-C power from the Samsung M7 on port 0";
    bindsTo = [ partner ];
    after = [ partner ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.python3}/bin/python3 -I -u ${./monitor_power.py}";
      TimeoutStartSec = "1min";
      NoNewPrivileges = true;
      ProtectHome = true;
      ProtectSystem = "strict";
      RestrictAddressFamilies = [ "AF_UNIX" ];
      CapabilityBoundingSet = "";
    };
  };
}
