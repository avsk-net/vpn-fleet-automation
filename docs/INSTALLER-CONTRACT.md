# Installer contract

fleet drives an installer bundle: a local folder you point it at with `installer_src`
(or `FLEET_INSTALLER_SRC`). It ships the folder unchanged to `remote_installer_dir` on each
server. The scripts inside need to follow a few rules. `tests/fixtures/installer/` is a
minimal working example.

## Provision script (`provision_script`, default `provision.sh`)

- Called as `<remote_installer_dir>/<provision_script> <provision_args>`. The argument line
  is a Jinja template in `group_vars`, so it can match any existing argument format.
- Non-interactive. Exit code 0 means success.
- After it finishes, fleet checks that each service listed in the host's `protocols` is active.

## Certificate script (`cert_script`, default `cert.sh`)

- Called as `<cert_script> <email> <domain>`.
- Must leave ocserv's `server-cert` pointing at a path containing `/<domain>/`, with ocserv
  active. fleet verifies both.

## sing-box CLI (`singbox_cli_src`)

fleet passes any subcommand through. These ones must exist:

| Subcommand | Used for |
|---|---|
| `version` | `discover` |
| `params` | JSON state, fetched to `out/singbox/<host>/params.json` after every run |
| `show-master` | client config JSON, fetched to `out/singbox/<host>/master.json` |
| `doctor` | `health`; non-zero exit = problem |
| `install <proto> <port> [opts]` | `singbox-install` from `host_vars` `singbox_nodes` |

fleet compares the CLI on the server with the local copy by SHA-256 and syncs it, together
with `singbox_extra_files`, whenever they differ.

## Firewall baseline (`firewall_baseline`, `firewall_dropin_dir`)

- The baseline script may flush and rebuild, but it must source
  `<firewall_dropin_dir>/*.conf`, which set `FW_TCP_PORTS` / `FW_UDP_PORTS`.
- fleet writes `50-fleet-ocserv.conf` and `60-fleet-extra.conf` there and never edits or
  re-runs the baseline itself.
