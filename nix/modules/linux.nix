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
    smem
    sysstat

    transmission_4-gtk

    ## vm management
    vagrant
    virter
    virt-manager

    ## gnome extensions
    gnomeExtensions.caffeine
    gnomeExtensions.extension-list
    gnomeExtensions.just-perfection
    # TODO: need to pin this with a nixpkgs input
    # gnomeExtensions.sound-output-device-chooser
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

    ## gaming 
    joycond
  ];

  otherPkgs = [
    dms.packages.x86_64-linux.dms-shell
    quickshell.packages.x86_64-linux.quickshell
  ];
in
  linuxPkgs ++ otherPkgs
