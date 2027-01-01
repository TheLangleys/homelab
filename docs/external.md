# Outside Ansible

What the roles depend on that is configured by hand, in another system's own interface or with the scripts in
[`scripts/openbao/`](../scripts/openbao). Names only; values live where they're stored. Keep this current with the
change that alters it.

## OpenBao

`https://openbao.internal:8200`, on r5s. Two namespaces: the root namespace, and `wyrwood`, where Wyrwood and the
homelab's data live.

### Mounts

| Namespace | Mount | Holds |
| --- | --- | --- |
| root | `pki` | Homelab Root CA |
| root | `pki_int` | ACME intermediate (role `homelab`): Caddy's certificates |
| root | `ssh-user-ca` | SSH user certificates (`sign/user`), for `ssh-cert-refresh` on workstations |
| root | auth `oidc` | Sign-in with Pocket ID (`bao login -method=oidc`) |
| `wyrwood` | `kv` (v2) | Secrets and installation identifiers, below |
| `wyrwood` | `transit` | Signing keys that never leave OpenBao, such as `homelab-ansible` (the `ansible` account's SSH key), `gh-app-homelab-runner` and each workspace's Deck identity, `deck-<workspace>` (`deck-client.fish`) |
| `wyrwood` | `pki_services` | Homelab Services Intermediate CA, name-constrained to `.internal`. Role `homelab-services` issues server certificates for `*.internal`. Role `edge-workspace-client` issues the `edge.homelab.internal` client certificate. Both use EC P-256, 30 days, and DNS SANs |
| `wyrwood` | `pki_xolotl_proxy` | Intermediate CA signed by root `pki`, with `permitted_dns_domains=daily-cloudcode-pa.googleapis.com`. Role `xolotl-forward-proxy` signs certificates for the forward proxy. Set up by `xolotl-proxy-pki.fish`; the intermediate expires 2027-12-11 |
| `wyrwood` | `ssh` | Two SSH certificate authorities. The default issuer is Gelato's (`https://openbao.internal:8200/v1/wyrwood/ssh/public_key`, signing role `ssh/roles/gelato`). Issuer `kynes-clients` is for Kynes clients (`https://openbao.internal:8200/v1/wyrwood/ssh/issuer/kynes-clients/public_key`, signing role `ssh/roles/kynes-client`, set up by `kynes-ssh-ca.fish`) |

### Policies

| Namespace | Policy | Grants |
| --- | --- | --- |
| root | `homelab-ansible` | Read `wyrwood/kv/data/homelab/*`; issue from `wyrwood/pki_services/issue/homelab-services` and `wyrwood/pki_services/issue/edge-workspace-client`. Given to the operator's OIDC identity, for workstation runs |
| root | `ssh-user` | Sign SSH user certificates. Given with the OIDC login |
| `wyrwood` | `homelab-runner` | The Actions runner's binding; includes issuing from `pki_services/issue/homelab-services` and `pki_services/issue/edge-workspace-client`, and reading `kv/data/homelab/clickhouse/conversations_writer` |
| `wyrwood` | `conversation-store-writer` | Read `kv/data/homelab/clickhouse/conversations_writer`; selected only for Kaizen in Menagerie |
| `wyrwood` | `xolotl-forward-proxy` | Update `pki_xolotl_proxy/sign/xolotl-forward-proxy`, with `allowed_parameters` limited to `csr` and `common_name`. Attached to AppRole `xolotl` beside its own policy `xolotl` (`xolotl-proxy-pki.fish`) |
| `wyrwood` | Wyrwood policy `homelab-agent` | Read `transit/keys/homelab-agent` and update `transit/sign/homelab-agent`; offers the `homelab-agent` SSH identity. Selected per workspace in Menagerie |

Policies in `wyrwood` that Wyrwood bindings use are edited in Wyrwood's interface, not with `bao policy write`.

### `kv` paths (namespace `wyrwood`)

| Path | Fields | Read by |
| --- | --- | --- |
| `homelab/accounts` | the people on each host | `accounts` |
| `homelab/arcane` | `encryption_key` | `arcane` |
| `homelab/b2/clickhouse` | `key_id`, `application_key` | `clickhouse` (archive and backups) |
| `homelab/b2/menagerie` | `key_id`, `application_key` | `menagerie` (pre-upgrade backups) |
| `homelab/b2/menagerie-controller` | `bucket`, `key_id`, `application_key`, `age_recipient` (public recipient) | [Menagerie controller daily backup](menagerie-controller.md#back-up-the-controller) |
| `homelab/deck/host` | `private_key`: Deck's SSH host key (`deck-bootstrap.fish`) | Deck, through Wyrwood |
| `homelab/clickhouse/<user>` | `password` | `clickhouse`, `otel_gateway` (`otel`), `grafana` (`reader`) |
| `homelab/clickhouse/conversations_writer` | `password` | `clickhouse` (provisions the writer), Kaizen workspace (writes the conversation store) |
| `homelab/clickhouse/ssh-host` | `private_key`: ClickHouse's OpenSSH Ed25519 host key (`clickhouse-ssh-host.fish`) | `clickhouse`, when a user has `ssh_public_key` |
| `homelab/edge` | `opnsense_api_key`, `opnsense_api_secret`, `pihole_password`, `cloudflared_<tunnel>_token` | `edge` |
| `homelab/edge-workspace-auth` | `client_id`, `client_secret`, `caddy_auth_jwt_key` | `edge` |
| `homelab/grafana` | `admin_password`, `secret_key`, `oidc_client_id`, `oidc_client_secret` | `grafana` |
| `homelab/hosts/<host>/arcane` | `agent_token` | `docker_agent` |
| `homelab/identity` | `encryption_key` | `identity` |
| `homelab/kiroshi/service` | `oidc_client_id`, `oidc_client_secret`, `owners` | Ansible reads `oidc_client_id` and `owners`; Kiroshi reads `oidc_client_secret` through Wyrwood |
| `kiroshi/connections/<connection>`, `kiroshi/github/<organization>` | `credential` or `token`, and `kiroshi-write` | Kiroshi writes and reads them through Wyrwood, when a service owner enters one on the Controller's page |
| `homelab/kynes/service` | `oidc_client_id`, `oidc_client_secret`, `cookie_key` | Ansible reads the client ID and Kynes reads the two secrets through Wyrwood |
| `homelab/kynes/operators/<handle>` | `private-key` | Kynes creates and reads the operator signing key through Wyrwood |
| `homelab/menagerie` | `oidc_client_id`, and `<app>_app_id` for each GitHub App in `menagerie_github_apps`, such as `wyrd_automation_app_id` | `menagerie` |
| `homelab/menagerie/controller` | `oidc_client_id` | [Standalone Menagerie controller](menagerie-controller.md) |
| `homelab/nats/nsc` | `tgz`: the nsc stores and keys (operator, accounts, users) | `nats-user.fish` |
| `homelab/nats/server` | `resolver`: operator and account JWTs | `nats` |
| `homelab/nats/<user>` | `creds` | `nats` (`admin`), `clickhouse` (`clickhouse`), Trowel (`trowel`), Deck (`deck`), Gelato (`gelato`), and Broam (`broam`), through Wyrwood |
| `homelab/ntfy` | `auth_users`, `auth_tokens` | ntfy's sidecar, through Wyrwood |
| `homelab/ntfy/<admin>` | `password` | the ntfy admin, for the ntfy apps |
| `homelab/ntfy/homelab` | `token` | publishers of topic `homelab` |
| `homelab/postgres/postgres` | `password` | `postgres` (only when it creates a data directory) |
| `homelab/seek` | Seven provider API keys, named for the variables Seek's earlier releases used, and `SEEK_SERVER_TOKEN` | Seek, through Wyrwood |
| `homelab/runner` | `app_id`, `app_login` | the runner's entrypoint |
| `homelab/trowel/github/<owner>` | `webhook_secret` | Trowel, through Wyrwood |
| `homelab/wyrd` | `wyrwood_role_id`, `wyrwood_client_id`, `xolotl_client_id` | `wyrd` |
| `deck/bots/<bot>` | `token`: the Discord bot's token, stored by hand (`WyrdBot` for `wyrdbot`, `mmenM` for `mmenm`, `LangleyBot` for `langleybot`, and `dev-notif`) | Deck, through Wyrwood |
| `xolotl/keys/budget/broam` | `api_key`: Broam's Xolotl client key, written by Xolotl when an administrator issues it | Broam, through Wyrwood |
| `xolotl/nats` | `creds` | Xolotl, which reads its own `xolotl/` prefix |
| `workspace/ntfy` | `topic`, `url`, `token` | the workspaces' Dagu |
| `workspace/seek` | `token`: the workspaces' Seek client token, also an entry in `homelab/seek` `SEEK_SERVER_TOKEN` | the workspaces, through Wyrwood (policy `workspace`) |

## Xolotl forward proxy

Xolotl signs a certificate for each capture host through the `pki_xolotl_proxy` intermediate. Without it, Xolotl
tunnels capture hosts instead of intercepting them, and logs a warning. Run `fish scripts/openbao/xolotl-proxy-pki.fish`
and enter the OpenBao root token at its prompt. It creates the mount, the intermediate (signed by root `pki` with
`permitted_dns_domains` for the capture hosts), the `xolotl-forward-proxy` role and policy, and attaches the policy to
AppRole `xolotl`. Run again, it keeps the intermediate and rewrites the rest. Then restart Xolotl with
`docker restart xolotl` on docker-infra: Apply recreates the container only when a file it writes changes.

The intermediate is signed for a year; the current one expires 2027-12-11. At least a day before then, run the script
with `--renew`, which signs a new intermediate and makes it the default, and restart Xolotl. In its last 24 hours
OpenBao refuses Xolotl's 24-hour certificates, which would outlive it, and Xolotl falls back to tunnelling. To add a capture host, add it to the
script's `hosts` and to `capture_hosts` in [`config.toml.j2`](../roles/wyrd/templates/config.toml.j2), run the script
with `--renew`, and Apply.

The HTTPS listener is available to containers on the `homelab` overlay at `https://xolotl-proxy.internal:8318`. Apply checks its `pki_services` listener certificate daily and renews it with ten days left.

## Xolotl client on workstations

Coding agents that run on a workstation itself, such as those T3 Code starts on `tinomen-dev`, use Xolotl through the container of role `xolotl_client`. Wyrwood serves only containers, and the forward proxy listens only on the `homelab` overlay. The container reads the workstation's Xolotl client key through Wyrwood each time it is needed, and keeps no copy.

| Client | Setting |
| --- | --- |
| Claude Code, Codex | Key helper `docker exec xolotl-client xolotl-api-key`, with base URL `https://xolotl.internal/claude` or `https://xolotl.internal/codex/v1` |
| Antigravity | `HTTPS_PROXY=http://127.0.0.1:18318` |

Any process on the workstation can use the bridge on port 18318 without a login, and any member of its `docker` group can read the key.

Apply cannot do these steps, because Xolotl and Wyrwood take them only from a signed-in operator:

1. In Xolotl, open **Client keys** and issue a key for policy `devcontainer`, client name `tinomen-dev`. The policy needs the `proxy` and `egress` scopes. Xolotl stores the key at `kv/xolotl/keys/devcontainer/tinomen-dev` (namespace `wyrwood`).
2. In Wyrwood, bind compose `xolotl-client/xolotl-client` (directory `xolotl-client`) on `tinomen-dev` with policy `xolotl-client-key`, value `xolotl_key_name: tinomen-dev` and access group 1000. Until the socket exists, role `xolotl_client` reports the missing binding and deploys nothing.
3. Run Apply from `main` with **Preview only** cleared.

To check it, run `docker exec xolotl-client xolotl-api-key --check` on the workstation. It prints nothing when the key can be read.

## Wyrwood

Controller `wyrwood.internal` (docker-infra); an agent on every Docker host. [Upgrade Wyrwood](wyrwood-upgrade.md) covers moving them to a new version. Bindings, as the agents report them:

| Host | Key | Policies | Access group |
| --- | --- | --- | --- |
| docker-infra | name `homelab-runner` | `homelab-runner` | 1502 `homelab-runner` |
| gtr6 | compose `menagerie/menagerie` | `menagerie` | 1000 `workspaces` |
| gtr6 | name `devcontainer-<slug>`, one per workspace | `workspace`, `xolotl-client-key` | 1000 `workspaces` |
| 1-rk1 | compose `menagerie/menagerie`, directory `menagerie` | `menagerie-rk1` | 981 `wyrwood` |
| 2-rk1 | compose `menagerie/menagerie`, directory `menagerie` | `menagerie-rk2` | 981 `wyrwood` |
| 3-rk1 | compose `menagerie/menagerie`, directory `menagerie` | `menagerie-rk3` | 981 `wyrwood` |
| 4-rk1 | compose `menagerie/menagerie`, directory `menagerie` | `menagerie-rk4` | 1000 `workspaces` |
| ser6-max | compose `hermes/hermes` | `hermes-agent` | |
| tinomen-dev | compose `xolotl-client/xolotl-client`, directory `xolotl-client` | `xolotl-client-key` with value `xolotl_key_name: tinomen-dev` | 1000 `tinomen` |
| wtr-pro | compose `ntfy/secrets`, directory `ntfy-secrets` | `ntfy`: read `kv/data/homelab/ntfy` | |
| wtr-pro | compose `trowel/trowel`, directory `trowel` | `trowel`: read `kv/data/homelab/nats/trowel` and `kv/data/homelab/trowel/github/*` | 1503 `trowel` |
| wtr-pro | compose `deck/deck`, directory `deck` | `deck`: read `kv/data/homelab/deck/host`, `kv/data/homelab/nats/deck` and `kv/data/deck/bots/*` | 1504 `deck` |
| wtr-pro | compose `seek/seek`, directory `seek` | `seek`: read `kv/data/homelab/seek` | 1505 `seek` |
| wtr-pro | compose `kynes/kynes`, directory `kynes` | `kynes`: read its service secret and create and read operator keys | 1506 `kynes` |
| wtr-pro | compose `kiroshi/kiroshi`, directory `kiroshi` | `kiroshi`: read its service secret; create, update, read and delete the credentials under `kiroshi/` | 1507 `kiroshi` |
| wtr-pro | compose `gelato/gelato`, directory `gelato` | `gelato`: read `kv/data/homelab/nats/gelato` | 1508 `gelato` |
| wtr-pro | compose `broam/broam`, directory `broam` | `broam`: read `kv/data/xolotl/keys/budget/broam` and `kv/data/homelab/nats/broam` | 1509 `broam` |

Access groups 1502 through 1509 are created by role `wyrwood_agent` (`wyrwood_access_groups`); on gtr6 the agent was
added to `workspaces` by hand.

Menagerie manages the GTR6 workspace policies through its **Policies** screen. The next workspace apply, start, or rebuild replaces edits made directly in Wyrwood. The operator key is `menagerie-gtr6-3`, offered as `menagerie-operator-3`. Use the live Wyrwood grant to verify which policies it can list and bind and which bindings it can see.

Each RK1 uses its own Wyrwood service policy and same-named Ed25519 Transit signer from the table. The service policy provides `wyrd-automation` signing and read access to `kv/data/xolotl/keys/devcontainer-provisioner/menagerie`. Approve each signer for Read and Bind on its own RK1 and the workspace policies it applies. A fresh board's service binding can use the Wyrwood agent's existing primary group. Menagerie adds the binding's group when starting its services as the workspace root's owner. Ansible adds the `workspaces` group (GID 1000) to the Wyrwood agent for workspace containers, initializes an empty host-local vault at `/workspaces/.shared/mnemonic-vaults/wyrd-company`, creates the shared caches, and generates the Workspace browser seccomp profile for the installed Docker Engine version.

See the [Menagerie enrollment plan](menagerie-controller.md#stage-the-joins) for the GTR6 policy baseline and the differences on tinomen-dev. Check live grants and selections before each join.

In Menagerie, add `conversation-store-writer` as an optional policy and select it only for the Kaizen workspace.

When these settings change: saving a newly required policy adds it to each stored selection, and queues an apply job
for each changed workspace whose folder exists. The save alone does not show that Wyrwood changed, so check each row
for a pending or failed apply. A group is enforced when a workspace is created, and an edit cannot leave a complete
group empty; an existing selection that already lacks a policy from a new group may stay without one through an edit.

Binding values (`xolotl_key_name`, `deck_key`): Menagerie keeps each value its 0.5.0 import took, from the workspace's
Wyrwood binding or, when it found none, from the workspace's legacy declaration. A value name a workspace does not
have yet takes the workspace's name when it is first needed. On 2026-11-20 every value was the workspace's name.

Templates are registered in Menagerie's interface and kept in its data volume, not in this repo. On a fresh volume,
register **Workspace**, id `workspace`, address `gh:wyrd-company/workspace-template@0.6.0`, and check that Validate
shows version `0.6.0`: without the tag Menagerie takes the newest version. 0.6.0 requires Menagerie 0.5.0 or later:
it asks for no Xolotl key policy and declares no policies, and takes its key's address from
`MENAGERIE_XOLOTL_KEY`, which Menagerie sets from `provisioning.xolotl.key-policy`. Earlier versions ask for the key
policy (answer `devcontainer`).

When the Menagerie image changes, Apply first backs up the existing `/opt/docker/menagerie/compose.yml` and `/opt/docker/menagerie/config/config.yml`. Apply then stops the running Menagerie container, creates a cold archive of its data volume, and starts the old container again. Apply uploads each archive to Backblaze B2 and compares a downloaded copy before replacing the configuration or container. If a backup or verification fails, Apply aborts the upgrade on that host. Apply logs each verified B2 object and version, removes the verified local archive under `/var/backups/menagerie`, and retains a staged archive if its upload or verification fails. An unchanged image and a new installation without a data volume skip the backup.

If Apply writes the new configuration but fails to replace the container, save the original configuration archive named in the Apply log before retrying. A retry can replace the B2 archive with a copy of the files that Apply already wrote.

Before merging the Menagerie 0.6.3 upgrade, confirm that the expected workspaces are visible at `/workspaces` and let running jobs finish on both hosts. Start new jobs after Apply finishes and the workspace roots are recognized.

On first start, 0.6.3 splits `state/menagerie.db` into controller and agent databases and saves the original as `state/menagerie.db.before-split`. Run `sudo docker logs menagerie` on each host and check the new container's startup for workspace root warnings. If the root is unrecognized, follow [Menagerie's workspace root checks](https://github.com/wyrd-company/menagerie/blob/0.6.3/docs/user/troubleshooting.md#the-workspace-root-is-not-the-one-it-was).

### Return Menagerie to 0.6.2

To return to 0.6.2, prepare a pull request that sets `menagerie_version: 0.6.2` in the role defaults. This also keeps `tinomen-dev.internal` on 0.6.2 if the upgrade failed on `gtr6.internal` before reaching it. If a host is already healthy on 0.6.3 and should stay there, pin `menagerie_version: 0.6.3` in that host's `host_vars`. Remove the override in the pull request that next raises the role default to 0.6.3 or later. The image tag comes from Ansible's `menagerie_version` pin, so the upstream `MENAGERIE_IMAGE` step has no effect here.

Wait for any full Apply to finish and defer further full Apply runs and merges that would trigger them until the rollback pull request merges. Save copies of each rollback host's pre-upgrade B2 archives, using the objects and versions logged by the upgrade's Apply. When rollback Apply changes the image, it replaces that host's configuration and data archives in B2.

Before merging the rollback, stop Menagerie on each target host that has started 0.6.3 and back up its current state. If 0.6.3 exited before starting the database migration, leave `menagerie.db` and its companion files in place. If the attempt started the migration, restore the file named in its startup log after `the database of the earlier release is kept as`. A repeated upgrade can write a numbered copy such as `menagerie.db.before-split-2`. If the original container's log is unavailable, identify the newest pre-split copy created during that Apply run before restoring it.

To restore a pre-split copy, move the existing `menagerie.db` and any `menagerie.db-wal` and `menagerie.db-shm` files out of the volume's `state` directory, then copy the selected file to `menagerie.db` with ownership and mode preserved. Merge the rollback after any required restores are complete. Apply writes the configuration and starts 0.6.2 from the rollback pin. Changes to Menagerie metadata since the restored backup are lost. [Upstream database restore steps](https://github.com/wyrd-company/menagerie/blob/0.6.3/docs/user/install.md#return-to-062)

### Menagerie templates and workspace backups

Menagerie 0.6.0 refuses the legacy `templates:` key. Ansible writes a configuration without it, and 0.5.4 already imported the registrations into the database. Once Toha 0.6.0 writes line 2 of a workspace's `.toha.json`, Menagerie 0.5.x can no longer read that workspace's applied template record. Workspace files live outside the Docker volume, so a rollback also needs a compatible copy of any affected record.

Backup repositories are also registered in Menagerie's interface (**Backups**) and kept in its data volume, from 0.5.1.
The first start of 0.5.1 registered the config's `workspace-repository`, `https://github.com/wyrd-company/workspaces.git`,
once and kept every existing workspace backing up to it; the key is gone from `config.yml.j2`. On a fresh volume,
register that repository on **Backups** before creating the first workspace. A workspace's backups move to another registered repository with **Move backups** on
its row.

From 0.5.2 each backup repository and each template names its own credential, a GitHub App or an SSH key that
Wyrwood's agent offers. This host needs no config change: `github-app` stays one App named `github-app`, and
repositories and templates registered earlier keep the credential their URL chooses until **Change credential** on
their row. `github-apps` is needed only for more than one App. Anything that calls `POST /api/backup-repositories` or
`POST /api/templates` must send a `credential` for an SSH address or for an `https` address on a GitHub App's server.
Each host names the Apps it signs in as in `menagerie_github_apps` in its `host_vars`, one entry each with its `name`
(the App's login without `[bot]`), the OpenBao key holding its id (`id_key`, `<app>_app_id` with underscores) and its
Transit key (`gh-app-<name>`). gtr6 has `wyrd-automation` first and `iradesa-automation`. tinomen-dev has
`wyrd-automation` first, followed by `mmenm-automation` and `thelangleys-automation`. The `4-rk1` pilot configures `wyrd-automation`. To add an App to a host:
import its private key into Transit, add its id to the
`homelab/menagerie` secret, grant `update` on `transit/sign/<transit key>/sha2-256` in the Wyrwood policy of the
host's Menagerie, add the entry, and name it as the credential of the backup repository or template on **Change
credential**. A backup repository or template that names no App uses the first App in the list whose server holds
its URL. Renaming an App fails whatever names it until its credential is changed.
0.5.2 moves the data volume from schema 6 to 8 and 0.5.1 refuses it, so back up `/var/lib/menagerie` before an
upgrade from 0.5.1.

Policy `deck-client` signs as the workspace's Deck key, value `deck_key`. Its HCL:

```hcl
path "transit/keys/deck-{{binding.deck_key}}" { capabilities = ["read"] }
path "transit/sign/deck-{{binding.deck_key}}" { capabilities = ["update"] }
```

## ClickHouse SSH queries

Run `fish scripts/openbao/clickhouse-ssh-host.fish` and enter the OpenBao root token at its prompt. The script
connects to `https://openbao.internal:8200`, stores the server's private host key, and prints the public
`known_hosts` entry.

Keep the client key `clickhouse-read` in OpenBao Transit. Give its Wyrwood policy these permissions in the
`wyrwood` namespace.

```hcl
path "transit/keys/clickhouse-read" { capabilities = ["read"] }
path "transit/sign/clickhouse-read" { capabilities = ["update"] }
```

Configure the policy to offer `clickhouse-read` as an SSH agent identity. Allow Menagerie's operator key to
bind the policy and select it on the workspace that will run queries. After Menagerie applies the workspace
binding, check that `ssh-add -l` lists `clickhouse-read`.

Add a user to `clickhouse_users` in `host_vars/wtr-pro.internal.yml`. Replace `<OpenSSH public key>` with the
client key's public line, including its key type. This account reads the two databases the homelab writes to.

```yaml
- name: ssh_reader
  ssh_public_key: <OpenSSH public key>
  profile: readonly
  grants:
    - GRANT SELECT ON otel.*
    - GRANT SELECT ON xolotl.*
```

Apply. The SSH listener runs on port 9022 inside the homelab overlay. ClickHouse also accepts its existing
password accounts on this port, subject to the same database grants and network restrictions.

In the authorized workspace, add the printed host key entry to `~/.ssh/known_hosts`. Save the public line
ending in `clickhouse-read` from `ssh-add -L` to `~/.ssh/clickhouse-read.pub`. Select that identity explicitly
when you connect so that the SSH agent signs with the intended key.

```sh
ssh -p 9022 -o BatchMode=yes -o StrictHostKeyChecking=yes \
  -o IdentitiesOnly=yes -i ~/.ssh/clickhouse-read.pub \
  ssh_reader@clickhouse.internal 'SELECT currentUser()'
```

Expect `ssh_reader`.

## NATS

Operator `homelab`; accounts `SYS` and `APP` (JetStream, unlimited). Users in `APP`, each with its permissions in its
user JWT:

| User | Publishes | Subscribes |
| --- | --- | --- |
| `admin` | anything | anything |
| `workspace` | anything | anything |
| `xolotl` | `xolotl.exchanges.>`, `$JS.API.STREAM.INFO.XOLOTL` | `_INBOX.>` |
| `clickhouse` | the `XOLOTL` consumer `clickhouse`'s API and acks | `_INBOX.>` |
| `trowel` | `github.>` | `_INBOX.>` |
| `deck` | `deck.>`, `$KV.deck-threads.>`, `$JS.FC.>`, `$JS.API.INFO`, and the JetStream API of stream `DECK` and bucket `deck-threads` only (`deck-bootstrap.fish` lists them) | `_INBOX.>`, `$KV.deck-threads.>` |
| `gelato` | `gelato.events.>`, `_INBOX.>` | `gelato.admin.repo.*` |
| `broam` | `broam.>`, `$JS.API.INFO`, `$JS.API.STREAM.INFO.BROAM` | `_INBOX.>` |

To widen a user, `nats-user.fish <user> --update --pub ... --sub ...` adds subjects to its allow lists and issues a
new JWT for the same key, written to `homelab/nats/<user>`. The service then needs it: Deck and Trowel read it at
start (restart them); Broam reads it on each NATS connection; Gelato reads it on each NATS connection and Git hook push (reconnect or restart it); ClickHouse gets a copy at Apply (Apply). Xolotl doesn't read `homelab/nats/xolotl` but its own
`xolotl/nats`, so copy the new creds there and restart it. It only adds, and it refuses a direction with no allow
list (`admin` and `workspace`), where adding would restrict the user. Removing a subject means revoking the old JWT
(`nsc revocations`).

The `nats` role manages the streams, consumers, and KV buckets declared in `host_vars`. The `repo-registry` bucket is file-backed, keeps 10 revisions per key, and has no TTL. The existing `workspace` credentials in `kv/homelab/nats/workspace` already allow reads and writes to it. Deck creates and manages its own stream `DECK` and bucket `deck-threads` at startup.

## Deck

Role `deck` runs the service on wtr-pro as `deck.internal:2222` (SSH, on the overlay). Each bot is a Discord
application with the Message Content intent, installed in each granted server with the `bot` scope. In each granted
channel it needs View Channel, Send Messages, Send Messages in Threads, Create Public Threads, Create Polls, Embed
Links, Attach Files and Read Message History: permissions integer `563259191184384` in the install link
`https://discord.com/oauth2/authorize?client_id=<application id>&scope=bot&permissions=563259191184384`. A key's
missing grant and a bot missing from the server look different:

- `deck channels` leaves out channels the key has no grant for; a post, reply or read in one is refused with
  `PermissionDenied`.
- A bot missing from a granted server makes `deck channels` itself fail with `PermissionDenied`: Deck asks Discord
  for that server's channels, and reports Discord's refusal the same way.

Setting it up, once:

1. `fish scripts/openbao/deck-bootstrap.fish`: stores the host key and issues NATS user `deck`. Keep the public line
   it prints: clients pin it as `service.host_key`.
2. In Wyrwood, create policy `deck` (the reads above) and bind compose `deck/deck` on wtr-pro, directory `deck`,
   access group 1504. Create policy `deck-client` (above).
3. Apply.

When this repo widens user `deck` later (as it did with `$JS.API.INFO`), don't re-run `deck-bootstrap.fish`, which
refuses once the host key exists; add the subjects with `nats-user.fish deck --update --pub ...` and restart Deck.

Onboarding a workspace:

1. `fish scripts/openbao/deck-client.fish <workspace>`: creates Transit key `deck-<workspace>` and prints its
   `deck_keys` entry.
2. Add the entry to `deck_keys` in `host_vars/wtr-pro.internal.yml` with its grants (bot, server ID, and the IDs of
   the channels it may post in, not of threads; or `["*"]` for the whole server), and Apply; Deck restarts.
3. A Menagerie workspace on gtr6 already has policy `deck-client`, as it is required, with value `deck_key` set to
   its name: check that its row in Menagerie shows the policy applied. Any other binding gets policy `deck-client`
   with value `deck_key: <workspace>` in Wyrwood. Its `deck` CLI then works with the client config from the
   workspace dotfiles: `deck channels` lists what it was granted.

## Kynes

Kynes runs on `wtr-pro.internal` at `https://kynes.internal`. Role `kynes` manages its Compose project under `/opt/docker/kynes` and mounts `/srv/kynes` as `/data` for SQLite, owned by UID and GID 65532. Keep that data and the operator keys in OpenBao when replacing the container.

1. Create a confidential Pocket ID client named Kynes with callback `https://kynes.internal/auth/callback`. Enable PKCE and grant the intended groups access. Each user needs a personal `operator` claim with their handle. [Pocket ID setup guide](https://github.com/wyrd-company/kynes/blob/0.1.1/docs/user/sign-in-with-pocket-id.md)
2. In OpenBao namespace `wyrwood`, store the client ID as `oidc_client_id` and the client secret as `oidc_client_secret` at `kv/homelab/kynes/service`. Set `cookie_key` there to random text of at least 32 bytes. Keep it across deployments to preserve sessions.
3. Create the `kynes` Wyrwood policy with the HCL below. Wyrwood adds the `auth/token/lookup-self` grant that Kynes checks on startup.
4. Merge the Ansible change and let the Apply workflow create the `kynes` access group (1506) on `wtr-pro`. If the Wyrwood socket is missing, the Kynes role reports the missing binding and skips startup.
5. Bind compose `kynes/kynes` (directory `kynes`) on `wtr-pro` with policy `kynes` and access group 1506. Once the binding and service secret are in place, run Apply from `main` with **Preview only** cleared.

```hcl
path "kv/data/homelab/kynes/service" {
  capabilities = ["read"]
}

path "kv/data/homelab/kynes/operators/*" {
  capabilities = ["create", "read"]
}
```

### Let workspaces submit requests

Agent requests (`kynes request`, `kynes collect`, and team templates) are signed with an SSH identity that an operator trusts; `kynes verify` and `kynes attenuate` need none. Each workspace signs with a one-hour certificate from OpenBao, which its Wyrwood SSH agent offers with the comment `kynes-client` and renews. The certificate's one principal is the workspace's name, which Kynes shows as the client. Apply cannot do these steps: its OpenBao policy cannot write signing roles, and Wyrwood, Menagerie and Kynes take them only from a signed-in operator.

1. Run `fish scripts/openbao/kynes-ssh-ca.fish` from a workstation and enter the OpenBao root token at its prompt. It creates the certificate authority (issuer `kynes-clients`) and its signing role `ssh/roles/kynes-client`, and prints the authority's fingerprint. Do this first, because Wyrwood refuses a policy whose SSH role does not exist.
2. In Wyrwood, create policy `kynes-client` with SSH role (`ssh.ca-roles`) `kynes-client` and the HCL below. The second rule grants nothing: Wyrwood gives a binding the value `kynes_client`, which the signing role reads, only when a policy names it in a path. Keep `allowed_parameters`: without it a request can add critical options, and Kynes refuses such a certificate.
3. Allow each Menagerie operator key to bind `kynes-client`, then mark it required on Menagerie's **Policies** screen. Menagerie sets `kynes_client` to the workspace's name. Check that each workspace's apply succeeded and that `ssh-add -L | grep kynes-client | ssh-keygen -L -f -` in the workspace shows the workspace's name as the only principal.
4. In Kynes, open **Clients** and add the certificate authority by URL, `https://openbao.internal:8200/v1/wyrwood/ssh/issuer/kynes-clients/public_key`. Compare its fingerprint with the one the script printed.
5. In the workspace, upgrade the `kynes` CLI to 0.3.0 and export its skill again (`kynes skill`) where a copy is installed, before adding `ssh-identity: cert:comment:kynes-client` to `~/.config/kynes/client.yml` ([Kynes workspace setup](https://github.com/wyrd-company/kynes/blob/0.3.0/docs/user/install.md#let-its-agents-submit-requests)). Submit a test request and confirm that it shows the workspace's name.

```hcl
path "ssh/sign/kynes-client" {
  capabilities = ["update"]
  allowed_parameters = {
    "public_key" = []
    "cert_type"  = ["user"]
  }
}

path "kv/data/homelab/kynes/clients/{{binding.kynes_client}}" {
  capabilities = ["deny"]
}
```

Kynes trusts every certificate that its authority signs, so sign with issuer `kynes-clients` only from `ssh/roles/kynes-client`. Gelato trusts the mount's default issuer: keep it the default, and Gelato and Kynes refuse each other's certificates.

### Upgrade and roll back

From 0.1.4, first decide the requests that are pending. Kynes keeps them through the upgrade, but `kynes collect` cannot fetch one submitted to 0.1.4, so an operator who approves it later has to copy the token to the agent by hand. Until the steps above are done, agents cannot submit requests to 0.3.0, and the 0.1.4 `kynes request` no longer works.

Before merging a Kynes upgrade that triggers Apply, pause token signing, voucher issuance, and revocations across all operators through the backup and trial, because the backup script restarts the previous container before Compose replaces it ([Kynes rollback guide](https://github.com/wyrd-company/kynes/blob/0.3.0/docs/user/run-the-service.md#decide-when-to-roll-back)). Before Apply changes the image, it stops the container, archives `/srv/kynes` into `/srv/kynes-backups` (root only, the three newest kept), and starts the old container again. To roll back, first have every operator cancel live vouchers and record their decisions and revocations since the backup (tokens signed after the backup remain valid until expiry and cannot be revoked on the restored service, and tokens revoked since the backup become valid again until re-revoked). Next, pause and drain Apply as in [Upgrade Wyrwood](wyrwood-upgrade.md#go-back-to-the-earlier-version) (`gh workflow disable apply.yml -R TheLangleys/homelab`, cancel any queued runs, and wait for any in-flight run to complete) so a queued run cannot redeploy the newer image and re-migrate the restored database. Merge a revert of the upgrade to `main`, stop `kynes` on `wtr-pro`, move `/srv/kynes` aside and extract the archive named by Apply (`Kynes state backed up to ...`) into a fresh `/srv/kynes`, then re-enable `apply.yml` and run Apply from reverted `main` with **Preview only** cleared. Before returning the restored service to use, have every operator sign in and reapply their recorded revocations. On any workspace already upgraded, remove `ssh-identity` from `~/.config/kynes/client.yml` before restoring the earlier CLI and bundled skill, because an earlier CLI refuses a file that has it. The certificate authorities and keys trusted in **Clients** go with the restored database, so add them again after the next upgrade. The 0.3.0 upgrade ran from 0.1.4, so going back returns to 0.1.4 ([Restore the 0.1.4 CLI and skill](https://github.com/wyrd-company/kynes/blob/0.2.0/docs/user/install.md#restore-the-014-cli-and-skill)).

### Check the service

The `/healthz` endpoint checks SQLite and OpenBao. Docker probes it inside the container, and Ansible checks it through Caddy after starting Compose. Caddy continues to route public token verification requests if the OpenBao check fails. From a workspace, check `curl -fsS https://kynes.internal/healthz` for `{"status":"ok"}`. Sign in and confirm the operator handle. Set `KYNES_SERVICE_URL=https://kynes.internal` for the workspace CLI and verify a token signed before the upgrade. Once you have decided to keep the upgrade, issue a token and verify it: after a rollback it would stay valid with no way to revoke it. After restarting the container, confirm that the token remains in the live list and that Kynes can still sign as the same operator.

## Kiroshi

Kiroshi runs on `wtr-pro.internal` behind Caddy at `https://kiroshi.lan`. Kiroshi and unmodified T3 Code Desktop reject `.internal` origins, while `openbao_tls` and OPNsense Unbound already cover `.lan` sites. Role `kiroshi` manages its Compose project under `/opt/docker/kiroshi` and mounts `/srv/kiroshi` as `/var/lib/kiroshi` (owned `10001:10001`, mode `0700`) for signing keys, retained frontend builds, and Controller state. Keep `/srv/kiroshi` across container replacements so the Controller keeps its signing fingerprint and enrolled Agents.

1. Create a confidential Pocket ID client named Kiroshi with callback `https://kiroshi.lan/oauth/callback`. Enable PKCE and grant the intended groups access. Note the Pocket ID `sub` UUID for each Kiroshi service owner.
2. In OpenBao namespace `wyrwood`, store `oidc_client_id`, `oidc_client_secret`, and `owners` (a JSON list of Pocket ID `sub` UUIDs, or a comma-separated string) at `kv/homelab/kiroshi/service`. Ansible reads `oidc_client_id` and `owners` when rendering `/opt/docker/kiroshi/config/config.yml`; Kiroshi reads `oidc_client_secret` natively through its Wyrwood `vault.sock`.
3. Create the `kiroshi` Wyrwood policy with the HCL below.
4. Merge the Ansible change and let the Apply workflow create the `kiroshi` access group (1507) on `wtr-pro`. If the Wyrwood socket is missing, role `kiroshi` reports the missing binding and skips startup.
5. Bind compose `kiroshi/kiroshi` (directory `kiroshi`) on `wtr-pro` with policy `kiroshi` and access group 1507. Once the binding and service secret are in place, run Apply from `main` with **Preview only** cleared.

```hcl
path "kv/data/homelab/kiroshi/service" {
  capabilities = ["read"]
}
path "kv/data/kiroshi/*" {
  capabilities = ["create", "update", "read"]
}
path "kv/delete/kiroshi/*" {
  capabilities = ["update"]
}
```

Caddy probes `/healthz` on the upstream, and Ansible checks `https://kiroshi.lan/healthz` after starting Compose. From a client that trusts the homelab CA, check `curl -fsS https://kiroshi.lan/healthz` for `{"status":"ok",...}` and inspect the Controller signing fingerprint on `wtr-pro` with `docker exec kiroshi kiroshi fingerprint --state /var/lib/kiroshi` before approving it in T3 Code Desktop. Because Kiroshi discovers Pocket ID on the first sign-in, `/healthz` alone does not verify CA trust for `https://pocketid.internal`, the OpenBao client secret, or owner access: connect T3 Code Desktop to `https://kiroshi.lan`, complete a Pocket ID sign-in, and confirm that a configured owner can open `/controller` (the Controller management page). Direct server pairing is disabled by default (`pairing-origins: []`); enroll remote T3 Code servers through Kiroshi Agents ([Enroll and manage Kiroshi Agents](https://github.com/wyrd-company/kiroshi/blob/0.6.0/docs/user/manage-agents.md)).

Starting with Controller 0.3.0, new Agents request enrollment and an owner approves them after comparing fingerprints in **Agents & Tags**. Agents already enrolled keep their approval. Before enrolling an Agent older than 0.2.1, upgrade it. Before upgrading a separately managed Kiroshi installation to 0.3.0, remove any `agent.enroll-code` YAML settings, `--agent-enroll-code-*` CLI flags, `KIROSHI_AGENT_ENROLL_CODE_*` environment variables, or `enrollCodeFile` Dev Container Feature option.

A credential or GitHub organization token that a service owner enters on the Controller's page goes to OpenBao, under Kiroshi's default write path `kiroshi/` in mount `kv` ([Keep credentials in OpenBao](https://github.com/wyrd-company/kiroshi/blob/0.6.0/docs/user/keep-secrets-in-openbao.md)). Everything else stays in `/srv/kiroshi`. Without the two `kiroshi/*` rules above, saving a new one is refused.

Before Apply changes the image, it stops the container, archives `/srv/kiroshi` into `/srv/kiroshi-backups` (root only, the three newest kept) and starts the old container again. Apply compares the archive with the stopped Controller’s state and requires a nonempty signing key in the archive before changing the image. [Kiroshi 0.7.0 rewrites the state](https://github.com/wyrd-company/kiroshi/blob/0.7.0/docs/user/update-shared-container.md), so 0.6.1 must use the restored backup. They are on the same disk as the state, so they cover a bad upgrade and not a lost disk. To go back to the earlier version, on `wtr-pro` stop the container and restore the archive the Apply log names (`Controller state backed up to ...`), then merge a revert of the upgrade, with nothing merged in between: any Apply before the revert starts the newer version again. Whatever was saved in Kiroshi since the upgrade is lost, except that a credential entered since then stays in OpenBao under `kiroshi/`.

```sh
sudo docker stop kiroshi
sudo mv /srv/kiroshi /srv/kiroshi.failed
sudo mkdir /srv/kiroshi
sudo tar --extract --gzip --acls --xattrs --numeric-owner --file /srv/kiroshi-backups/<archive> --directory /srv/kiroshi
```

## Gelato

Gelato runs on `wtr-pro.internal` as an SSH-only Git server on the `homelab` overlay at `ssh://gelato.internal:23231` (HTTP and the Git daemon are disabled; Prometheus metrics stay loopback-only at `127.0.0.1:23233/metrics` for the container health check). Role `gelato` manages its Compose project under `/opt/docker/gelato` and mounts `/srv/gelato` as `/gelato` (owned `65534:65534`, mode `0700`) for SQLite, repositories, and Gelato's SSH host and client keys. Gelato verifies user SSH certificates against the `wyrwood` namespace SSH CA at `https://openbao.internal:8200/v1/wyrwood/ssh/public_key` (pinned to `/usr/local/share/ca-certificates/homelab-root.crt`) and reads its NATS `.creds` from OpenBao KV v2 at `homelab/nats/gelato` (field `creds`) through its Wyrwood `vault.sock`.

1. Confirm the `ssh` secrets engine in OpenBao namespace `wyrwood` has a signing role for Gelato certificates (such as `ssh/roles/gelato` with `allow_user_certificates=true`, `allowed_extensions=permit-pty`, and a bounded `ttl`/`max_ttl`) and verify `curl -fsS https://openbao.internal:8200/v1/wyrwood/ssh/public_key` returns the CA public key ([Run Gelato with OpenBao certificates](https://github.com/wyrd-company/gelato/blob/gelato@0.3.1/docs/user/run-gelato-with-openbao.md)).
2. Issue NATS user `gelato` and store its `.creds` at `kv/homelab/nats/gelato` (namespace `wyrwood`): `fish scripts/openbao/nats-user.fish gelato --pub 'gelato.events.>,_INBOX.>' --sub 'gelato.admin.repo.*'`.
3. Create the `gelato` Wyrwood policy with the HCL below.
4. Merge the Ansible change and let the Apply workflow create the `gelato` access group (1508) on `wtr-pro`, validate and write `/opt/docker/gelato/config/config.yml`, and write `/opt/docker/gelato/compose.yml`. Until the Wyrwood socket exists, role `gelato` reports the missing binding and skips starting Compose.
5. Bind compose `gelato/gelato` (directory `gelato`) on `wtr-pro` with policy `gelato` and access group 1508. Once the binding and `homelab/nats/gelato` secret are in place, run Apply from `main` with **Preview only** cleared.

```hcl
path "kv/data/homelab/nats/gelato" {
  capabilities = ["read"]
}
```

Docker probes `http://127.0.0.1:23233/metrics` inside the container, and Compose waits for the container to become healthy after starting (Gelato opens its stats listener only after loading OpenBao's SSH CA public key and connecting to `tls://nats.internal:4222` with the `.creds` read through Wyrwood). After deployment, check `docker logs gelato` on `wtr-pro` for `trusted SSH CA public keys changed` and `Starting NATS admin server`, sign a test admin certificate from `wyrwood/ssh`, and verify SSH sign-in (`ssh -p 23231 gelato.internal info`) and a repository push so the Git hook's Wyrwood/NATS TLS path is exercised end to end.

## Broam

[Broam](https://wyrd.foo/docs/broam/) divides the weekly limits of the AI subscriptions into budgets and holds work whose budget is used up. It runs on `wtr-pro.internal` behind Caddy at `https://broam.internal`. Role `broam` manages its Compose project under `/opt/docker/broam` and mounts `/srv/broam-0.2` as `/data` (owned `10001:10001`, mode `0700`) for its SQLite databases. Budgets, workspaces and people are data there, set on Broam's pages in T3 Code Desktop and not in this repository.

Broam has no sign-in: it takes changes only from calls that Kiroshi signs, and questions only with a workspace's token. A new workspace joins with the hash of its Xolotl client key and a T3 Code pairing code. So Caddy answers only the addresses in `broam_clients`: the workspace hosts and `wtr-pro`, where Kiroshi's Controller runs. It gives 403 to every other address. Containers on the `homelab` overlay can also reach Broam directly, over HTTP on port 8420, as they can every service there. Give a new workspace host its address in `menagerie_controller_agent_hosts`, which `broam_clients` follows.

1. In Xolotl, as an administrator, open **Policies**, **New policy**: name `budget`, clear `proxy`, select `budget`. Then open **Client keys** and issue a key for policy `budget`, client name `broam`. Xolotl stores it at `kv/xolotl/keys/budget/broam` (namespace `wyrwood`) and does not show it.
2. Issue NATS user `broam`, which the script stores at `kv/homelab/nats/broam`: `fish scripts/openbao/nats-user.fish broam --pub 'broam.>,$JS.API.INFO,$JS.API.STREAM.INFO.BROAM' --sub '_INBOX.>'`. Role `nats` creates stream `BROAM` with its limits, so Broam needs no right to create it.
3. Create the `broam` Wyrwood policy with the HCL below.
4. Merge the Ansible change and let the Apply workflow create stream `BROAM` and the `broam` access group (1509) on `wtr-pro`. Until the Wyrwood socket exists, role `broam` reports the missing binding and deploys nothing.
5. Bind compose `broam/broam` (directory `broam`) on `wtr-pro` with policy `broam` and access group 1509. Once the binding and both secrets are in place, run Apply from `main` with **Preview only** cleared.

```hcl
path "kv/data/xolotl/keys/budget/broam" {
  capabilities = ["read"]
}
path "kv/data/homelab/nats/broam" {
  capabilities = ["read"]
}
```

`/healthz` says only that Broam's HTTP server runs. After it starts the container, Apply also waits until Broam's log confirms Kiroshi and Xolotl. For the rest, read the log on `wtr-pro` with `sudo docker logs broam`: `✓ Limits` shows that it reads the use of each provider, once Xolotl has a reading for it, and `✓ Events` that it can publish to NATS. Lines with `✗` say what is wrong. The log shows how much of each account is used, so do not copy it into a public place.

After Apply upgrades Broam, bring the workspace hooks and the Kiroshi plugin to the same version as the image. For managed workspaces, update `broam_hook_version` in [workspace-ansible](https://github.com/TheLangleys/workspace-ansible/blob/main/docs/broam.md#upgrading-the-hook) and roll it out with a rebuild or `ansible-sync`. For standalone workspaces, follow the [Broam update guide](https://wyrd.foo/docs/broam/setup#updating-broam).

Before updating the plugin from the Controller's **Plugins** page, confirm that Kiroshi runs 0.7.0 or later. Update the plugin to 0.2 right after Apply: until both are updated, Broam's pages say which of the two is left.

To turn Broam off, run `sudo docker stop broam` on `wtr-pro`. Within 15 seconds Xolotl lets go of every conversation that was on hold, and nothing new is held. The next Apply starts it again. To keep it off, take `wtr-pro.internal` out of the `broam` group in [`inventory/hosts.yml`](../inventory/hosts.yml), then run `sudo docker compose --project-directory /opt/docker/broam down`. `/srv/broam-0.2` stays. To remove Broam for good, also revoke the key `budget/broam` in Xolotl and remove the Wyrwood binding.

Before Apply changes the image, it stops the container, archives `/srv/broam-0.2` into `/srv/broam-backups` (root only, the three newest kept) and starts the old container again. The archives are on the same disk as the state, so they cover a bad upgrade and not a lost disk. An earlier Broam refuses a database that a later one changed. To go back, on `wtr-pro` stop the container and restore the archive the Apply log names (`Broam state backed up to ...`), then merge a revert of the upgrade, with nothing merged in between: any Apply before the revert starts the newer version again. What people set since the upgrade is lost, and Broam measures the current week again from Xolotl.

```sh
sudo docker stop broam
sudo mv /srv/broam-0.2 /srv/broam-0.2.failed
sudo mkdir /srv/broam-0.2
sudo tar --extract --gzip --acls --xattrs --numeric-owner --file /srv/broam-backups/<archive> --directory /srv/broam-0.2
```

**From 0.1 to 0.2.** Broam 0.2 converts its databases at its first start, and 0.1 refuses them from then on. So Apply gives it a copy: it stops Broam 0.1, copies `/srv/broam` to `/srv/broam-0.2`, [checks the copy](https://wyrd.foo/docs/broam/update-from-0-1) and starts 0.2 on it. When the copy or its check fails, Apply starts 0.1 again on its own state and stops there. `/srv/broam` stays as 0.1 left it, with the log of its container beside it in `/srv/broam-<time>.log`. To go back, merge a revert of the change that brought 0.2: nothing has to be restored, and what people set since then stays in `/srv/broam-0.2`. Before you go to 0.2 again, move `/srv/broam-0.2` away: Apply does not use a copy when `/srv/broam` changed after it was made, which it knows from `/srv/broam-0.2.copied-from`. Archives named `before-0.1.x` hold the state of 0.1 and belong in `/srv/broam`. Once nobody wants to go back, delete `/srv/broam` and take `tasks/copy.yml` out of the role.

## Seek

Seek runs on wtr-pro behind Caddy at `https://seek.internal`. The container reads its own settings from
`/etc/seek/server.yml`, which role `seek` renders, and each secret from one field of the KV secret `homelab/seek`
through its Wyrwood binding's `vault.sock`: `vault.auth.mode: none` and no namespace, because the socket supplies
the login and the namespace `wyrwood`. Fields keep the names Seek's earlier releases used (`PARALLEL_API_KEY`, `EXA_API_KEY`,
`BRAVE_SEARCH_API_KEY`, `BRAVE_ANSWERS_API_KEY`, `PERPLEXITY_API_KEY`, `GEMINI_API_KEY`, `FIRECRAWL_API_KEY`,
`SEEK_SERVER_TOKEN`); the role maps each to its setting (`providers.<id>.api-key`, with `GEMINI_API_KEY` for `google`,
and `server.tokens`). Seek reads these names as they are, with no renaming.

1. From a workstation with OpenBao access to create `kv/homelab/seek` in namespace `wyrwood`, run
   `fish scripts/openbao/seek-import.fish /path/to/provider-keys.json`. Supply the seven provider keys as a
   flat JSON object keyed by the field names above. The script generates a client token and stores
   it with the provider keys. It refuses to overwrite an existing secret.
2. Create the `seek` policy and Wyrwood binding listed above. The policy needs only
   `path "kv/data/homelab/seek" { capabilities = ["read"] }`. Run
   `ansible-playbook site.yml --limit wtr-pro.internal --tags wyrwood_agent` to create access group 1505
   before creating the binding. Bind compose `seek/seek` (directory `seek`) with policy `seek` and access group
   1505. After binding, run `ansible-playbook site.yml --limit wtr-pro.internal --tags seek`; until the binding
   exists the role writes its files and does not start Seek.
3. Run `curl --fail https://seek.internal/healthz` from a client that trusts the homelab CA. Expect
   `{"status":"ok"}`. `docker logs seek` on wtr-pro shows `seek serve: providers with keys:` with the seven
   provider IDs: `parallel`, `exa`, `brave-search`, `brave-answers`, `perplexity`, `google` and `firecrawl`.
4. Each kind of client has its own token, an entry in the comma-separated `SEEK_SERVER_TOKEN`. Workspaces read theirs
   from `kv/workspace/seek` (field `token`) through Wyrwood; the `workspace` policy grants that path and not
   `homelab/seek`. Their setup is in workspace-dotfiles `docs/seek.md`. Another client gets its own new token,
   appended to `SEEK_SERVER_TOKEN` with the existing entries kept, and set as that client's
   `SEEK_SERVER_TOKEN_VALUE` (or a file or helper for it) with `SEEK_SERVER_URL=https://seek.internal`. Do not hand
   out the server's whole `SEEK_SERVER_TOKEN`, and keep client access away from `homelab/seek`: the record also holds
   the provider keys.

Seek reads every secret before it starts and again every `seek_secret_refresh_seconds` (300), keeping the value it
has when a later read fails. A changed key or token in OpenBao therefore reaches the server within five minutes
without a restart. A changed `server.yml` or version recreates the container. To rotate a client's token, add the
new token to `SEEK_SERVER_TOKEN` beside the others, confirm the server accepts it with a search, switch the client,
then remove only the token it replaces.

Clients upgraded to 0.4.0 no longer read 0.3's `config.json` or variable names. See
[Upgrade from seek 0.3](https://wyrd.foo/docs/seek/upgrade-from-0-3/).

## Cloudflare

Tunnels are remotely managed: role `edge` runs `cloudflared-<tunnel>` with its token, and the public hostnames are set in the Cloudflare dashboard. The routes the roles here depend on:

| Tunnel | Hostname | Service |
| --- | --- | --- |
| `wyrd` | `ntfy.wyrd.team` | `HTTP` `ntfy.internal:8080` |
| `wyrd` | `hooks.wyrd.team` | `HTTP` `trowel.internal:8080` |
| `iradesa` | `hooks.katelynlangley.dev` | `HTTP` `trowel.internal:8080` |

## Backblaze B2

Bucket `wyrd-clickhouse` (`s3.us-west-004.backblazeb2.com`), private, for ClickHouse's archive and backups. Its
application key is limited to the bucket, with `listFiles`, `readFiles`, `writeFiles` and `deleteFiles`. Lifecycle
rules:

| Prefix | Hide after | Delete hidden after |
| --- | --- | --- |
| `backups/incr/` | 90 days | 1 day |
| `backups/full/` | 98 days | 1 day |
| `archive/` | never | 1 day |

The private Menagerie bucket uses **Keep only the last version**. Each host writes its data volume to `<inventory-hostname>/latest.tar.gz` and its configuration to `<inventory-hostname>/latest-config.tar.gz`. Set the lifecycle when creating the bucket. Use a key scoped to that bucket with `readFiles` and `writeFiles`, and store it in `homelab/b2/menagerie`. Apply discovers the bucket from the key and leaves pruning to B2.

The standalone Menagerie controller writes encrypted daily archives to `controller/` in the same private bucket. Keep the existing bucket-wide rule for hidden versions. Apply the 30-day hiding and one-day deletion schedule to `controller/` alone. The controller currently uses the cold-backup key. Keep the recovery identity off the controller. [Controller backup prerequisites and key rotation](menagerie-controller.md#back-up-the-controller)

## Menagerie controller LAN addresses

Reserve `192.168.0.45` for `wtr-pro` and the following addresses for workspace hosts in the LAN DHCP configuration. Apply uses the addresses to restrict access to TCP 8022. Update the reservations and host inventory together if an address changes.

| Workspace host | Reserved address |
| --- | --- |
| `gtr6` | `192.168.0.75` |
| `tinomen-dev` | `192.168.0.214` |
| `1-rk1` through `4-rk1` | `192.168.0.71` through `192.168.0.74` in order |

## GitHub

- Organization `wyrd-company`: a webhook to `https://hooks.wyrd.team/github/wyrd-company`, JSON, signed with
  `homelab/trowel/github/wyrd-company`.
- Organization `TheLangleys` holds this repo, `TheLangleys/homelab`. App wyrd-automation is installed on it.
- For the Kaizen news feed, configure a JSON webhook on `TheLangleys/homelab` or its organization at
  `https://hooks.wyrd.team/github/TheLangleys`. Use the `webhook_secret` field at `homelab/trowel/github/TheLangleys`
  in OpenBao to sign deliveries. Select Pull requests, Issues, Issue comments, Releases, Deployments, Deployment
  statuses, and Packages.
- For the `boblangley` account, configure the `mmenm-automation` GitHub App to send JSON webhook deliveries to `https://hooks.wyrd.team/github/boblangley`. Use the `webhook_secret` field at `homelab/trowel/github/boblangley` in the `wyrwood` OpenBao namespace.
- The runner's GitHub App, `langley-homelab-runner`: owned by `TheLangleys` and installed on `TheLangleys/homelab`.
  Its key is Transit `gh-app-homelab-runner`; its ID and login (`langley-homelab-runner[bot]`) are in `homelab/runner`.

## Pocket ID

`pocketid.internal`, role `identity`. OIDC clients for OpenBao, Wyrwood, Xolotl, Menagerie, Arcane, Grafana, Kynes and Kiroshi; their
client IDs are installation identifiers, in OpenBao. Groups the services check: `ssh_users` (SSH certificates),
`xolotl_admins` (Xolotl's admin UI), `grafana_admins` and `grafana_editors` (Grafana's Admin and Editor roles).

The Menagerie controller uses a public PKCE client with callback `https://menagerie.internal/auth/callback`. Keep `https://menagerie-controller.internal/auth/callback` available for controller rollback and retain the previous standalone callbacks through the host rollback windows. [Controller sign-in prerequisites](menagerie-controller.md#prepare-the-controller)

The Grafana client: callback URL `https://grafana.internal/login/generic_oauth`, PKCE on, and its allowed groups are
the people who may sign in (as Viewers, unless in a Grafana group). `scripts/openbao/grafana.fish` stores its ID and
secret.

### Workspace Proxy

Complete the Pocket ID client setup, PKI role creation, and both policy grants before merging. The first Apply
needs all three.

Run `fish scripts/openbao/edge-workspace-auth.fish` to set up the confidential **Workspace Proxy** client.
It lists the callbacks and Pocket ID groups and keeps the existing JWT signing key when you update the client
credentials. In an OpenBao admin session, create the PKI role for edge:

```fish
bao write -address=https://openbao.internal:8200 -namespace=wyrwood pki_services/roles/edge-workspace-client \
    allowed_domains=edge.homelab.internal allow_bare_domains=true allow_subdomains=false \
    allow_glob_domains=false allow_wildcard_certificates=false allow_localhost=false allow_ip_sans=false \
    server_flag=false client_flag=true key_type=ec key_bits=256 ttl=720h max_ttl=720h
```

Grant `update` on `wyrwood/pki_services/issue/edge-workspace-client` to the root namespace's `homelab-ansible`
policy. In Wyrwood, grant the existing `homelab-runner` binding's policy `update` on
`pki_services/issue/edge-workspace-client` and confirm it can read `kv/data/homelab/edge-workspace-auth`.

Apply checks the edge certificate daily and replaces it with ten days left. The certificate, private key and
portal credentials are stored on the edge host so Caddy can start while OpenBao and Pocket ID are coming up.
Caddy retries its initial Pocket ID discovery for about an hour. If Pocket ID was unavailable throughout that
window, restart ingress after Pocket ID is reachable.

The `workspace_dagu` import requires the workspace's mTLS listener on port 18080. Edge presents the
`edge.homelab.internal` client certificate and uses SNI `dagu-proxy.local` with upstream server certificate
verification disabled. The workspace must verify the client certificate and its identity before proxying to Dagu.
Each policy requires a session issued by its own `auth.*` host. The browser sends that session cookie to services
under the same parent domain. Anyone who can set Caddy labels on a host that edge reads can configure ingress
and is trusted with the signing key and edge identity.
