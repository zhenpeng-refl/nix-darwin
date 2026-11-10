{ pkgs, lib, nix4nvchad, ... }:
let
  # macOS 26 (from comparing System Settings > Menu Bar on/off):
  #   com.apple.controlcenter (currentHost) WiFi/Bluetooth: 2 = shown, 8 = hidden,
  #   plus "NSStatusItem VisibleCC <item>" = 1 in com.apple.controlcenter while shown.
  #   Spotlight's icon is com.apple.Spotlight (currentHost) MenuItemHidden = 1.
  # Only touches things (and restarts ControlCenter/Spotlight) when they drifted,
  # so the periodic check doesn't make the menu bar flicker.
  hideMenuBarItems = pkgs.writeShellScript "hide-menu-bar-items" ''
    changed=0
    for item in WiFi Bluetooth; do
      if [ "$(/usr/bin/defaults -currentHost read com.apple.controlcenter "$item" 2>/dev/null)" != 8 ]; then
        /usr/bin/defaults -currentHost write com.apple.controlcenter "$item" -int 8
        /usr/bin/defaults delete com.apple.controlcenter "NSStatusItem VisibleCC $item" 2>/dev/null || true
        changed=1
      fi
    done
    if [ "$changed" = 1 ]; then
      /usr/bin/killall ControlCenter 2>/dev/null || true
    fi
    if [ "$(/usr/bin/defaults -currentHost read com.apple.Spotlight MenuItemHidden 2>/dev/null)" != 1 ]; then
      /usr/bin/defaults -currentHost write com.apple.Spotlight MenuItemHidden -int 1
      /usr/bin/killall Spotlight 2>/dev/null || true
    fi
  '';
in
{
  imports = [
    nix4nvchad.homeManagerModules.default
    ./karabiner.nix
    ./theme.nix
    ./macgesture.nix
  ];

  home.username = "zhenpeng";
  home.homeDirectory = "/Users/zhenpeng";

  # Don't change after first switch; see Home Manager release notes.
  home.stateVersion = "25.11";

  home.packages = [
    (pkgs.callPackage ./pkgs/granola.nix { })
    pkgs.bazelisk    # runs the Bazel version pinned in .bazelversion
  ];

  # Menu bar: hide Spotlight, Wi-Fi and Bluetooth (still reachable via
  # Control Center). Applied on every rebuild AND re-checked every 5 minutes,
  # because macOS flips Wi-Fi/Bluetooth back on by itself after a while.
  home.activation.menuBarItems = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run ${hideMenuBarItems}
  '';
  launchd.agents.hide-menu-bar-items = {
    enable = true;
    config = {
      ProgramArguments = [ "${hideMenuBarItems}" ];
      RunAtLoad = true;
      StartInterval = 300; # seconds
    };
  };

  # Input sources: add Chinese, Simplified - Pinyin. Appended (only if missing)
  # so existing input sources such as your English layout are kept.
  home.activation.inputSources = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    if ! /usr/bin/defaults read com.apple.HIToolbox AppleEnabledInputSources 2>/dev/null \
        | /usr/bin/grep -q 'com.apple.inputmethod.SCIM.ITABC'; then
      run /usr/bin/defaults write com.apple.HIToolbox AppleEnabledInputSources -array-add \
        '<dict><key>Bundle ID</key><string>com.apple.inputmethod.SCIM</string><key>InputSourceKind</key><string>Keyboard Input Method</string></dict>' \
        '<dict><key>Bundle ID</key><string>com.apple.inputmethod.SCIM</string><key>Input Mode</key><string>com.apple.inputmethod.SCIM.ITABC</string><key>InputSourceKind</key><string>Input Mode</string></dict>'
    fi
  '';

  # Night Shift: custom schedule 3:00 -> 2:59 (i.e. always on), warmth 75. Runs as a
  # login agent (in the GUI session, where Night Shift settings apply); it
  # also re-runs whenever this config changes on rebuild.
  launchd.agents.night-shift = {
    enable = true;
    config = {
      ProgramArguments = [
        "${pkgs.writeShellScript "night-shift" ''
          nl=${lib.getExe pkgs.nightlight}
          $nl schedule 3:00 2:59
          $nl temp 75  # warmth, 0-100 (System Settings slider)
          $nl on
        ''}"
      ];
      RunAtLoad = true;
    };
  };

  # VS Code user settings (same package as the system-wide one)
  programs.vscode = {
    enable = true;
    package = pkgs.vscode;
    profiles.default.userSettings = {
      "editor.fontFamily" = "'Iosevka Nerd Font Mono', monospace";
      "terminal.integrated.fontFamily" = "'Iosevka Nerd Font Mono'";
      "editor.fontSize" = 14;
      "terminal.integrated.fontSize" = 14;
      # Remote-SSH's local server streams its bootstrap commands into the
      # remote login shell over stdin. The dev VM's login shell is fish, which
      # buffers piped stdin until EOF, so the handshake hangs and times out.
      # Without the local server the extension runs `ssh <host> sh` instead.
      "remote.SSH.useLocalServer" = false;
      "remote.SSH.remotePlatform" = {
        "dev-zhenpeng" = "linux";
      };
      # Let `runOn: folderOpen` tasks (e.g. Olympus' .vscode/setup.sh) run in
      # trusted workspaces. VS Code's "Allow" prompt would write this to the
      # read-only user settings file and fail silently.
      "task.allowAutomaticTasks" = "on";
    };
    profiles.default.keybindings = [
      {
        key = "cmd+'";
        # New terminal in the active file's folder
        command = "workbench.action.terminal.newWithCwd";
        args.cwd = "\${fileDirname}";
      }
    ];
  };

  # mise, activated in fish for this user
  programs.mise = {
    enable = true;
    enableFishIntegration = true;
    # ~/.config/mise/config.toml — tools mise keeps at the newest release
    globalConfig.tools = {
      pulumi = "latest";
    };
  };

  programs.fish = {
    enable = true;
    shellAliases = {
      vim = "nvim";
      vi = "nvim";
      bazel = "bazelisk";
    };
    # `gauth`: re-login gcloud on the laptop and the dev VM, each only if its
    # credentials expired; `gauth refresh` skips the check and logs in on both.
    # Google Workspace reauth policy expires them daily;
    # `--update-adc` renews the gcloud login and ADC in one browser flow.
    # The dev VM's zsh setup can pin gcloud to a read-only service account via
    # CLOUDSDK_* env vars, so those are cleared to check and renew your own.
    functions.gauth = {
      description = "Re-login gcloud on the laptop and dev VM if expired (always with `refresh`)";
      body = ''
        set -l vm dev-zhenpeng
        set -l as_me env -u CLOUDSDK_CORE_ACCOUNT -u CLOUDSDK_AUTH_IMPERSONATE_SERVICE_ACCOUNT
        set -l force 0
        switch "$argv"
            case ""
            case refresh
                set force 1
            case '*'
                echo "usage: gauth [refresh]" >&2
                return 2
        end

        if test $force = 0; and gcloud auth application-default print-access-token --quiet </dev/null >/dev/null 2>&1
            echo "gauth: laptop credentials are valid"
        else
            gcloud auth login --update-adc; or return
        end

        set -l vm_status 1
        if test $force = 0
            ssh $vm "$as_me sh -c 'gcloud auth application-default print-access-token --quiet </dev/null >/dev/null 2>&1'"
            set vm_status $status
        end
        switch $vm_status
            case 0
                echo "gauth: $vm credentials are valid"
            case 255
                echo "gauth: cannot reach $vm" >&2
                return 1
            case '*'
                ssh -t $vm "$as_me gcloud auth login --update-adc --no-launch-browser --quiet"
        end
      '';
    };
    # `mountgcs`: mount the personal GCS folders (writable) under ~/gcs with
    # `rclone nfsmount`, using the gcloud ADC login (run `gauth` when it
    # expires). Mounts don't survive a reboot, so re-run this after one;
    # already-mounted folders are skipped. A mount whose rclone process died
    # would hang on access, so it is force-unmounted and mounted again.
    functions.mountgcs = {
      description = "Mount personal GCS folders under ~/gcs with rclone";
      body = ''
        # <bucket path>:<dir under ~/gcs>
        for spec in \
                reflection-users/zhenpeng:zhenpeng \
                reflectionai-midtraining-data/zhenpeng:reflectionai-midtraining-data-zhenpeng
            set -l parts (string split : $spec)
            set -l src $parts[1]
            set -l dir ~/gcs/$parts[2]

            if pgrep -qf "rclone nfsmount :gcs:$src $dir"
                echo "mountgcs: $dir already mounted"
                continue
            end
            if not gcloud auth application-default print-access-token --quiet </dev/null >/dev/null 2>&1
                echo "mountgcs: gcloud credentials expired; run gauth first" >&2
                return 1
            end
            mount | string match -q "* on $dir (*"; and umount -f $dir

            mkdir -p $dir
            rclone nfsmount :gcs:$src $dir --gcs-env-auth \
                --vfs-cache-mode full --vfs-cache-max-size 10G --daemon
            and echo "mountgcs: mounted gs://$src at $dir"
        end
      '';
    };
  };

  programs.nvchad = {
    enable = true;
    # LSPs / formatters available only inside NvChad
    extraPackages = with pkgs; [
      nixd
      lua-language-server
    ];
    # Lua run after NvChad loads. guifont only affects GUI frontends such as
    # Neovide; in a terminal, nvim uses the terminal's font (Ghostty: Iosevka).
    extraConfig = ''
      vim.o.guifont = "Iosevka Nerd Font Mono:h14"
    '';
    # chadrcConfig = ''
    #   local M = {}
    #   M.base46 = { theme = "catppuccin" }
    #   return M
    # '';
  };
}
