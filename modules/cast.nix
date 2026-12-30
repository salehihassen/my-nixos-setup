# Screen casting to Miracast receivers such as the Fire TV.
{ lib, pkgs, ... }:
{
  environment.systemPackages = [ pkgs.gnome-network-displays ];

  # The TV connects back for RTSP; NetworkManager serves DHCP/DNS on the link.
  networking.firewall.interfaces."p2p-*" = {
    allowedTCPPorts = [ 7236 ];
    allowedUDPPorts = [ 53 67 ];
  };

  # Fixed upstream in nixpkgs#605054; remove after the next flake update.
  services.udev.extraRules = lib.mkBefore ''
    SUBSYSTEM=="net", KERNEL=="p2p-*", RUN:="${pkgs.coreutils}/bin/true"
  '';

  # Remove once nixpkgs#605052 is merged and in our nixpkgs.
  services.dbus.packages = [
    (pkgs.writeTextDir "share/dbus-1/system.d/nm-wpa_supplicant.conf" ''
      <!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-BUS Bus Configuration 1.0//EN"
       "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
      <busconfig>
        <policy group="wpa_supplicant">
          <allow send_destination="org.freedesktop.NetworkManager" send_type="signal"/>
        </policy>
      </busconfig>
    '')
  ];
}
