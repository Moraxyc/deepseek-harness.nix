{
  perSystem =
    { pkgs, ... }:
    let
      dsh = pkgs.dsh.dsh;
      patch = expr: [
        {
          id = "example";
          disabled = expr "process.platform === 'win32'";
          config = {
            env.API_TOKEN = expr "process.env.API_TOKEN ?? ''";
            hosts = [
              "app.internal"
              (expr "process.env.EXTRA_HOST ?? 'localhost'")
            ];
            kept.__jsExpr = "process.env.KEEP ?? 'ok'";
            pkg = pkgs.hello;
          };
        }
      ];
      input = patch (code: "!!js " + code);
      expected = patch (code: {
        __jsExpr = code;
      });
      plain = patch (code: code);
      raw = "- id: raw-entry\n  disabled: !!js process.platform === 'win32'\n";
      artifacts = dsh.mkProfileArtifacts {
        homePatch = input;
        profiles.js.patch = input;
        profiles.plain.patch = plain;
        profiles.raw.patch = raw;
      };
      inherit (artifacts) profileSpecs homePatchFile;
      matches =
        writer: file: value:
        file.drvPath == (writer file.name value).drvPath;
      matchesYaml = matches pkgs.writers.writeYAML;
      package =
        (dsh.override {
          homePatch = [
            {
              id = "session-title";
              config = {
                fallbackMaxWords = "!!js Number(process.env.DSH_TEST_WORDS ?? 5)";
                fallbackMaxBytes = 40;
                maxTitleBytes = 80;
              };
            }
          ];
        }).withProfiles
          {
            js.patch = [
              {
                id = "hmr";
                disabled = "!!js process.platform === 'win32'";
                config.root = [ "!!js process.cwd()" ];
              }
            ];
          };
    in
    {
      checks.dsh-patch-js-expr =
        assert matchesYaml homePatchFile expected;
        assert matchesYaml profileSpecs.js.patchFile expected;
        assert matchesYaml profileSpecs.plain.patchFile plain;
        assert matches pkgs.writeText profileSpecs.raw.patchFile raw;
        pkgs.runCommand "dsh-patch-js-expr" { nativeBuildInputs = [ pkgs.yq-go ]; } ''
          DSH_HOME=$(mktemp -d) ${package}/bin/dsh --profile nix-js --dump-config > dump.yml
          yq -e '.[] | select(.id == "hmr" and (.disabled | tag) == "!!js" and (.config.root[0] | tag) == "!!js")' dump.yml
          yq -e '.[] | select(.id == "session-title" and (.config.fallbackMaxWords | tag) == "!!js")' dump.yml
          touch "$out"
        '';
    };
}
