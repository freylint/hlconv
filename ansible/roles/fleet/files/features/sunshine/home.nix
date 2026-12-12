# Sunshine: the game-stream host a Moonlight client connects to. This is a
# home-manager module, imported per account.
#
# IT DECLARES NOTHING, and that is the whole shape of this feature. Everything
# Sunshine needs is machine-wide, and none of it is something a tier-5 module
# may write:
#
#   - the daemon itself, which nixpkgs ships as a systemd USER service plus a
#     machine-wide package (nixos/modules/services/networking/sunshine.nix)
#   - CAP_SYS_ADMIN on the binary, through a setcap wrapper, for DRM/KMS
#     screen capture. This host runs niri, a Wayland compositor, so KMS is how
#     a frame gets grabbed at all
#   - holes in the firewall, which ../../systems/base.nix leaves closed
#   - uinput, so a remote gamepad and mouse can reach the session
#   - avahi, so a client on the LAN can find this host by name instead of by
#     address
#
# All five are in the `sunshine_host` capability in
# ../../../meta/capabilities.yml, which is where this fleet puts a system
# setting that a feature needs. This feature asks for it in
# ../../../meta/units.yml, and tier 1 grants it to whoever turned the feature
# on.
#
# So this file is the SWITCH, not the configuration. A grant is derived from
# its requesters, so taking `sunshine` out of the last account's `features` in
# ../../../../../inventory/host_vars/nixos.yml takes the daemon, the wrapper,
# the firewall holes and the mDNS responder with it, with no other edit
# anywhere. That is the property the capability bus exists for, and it is worth
# more here than anything this module could have declared.
#
# WHAT IS NOT INSTALLED HERE, on purpose:
#
#   - the sunshine package. The NixOS module puts it in
#     environment.systemPackages, so it is already on PATH for every account.
#     A second copy in home.packages would shadow the setcap wrapper, which is
#     the one copy that can capture the screen.
#   - moonlight-qt, the client. This host is the thing being streamed FROM.
#     An account that also wants to watch another machine's stream should say
#     so, and nothing here should decide that for it.
#   - any sunshine settings. The module's `settings` option renders a config
#     file into the store, and it says what that costs: "If this is set, no
#     configuration is possible from the web UI." Pairing a new client is done
#     through that web UI, on https://localhost:47990, so the fleet leaves it
#     usable and sunshine keeps its own state under ~/.config/sunshine.
#
# THE KNOWN GAP, written down rather than left for the next reader to find. The
# grant is machine-wide, because the daemon is. nixpkgs' module defines one
# `systemd.user.services.sunshine`, wanted by `graphical-session.target`, and
# systemd user units are per-session templates with no per-account switch. So
# an account that did NOT turn this feature on, like ../../users/media.nix,
# still gets a sunshine service if it logs in graphically. What the feature
# controls is whether the daemon exists on the host at all, not which account
# may run it. Closing that would mean `autoStart = false` plus a hand-written
# per-user wants/ symlink, which trades a real property for a brittle one.
{}
