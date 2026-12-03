{ config, lib, ... }:
let
  joergsKeys = [
    "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBLMlGNda7bilB0+3aMeJSFcB17auBPV0WhW60WlGZsQRF50Z/OgIHAA0/8HaxPmpIOLHv8JO3dCsj+OY1iS4FNo= joerg@turingmachine"
    "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBCsjXKHCkpQT4LhWIdT0vDM/E/3tw/4KHTQcdJhyqPSH0FnwC8mfP2N9oHYFa2isw538kArd5ZMo5DD1ujL5dLk= ssh@secretive.Joerg's-Laptop.local"
  ];

  okelmannKeys = [
    "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQDITBcN9iw5Fn7yyfgiWFet3QWDoMcUNtzLi+PNoYS7jksvcKZy5pLOjE6wCpkbYx+Tcb4MyvoWPXvwdo5FfL4XdhZRO+JlZ66p/rGssq/wEr2BBUwohP7o39JLtiyXGXSsK6MO2aceOFLQr4KAdaeD8ST0XumGcV6bGqIbjFsK5FCxFhO8NkCFtavBjDwKUm3uyOnVCWMp12abUphzxrVtWhcsnw5GapohATP03mCNxmrn/L7x393HutxgjyduScX7++MjwVE6J7wCnztPUtJbh9jYemr/K9fBMBbLhQagOjrlQYGU5frgmLrPCRZusyg5HjWx6gJIxs/DskfgmW+V"
  ];

  anatoleKeys = [
    "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQCqbnkl4OVgJGhO/CRhPnnMCsHGAE77jnbpWMoCLniKNgqLVwPBpevfJed9gwmrUdUKnAdvKP/+EIUMydjqC1VkYVXB0oNWd372hpxOmu9lYziXwQA7m0R2b8VhKwE3KXg2kZfDq8vW35ZQ5F/jGmMwBVSRuYP2cBo0BBMlEniYhgiPlUT7TzPttx0TmSCDUCj9CaSZ3rAGbyjT7ezcFFAQQEMd0EYvSa04B12EpYNLKf1rIcMrEEOUn7pwwF1kbpSLvVeP+0FnxokxiSlKKCKNMB2igE4ahJI2XH2HMTb20Ce/NKwGU79ZwWnwtsjXJV+qoqmh5VSyzKlwfBvELLNR anatole@MSI_GX740"
  ];

  mfKeys = [
    "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBALSSGXOkB+krLSgkpM6MOgUwF8aMc8CytG+zxkQLmGAv0z+VEp+fr7Ky0LUmZaelwKi7hQO110JRCFNrcijD9KfUZsHJEZM4Qgg/dYJRTNH3+DpGOR5Y9i4qCD3BLWUhA== martin@finkmartin.com"
    "ssh-mldsa44-ed25519 AAAAE3NzaC1tbGRzYTQ0LWVkMjU1MTkAAAVA79NaLa0D3O/1LugFpci1SAB7RFGciWkjW76EM9CcY3oT/HqzqfJUDZdwvli4niXdFfHH9UQc6eU17sG8cMw5baiBAYSfGraL7JWLIC6G9OEdOHPbFiMYAEnfFXqHY/Pc6caiWbLWL1IYAbtMBUZl4IG4U43gHsaZ8JhjS+AyqauuPjSuu5vMDNbErvsMfOclS0ycpATwgzxEH6NEijIkkJq5svjTDnyMWeug00lRLdJkDiC4lGvOsIRpllIQVmEPnUrUjph048feNYrBkuSHTUVaMjUWGSgLiKO+tIdokwMzhkMuAGifq7egWsOInAH8k12OaMd8VsKKlGHKurVQaYg85vMTvpk9G8jFXaMxeTK1+0wRqj0pYkdgY62zL062rbuBCwFSuClF1O40VPpA3s6GLipDVvwHsMo+OzmJoH1Jn5Lvi264E7Stadh6kWVXp2PXe8AcrSNSZ2u9nEYHryBzifx3nBtV3Bvk05tcaw/ooVsnix065mrT0QjySVuq1UMGyItzTDMbl/D33h6DmbpPhr1CexNV3QPNw5qlUR1tsPfO4nhPxucm58z3+uvlN6K8NjoOqhthHvil3BOaMFu1aUM4vYJcw49iVnt4F4TVnyx4aADYiM9AOy+H0I/rAX6bv/yvmNS5mW54wVlL2d7kHCBQMNAgeL5qf/h1ERTTHh74l+AH0yQVp3MrCFI3wBwFGDwN4Tw/fLeY98tUS2bBVs4cHW5qgStTXnoeaJD8f3q8sx6nJlC65rZnENyDxr+UQxjnyLOjmJ3o60+6ZEQdgvW7Y+EPz5e8XuKGnlzm+D66q3hzAzQhmBGXCZuL0DwL66CFwVR9QWbPxDtNdT2puz2DPwTPMwdveZMPhnKiIw3bAoebUJ6JV5Kp2nqbsy63g0WIeKIF1+mJo6ozlEhYUHc++r2V+48CYt4t79e4yIhVBYZx/R9lUeiJCTqhMz6Wy0ciwWgs/0IYrhqX8dPzL4WU+Yvmvo1Vi0uS6QvV33bDW1s1jB1RyES+zrylP0CavGZ8VSYw/P6aDaY4tRs4WvGEZy9A1rV1w6caNJ2zA8ACranlrq++9EBGjUGwerD3nfXes67hH0oWySnwmeRZDt9/WTaUfKEo27Eax3e/GgRrZj9ZFydslbVGoW002/Gp3IoyU0aetDnFzGHwVgcrEPmsJB8YtGCM1LvERzl6noAigivR50ve+gacq5SsF1oUUPR2i/eVFaRL+mYn4ruMM1pqss8JZ6Ox4nbZaP1ZdquY3VVlslfHrsPYpm7oEv7ie9YcB0JYAdXTsfCZ3td8FvyLNFcdZLmAGnH/3bFjVykig9juE2duYDgTp6rSNn5fToDEQa8chmQX9wHljcpQ0XPymtAT3MYDjbRvuo5dz77m/vJ8cTgV6c6QAQYAlhyxI8H1KnvSxpGI/nj2YOBal+sODQIlcmCs1ijZ2jGNxb+GVMWkkDPFF3EB3h495dLPiX91IRmugKKkczNAzFsrjys2oYEgNaQU42egfb7bKc4OCUTejEPpuv4uf+d/ut4c1dHWQCq5TwIbNK7c9tI4u8KGJDLMJsmWLdkabtrWqAvC773wEWyPisdaOJyxFNv7aQsogIIlTD+DRJu/OpOfGEtXg7E3VzJZY+zMTrINAKoJX9d6yfh1Fyq6414xovCevBxJUTnYWao9s/QqvPqOY6MnhOqi7kuHfAZtI0RNhoZ0WnCW3G/R+zQ71KdZ3nG8vakGAnSmK+DnTrrokcl1qirn3jgx//akAVcRTewneFzH/b7v77yK6KzIb8tF m@finkmartin.com"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOGSE0pCqFTlMQVPNM6sPQjdb3BON7rJwWc+KrMajb8A martin@doctor"
  ];

  thoreKeys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFQCP93wmHUCOKn5W42KnzyBQBjltRp5RU23WbAMlgy5 TUM"
  ];


  extraGroups = [
    "wheel"
    "docker"
    "plugdev"
    "vboxusers"
    "adbusers"
    "input"
    "video"
    "admin"
  ];
in
{
  config = {
    programs.fish.enable = true; # for thores shell to work

    users.users = {
      # Jörg Thalheim
      # tum
      joerg = {
        isNormalUser = true;
        home = "/home/joerg";
        inherit extraGroups;
        shell = "/run/current-system/sw/bin/zsh";
        uid = 1000;
        openssh.authorizedKeys.keys = joergsKeys;
        xrdpAccess = true;
      };

      # Peter Okelmann
      # tum
      okelmann = {
        isNormalUser = true;
        home = "/home/okelmann";
        inherit extraGroups;
        shell = "/run/current-system/sw/bin/zsh";
        uid = 1008;
        openssh.authorizedKeys.keys = okelmannKeys;
      };

      # Martin Fink
      martin = {
        isNormalUser = true;
        home = "/home/martin";
        inherit extraGroups;
        shell = "/run/current-system/sw/bin/zsh";
        uid = 1016;
        openssh.authorizedKeys.keys = mfKeys;
      };

      # Thore Sommer: wants to improve monitoring
      thore = {
        isNormalUser = true;
        home = "/home/thore";
        inherit extraGroups;
        shell = "/run/current-system/sw/bin/fish";
        uid = 2030;
        allowedHosts = [ "all" ];
        openssh.authorizedKeys.keys = thoreKeys;
      };

      # Anatole Lefort: Works on web stuff for students hosted on the monitoring VM
      anatole = {
        isNormalUser = true;
        home = "/home/anatole";
        inherit extraGroups;
        shell = "/run/current-system/sw/bin/bash";
        uid = 1031;
        openssh.authorizedKeys.keys = anatoleKeys;
        xrdpAccess = true;
      };


      root = {
        initialHashedPassword = lib.mkIf config.users.withSops (lib.mkForce null);
        hashedPasswordFile = lib.mkIf config.users.withSops config.sops.secrets.root-password-hash.path;
        openssh.authorizedKeys.keys = joergsKeys ++ okelmannKeys ++ mfKeys ++ thoreKeys;
      };
    };

    nix.settings.trusted-users = [
      "joerg"
      "okelmann"
      "martin"
      "thore"
    ];
  };
}
