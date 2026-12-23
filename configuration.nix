# Edit this configuration file to define what should be installed on
# your system. Help is available in the configuration.nix(5) man page, on
# https://search.nixos.org/options and in the NixOS manual (`nixos-help`).


{ pkgs, inputs, username ? "saleh", ... }:

{
  # Flakes
  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  nix.settings.extra-substituters = [
    "https://noctalia.cachix.org"
    "https://my-nixos-setup.cachix.org"
  ];
  nix.settings.extra-trusted-public-keys = [
    "noctalia.cachix.org-1:pCOR47nnMEo5thcxNDtzWpOxNFQsBRglJzxWPp3dkU4="
    "my-nixos-setup.cachix.org-1:d75GGwTuMnh8vrb2H96ymXtFdy/kMMNUMMtWTLTKrG4="
  ];

  # Drop old generations weekly; GRUB only lists the newest 10 anyway.
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 30d";
  };
  # Hard-link identical store files to save space.
  nix.settings.auto-optimise-store = true;

  # NETWORKING =============================================================

  # networking.hostName = "nixos"; # Define your hostname.
  # Configure network connections interactively with nmcli or nmtui.
  
  networking.networkmanager.enable = true;
  #services.resolved.settings.Resolve.FallbackDNS
  services.resolved = {
    enable = true;
    settings = {
        Resolve = {
	  # fallback if router provided dns is briefly unavailable
          FallbackDNS = [
            "1.1.1.1"
            "1.0.0.1"
            "8.8.8.8"
          ];
	};
    };
  };
  networking.networkmanager.dns = "systemd-resolved";

  services.openssh = {
    enable = true;
    ports = [ 22 ];

    settings = {
      PermitRootLogin = "no";
      # Key-only auth by default. Hosts that deliberately need password
      # auth (e.g. b1's public-IP VMs) opt in explicitly in their host module.
      # sshd stays enabled here so Tailscale devices can reach j2 and other
      # physical machines with enrolled keys; firewall exposure is per-host.
      PasswordAuthentication = pkgs.lib.mkDefault false;
      KbdInteractiveAuthentication = pkgs.lib.mkDefault false;
    };
  };

  # optimization: prevent systemd from waiting for network online
  systemd.network.wait-online.enable = false;
  boot.initrd.systemd.network.wait-online.enable = false;

  environment.systemPackages = with pkgs; [
    # Virtualization
    docker
    docker-compose
    inputs.compose2nix.packages.${pkgs.stdenv.hostPlatform.system}.default

    # Dev
    uv
    postgresql_18

    # CLI tools
    git
    gh
    btop
    vim
    wget
    curl
    unzip
    tmux
    ripgrep
    imagemagick
    lsof
    pciutils

  ];

  # Enable Docker
  virtualisation.docker = {
    enable = true;
    # Set up resource limits
    daemon.settings = {
      experimental = true;
      default-address-pools = [
        {
          base = "172.30.0.0/16";
          size = 24;
        }
      ];
    };
  };

  programs.git.enable = true;

  # MISC =========================================

  # Configure keymap in X11
  # services.xserver.xkb.layout = "us";
  # services.xserver.xkb.options = "eurosign:e,caps:escape";

  # Enable CUPS to print documents.
  # services.printing.enable = true;

  # Default for stationary hosts; roaming hosts may override this with
  # automatic-timezoned.
  time.timeZone = pkgs.lib.mkDefault "America/New_York";
  # Keep Linux using UTC hardware clock.
  time.hardwareClockInLocalTime = false;
  # Usually enabled by default, but explicit is fine.
  services.timesyncd.enable = true;

  # Enable touchpad support (enabled default in most desktopManager).
  # services.libinput.enable = true;

  # Create a NixOS config group, group is allowed to edit nixos configs
  users.groups.nixcfg = {};
  systemd.tmpfiles.rules = [
    "d /etc/nixos 2775 root nixcfg -"
  ];

  # Define a user account. Don't forget to set a password with ‘passwd’.
  users.users.${username} = {
    isNormalUser = true;
    extraGroups = [
      "nixcfg" # Enable modifying nixos configs
      "wheel" # Enable 'sudo' for the user
      "networkmanager" # Network mgmt
      "docker" # Enable docker containers
      "dialout" # Serial ports (/dev/ttyACM*, /dev/ttyUSB*) for flashing boards
    ];
    packages = with pkgs; [
      tree
    ];
  };

  programs.nix-ld = {
    enable = true;

    libraries = with pkgs; [
      stdenv.cc.cc
      zlib
      openssl
    ];
  };

  # programs.firefox.enable = true;

  # List packages installed in system profile.
  # You can use https://search.nixos.org/ to find more packages (and options).
  # environment.systemPackages = with pkgs; [
  #   vim # Do not forget to add an editor to edit configuration.nix! The Nano editor is also installed by default.
  #   wget
  # ];

  # Some programs need SUID wrappers, can be configured further or are
  # started in user sessions.
  # programs.mtr.enable = true;
  # programs.gnupg.agent = {
  #   enable = true;
  #   enableSSHSupport = true;
  # };

  # List services that you want to enable:

  # Enable the OpenSSH daemon.
  # services.openssh.enable = true;

  # Open ports in the firewall.
  # networking.firewall.allowedTCPPorts = [ ... ];
  # networking.firewall.allowedUDPPorts = [ ... ];
  # Or disable the firewall altogether.
  # networking.firewall.enable = false;

  # Copy the NixOS configuration file and link it from the resulting system
  # (/run/current-system/configuration.nix). This is useful in case you
  # accidentally delete configuration.nix.
  # system.copySystemConfiguration = true;

  # This option defines the first version of NixOS you have installed on this particular machine,
  # and is used to maintain compatibility with application data (e.g. databases) created on older NixOS versions.
  #
  # Most users should NEVER change this value after the initial install, for any reason,
  # even if you've upgraded your system to a new NixOS release.
  #
  # This value does NOT affect the Nixpkgs version your packages and OS are pulled from,
  # so changing it will NOT upgrade your system - see https://nixos.org/manual/nixos/stable/#sec-upgrading for how
  # to actually do that.
  #
  # This value being lower than the current NixOS release does NOT mean your system is
  # out of date, out of support, or vulnerable.
  #
  # Do NOT change this value unless you have manually inspected all the changes it would make to your configuration,
  # and migrated your data accordingly.
  #
  # For more information, see `man configuration.nix` or https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion .
  system.stateVersion = "25.11"; # Did you read the comment?

}
