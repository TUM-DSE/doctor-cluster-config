{ pkgs, ... }:
{
  networking.firewall.allowedTCPPorts = [ 3389 ];
  services.xrdp.enable = true;
  services.xrdp.defaultWindowManager = "${pkgs.xfce4-session}/bin/xfce4-session";

  services.xserver = {
    enable = true;
    desktopManager.xfce.enable = true;
    xkb.layout = "us";
    xkb.variant = "altgr-intl";
  };
  fonts.fontconfig.enable = true;
  fonts.enableDefaultPackages = true;
}
