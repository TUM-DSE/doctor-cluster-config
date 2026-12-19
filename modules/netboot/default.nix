{
  config,
  lib,
  pkgs,
  self,
  ...
}:
# Serves the NixOS installer to machines that were armed with `inv netboot`.
#
# RBG's DHCP only hands out next-server/filename. Unarmed machines get a 404
# from us, leave iPXE and boot from disk.
let
  cfg = config.services.netboot-server;
  armedDir = "/var/lib/netboot/armed";

  # snponly uses the firmware's network driver. iPXE's own drivers are
  # unreliable on the E810/ConnectX/BCM574xx cards we have.
  ipxe =
    arch: ipxePkg: ipxeArch:
    ipxePkg.override {
      additionalTargets."bin-${ipxeArch}-efi/snponly.efi" = null;
      embedScript = pkgs.writeText "netboot.ipxe" ''
        #!ipxe
        dhcp || exit 1
        chain http://${cfg.address}/netboot/${arch}/boot.ipxe?mac=''${netX/mac:hexhyp} || exit 1
      '';
    };

  archs = lib.mapAttrs (arch: ipxe: {
    ipxe = "${ipxe}/snponly.efi";
    # kernel, initrd and netboot.ipxe
    image = self.packages."${arch}-linux".netboot;
  }) {
    x86_64 = ipxe "x86_64" pkgs.pkgsCross.gnu64.ipxe "x86_64";
    aarch64 = ipxe "aarch64" pkgs.pkgsCross.aarch64-multiplatform.ipxe "arm64";
  };
in
{
  options.services.netboot-server = {
    address = lib.mkOption {
      type = lib.types.str;
      default = config.networking.doctorwho.currentHost.ipv4;
      defaultText = lib.literalExpression "config.networking.doctorwho.currentHost.ipv4";
      description = "Address under which booting machines reach this server.";
    };
  };

  config = {
    services.dnsmasq = {
      enable = true;
      resolveLocalQueries = false;
      settings = {
        # tftp only
        port = 0;
        enable-tftp = true;
        tftp-root = "${pkgs.linkFarm "netboot-tftp" (
          lib.mapAttrs' (arch: a: lib.nameValuePair "ipxe-${arch}.efi" a.ipxe) archs
        )}";
        # Always answer from port 69, so that one firewall rule covers tftp.
        tftp-single-port = true;
      };
    };

    networking.firewall.allowedTCPPorts = [ 80 ];
    networking.firewall.allowedUDPPorts = [ 69 ];

    # A forgotten marker would send the machine into the installer on a
    # later reboot.
    systemd.tmpfiles.rules = [ "d ${armedDir} 0755 root root 1d" ];

    services.nginx.enable = true;
    # The regex keeps the query parameter from escaping armedDir.
    services.nginx.appendHttpConfig = ''
      map $arg_mac $netboot_marker {
        default "";
        "~^[0-9a-f]{2}(-[0-9a-f]{2}){5}$" ${armedDir}/$arg_mac;
      }
    '';
    # Plain http: iPXE and UEFI firmware do not trust our certificates.
    services.nginx.virtualHosts.${cfg.address} = {
      # `inv netboot` watches this log to learn when and from which address
      # a machine picked up the installer.
      extraConfig = ''
        access_log /var/log/nginx/netboot.log;
      '';
      locations = lib.concatMapAttrs (arch: a: {
        "/netboot/${arch}/".alias = "${a.image}/";
        "= /netboot/${arch}/ipxe.efi".alias = a.ipxe;
        "= /netboot/${arch}/boot.ipxe" = {
          alias = "${a.image}/netboot.ipxe";
          extraConfig = ''
            if (!-f $netboot_marker) {
              return 404;
            }
          '';
        };
      }) archs;
    };
  };
}
