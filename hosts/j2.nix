{ config, lib, pkgs, inputs, username, ... }:
# Unique setup for j2 laptop
let
  lidClosedOnBattery = pkgs.writeShellScript "lid-closed-on-battery" ''
    ${pkgs.gnugrep}/bin/grep -q closed /proc/acpi/button/lid/*/state &&
      ! ${config.systemd.package}/bin/systemd-ac-power
  '';
  lidSleepCheck = pkgs.writeShellScript "lid-sleep-check" ''
    if ${lidClosedOnBattery}; then action=start; else action=stop; fi
    ${config.systemd.package}/bin/systemctl --no-block "$action" lid-sleep.service
  '';
in
{
  imports = [
    ./j2-hardware.nix
    ../home/protonvpn-toggle.nix
    ./j2-t3code.nix
    ../modules/desktop-control.nix
    ../modules/cast.nix
    ../modules/boat-dev
  ];

  # Networking
  networking.hostName = "j2";
  services.automatic-timezoned.enable = true;

  services.tailscale = {
    enable = true;

    # Keep MagicDNS enabled declaratively.  This also repairs the persisted
    # preference if it is ever changed manually.
    extraSetFlags = [ "--accept-dns=true" ];
  };

  # Keep local host mappings outside Git and editable without a rebuild.
  # This file supplies all of /etc/hosts, including localhost and this host.
  # Use a string so Nix links to the live file instead of copying it to the store.
  environment.etc.hosts.source = lib.mkForce "/var/lib/local-config/hosts";
  networking.nftables.enable = true;
  networking.firewall = {
    enable = true;
    trustedInterfaces = [ config.services.tailscale.interfaceName ];
    allowedUDPPorts = [ config.services.tailscale.port ];
    checkReversePath = false;
  };

  # Remote access (SSH, RDP, etc.) is reachable only over Tailscale, which is
  # trusted above. Don't open sshd on LAN/Wi-Fi interfaces.
  services.openssh.openFirewall = false;

  # Fail the build if any module opens a non-Tailscale port. If a LAN port is
  # really needed, open it on a specific interface via
  # networking.firewall.interfaces.<name>.allowedTCPPorts instead.
  assertions = [
    {
      assertion =
        config.networking.firewall.allowedTCPPorts == [ ]
        && config.networking.firewall.allowedTCPPortRanges == [ ]
        && config.networking.firewall.allowedUDPPorts == [ config.services.tailscale.port ]
        && config.networking.firewall.allowedUDPPortRanges == [ ];
      message = "j2 only allows inbound access over Tailscale; a module opened a global firewall port.";
    }
  ];

  # Force tailscaled to use nftables and avoid iptables-compat translation issues.
  systemd.services.tailscaled.serviceConfig.Environment = [
    "TS_DEBUG_FIREWALL_MODE=nftables"
  ];

  /*
  systemd.services.tailscaled-autoconnect = {
    after = [ "tailscaled.service" "network-online.target" ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];

    serviceConfig.Type = "oneshot";

    script = ''
      ${pkgs.tailscale}/bin/tailscale set --accept-dns=false
    '';
  };
  */
  programs.wireshark = {
    enable = true;
    package = pkgs.wireshark;
  };

  hardware.bluetooth.enable = true;

  # Let the Home Manager-installed QMK CLI flash supported keyboards without
  # requiring root.
  hardware.keyboard.qmk.enable = true;

  # BOOT , TODO migrate to separate module ====================================

  # Default, trying an alternative
  # Use the systemd-boot EFI boot loader.
  # boot.loader.systemd-boot.enable = true;
  # boot.loader.efi.canTouchEfiVariables = true;

  boot.initrd.luks.devices = {
    cryptnix = {
      device = "/dev/disk/by-uuid/e8c65ac8-b574-4bce-904a-4d6794c0b4c8";
      allowDiscards = true;
    };
    cryptnixswap = {
      device = "/dev/disk/by-uuid/040d1566-b5fb-4a6c-8b7d-21a64b56faba";
      allowDiscards = true;
    };
  };

  boot.resumeDevice = "/dev/mapper/cryptnixswap";

  boot.loader.systemd-boot.enable = false;

  boot.loader.grub = {
    enable = true;
    efiSupport = true;
    device = "nodev";
    useOSProber = true;
    configurationLimit = 10;
  };

  boot.loader.efi = {
    canTouchEfiVariables = true;
    efiSysMountPoint = "/boot/efi";
  };

  boot.supportedFilesystems = [ "btrfs" "vfat" "exfat" "ntfs" ];

  # Extra boot entry for my PopOS partition
  boot.loader.grub.extraEntries = ''
    menuentry "Pop!_OS current" {
      insmod part_gpt
      insmod fat
      search --no-floppy --set=esp --file /EFI/Pop_OS-312e170d-932b-4e52-bbae-8564c41d00f9/vmlinuz.efi
      linux ($esp)/EFI/Pop_OS-312e170d-932b-4e52-bbae-8564c41d00f9/vmlinuz.efi
      root=UUID=312e170d-932b-4e52-bbae-8564c41d00f9 ro quiet loglevel=0
      systemd.show_status=false splash
      initrd ($esp)/EFI/Pop_OS-312e170d-932b-4e52-bbae-8564c41d00f9/initrd.img
    }
  '';

  # Enable printing service
  services.printing.enable = true;
  services.printing.drivers = [ pkgs.brlaser ];
  hardware.printers = {
    ensurePrinters = [
      {
        name = "Brother_HL2240";
        description = "Brother HL-2240 (USB)";
        deviceUri = "usb://Brother/HL-2240%20series";
        model = "drv:///brlaser.drv/br2240.ppd";
        ppdOptions.PageSize = "Letter";
      }
    ];
    ensureDefaultPrinter = "Brother_HL2240";
  };

  services.udisks2.enable = true;
  services.gvfs.enable = true;
  services.fstrim.enable = true;

  # POWER =====================================================
  # Lid closed: stay awake on external power. On battery, keep SSH and agents
  # running for 30 minutes, then suspend, and hibernate 30 minutes after that.
  # Opening the lid or plugging in cancels the countdown.
  services.logind.settings.Login = {
    HandleLidSwitchExternalPower = "ignore";
    HandleLidSwitch = "ignore";
  };
  systemd.sleep.settings.Sleep = {
    HibernateDelaySec = "30min";
    HibernateOnACPower = false;
  };
  services.acpid = {
    enable = true;
    lidEventCommands = "${lidSleepCheck}";
    acEventCommands = "${lidSleepCheck}";
  };
  powerManagement.resumeCommands = "${lidSleepCheck}";
  systemd.services.lid-sleep = {
    description = "Sleep after 30 minutes with the lid closed on battery";
    serviceConfig.ExecStart = pkgs.writeShellScript "lid-sleep" ''
      ${pkgs.coreutils}/bin/sleep 30m
      # Recheck in case an event was missed. -i overrides T3 Code's sleep block.
      if ${lidClosedOnBattery}; then
        ${config.systemd.package}/bin/systemctl suspend-then-hibernate -i
      fi
    '';
  };
  services.power-profiles-daemon.enable = true;
  powerManagement.enable = true;
  services.upower.enable = true;

  # Keep Wi-Fi power saving off as a guard against mt7921e radio stalls during
  # reassociation. NetworkManager profiles roam by SSID unless a BSSID is set.
  networking.networkmanager.wifi.powersave = false;

  # The MediaTek MT7922 can leave mt7921e unable to scan or authenticate
  # after a failed roam. Reloading the module restores it. Keep PCIe ASPM
  # disabled as an additional mitigation, though it does not prevent every
  # failed-roam stall on this machine.
  boot.extraModprobeConfig = ''
    options mt7921e disable_aspm=1
  '';

  # STORAGE ================================
  services.smartd = {
    enable = true;
    autodetect = true;
  };

  # DISPLAY / AUDIO / APPS / LOGIN  =================
  # Niri tiling compositor
  programs.niri.enable = true;
  programs.nautilus-open-any-terminal = {
    enable = true;
    terminal = "ghostty";
  };
  # Opt-in, locally approved AI desktop control (fuzzel-gated virtual input).
  services.desktop-control.enable = true;
  # Wayland first login manager
  services.greetd.enable = true;
  # Graphical greetd greeter
  services.displayManager.regreet = {
    enable = true;
    cageArgs = [ "-s" "-d" "-m" "extend" ];
  };

  hardware.graphics.enable = true;

  programs.steam.enable = true;

  services.xserver.videoDrivers = [ "displaylink" "modesetting" ];
  systemd.services.dlm.wantedBy = [ "multi-user.target" ];

  security.polkit.enable = true;
  # GParted launches through pkexec; enabling polkit alone does not install
  # its setuid wrapper.
  security.polkit.enablePkexecWrapper = true;

  # Enable AppImages
  programs.appimage.enable = true;
  programs.appimage.binfmt = true;

  # Portals help file pickers and sandboxed apps
  xdg.portal = {
    enable = true;
    extraPortals = with pkgs; [
      xdg-desktop-portal-gtk
    ];
  };

  # Audio
  security.rtkit.enable = true;

  services.pipewire = {
    enable = true;
    pulse.enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
  };

  virtualisation.docker.storageDriver = "btrfs";

  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];
  boot.binfmt.preferStaticEmulators = true;


  # Local KVM guests, managed through virt-manager's QEMU/KVM system connection.
  virtualisation.libvirtd.enable = true;
  programs.virt-manager.enable = true;
  users.users.${username}.extraGroups = [ "libvirtd" "wireshark" ];

  # Persistently autostart the default network supplied by libvirtd-config.
  systemd.tmpfiles.rules = [
    "d /var/lib/libvirt/qemu/networks/autostart 0755 root root -"
    "L /var/lib/libvirt/qemu/networks/autostart/default.xml - - - - ../default.xml"
  ];

  # Only allow guest DNS and DHCP to the host on libvirt's default NAT bridge.
  networking.firewall.interfaces.virbr0 = {
    allowedTCPPorts = [ 53 ];
    allowedUDPPorts = [ 53 67 ];
  };

  # Docker must not block forwarding for libvirt's independently managed NAT.
  virtualisation.docker.daemon.settings.ip-forward-no-drop = true;

  # npm-managed Claude Code uses Anthropic's native binary via nix-ld.
  programs.nix-ld.libraries = [ pkgs.alsa-lib ];

  # Allow selected unfree packages.
  nixpkgs.config.allowUnfreePredicate = pkg:
    builtins.elem (pkgs.lib.getName pkg) [
      "antigravity-acp"
      "antigravity-cli"
      "displaylink" # for docking station
      "evdi"
      "steam"
      "steam-unwrapped"
      "docker-sbx"
      "discord"
      "discord-unwrapped"
      "zoom"
      "firefox-bin"
      "firefox-bin-unwrapped"
    ];

  environment.systemPackages = with pkgs; [
    # AI and sandboxing
    docker-sbx
    socat # Claude Code's Linux sandbox network relay.

    # Networking
    tailscale

    # Niri desktop basics
    niri
    xwayland-satellite

    # Docking and external devices
    displaylink
    usbutils

    # Network administration tools
    wireguard-tools

    # Auth / priv prompts for GUI apps
    polkit
    kdePackages.polkit-kde-agent-1

    # Themes / icons so GTK apps do not look broken
    adwaita-icon-theme
    gnome-themes-extra

    # Portals
    xdg-desktop-portal
    xdg-desktop-portal-gtk

    # Boot / firmware tools
    efibootmgr
    os-prober
    gparted
    smartmontools

    ollama-vulkan
  ];
}
