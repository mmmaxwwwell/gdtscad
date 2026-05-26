{
  description = "gdtscad — GD&T-style declarative DSL that compiles to OpenSCAD with auto-generated drawings";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
    code-review-graph.url = "path:/home/max/git/agent-framework/.claude/skills/spec-kit/code-review-graph";
  };

  outputs = { self, nixpkgs, flake-utils, code-review-graph }:
    flake-utils.lib.eachDefaultSystem (system:
      let
        pkgs = import nixpkgs { inherit system; };
        crg = code-review-graph.packages.${system}.code-review-graph;
        crgHook = code-review-graph.lib.${system}.mkShellHook {
          projectName = "gdtscad";
          watch = true;
          serveMcp = false;
          excludeDirs = [
            "build"
            "test-logs"
            ".specify/cache"
          ];
        };
      in {
        devShells.default = pkgs.mkShell {
          packages = [
            crg
            pkgs.python312
            pkgs.uv
            pkgs.openscad
            pkgs.git
          ];

          shellHook = crgHook + ''
            echo "[gdtscad] devshell ready — python $(python3 --version | cut -d' ' -f2), openscad $(openscad --version 2>&1 | head -1)"
            # specify CLI runs via uvx (ephemeral, version-pinned)
            alias specify='uvx --from "git+https://github.com/github/spec-kit.git@v0.4.1" specify'
          '';
        };
      });
}
