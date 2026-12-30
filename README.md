# homelab

Ansible for my homelab. This repo describes how each managed host is configured now; git history covers how it got there.

## What is managed where

| Kind | Managed by | Lives in |
| --- | --- | --- |
| Host configuration and core services | Ansible, from this repo | host config, `/opt/docker/<project>` |
| Sandboxes | Arcane, or Menagerie for workspaces | `/srv/docker-agent/arcane/projects/<project>` |
| Secrets | OpenBao, read by Ansible at run time | never in this repo |

Neither side changes the other's area.

## What may be published

This repo is public. Names may appear in it: hosts, accounts, OpenBao paths, Transit keys, policies. Values never
do: secrets, tokens, private keys, and identifiers particular to an installation, such as AppRole role IDs and OIDC
client IDs. Those live in OpenBao, and roles read them at run time.

## Layout

- `inventory/hosts.yml`: managed hosts.
- `host_vars/<host>.yml`: what is particular to each host.
- `roles/`: one role per concern. `base` applies to every host.
- `site.yml`: the playbook.
- `docs/external.md`: what the roles depend on that is configured by hand outside Ansible (OpenBao, Wyrwood, NATS
  users, Deck, Cloudflare, B2, GitHub, Pocket ID).
- [Homelab update inventory](docs/update-inventory.md) lists what needs upkeep and links to its maintenance routines.
- [Upgrade Wyrwood](docs/wyrwood-upgrade.md): what to change, what Apply does, and how to go back.
- `scripts/openbao/`: scripts that put secrets into OpenBao. Each asks for the token and prints only lengths and
  results.

## Run

The [Apply workflow](.github/workflows/apply.yml) runs the playbook when a push to `main` changes `site.yml`, the
inventory, host or group variables, roles, Ansible configuration, SSH host keys, or collection requirements. The
self-hosted runner on docker-infra connects as `ansible` and reads OpenBao through its Wyrwood socket.

Manual runs default to `preview`, which shows a check-mode run with diffs. Clear `preview` on a manual run from
`main` to apply the current configuration.

From a workstation, the playbook connects as `agent`, which has passwordless sudo on each host, and reads OpenBao with
the operator's own token. `bao login -method=oidc` (Pocket ID) writes it to `~/.vault-token`.

Workspaces that select the `homelab-agent` Wyrwood policy also connect as `agent`, using the `homelab-agent` OpenBao Transit key. The `agent` account authorizes both the operator's key and this key; the private Transit key stays in OpenBao. The policy gives a workspace passwordless sudo on every managed host. Menagerie shows which workspaces have it.

To apply only automation SSH authorized keys, without reading secrets or changing services:

```sh
~/.local/share/venvs/ansible/bin/ansible-playbook site.yml --tags automation_keys --skip-tags always
```

```sh
python3 -m venv ~/.local/share/venvs/ansible
~/.local/share/venvs/ansible/bin/pip install ansible-core hvac
~/.local/share/venvs/ansible/bin/ansible-galaxy collection install -r requirements.yml

~/.local/share/venvs/ansible/bin/ansible-playbook site.yml --check --diff --skip-tags runner   # preview
~/.local/share/venvs/ansible/bin/ansible-playbook site.yml --skip-tags runner
```

### Docker memory pressure on Ubuntu

The Docker role starts `systemd-oomd` on Ubuntu. Docker uses `docker-containers.slice` as the default cgroup parent for containers. `systemd-oomd` can kill an eligible container cgroup when full memory pressure in that slice stays above 50% for Ubuntu's default 20 seconds, or when host memory and swap usage both exceed the default 90%. Docker restart policies and Swarm determine which workloads come back. Containers with an explicit cgroup parent elsewhere and build steps run by the Docker daemon's built-in BuildKit driver are outside this slice. A build can contribute to memory pressure while a running container is selected for termination.

Installing `systemd-oomd` can also upgrade the host's systemd packages to the matching Ubuntu version. The first Apply restarts Docker one host at a time where `daemon.json` changes. Running containers on those hosts can be interrupted. The Apply workflow previews daemon changes on `docker-infra` because its runner is a Docker container on that host. After Apply completes, run the following from a workstation during a maintenance window. This restarts Docker on `docker-infra`, including the runner and the services it hosts.

```sh
ansible-playbook site.yml --limit docker-infra.internal --tags docker_oomd,docker_daemon
```

After the rollout, use `sudo oomctl` to check that the slice is monitored and `systemd-cgls --unit docker-containers.slice` to check that running containers are in it.

For rollback, revert the Ansible change first so the next Apply stops enforcing the policy. On each migrated host, restore the previous `daemon.json` or remove `cgroup-parent`, then restart Docker during a maintenance window. After the containers have left the slice, remove its unit and run `systemctl daemon-reload`. To roll back the service as well, run `sudo systemctl disable --now systemd-oomd.socket systemd-oomd.service`.

## Adding a host

A fresh host has only the installer's account and a password, so its first step is by hand. As that account, with `sudo`:

1. Create `agent` (uid 1500) with the operator's public key in `~agent/.ssh/authorized_keys` and `agent ALL=(ALL) NOPASSWD: ALL` in `/etc/sudoers.d/agent`.
2. Add the host to `inventory/hosts.yml` and give it a `host_vars` file. Putting a Docker worker in `docker_workers` automatically adds its socket proxy to the edge ingress manager on `docker-infra`.
3. Run the playbook from a workstation, limited to the new host: `ansible-playbook site.yml --limit <host> --skip-tags runner`. It turns off password login, so step 1 must work first. The Apply workflow connects as `ansible`, which this first run creates, so until then Apply reports the host unreachable.

### Workstations

`tinomen-dev.internal` is managed by the CachyOS workstation play in `site.yml`. The runner connects as
`ansible` using `roles/accounts/files/ansible.pub` and uses passwordless sudo. On the workstation, run
`sudo fish scripts/bootstrap-workstation.fish` from this checkout before the first Apply. The bootstrap
limits SSH access for the runner key to docker-infra. The checked-in SSH host key pins the workstation's identity.

The workstation uses the `homelab` overlay as an active Swarm worker with the `workstation=true` node label.
Docker requires active availability for standalone containers to attach to an overlay. Complete the local
Swarm join, Wyrwood enrollment and Menagerie binding before the first Apply. The workstation play updates
Wyrwood through its pinned AUR package and deploys Menagerie, the Arcane agent, and the read-only Docker socket
proxy. The workstation runs no Caddy: the edge ingress manager on docker-infra reads its Docker labels through
the socket proxy (derived from `docker_workers`) and serves its Menagerie instance.

The play also installs the standard `agent` account with the operator and `homelab-agent` SSH keys and passwordless
sudo. The `homelab` workspace runs on this workstation, so its firewall allows SSH on `docker_gwbridge`, the
interface the workspace reaches the host through.

Create an Arcane environment for `tinomen-dev.internal` and store its token with
`fish scripts/openbao/arcane-agent-token.fish tinomen-dev.internal` before applying the Docker agent role.
