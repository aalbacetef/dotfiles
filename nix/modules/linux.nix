{
  sysPkgs,
  dms,
  quickshell,
}: let
  linuxPkgs = with sysPkgs; [
    aardvark-dns
    apostrophe
    autotools-language-server
    blocky
    checksec
    chromium
    gdb
    ghdl
    ngspice
    octaveFull
    qucs-s
    remmina
    shfmt
    signal-desktop
    slirp4netns
    sysstat

    popcorntime
    transmission_4-gtk

    ## vm management
    vagrant
    virter
    virt-manager

    ## gnome extensions
    gnomeExtensions.caffeine
    gnomeExtensions.extension-list
    gnomeExtensions.just-perfection
    gnomeExtensions.sound-output-device-chooser
    gnomeExtensions.todotxt
    gnomeExtensions.user-themes
    gnomeExtensions.vitals

    ## gaming
    lutris
    pcsx2
    wine

    ## wm
    dracula-icon-theme

    ## niri wm
    niri
    xwayland
    xwayland-run
    xwayland-satellite
    batsignal

    ## anime
    seanime

    ## eid 
    web-eid-app
  ];

  otherPkgs = [
    dms.packages.x86_64-linux.dms-shell
    quickshell.packages.x86_64-linux.quickshell
  ];
in
  linuxPkgs ++ otherPkgs
