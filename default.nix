# Install:   nix-env -f '<nixpkgs>' -r -iA userPackages
# Taken from: https://gist.github.com/LnL7/570349866bb69467d0caf5cb175faa74?permalink_comment_id=3372828#gistcomment-3372828

self: super:

{
  userPackages = super.userPackages or {}
    // import ./packages.nix self super
    // super.lib.optionalAttrs (builtins.pathExists ./local.nix) (import ./local.nix self super)
    # // {
    #   # Default packages for single-user; don't include this for multi-user
    #   inherit (self) cacert nix;
    # }
    // {
      # Utilities
      nix-rebuild = super.writeShellScriptBin "nix-rebuild" ''
        set -e
        if ! command -v nix-env &>/dev/null; then
          echo "warning: nix-env was not found in PATH, add nix to userPackages" >&2
          PATH=${self.nix}/bin:$PATH
        fi
        IFS=- read -r _ oldGen _ <<<"$(readlink "$(readlink ~/.nix-profile)")"
        oldVersions=$(readlink ~/.nix-profile/package_versions || echo "/dev/null")
        nix-env -f '<nixpkgs>' -r -iA userPackages "$@"
        IFS=- read -r _ newGen _ <<<"$(readlink "$(readlink ~/.nix-profile)")"
        ${self.diffutils}/bin/diff --color -u --label "generation $oldGen" $oldVersions \
          --label "generation $newGen" ~/.nix-profile/package_versions \
          || true
      '';
      nix-what-rebuild = super.writeShellScriptBin "nix-what-rebuild" ''
        set -e
        if ! command -v nix-env &>/dev/null; then
          echo "warning: nix-env was not found in PATH, add nix to userPackages" >&2
          PATH=${self.nix}/bin:$PATH
        fi
        IFS=- read -r _ oldGen _ <<<"$(readlink "$(readlink ~/.nix-profile)")"
        oldVersions=$(readlink ~/.nix-profile/package_versions || echo "/dev/null")
        newVersions=$(nix-build --no-out-link -A userPackages.packageVersions '<nixpkgs>')
        ${self.diffutils}/bin/diff --color -u --label "generation $oldGen" "$oldVersions" \
          --label "after rebuild" "$newVersions" \
          && echo "no changes" \
          || true
      '';

      packageVersions =
        let
          collect = attrs:
            let recurse = x:
              if super.lib.isDerivation x then [x]
              else if x.recurseForDerivations or false then collect x
              else [];
            in super.lib.concatMap recurse (super.lib.attrValues attrs);
          versions = map (pkg: pkg.name) (collect self.userPackages);
          versionText = super.lib.strings.concatMapStrings (s: s+"\n") versions;
        in
        super.writeTextDir "package_versions" versionText;

      # This was annoying. nix-env for whatever reason doesn't install the "info" outputs and also doesn't
      # automatically create the top level "dir" index file that info needs. So this part goes through the
      # packages defined in userPackages (both in this file and in ./packages.nix but excluding our
      # "info-dir" package) and:
      #
      #   a. makes sure we get their "info" outputs
      #
      #   b. collects their "share/info" dirs into a symlink tree (excluding info itself--it puts its info
      #      into its "out" output and so it's the only package that gets into the profile symlink tree by
      #      default.
      #
      #   b. creates the top level "dir.info" using `install-info` (since we excluded the info package from
      #      our symlink tree, we have to explicitly list it to make it show up in "dir.info").
      #
      # Normally the top level info index file is called `dir` (confiusingly) but creating that DOES NOT
      # WORK. Turns out `nix-env` is hard-coded to ignore `info/dir` when it builds profile symlinks (see
      # src/buildenv/buildenv.cc in the nix source). It's been that way since 2005! The original commit
      # 3fae65d4ccea78eeb0aef5acb4b613a0547a4c6d had the very helpful commit comment of "*
      # Adhockery.". Sigh. Luckily it appears that both info and emacs support finding the index in `dir.info`
      # which isn't blacklisted by nix.
      info-dir = let
        all-but = excluding: (
          super.lib.map
            (name: (super.lib.getAttr name self.userPackages))
            (super.lib.subtractLists excluding (super.lib.attrNames self.userPackages)));
        all-but-me = all-but [ "info-dir" ];
        all-but-me-and-info = all-but [ "info-dir" "texinfoInteractive" ];
      in super.buildEnv {
        name = "info-dir";
        paths = all-but-me-and-info;
        pathsToLink = [ "/share/info" ];
        extraOutputsToInstall = [ "info" ];
        postBuild = ''
          (set -x
          if [ -x ${super.texinfoInteractive}/bin/install-info -a -w "$out/share/info" ]; then
            shopt -s nullglob
            for i in {$out,${super.texinfoInteractive}}/share/info/*.info{,.gz}; do
              ${super.texinfoInteractive}/bin/install-info "$i" $out/share/info/dir.info
            done
          fi
          )
        '';
      };
  };
}
