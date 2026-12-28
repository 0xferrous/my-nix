{
  bb-app = import ./bb-app.nix;
  beancount-io = import ./beancount-io.nix;
  rakazo = import ./rakazo.nix;
  symlinks = import ./symlinks.nix;
  skills = import ./skills.nix;
  termfilechooser = import ./termfilechooser.nix;
  vcs = import ./vcs.nix;
  executor = import ./executor.nix;
  foundry = import ./programs/foundry.nix;
  nushell = import ./programs/nushell.nix;
  pass = import ./programs/pass.nix;
  direnv = import ./programs/direnv.nix;
  ssh = import ./programs/ssh.nix;
}
