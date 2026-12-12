{ config, pkgs, lib, ... }:

let
  chromium' = pkgs.chromium.override {
    commandLineArgs = [
      "--ozone-platform=wayland"
      # SystemNotifications routes web notifications through the D-Bus
      # notification daemon (DankMaterialShell) instead of Chromium drawing
      # its own toplevel window, which niri would tile.
      "--enable-features=UseOzonePlatform,SystemNotifications"
    ];
  };
in
{
  stylix = {
    enable = true;
    icons.enable = true;
    base16Scheme = "${pkgs.base16-schemes}/share/themes/ocean.yaml";
  };
  
  programs.niri.enable = true;
  environment.etc."niri/recording.kdl".source = ./obs/recording.kdl;
  environment.etc."niri/hex.kdl".source = ./hex.kdl;
  # Keep the main Niri config editable and manage only the Hex include.
  systemd.user.tmpfiles.users.domen.rules = [
    "L+ %h/.config/niri/homelab-hex.kdl - - - - /etc/niri/hex.kdl"
  ];
  security.polkit.enable = true;
  # DMS falls back to direct sysfs writes when logind cannot resolve its session.
  services.udev.packages = [ pkgs.brightnessctl ];
  users.users.domen.extraGroups = [ "video" ];
  # Factorseal Desktop owns org.freedesktop.secrets.
  services.gnome.gnome-keyring.enable = lib.mkForce false;

  environment.sessionVariables.NIXOS_OZONE_WL = "1";
  environment.sessionVariables.FONTCONFIG_FILE = pkgs.makeFontsConf {
    fontDirectories = [
      pkgs.material-symbols
      pkgs.nerd-fonts.caskaydia-mono
    ];
  };

  programs.dank-material-shell = {
    enable = true;
    systemd = {
      enable = true;
      restartIfChanged = true;
    };
  };

  systemd.user.services = {
    niri-screenshare = {
      wantedBy = [ "graphical-session.target" ];
      environment.NIRI_BIN = lib.getExe config.programs.niri.package;
    };
    dms.serviceConfig = {
      Type = lib.mkForce "dbus";
      BusName = lib.mkForce "org.freedesktop.Notifications";
      Restart = lib.mkForce "always";
      RestartSec = 1;
    };
    chromium = {
      description = "Chromium browser";
      partOf = [ "graphical-session.target" ];
      requires = [ "dms.service" ];
      after = [ "graphical-session.target" "dms.service" ];
      wantedBy = [ "graphical-session.target" ];
      serviceConfig = {
        ExecStart = lib.getExe chromium';
        Restart = "on-failure";
        RestartSec = 5;
      };
    };
    redland = {
      description = "Redland";
      partOf = [ "graphical-session.target" ];
      after = [ "graphical-session.target" ];
      wantedBy = [ "graphical-session.target" ];
      serviceConfig = {
        ExecStart = lib.getExe pkgs.redland-wayland;
        Restart = "on-failure";
        RestartSec = 5;
      };
    };
  };

  xdg.portal = {
    enable = true;
    wlr.enable = true;
    config.niri."org.freedesktop.impl.portal.ScreenCast" = "niri";
  };

  fonts.packages = with pkgs; [
    commit-mono
  ];

  environment.systemPackages = with pkgs; [
    chromium'
    swaylock
    swayidle
    swaybg
    fuzzel # launcher
    wl-clipboard
    wlr-randr
    grim
    slurp
    wallust
    cliphist
    swappy
    kanshi
    brightnessctl
    playerctl
    pavucontrol
    wdisplays
    imv
    obs-studio
    (import ./obs/record.nix { inherit pkgs; })
  ];

  services.greetd = {
    enable = true;
    settings = {
      default_session = {
        command = "${pkgs.tuigreet}/bin/tuigreet --time --cmd niri-session";
        user = "greeter";
      };
    };
  };
}
