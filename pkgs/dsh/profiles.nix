{
  base,
  coreutils,
  diffutils,
  gnugrep,
  dshBundleResolver,
  headless,
  installation,
  jq,
  lib,
  linkFarm,
  runCommand,
  util-linux,
  writeShellApplication,
  writeText,
  writers,
  tui,
  web-app,
  yq-go,
}:

let
  profilePrefix = "nix-";
  presetIdPattern = "^[a-z0-9][a-z0-9-]*$";
  managedFiles = [
    "package.json"
    # Settings and the config editor write this profile-owned file. Managed
    # mode deliberately restores the Nix declaration on the next launch.
    "cordis.patch.yml"
    "pnpm-workspace.yaml"
  ];

  profileName = name: "${profilePrefix}${name}";

  validatePresetId =
    label: id:
    if !lib.isString id || builtins.match presetIdPattern id == null then
      throw "dsh profile: ${label} must match ${presetIdPattern}"
    else
      id;

  validatePresetDefinition =
    id: definition:
    let
      source = validatePresetId "agentPresets.${id}.source" (definition.source or "standard");
      enableTools = definition.enableTools or [ ];
      name = definition.name or null;
      description = definition.description or null;
    in
    if !lib.isList enableTools || !lib.all lib.isString enableTools then
      throw "dsh profile: agentPresets.${id}.enableTools must be a list of strings"
    else if name != null && !lib.isString name then
      throw "dsh profile: agentPresets.${id}.name must be null or a string"
    else if description != null && !lib.isString description then
      throw "dsh profile: agentPresets.${id}.description must be null or a string"
    else
      {
        inherit
          description
          enableTools
          name
          source
          ;
      };

  profileAgentPreset =
    agentPresets: name: profile:
    let
      configured = profile.agentPreset or null;
    in
    if configured == null then
      null
    else
      let
        id = validatePresetId "profiles.${name}.agentPreset" configured;
      in
      if !builtins.hasAttr id agentPresets then
        throw "dsh profile: profiles.${name}.agentPreset references undeclared agentPresets.${id}"
      else
        {
          inherit id;
          definition = validatePresetDefinition id (builtins.getAttr id agentPresets);
        };

  validateMode =
    mode:
    if mode == "managed" || mode == "mutable" then
      mode
    else
      throw "dsh profile: invalid mode '${mode}', expected 'managed' or 'mutable'";

  rewriteJsExprs =
    value:
    if lib.isString value && lib.hasPrefix "!!js " value then
      { __jsExpr = lib.removePrefix "!!js " value; }
    else if lib.isList value then
      map rewriteJsExprs value
    else if lib.isAttrs value && !(value ? outPath || value ? __toString) then
      lib.mapAttrs (_: rewriteJsExprs) value
    else
      value;

  warnPatchMigrations =
    location: patch:
    if !lib.isList patch then
      patch
    else
      lib.foldr (
        operation: rest:
        let
          id = operation.id or null;
          result =
            if id == "tool-exec-host" then
              lib.warn "dsh: ${location} targets tool-exec-host, renamed to exec-host-policy in 0.4.0-rc.1. See https://moraxyc.github.io/deepseek-harness.nix/migration/#040-rc1" rest
            else
              lib.warnIf
                (lib.elem id [
                  "optional-ralph"
                  "optional-ralph-workflow"
                  "optional-session-query-sqlite"
                  "tool-ralph"
                  "tool-workflow"
                  "ui-workflow-run"
                  "workflow-ptc"
                ])
                "dsh: ${location} targets ${toString id}, removed in 0.4.0-rc.1. Remove this override. See https://moraxyc.github.io/deepseek-harness.nix/migration/#040-rc1"
                rest;
          replacement =
            {
              forge-worktree = "worktree";
              optional-forge-panel = "forge-panel";
              office-to-pdf = "office-kit";
              optional-terminal-bash = "optional-terminal-panel";
              optional-terminal-pwsh = "optional-terminal-panel";
            }
            .${if lib.isString id then id else ""} or null;
        in
        lib.warnIf
          (lib.elem id [
            "account-controller"
            "liveshare-viewer-declarations"
          ])
          "dsh: ${location} targets ${toString id}, which upstream removed in 0.2.2-rc.2. Remove this override and migrate custom account or LiveShare integrations. See https://moraxyc.github.io/deepseek-harness.nix/migration/#022-rc2"
          (
            lib.warnIf (replacement != null)
              "dsh: ${location} targets ${toString id}, which changed in 0.2.2-rc.2. Migrate this override to ${toString replacement}; its configuration may also have changed. See https://moraxyc.github.io/deepseek-harness.nix/migration/#022-rc2"
              (
                lib.warnIf (id == "time-context")
                  "dsh: ${location} targets top-level time-context, which moved into agent presets in 0.2.1-alpha.1. Remove the old override or configure the preset's time-context row."
                  (
                    lib.warnIf
                      (lib.elem id [
                        "invariants"
                        "session-invariant"
                        "agent-invariant"
                        "scope-invariant"
                        "agent-loop-invariant"
                      ])
                      "dsh: ${location} targets ${toString id}, which upstream removed in 0.2.1-alpha.1. Remove this override and any @deepseek-ai/dsh-invariants or /invariant plugin declarations."
                      result
                  )
              )
          )
      ) patch (lib.filter lib.isAttrs patch);

  parseExternalBundle =
    location: declaration:
    let
      parts = builtins.match "(@?[^@]+)(@(.*))?" declaration;
      name = if parts == null then null else builtins.elemAt parts 0;
      spec = if parts == null then null else builtins.elemAt parts 2;
    in
    if
      name == null || builtins.match "(@[a-z0-9][a-z0-9._~-]*/)?[a-z0-9][a-z0-9._~-]*" name == null
    then
      throw "dsh profile: ${location} has an invalid external bundle name: ${declaration}"
    else if spec == "" then
      throw "dsh profile: ${location} has an empty external bundle spec: ${declaration}"
    else
      {
        inherit name;
        spec = if spec == null then "latest" else spec;
      };

  nixBundlesOf = profile: lib.filter (bundle: !lib.isString bundle) (profile.bundles or [ ]);

  profileNeedsWeb =
    profile:
    (profile.requiresWeb or false)
    || (profile.agentPreset or null) != null
    || lib.any (bundle: bundle.passthru.requiresWeb or false) (nixBundlesOf profile);

  profileNeedsTui =
    profile:
    (profile.requiresTui or false)
    || lib.any (bundle: bundle.passthru.requiresTui or false) (nixBundlesOf profile);

  profileNeedsTty =
    profile:
    (profile.requiresTty or false)
    || profileNeedsTui profile
    || lib.any (bundle: bundle.passthru.requiresTty or false) (nixBundlesOf profile);

  profileNeedsAcp =
    profile:
    (profile.requiresAcp or false)
    || lib.any (bundle: bundle.passthru.requiresAcp or false) (nixBundlesOf profile);

  profileNeedsMcp =
    profile:
    (profile.requiresMcp or false)
    || lib.any (bundle: bundle.passthru.requiresMcp or false) (nixBundlesOf profile);

  standaloneBundlesOf =
    profile: lib.filter (bundle: bundle.passthru.standalone or false) (nixBundlesOf profile);

  profileLayers =
    name: profile:
    let
      standalone = standaloneBundlesOf profile;
      needsWeb = profileNeedsWeb profile;
      needsTui = profileNeedsTui profile;
      needsAcp = profileNeedsAcp profile;
      needsMcp = profileNeedsMcp profile;
    in
    if standalone != [ ] then
      lib.throwIf
        (
          builtins.length (profile.bundles or [ ]) > 1
          || (profile.requiresWeb or false)
          || (profile.requiresTui or false)
          || (profile.requiresTty or false)
          || (profile.requiresAcp or false)
          || (profile.agentPreset or null) != null
        )
        "dsh profile: profiles.${name} uses standalone bundle ${(builtins.head standalone).pname} and cannot be combined with other bundles, agentPreset, or UI modes"
        standalone
    else
      lib.unique (
        lib.optional needsWeb web-app
        ++ lib.optional needsTui tui
        # A profile manifest is independent from the runtime defaults. Keep
        # plain CLI profiles non-interactive instead of letting dsh fall back to
        # its interactive entrypoint during headless checks and service use.
        ++ lib.optional (!needsWeb && !needsTui && !needsAcp && !needsMcp) headless
        ++ map (
          bundle:
          if lib.isString bundle then parseExternalBundle "profiles.${name}.bundles" bundle else bundle
        ) (profile.bundles or [ ])
      );

  isExternalLayer = layer: !lib.isDerivation layer && layer ? spec;

  makeAgentPresetPatch =
    id: definition:
    let
      sourcePatch = "${installation}/node_modules/@deepseek-ai/dsh-web-app/presets/${definition.source}.patch.yml";
    in
    runCommand (lib.strings.sanitizeDerivationName "dsh-agent-preset-patch-${id}")
      {
        nativeBuildInputs = [ yq-go ];
      }
      ''
        [ -f ${lib.escapeShellArg sourcePatch} ] || {
          printf 'dsh profile: shipped Agent Preset patch is missing: %s\n' ${lib.escapeShellArg definition.source} >&2
          exit 1
        }
        presetCount=$(yq -r '[.[] | .insert[] | select(.name == "@deepseek-ai/dsh-agent-preset")] | length' ${lib.escapeShellArg sourcePatch})
        [ "$presetCount" -eq 1 ] || {
          printf 'dsh profile: shipped Agent Preset patch must contain exactly one declaration: %s (found %s)\n' ${lib.escapeShellArg definition.source} "$presetCount" >&2
          exit 1
        }
        DSH_PRESET_ID=${lib.escapeShellArg id} \
          DSH_PRESET_ROW=${lib.escapeShellArg "preset-${id}"} \
          yq -o=yaml '
            [ .[] | .insert[] | select(.name == "@deepseek-ai/dsh-agent-preset") ]
            | .[0]
            | .id = strenv(DSH_PRESET_ROW)
            | .config.id = strenv(DSH_PRESET_ID)
            | del(.config.name, .config.description, .config.order)
            | [{"insert": [ . ]}]
          ' ${lib.escapeShellArg sourcePatch} > "$out"
        ${lib.optionalString (definition.name != null) ''
          DSH_PRESET_NAME=${lib.escapeShellArg definition.name} \
            yq -i '.[0].insert[0].config.name = strenv(DSH_PRESET_NAME)' "$out"
        ''}
        ${lib.optionalString (definition.description != null) ''
          DSH_PRESET_DESCRIPTION=${lib.escapeShellArg definition.description} \
            yq -i '.[0].insert[0].config.description = strenv(DSH_PRESET_DESCRIPTION)' "$out"
        ''}
        ${lib.concatMapStringsSep "\n" (row: ''
          rowCount=$(DSH_PRESET_TOOL=${lib.escapeShellArg row} yq -r '[.. | select(type == "!!map") | select(.id == strenv(DSH_PRESET_TOOL))] | length' "$out")
          [ "$rowCount" -eq 1 ] || {
            printf 'dsh profile: Agent Preset row must occur exactly once: %s (found %s)\n' ${lib.escapeShellArg row} "$rowCount" >&2
            exit 1
          }
          DSH_PRESET_TOOL=${lib.escapeShellArg row} yq -i \
            'del(.. | select(type == "!!map") | select(.id == strenv(DSH_PRESET_TOOL)) | .disabled)' \
            "$out"
        '') definition.enableTools}
      '';

  profileSpec =
    agentPresets: desktopProfile: name: profile:
    let
      targetName = profileName name;
      agentPreset = profileAgentPreset agentPresets name profile;
      layers = profileLayers name profile;
      bundles = lib.filter (layer: !isExternalLayer layer) layers;
      externalBundles = lib.filter isExternalLayer layers;
      mode = validateMode (profile.mode or "managed");
      managedDesktopOnboardingPatchFile =
        if targetName == desktopProfile && mode == "managed" then
          writers.writeYAML "dsh-profile-${targetName}-managed-onboarding.patch.yml" [
            {
              id = "ui-settings-account";
              config = {
                step = "done";
                completion = "skipped";
              };
            }
          ]
        else
          null;
      # The argument order is the Cordis patch order. Keep the base
      # layer first unless the profile selects a standalone bundle root.
      rootLayers = if standaloneBundlesOf profile != [ ] then layers else [ base ] ++ layers;
      layerArguments = lib.concatMap (
        layer:
        if isExternalLayer layer then
          [
            "--external"
            layer.name
            layer.spec
          ]
        else
          [ "${layer}/nix-support/dsh-bundles.json" ]
      ) rootLayers;
      rawPatch = warnPatchMigrations "profiles.${name}.patch" (profile.patch or [ ]);
      agentPresetPatchFile =
        if agentPreset == null then null else makeAgentPresetPatch agentPreset.id agentPreset.definition;
      agentPresetRegistryPatchFile =
        if agentPreset == null then
          null
        else
          writers.writeYAML "dsh-profile-${targetName}-agent-preset-registry.patch.yml" [
            {
              id = "agent-preset-registry";
              config.default = agentPreset.id;
            }
          ];
      rawPatchFile =
        if lib.isList rawPatch then
          writers.writeYAML "dsh-profile-${targetName}-raw-cordis.patch.yml" (rewriteJsExprs rawPatch)
        else
          writeText "dsh-profile-${targetName}-raw-cordis.patch.yml" rawPatch;
      patchLayers =
        lib.optional (agentPreset != null) agentPresetPatchFile
        ++ lib.optional (agentPreset != null) agentPresetRegistryPatchFile
        # Nix resets managed cordis.patch.yml on every Desktop launch. Declare
        # onboarding complete in that file so the runtime wizard stays hidden.
        ++ lib.optional (managedDesktopOnboardingPatchFile != null) managedDesktopOnboardingPatchFile;
      patchFile =
        if patchLayers == [ ] then
          rawPatchFile
        else
          runCommand "dsh-profile-${targetName}-cordis.patch.yml" { nativeBuildInputs = [ yq-go ]; } ''
            cp ${lib.escapeShellArg rawPatchFile} "$out"
            chmod u+w "$out"
            ${lib.concatMapStringsSep "\n" (patchLayer: ''
              DSH_PROFILE_PATCH_LAYER=${lib.escapeShellArg patchLayer} \
                yq -i '. += load(strenv(DSH_PROFILE_PATCH_LAYER))' "$out"
            '') patchLayers}
          '';
      packageJson = runCommand "dsh-profile-${targetName}-package.json" { } ''
        mkdir -p "$out"
        ${lib.getExe dshBundleResolver} profile "$out/package.json" \
          ${lib.escapeShellArg targetName} \
          ${lib.escapeShellArgs layerArguments}
      '';
      externalFile = writeText "dsh-profile-${targetName}-external" (
        lib.concatMapStrings (layer: "${layer.name}\t${layer.spec}\n") externalBundles
      );
    in
    {
      inherit
        agentPreset
        bundles
        externalBundles
        externalFile
        mode
        packageJson
        patchFile
        targetName
        ;
    };

  makeProfileTemplate =
    spec:
    runCommand (lib.strings.sanitizeDerivationName "dsh-profile-${spec.targetName}-template")
      {
        nativeBuildInputs = [
          coreutils
          jq
        ];
      }
      ''
        mkdir -p "$out"
        # The installation resolves the bundles it carries. Link the others into
        # the profile, where dsh loads out-of-tree plugins.
        : > "$out/.nix-links"
        for manifest in ${
          lib.concatMapStringsSep " " (
            bundle: lib.escapeShellArg "${bundle}/nix-support/dsh-bundles.json"
          ) spec.bundles
        }; do
          jq -r '.bundles[] | [.name, .packageRoot] | @tsv' "$manifest"
        done | while IFS=$'\t' read -r name packageRoot; do
          [ -e ${lib.escapeShellArg "${installation}/node_modules"}/"$name"/package.json ] \
            || printf '%s\t%s\n' "$name" "$packageRoot" >> "$out/.nix-links"
        done
        jq -R -s --slurpfile manifest ${lib.escapeShellArg "${spec.packageJson}/package.json"} '
          $manifest[0] * {dependencies: (split("\n") | map(select(. != "") | split("\t") | {(.[0]): ("link:" + .[1])}) | add // {})}
        ' "$out/.nix-links" > "$out/package.json"
        cp ${lib.escapeShellArg spec.patchFile} "$out/cordis.patch.yml"
        cp ${lib.escapeShellArg spec.workspaceFile} "$out/pnpm-workspace.yaml"
        cp ${lib.escapeShellArg spec.externalFile} "$out/.nix-external"
        # Fingerprint the rendered files, not the store paths, so a rebuild
        # that leaves the profile content unchanged stays a no-op.
        fingerprint=$(
          cd "$out"
          sha256sum -- ${lib.concatStringsSep " " managedFiles} | sha256sum | cut -d' ' -f1
        )
        {
          printf 'owner=nix\n'
          printf 'schema=1\n'
          printf 'profile=%s\n' ${lib.escapeShellArg spec.targetName}
          printf 'fingerprint=%s\n' "$fingerprint"
        } > "$out/.nix-managed"
      '';
  makeProfileTemplates =
    {
      profileSpecs,
    }:
    linkFarm "deepseek-harness-profiles" (
      lib.mapAttrsToList (_: spec: {
        name = spec.targetName;
        path = makeProfileTemplate spec;
      }) profileSpecs
    );

  makeProfileSeeder =
    {
      homePatchFile ? null,
      profileTemplates,
      profileSpecs,
    }:
    let
      seedInvocation =
        spec:
        let
          seeder = if spec.mode == "managed" then "sync_managed_profile" else "seed_mutable_profile";
        in
        ''
          ${seeder} ${lib.escapeShellArg spec.targetName} ${lib.escapeShellArg "${profileTemplates}/${spec.targetName}"} "$home/profiles/${spec.targetName}"
        '';
    in
    writeShellApplication {
      name = "dsh-sync-profiles";
      runtimeInputs = [
        coreutils
        diffutils
        gnugrep
        util-linux
      ];
      inheritPath = false;
      text = ''
        home=''${DSH_HOME:-''${HOME:+$HOME/.dsh}}
        [ -n "$home" ] || exit 0

        mkdir -p "$home/profiles"
        exec 9>"$home/profiles/.nix-sync.lock"
        flock 9

        die() {
          printf 'dsh: %s\n' "$1" >&2
          exit 1
        }

        validate_owned_file() {
          local destination=$1

          [ ! -L "$destination" ] || die "refusing to overwrite symlink: $destination"
          if [ -e "$destination" ] && [ ! -f "$destination" ]; then
            die "refusing to overwrite non-file: $destination"
          fi
        }

        copy_owned_file() {
          local source=$1
          local destination=$2
          local temporary

          [ -f "$source" ] || die "managed source is missing: $source"
          validate_owned_file "$destination"

          if [ -f "$destination" ] && cmp -s "$source" "$destination"; then
            return 0
          fi

          temporary=$(mktemp "$destination.tmp.XXXXXX")
          cp --dereference --no-preserve=mode "$source" "$temporary"
          mv -f "$temporary" "$destination"
        }

        read_fingerprint() {
          local marker=$1
          local line value=

          while IFS= read -r line; do
            case "$line" in
              fingerprint=*) value=''${line#fingerprint=} ;;
            esac
          done < "$marker"
          printf '%s\n' "$value"
        }

        # Must match the fingerprint written by makeProfileTemplate.
        profile_fingerprint() {
          local directory=$1
          local file

          for file in ${lib.concatStringsSep " " managedFiles}; do
            [ -f "$directory/$file" ] || return 1
          done

          (
            cd "$directory" || return 1
            sha256sum -- ${lib.concatStringsSep " " managedFiles} | sha256sum | cut -d' ' -f1
          )
        }

        profile_is_current() {
          local source=$1
          local destination=$2
          local declared recorded actual

          # Declared and installed markers must agree, and the installed files
          # must still hash to the recorded fingerprint.
          declared=$(read_fingerprint "$source/.nix-managed")
          [ -n "$declared" ] || die "managed profile source has no fingerprint: $source/.nix-managed"
          recorded=$(read_fingerprint "$destination/.nix-managed")
          [ "$declared" = "$recorded" ] || return 1
          actual=$(profile_fingerprint "$destination") || return 1
          [ "$actual" = "$recorded" ]
        }

        validate_profile_dir() {
          local profile=$1
          local destination=$2

          [ ! -L "$destination" ] || die "refusing to follow profile symlink: $destination"

          if [ -e "$destination" ]; then
            [ -d "$destination" ] || die "profile path is not a directory: $destination"
            [ -f "$destination/.nix-managed" ] || die "refusing to take over existing unmanaged profile '$profile' at $destination"
            grep -Fxq 'owner=nix' "$destination/.nix-managed" \
              || die "managed marker has an unexpected owner: $destination/.nix-managed"
            grep -Fxq "profile=$profile" "$destination/.nix-managed" \
              || die "managed marker belongs to another profile: $destination/.nix-managed"
          fi
        }

        validate_profile_source() {
          local source=$1
          local file

          [ -d "$source" ] || die "managed profile source is missing: $source"
          for file in ${lib.concatStringsSep " " managedFiles} .nix-managed .nix-links .nix-external; do
            [ -f "$source/$file" ] || die "managed profile source is missing: $source/$file"
          done
        }

        install_profile_dir() {
          local source=$1
          local destination=$2
          local parent destination_mode temporary

          parent=$(dirname -- "$destination")
          destination_mode=$(stat --format='%a' -- "$parent") \
            || die "failed to inspect profile parent: $parent"

          temporary=$(mktemp -d "$parent/.''${destination##*/}.tmp.XXXXXX") \
            || die "failed to stage managed profile: $destination"
          if ! cp -r --dereference --no-preserve=mode "$source"/. "$temporary"/; then
            rm -rf --one-file-system -- "$temporary"
            die "failed to stage managed profile: $source"
          fi
          if ! chmod "$destination_mode" "$temporary"; then
            rm -rf --one-file-system -- "$temporary"
            die "failed to set managed profile mode: $destination"
          fi

          if [ -e "$destination" ] || [ -L "$destination" ]; then
            rm -rf --one-file-system -- "$temporary"
            die "profile appeared during sync: $destination"
          fi
          if ! mv --no-copy --update=none-fail -T -- "$temporary" "$destination"; then
            rm -rf --one-file-system -- "$temporary"
            die "failed to install managed profile: $destination"
          fi
        }

        # Point declared bundle links at their store paths and drop store links
        # the declaration no longer lists.
        sync_profile_links() {
          local source=$1
          local destination=$2
          local modules="$destination/node_modules"
          local link name target

          for link in "$modules"/* "$modules"/@*/*; do
            [ -L "$link" ] || continue
            target=$(readlink -- "$link")
            case "$target" in
              ${builtins.storeDir}/*) ;;
              *) continue ;;
            esac
            name=''${link#"$modules"/}
            grep -Fxq -- "$name"$'\t'"$target" "$source/.nix-links" || rm -f -- "$link"
          done

          while IFS=$'\t' read -r name target; do
            [ -n "$name" ] || continue
            link="$modules/$name"
            [ "$(readlink -- "$link" 2>/dev/null)" != "$target" ] || continue
            if [ -e "$link" ] && [ ! -L "$link" ]; then
              die "refusing to replace installed package with a Nix bundle link: $link"
            fi
            mkdir -p -- "$(dirname -- "$link")"
            ln -sfn -- "$target" "$link"
          done < "$source/.nix-links"
        }

        # Only the dsh launcher sets DSH_REAL. Activation reports instead of
        # installing because it may run without network access.
        install_external_bundles() {
          local profile=$1
          local source=$2
          local destination=$3
          local mode=$4
          local declared stamp="$destination/.nix-external-installed" file

          [ -s "$source/.nix-external" ] || return 0
          declared=$(sha256sum < "$source/.nix-external" | cut -d' ' -f1)
          [ "$(cat -- "$stamp" 2>/dev/null)" != "$declared" ] || return 0

          if [ -z "''${DSH_REAL:-}" ] || [ "''${DSH_NIX_EXTERNAL_INSTALL:-1}" = 0 ]; then
            printf 'dsh: external bundles of %s are not installed; run: dsh plugin --profile %s install\n' "$profile" "$profile" >&2
            return 0
          fi

          printf 'dsh: installing external bundles for profile: %s\n' "$profile" >&2
          if ! DSH_NIX_EXTERNAL_INSTALL=0 "$DSH_REAL" plugin --profile "$profile" install >&2; then
            printf 'dsh: warning: failed to install external bundles for %s; retrying on next launch\n' "$profile" >&2
            return 0
          fi
          # pnpm may rewrite these files, so managed profiles restore the declaration.
          if [ "$mode" = managed ]; then
            for file in ${lib.concatStringsSep " " managedFiles}; do
              copy_owned_file "$source/$file" "$destination/$file"
            done
          fi
          printf '%s\n' "$declared" > "$stamp"
        }

        sync_managed_profile() {
          local profile=$1
          local source=$2
          local destination=$3

          validate_profile_source "$source"
          validate_profile_dir "$profile" "$destination"

          if [ ! -e "$destination" ]; then
            install_profile_dir "$source" "$destination"
            sync_profile_links "$source" "$destination"
            install_external_bundles "$profile" "$source" "$destination" managed
            return 0
          fi

          ${lib.concatStringsSep "\n" (
            map (file: "  validate_owned_file \"$destination/${file}\"") managedFiles
          )}
          validate_owned_file "$destination/.nix-managed"

          if profile_is_current "$source" "$destination"; then
            sync_profile_links "$source" "$destination"
            install_external_bundles "$profile" "$source" "$destination" managed
            return 0
          fi

          printf 'dsh: updating managed profile: %s\n' "$profile" >&2

          ${lib.concatStringsSep "\n" (
            map (file: "  copy_owned_file \"$source/${file}\" \"$destination/${file}\"") managedFiles
          )}
          copy_owned_file "$source/.nix-managed" "$destination/.nix-managed"
          sync_profile_links "$source" "$destination"
          install_external_bundles "$profile" "$source" "$destination" managed
        }

        seed_mutable_profile() {
          local profile=$1
          local source=$2
          local destination=$3

          validate_profile_source "$source"

          if [ -e "$destination" ] || [ -L "$destination" ]; then
            validate_profile_dir "$profile" "$destination"
            install_external_bundles "$profile" "$source" "$destination" mutable
            return 0
          fi

          install_profile_dir "$source" "$destination"
          sync_profile_links "$source" "$destination"
          install_external_bundles "$profile" "$source" "$destination" mutable
        }

        requested_profile=''${1:-}
      ''
      + lib.optionalString (homePatchFile != null) ''
        copy_owned_file ${lib.escapeShellArg "${homePatchFile}"} "$home/cordis.patch.yml"
      ''
      + ''
          case "$requested_profile" in
          "")
            ${lib.concatStringsSep "\n" (map seedInvocation (lib.attrValues profileSpecs))}
            ;;
          ${lib.concatStringsSep "\n" (
            map (spec: "${lib.escapeShellArg spec.targetName}) ${seedInvocation spec} ;;") (
              lib.attrValues profileSpecs
            )
          )}
          *)
            ;;
        esac
      '';
    };

  mkProfileArtifacts =
    {
      agentPresets ? { },
      defaultProfile ? null,
      desktopProfile ? null,
      homePatch ? null,
      profiles ? { },
    }:
    let
      # pnpm 11 fails to rewrite this file after install when it starts with
      # the `%YAML` header that writers.writeYAML emits.
      workspaceFile = writeText "dsh-profile-pnpm-workspace.yaml" ''
        packages:
          - .

        nodeLinker: hoisted
        autoInstallPeers: false
      '';
      profileSpecs = lib.mapAttrs (
        name: profile:
        (profileSpec agentPresets desktopProfile name profile)
        // {
          inherit workspaceFile;
        }
      ) profiles;
      managedProfileNames = map (spec: spec.targetName) (lib.attrValues profileSpecs);
      # How the install check boots each profile, keyed by profile name. Seeded
      # runtimes carry no static profiles, so they receive this explicitly.
      bundleCheckProfiles = {
        modes = lib.mapAttrs' (name: profile: {
          name = profileName name;
          value =
            if profileNeedsAcp profile then
              "acp"
            else if profileNeedsMcp profile then
              "mcp"
            else if profileNeedsWeb profile then
              "web"
            else if profileNeedsTui profile then
              "tui"
            else if profileNeedsTty profile then
              "tty"
            else
              "plain";
        }) profiles;
        # External bundles need the network, so the sandboxed check skips them.
        external = lib.unique (
          lib.concatMap (spec: map (layer: layer.name) spec.externalBundles) (lib.attrValues profileSpecs)
        );
      };
      validatedDefaultProfile =
        lib.throwIfNot (defaultProfile == null || lib.elem defaultProfile managedProfileNames)
          "dsh: defaultProfile '${defaultProfile}' is not one of the managed profiles: ${lib.concatStringsSep ", " managedProfileNames}"
          defaultProfile;
      validatedHomePatch =
        lib.throwIfNot (homePatch == null || lib.isList homePatch) "dsh: homePatch must be null or a list"
          (warnPatchMigrations "homePatch (programs.dsh.patch)" homePatch);
      homePatchFile =
        if validatedHomePatch == null then
          null
        else
          writers.writeYAML "dsh-home-cordis.patch.yml" (rewriteJsExprs validatedHomePatch);
      profileTemplates = makeProfileTemplates { inherit profileSpecs; };
      seedProfiles = makeProfileSeeder {
        inherit
          homePatchFile
          profileSpecs
          profileTemplates
          ;
      };
    in
    {
      inherit
        bundleCheckProfiles
        homePatchFile
        profileSpecs
        profileTemplates
        seedProfiles
        validatedHomePatch
        validatedDefaultProfile
        workspaceFile
        ;
    };
in
{
  inherit
    mkProfileArtifacts
    profileName
    ;
}
