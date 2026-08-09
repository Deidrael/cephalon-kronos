{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.programs.cephalon-kronos;
in
{
  options.programs.cephalon-kronos = {
    enable = lib.mkEnableOption "Cephalon Kronos - a Warframe companion app";

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.cephalon-kronos;
      defaultText = lib.literalExpression "pkgs.cephalon-kronos";
      description = "The Cephalon Kronos package to use.";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [
      cfg.package
      pkgs.grim
      pkgs.slurp
    ];
  };
}
