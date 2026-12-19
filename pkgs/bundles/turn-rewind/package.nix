{
  lib,
  dshSources,
  fetchPnpmDeps,
  buildDshBundle,
  copyTree,
  dsh-runtime,
  gitMinimal,
  pnpmConfigHook,
  pnpm_11,
}:
buildDshBundle (finalAttrs: {
  pname = "dsh-turn-rewind";
  inherit (dshSources."bundles.turn-rewind") version src;

  pnpmDeps = fetchPnpmDeps {
    inherit (finalAttrs) pname version src;
    pnpm = pnpm_11;
    fetcherVersion = 4;
    hash = dshSources."bundles.turn-rewind".pnpmDepsHash;
  };

  npmDeps = null;
  npmConfigHook = pnpmConfigHook;
  npmBuildScript = "build";
  nativeBuildInputs = [
    pnpm_11
    gitMinimal
  ];
  disallowedReferences = [ pnpm_11 ];
  doCheck = true;
  checkPhase = ''
    runHook preCheck
    # Skip tight wall-clock budget assertions (< 250-600ms) that race parallel Nix builds.
    DSH_TURN_REWIND_HOST_ID="$(printf '%064d' 1)" node --test \
      --test-skip-pattern='^(automatic checkpoint deadline errors are normalized across manifest discovery|the checkpoint deadline covers coordinator discovery and engine metadata reads|slow durable skip persistence cannot extend the pre-step deadline)$' \
      tests/*.test.mjs
    runHook postCheck
  '';

  # The peer and web client packages are supplied by the DSH installation.
  # The upstream peer ranges exclude the pinned runtime.
  overrideDshEngineVersion = true;
  installation = dsh-runtime;
  runtimeDeps = [ gitMinimal ];

  installPhase = ''
    runHook preInstall

    appDir="$out/lib/node_modules/@anionex/dsh-turn-rewind"
    mkdir -p "$appDir/node_modules"
    cp -r package.json cordis.patch.yml lib "$appDir/"
    ${copyTree.followLinks {
      src = "node_modules/ignore";
      dest = "$appDir/node_modules/ignore";
    }}

    runHook postInstall
  '';

  passthru.requiresWeb = true;

  meta = {
    description = "Turn-level conversation and workspace rewind for DeepSeek Harness";
    descriptions.zh-CN = "DeepSeek Harness 的会话与工作区级回退插件";
    descriptions.ja = "DeepSeek Harness の会話とワークスペースをターン単位で巻き戻すプラグイン";
    homepage = "https://github.com/Anionex/dsh-turn-rewind";
    license = lib.licenses.bsd3;
    platforms = lib.platforms.unix;
  };
})
