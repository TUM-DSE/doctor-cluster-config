{ pkgs, ... }:
{
  services.postgresql.enable = true;
  services.postgresql.package = pkgs.postgresql_18;
  services.postgresqlBackup.enable = true;
}
