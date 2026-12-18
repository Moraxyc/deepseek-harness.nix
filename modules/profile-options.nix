{
  lib,
  desktopProfile ? null,
}:
let
  dshPatchOp = lib.types.attrs;

  agentPresetSubmodule = {
    options = {
      source = lib.mkOption {
        type = lib.types.str;
        default = "standard";
        description = ''
          Shipped Agent Preset patch whose plugin declaration is used as the
          source composition.
        '';
      };

      enableTools = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = ''
          IDs of plugin rows whose `disabled` field is removed from the
          generated declaration.
        '';
      };

      name = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = ''
          Optional display name written to the generated preset.
        '';
      };

      description = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = ''
          Optional display description written to the generated preset.
        '';
      };
    };
  };

  profileSubmodule = { name, ... }: {
    options = {
      requiresWeb = lib.mkOption {
        type = lib.types.bool;
        internal = true;
        default = desktopProfile == "nix-${name}";
        description = "Include the web application required by the desktop host.";
      };

      rawName = lib.mkOption {
        type = lib.types.str;
        readOnly = true;
        default = name;
        description = ''
          Declared profile key without the `nix-` prefix, e.g. `tui`.
        '';
      };

      materializedName = lib.mkOption {
        type = lib.types.str;
        readOnly = true;
        default = "nix-${name}";
        description = ''
          Profile name as materialized under `$DSH_HOME/profiles`. Use this
          for `defaultProfile` and service profile options instead of
          hardcoding the `nix-` prefix.
        '';
      };

      bundles = lib.mkOption {
        type = lib.types.listOf (lib.types.either lib.types.package lib.types.str);
        default = [ ];
        example = lib.literalExpression ''
          [
            pkgs.dsh.bundles.tui
            "@scope/dsh-bundle@^1.2.0"
            "my-bundle@github:me/my-bundle#v2"
          ]
        '';
        description = ''
          dsh bundles for this profile, applied in list order after the
          shared `@deepseek-ai/dsh-base` layer; later bundles override
          earlier Cordis configuration.

          A package, e.g. `pkgs.dsh.bundles.tui`, is a Nix-built bundle.
          A string `name` or `name@spec` is an external bundle written to
          the profile's `package.json` dependencies, where `spec` is any
          pnpm dependency spec and defaults to `latest`. The `dsh` launcher
          installs external bundles with `dsh plugin --profile <name>
          install` when their declaration changes. Set `DSH_NIX_EXTERNAL_INSTALL=0` to skip installation.
        '';
      };

      agentPreset = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = ''
          ID of an entry in `programs.dsh.agentPresets`. The preset controls the
          preset-scoped tool rows visible to the model; provider bundles and
          their Host-scoped tools are configured separately.
        '';
      };

      patch = lib.mkOption {
        type = lib.types.oneOf [
          (lib.types.listOf dshPatchOp)
          lib.types.lines
        ];
        default = [ ];
        description = ''
          The profile's `cordis.patch.yml` layer, applied after bundle
          layers. Accepts a list of Cordis patch operations or a raw YAML
          string for existing configurations. In list form, string values
          starting with `"!!js "` are rewritten into `__jsExpr` expressions
          evaluated by dsh at boot.
        '';
      };

      mode = lib.mkOption {
        type = lib.types.enum [
          "managed"
          "mutable"
        ];
        default = "managed";
        description = ''
          How Nix treats this profile after it is first materialized. Desktop
          onboarding is skipped automatically for the selected profile when it
          uses managed mode; other managed settings remain declarative.

          - `managed`: Nix keeps the profile in sync with the
            configuration and restores any local change to `package.json`,
            `pnpm-workspace.yaml`, or `cordis.patch.yml` on the next
            activation or `dsh` run. Use `patch` for settings that must
            remain declarative.
          - `mutable`: Nix only seeds the profile when its directory
            does not exist yet; afterwards the user manages the profile
            with `dsh`, including runtime Settings writes, and Nix leaves
            it untouched.
        '';
      };
    };
  };
in
{
  mkAgentPresetsOption =
    {
      default ? { },
      defaultText ? null,
      extraDescription ? "",
    }:
    lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule agentPresetSubmodule);
      inherit default defaultText;
      example = lib.literalExpression ''
        {
          web-tools = {
            source = "standard";
            enableTools = [ "tool-plugin-manager" ];
          };
        }
      '';
      description = ''
        Agent Preset definitions declared in Nix. The build derives a plugin
        declaration from the shipped source referenced by each profile.
        Activation manages the resulting profile patch.
        ${extraDescription}
      '';
    };

  mkProfilesOption =
    {
      default ? { },
      defaultText ? null,
      extraDescription ? "",
    }:
    lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule profileSubmodule);
      inherit default defaultText;
      example = lib.literalExpression ''
        {
          tui.bundles = [ pkgs.dsh.bundles.tui ];
        }
      '';
      description = ''
        Nix-managed dsh profiles. A profile named `tui` is materialized as
        `$DSH_HOME/profiles/nix-tui` (default `~/.dsh/profiles/nix-tui`).
        Use `profiles.tui.materializedName` to reference that materialized
        name.
        Unmanaged profile directories are never taken over.
        ${extraDescription}
      '';
    };
}
