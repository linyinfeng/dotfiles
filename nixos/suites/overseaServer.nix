{ ... }:
{
  world = {
    profiles = {
      networking = {
        resolved.enable = false;
        unbound.enable = true;
      };
      services = {
        acme.enable = true;
        bind.enable = true;
        nginx.enable = true;
      };
    };
    suites.server.enable = true;
  };
}
