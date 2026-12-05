{ inputs, ... }:
{
  perSystem =
    { config, pkgs, ... }:
    {
      devShells.default = pkgs.mkShellNoCC {
        inherit (config.pre-commit.settings) shellHook;
        nativeBuildInputs = config.pre-commit.settings.enabledPackages;
        packages = with pkgs; [
          jq
          gitMinimal
          (pkgs.callPackage (inputs.fetchrix + "/nix/package.nix") { })
          nixfmt
          nodejs
          pre-commit
          typescript
          yq-go
        ];
      };
    };
}
