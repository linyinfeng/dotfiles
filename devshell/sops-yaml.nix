{ lib }:
let
  pgp = [
    "0x1D0FFC1902304AED!"
    "0x7BF6E60B3360DCBF!"
  ];
  yubikeys = {
    # TODO https://github.com/mozilla/sops/issues/1103
    # yubikey5 = "age1yubikey1qda6pkn5cf75zrx6kx4wdx287dlege8eucuhnr9zjl94dzsg56afwtma6nz";
  };
  yubikeyKeys = lib.attrValues yubikeys;
  github = "age1nhkkzrzzpkzgz0a9qcqry8eajs9sdfgespu9g58kex7m9aglcdlsz6s6fj";
  hosts = {
    parrot = {
      key = "age1dunh0ajcw0um8l7cwu8k84dqux4krqneryx99dm9mwp4hkg42cdssfzmef";
      owned = true;
    };
    xps8930 = {
      key = "age1ynhrpsfdwxm3ryzn6uyvqng5hca2em983qm6d8jkkhyq6u0w8qpq3gxxh0";
      owned = true;
    };
    nuc = {
      key = "age1pf99e6kfd52kugec6t27t9nkere8vn3guk5t04v7ldde4cnlwpwsm0n4gj";
      owned = true;
    };
    mtl0 = {
      key = "age1eele84f8nufp7g2j8cws8z2su0kp9ldgcvj8gmgldc326j7ykv9qzxcuaa";
      owned = true;
    };
    sparrow = {
      key = "age1ylnctxz36rpe95huc9v92pvu5zrk5td6rne9md52q7x4ceppkq7sm2pzph";
      owned = true;
    };
    hkg0 = {
      key = "age1xjcqxkpmxk32s9kf72f0fm6kh3e3t26843n2klnnmskq8mhdrdsqd0ug87";
      owned = true;
    };
    ostrich = {
      key = "age1whz7hhsv34yqeksm4xf56u56rl7hvrwtt5mfu5pjhn89vmgpc5assefhlv";
      owned = true;
    };
    toucan = {
      key = "age1lqsyhlk7msjzj84kz7saxvk3nmz3xycuq73kysk68dq0uy2d89vstr7t60";
      owned = true;
    };
    # PLACEHOLDER new host
  };

  mkHostCreationRule = host: key: {
    path_regex = "secrets/(terraform|predefined)/hosts/${host}(\.plain)?\.yaml$";
    key_groups = [
      {
        inherit pgp;
        age = [
          github
          key
        ];
      }
    ];
  };
in
{
  creation_rules = [
    {
      # The root private key is never encrypted for the GitHub Actions age key.
      # Public root outputs use the regular outputs rule below so CI can read them.
      path_regex = "terraform/states/root-ca\\.tfstate$";
      key_groups = [ { inherit pgp; } ];
    }
    {
      path_regex = "terraform-inputs\.yaml$";
      key_groups = [
        {
          inherit pgp;
          age = yubikeyKeys ++ [ github ];
        }
      ];
    }
    {
      path_regex = "terraform/outputs/[^/]+\.yaml$";
      key_groups = [
        {
          inherit pgp;
          age = yubikeyKeys ++ [ github ];
        }
      ];
    }
    {
      path_regex = "(terraform/states/[^/]+\.tfstate|terraform\.tfstate|terraform\.plan)$";
      key_groups = [
        {
          inherit pgp;
          age = yubikeyKeys ++ [ github ];
        }
      ];
    }
    {
      path_regex = "predefined\.yaml$";
      key_groups = [
        {
          inherit pgp;
          age = yubikeyKeys ++ [ github ];
        }
      ];
    }
    {
      path_regex = "^/tmp/encrypt.*$";
      key_groups = [
        {
          inherit pgp;
          age = yubikeyKeys ++ [ github ];
        }
      ];
    }
  ]
  ++ lib.mapAttrsToList (host: cfg: mkHostCreationRule host cfg.key) hosts;
}
