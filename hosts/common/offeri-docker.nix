# Rootless Docker for Offeri development. Each user gets their own daemon
# under their systemd user session. The rootful daemon's `docker` group would
# be root-equivalent and give the non-wheel work account a way into the
# personal account, which is why it isn't used here.
_: {
  virtualisation.docker.rootless = {
    enable = true;
    setSocketVariable = true;
  };
  # Keep the user daemon (and its containers) running after logout.
  users.users.ilmari-offeri.linger = true;
}
