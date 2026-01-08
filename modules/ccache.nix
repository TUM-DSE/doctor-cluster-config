#{ config, pkgs, ... }:
#let
#  cacheDir = config.programs.ccache.cacheDir;
#in
#{
#  environment.systemPackages = [ pkgs.ccache ];
#  nix.settings.extra-sandbox-paths = [ cacheDir ];
#
#  # auto-allocate-uids builds run with uids outside `nixbld`, 
#  # so we set it to 1777 and not use programs.ccache.enable.
#  systemd.tmpfiles.rules = [ "d ${cacheDir} 1777 root root -" ];
{ config, lib, pkgs, ... }:
{
  programs.ccache = {
    enable = true;
    cacheDir = "/var/cache/ccache";
  };

  systemd.tmpfiles.rules = [
    "d /var/cache/ccache 0777 root nixbld - -"
  ];

  nix.settings.extra-sandbox-paths = [ config.programs.ccache.cacheDir ];
  nixpkgs.overlays = [
    (self: super: {
      ccacheWrapper = super.ccacheWrapper.override {
        extraConfig = ''
          export CCACHE_DIR="${config.programs.ccache.cacheDir}"
          export CCACHE_UMASK=000
          export CCACHE_SLOPPINESS=random_seed
          export CCACHE_MAXSIZE=20G
          if [ ! -d "$CCACHE_DIR" ]; then
            echo "====="
            echo "Directory '$CCACHE_DIR' does not exist"
            echo "Please create it with:"
            echo "  sudo mkdir -m0770 '$CCACHE_DIR'"
            echo "  sudo chown root:nixbld '$CCACHE_DIR'"
            echo "====="
            exit 1
          fi
          if [ ! -w "$CCACHE_DIR" ]; then
            echo "====="
            echo "Directory '$CCACHE_DIR' is not accessible for user $(whoami)"
            echo "Please verify its access permissions"
            echo "====="
            exit 1
          fi
        '';
      };
    })
  ];
}
