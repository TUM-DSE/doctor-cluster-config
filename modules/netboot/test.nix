{ self }:
{ pkgs, ... }:
let
  mac = "52:54:00:12:34:56";
  clientAddress = "192.168.1.50";
  # The installer's kernel console is the first serial port. The test driver
  # adds a second one, which shows what modules/serial-log prints.
  startCommand = toString [
    "${pkgs.qemu_test}/bin/qemu-kvm"
    "-m 4096"
    "-drive if=pflash,format=raw,unit=0,readonly=on,file=${pkgs.OVMF.firmware}"
    "-drive if=pflash,format=raw,unit=1,readonly=on,file=${pkgs.OVMF.variables}"
    "-netdev vde,id=vlan1,sock=\"$QEMU_VDE_SOCKET_1\""
    "-device virtio-net-pci,netdev=vlan1,mac=${mac},bootindex=1"
    "-serial file:console.log"
  ];
in
{
  name = "netboot";

  node.specialArgs = { inherit self; };

  nodes.server =
    { config, ... }:
    {
      imports = [ ./default.nix ];
      services.netboot-server.address = config.networking.primaryIPAddress;

      # stands in for the university DHCP
      services.dnsmasq = {
        settings = {
          interface = "eth1";
          dhcp-range = "192.168.1.50,192.168.1.60";
          dhcp-host = "${mac},${clientAddress}";
          dhcp-boot = "ipxe-x86_64.efi";
        };
      };
      networking.firewall.allowedUDPPorts = [ 67 ];
    };

  testScript = ''
    marker = "/var/lib/netboot/armed/${builtins.replaceStrings [ ":" ] [ "-" ] mac}"
    netboot_log = "/var/log/nginx/netboot.log"

    server.wait_for_unit("nginx.service")
    server.wait_for_unit("dnsmasq.service")

    client = create_machine("""${startCommand}""", name="client")

    with subtest("unarmed machines are not offered the installer"):
        client.start()
        server.wait_until_succeeds(f"grep -F 'boot.ipxe?mac=' {netboot_log} | grep -F ' 404 '")
        server.fail(f"grep -F bzImage {netboot_log}")
        client.crash()

    with subtest("mac parameter cannot point outside the marker directory"):
        server.succeed("touch /var/lib/netboot/outside")
        server.fail("curl -sf 'http://localhost/netboot/boot.ipxe?mac=../outside'")
        server.fail("curl -sf 'http://localhost/netboot/boot.ipxe'")

    with subtest("armed machines boot the installer"):
        server.succeed(f"touch {marker}")
        server.succeed(
            "curl -sf tftp://localhost/ipxe-aarch64.efi | grep -a /netboot/aarch64/boot.ipxe",
            f"curl -sf 'http://localhost/netboot/aarch64/boot.ipxe?mac={marker.split('/')[-1]}' | grep initrd",
            "curl -sfI http://localhost/netboot/aarch64/Image",
        )
        client.start()
        client.wait_for_console_text("serial-log. warnings so far")
        client.wait_for_console_text("login:")
        server.succeed(f"grep -F initrd {netboot_log}")
        server.wait_until_succeeds("nc -z ${clientAddress} 22")

    with subtest("the kernel console gets a login prompt as well"):
        console = client.state_dir / "console.log"
        retry(lambda _: "login:" in console.read_text(errors="replace"))

    # machines from create_machine() are not cleaned up by the driver
    client.crash()
  '';
}
