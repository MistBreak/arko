{
  description = "Arko browser and CLI for Linux";

  inputs.nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";

  outputs =
    { nixpkgs, ... }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      package =
        pin:
        pkgs.callPackage ./nix/package.nix {
          release = builtins.fromJSON (builtins.readFile pin);
        };
      arko = package ./nix/stable.json;
      nightly = package ./nix/nightly.json;
      app = pkg: {
        type = "app";
        program = nixpkgs.lib.getExe pkg;
        inherit (pkg) meta;
      };
    in
    {
      packages.${system} = {
        inherit arko nightly;
        default = arko;
      };

      apps.${system} = {
        default = app arko;
        nightly = app nightly;
      };

      checks.${system} = { inherit arko nightly; };
      formatter.${system} = pkgs.nixfmt;
    };
}
