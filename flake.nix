{
  description = "Example nix-darwin system flake";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    nix-darwin.url = "github:nix-darwin/nix-darwin/master";
    nix-darwin.inputs.nixpkgs.follows = "nixpkgs";
    home-manager.url = "github:nix-community/home-manager";
    home-manager.inputs.nixpkgs.follows = "nixpkgs";
    nix4nvchad.url = "github:nix-community/nix4nvchad";
    nix4nvchad.inputs.nixpkgs.follows = "nixpkgs";
    nix-homebrew.url = "github:zhaofengli/nix-homebrew";
  };

  outputs = inputs@{ self, nix-darwin, nixpkgs, home-manager, nix4nvchad, nix-homebrew }:
  let
    configuration = { pkgs, ... }: {
      nixpkgs.config.allowUnfree = true;

      # List packages installed in system profile. To search by name, run:
      # $ nix-env -qaP | grep wget
      environment.systemPackages = with pkgs; [
	  pkgs.ghostty-bin
	  pkgs.fish
	  pkgs.neovide
	  vscode
	  python314
	  uv
	  ripgrep
	  fzf
	  jujutsu  # jj
	  gh
	  zellij
	  orbstack
	  # `tailscale up` always accepts the tailnet's subnet routes, so a bare
	  # `tailscale up` works with no flags, even on a fresh login or after
	  # key expiry. Other subcommands pass through. hiPrio wins over the
	  # `tailscale` that services.tailscale installs.
	  (pkgs.lib.hiPrio (pkgs.writeShellScriptBin "tailscale" ''
	    if [ "''${1-}" = up ]; then
	      shift
	      exec ${pkgs.tailscale}/bin/tailscale up --accept-routes "$@"
	    fi
	    exec ${pkgs.tailscale}/bin/tailscale "$@"
	  ''))
	  rclone  # mount GCS buckets: `rclone nfsmount` (no macFUSE needed)
	  (google-cloud-sdk.withExtraComponents (with google-cloud-sdk.components; [
	    alpha
	    beta
	    gke-gcloud-auth-plugin
	    kubectl
	    cloud-sql-proxy
	    cloud-run-proxy
	  ]))
        ];

      # Let uv use the Nix-provided Python (first python3 on PATH) instead of
      # downloading its own. Don't set UV_PYTHON: for `uv pip` it means "install
      # into this interpreter", which bypasses the project's .venv.
      environment.variables = {
        UV_PYTHON_DOWNLOADS = "never";
        UV_PYTHON_PREFERENCE = "only-system";
      };
      # Tailscale: open-source tailscaled as a launchd daemon (no menu-bar app;
      # the GUI app burned CPU redrawing our ~2k-node tailnet). Provides the
      # `tailscale` CLI. Connect with plain `tailscale up` (no sudo; see the
      # wrapper in systemPackages for the flags it adds).
      services.tailscale.enable = true;
      # tailscaled-on-macOS doesn't configure system DNS. The module maps
      # *.ts.net to MagicDNS; also send the tailnet's split-DNS domain there.
      environment.etc."resolver/i.reflectionai.dev".text = "nameserver 100.100.100.100\n";

      fonts.packages = with pkgs; [
          nerd-fonts.iosevka
          nerd-fonts.iosevka-term
          nerd-fonts.iosevka-term-slab
      ];


      # Necessary for using flakes on this system.
      nix.settings.experimental-features = "nix-command flakes";

      # Enable alternative shell support in nix-darwin.
      programs.fish.enable = true;

      # Trackpad: tap to click (built-in + Bluetooth trackpads)
      system.defaults.trackpad.Clicking = true;
      # ...and for the current host / login window
      system.defaults.NSGlobalDomain."com.apple.mouse.tapBehavior" = 1;

      # Language & Region: show temperatures in Celsius
      system.defaults.NSGlobalDomain.AppleTemperatureUnit = "Celsius";

      # Homebrew itself is installed by nix-homebrew (module below);
      # this block declares which casks/formulae it should have.
      system.primaryUser = "zhenpeng";
      homebrew = {
        enable = true;
        # Uninstall any Homebrew formula/cask not listed below on each rebuild
        onActivation.cleanup = "uninstall";
        # Mac App Store apps (needs you signed into the App Store)
        masApps = {
          "uBlock Origin Lite" = 6745342698; # Safari extension by Raymond Hill
          "GoLinks for Safari" = 1478821913; # go/ links in Safari
          Magnet = 441258766; # window snapping (paid: buy once in the App Store first)
          "Capital One Shopping Extension" = 1477110326; # Safari extension
        };
        brews = [
          "herdr"  # agent multiplexer (nixpkgs lags behind upstream)
        ];
        casks = [
          "karabiner-elements"
          "hiddenbar"  # Hidden Bar: hide menu bar icons
          "badgeify"   # Badgeify: app badges in the menu bar
          "mos"        # Mos: smooth scrolling, separate mouse/trackpad direction
          "macgesture" # MacGesture: global mouse gestures
          "logi-options+" # Logi Options+ (successor to the discontinued Logitech Options)
          "orion"      # Orion browser (Kagi, WebKit-based)
          "opencode-desktop" # OpenCode desktop app
        ];
      };
      # Set Git commit hash for darwin-version.
      system.configurationRevision = self.rev or self.dirtyRev or null;

      # Used for backwards compatibility, please read the changelog before changing.
      # $ darwin-rebuild changelog
      system.stateVersion = 6;

      # The platform the configuration will be used on.
      nixpkgs.hostPlatform = "aarch64-darwin";

      # Set fish as the default shell
      users.knownUsers = ["zhenpeng"];
      users.users.zhenpeng.uid = 501;
      users.users.zhenpeng.home = "/Users/zhenpeng";
      users.users.zhenpeng.shell = pkgs.fish;

    };
  in
  {
    # Build darwin flake using:
    # $ darwin-rebuild build --flake .#simple
    darwinConfigurations."Zhenpengs-MacBook-Pro" = nix-darwin.lib.darwinSystem {
      modules = [
        configuration
        nix-homebrew.darwinModules.nix-homebrew
        {
          nix-homebrew = {
            enable = true;
            user = "zhenpeng";
            # Take over an existing /opt/homebrew install if there is one
            autoMigrate = true;
          };
        }
        home-manager.darwinModules.home-manager
        {
          home-manager.useGlobalPkgs = true;
          home-manager.useUserPackages = true;
          # Rename conflicting existing dotfiles instead of failing
          home-manager.backupFileExtension = "hm-backup";
          home-manager.extraSpecialArgs = { inherit nix4nvchad; };
          home-manager.users.zhenpeng = import ./home.nix;
        }
      ];
    };
  };
}
