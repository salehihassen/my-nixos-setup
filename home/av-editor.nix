{ pkgs, ... }:

{
  home.packages = with pkgs; [
    kdePackages.kdenlive
    mpv
    obs-studio
    pavucontrol
    tenacity
    usbutils
    v4l-utils

    # TODO: Try openshot-qt and davinci-resolve as alternative video editors.
  ];
}
