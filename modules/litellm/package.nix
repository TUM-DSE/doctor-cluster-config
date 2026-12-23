# nixpkgs' LiteLLM comes without the generated prisma client, which it needs to
# store virtual keys in PostgreSQL.
{ pkgs }:
let
  python = pkgs.python3.override {
    packageOverrides = _: super: {
      prisma = super.prisma.overridePythonAttrs (old: {
        nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ pkgs.nodejs ];
        postInstall = ''
          export HOME=$TMPDIR
          export PYTHONPATH=$out/${pkgs.python3.sitePackages}:$PYTHONPATH
          export PATH=$out/bin:$PATH
          export PRISMA_QUERY_ENGINE_BINARY=${pkgs.prisma-engines_6}/bin/query-engine
          # The client pins prisma 5.17, which nixpkgs does not have.
          export PRISMA_PY_DEBUG_GENERATOR=1
          sed '/binaryTargets/d' ${super.litellm.src}/litellm/proxy/schema.prisma > schema.prisma
          # $out/bin/prisma would download its own CLI.
          ${pkgs.prisma_6}/bin/prisma generate --schema schema.prisma
        '';
        # LiteLLM calls prisma at startup, and the bundled one installs its CLI
        # with npm.
        postFixup = ''
          rm $out/bin/.prisma-wrapped
          ln -sf ${pkgs.prisma_6}/bin/prisma $out/bin/prisma
        '';
      });
    };
  };
in
pkgs.litellm.override { python3Packages = python.pkgs; }
