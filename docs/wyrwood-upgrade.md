# Upgrade Wyrwood

A Wyrwood upgrade is a pull request. Merging it runs the [Apply workflow](../.github/workflows/apply.yml), which backs up the controller's state, upgrades the controller, then the agents. Nothing is done on a host by hand.

## Before you open the pull request

Read the [release notes](https://github.com/wyrd-company/wyrwood/releases) of every version you pass, and the upgrade order in the [install guide](https://github.com/wyrd-company/wyrwood/blob/main/docs/user/install.md#upgrade-order) as it is at the tag you are moving to. Look for:

- configuration, policy or binding changes the new version needs: make configuration changes in the same pull request, in [role `wyrd`](../roles/wyrd/templates/controller.yml.j2);
- a change to what a running agent does when it cannot talk to the controller. [The order below](#why-this-order) depends on it keeping its sockets and tokens. If a release changes that, take the upgrade to the operator before going on.

Then change:

| File | What |
| --- | --- |
| [`group_vars/all.yml`](../group_vars/all.yml) | `wyrwood_version`, for the controller and every agent |
| [`host_vars/tinomen-dev.internal.yml`](../host_vars/tinomen-dev.internal.yml) | `wyrwood_arch_aur_revision`, the commit of the [`wyrwood-bin` AUR repository](https://aur.archlinux.org/cgit/aur.git/log/?h=wyrwood-bin) that packages the version, and `wyrwood_arch_pkgrel`, its `pkgrel`. Read what the commit changes |

The version must be published as the image `ghcr.io/wyrd-company/wyrwood`, in the Wyrd Company apt repository and in the AUR.

## What Apply does

1. **Controller** (docker-infra). When the version is about to change, it [backs up the state](#the-backup), then starts the new version.
2. **The canary's agent** (wtr-pro, inventory group `wyrwood_canary`).
3. **Agents on every other Ubuntu host except docker-infra.**
4. **docker-infra's agent**, last. Apply then waits until the run can sign in over SSH and read OpenBao again.
5. **tinomen-dev's agent**, in the workstation play.

An agent is upgraded only once the controller runs the new version and answers on `wyrwood.internal:2222`. After the canary, it also needs the canary's agent to run the new version and hold a token, which shows that the new controller issues them. Otherwise Apply fails there and the agent keeps running as it is. A controller that cannot issue tokens therefore costs the canary's containers their access at once. The other agents, the runner's among them, keep the tokens they hold until those expire, so a fix merged in that time still needs nothing by hand.

While the canary is down, no other agent is upgraded.

When the version is unchanged, Apply does not back up the controller or upgrade an agent.

While it runs, leave Wyrwood's policies and bindings as they are, and recreate no bound container.

## Why this order

Wyrwood's guide stops every agent, upgrades the controller, then upgrades the agents, because different versions may not stay connected. Apply cannot do that: the runner reads OpenBao through docker-infra's agent, and signs every SSH login through it with a Transit key that cannot be exported. With that agent stopped, the run can reach nothing.

So the agents keep running while the controller changes. An agent that loses the controller, or cannot read what a newer one sends, [keeps its sockets and retries](https://github.com/wyrd-company/wyrwood/blob/0.7.3/internal/agent/session.go), and [renews the tokens it holds](https://github.com/wyrd-company/wyrwood/blob/0.7.3/internal/agent/credentials.go) directly with OpenBao while their maximum lifetime allows, which is 8 hours from issue unless a policy sets another. Until that agent is upgraded, its host gets no new token and no policy or binding change.

An agent restart drops its tokens, so a restarted agent needs a controller that talks to its version. That is why an agent waits for the controller.

## When Apply fails part way

If it failed at **Require the canary's agent to run the new version and hold a token**, read the controller's log: `sudo docker logs --tail 100 wyrwood` on docker-infra. Fix the cause and run Apply again from `main` with **Preview only** cleared. The daily run does not finish an upgrade: it applies only the edge and controller plays, and the controller play fails instead of changing the version by itself.

A host Apply could not reach keeps its old agent. Run Apply again once the host is back, before its tokens expire or it restarts.

## The backup

Before it starts a different version, [role `wyrd`](../roles/wyrd/tasks/backup.yml) stops the controller, archives `/srv/wyrd/wyrwood/state` into `/srv/wyrd/wyrwood/backups` on docker-infra, and starts the old controller again. If the archive fails, the old controller keeps running, and Apply stops there with no agent upgraded.

The archive is named `state-<time>-before-<version>-<random>.tar.gz`. The newest three are kept. They hold the controller's database, event log and SSH host key, are readable by root only, and stay on that host.

## Go back to the earlier version

An earlier controller refuses a database a newer one has moved, so going back restores the backup. Read [what a restore does not undo](https://github.com/wyrd-company/wyrwood/blob/0.7.3/docs/user/install.md#go-back-to-an-earlier-version). Run these from a [workstation](../README.md#run), with its Ansible environment, which uses your own SSH key and OpenBao token and needs nothing from Wyrwood.

1. Stop Apply from deploying while you work:

   ```sh
   gh workflow disable apply.yml -R TheLangleys/homelab
   ```

2. A disabled workflow keeps the runs already queued, and each deploys the commit it was queued for. List the unfinished runs, cancel every one that has not started, let a running one finish, and go on once the list is empty:

   ```sh
   gh run list -R TheLangleys/homelab --workflow apply.yml --all --json databaseId,status --jq '.[] | select(.status != "completed")'
   gh run cancel <id> -R TheLangleys/homelab
   ```

3. Merge a pull request that reverts the upgrade, the version pins and any configuration changed with them, and check out that `main`.
4. On docker-infra (`ssh agent@docker-infra.internal`), stop the controller and restore the archive that the upgrade's first Apply log names (`Controller state backed up to ...`). Without the log, take the oldest archive named `before-<the version you are leaving>`:

   ```sh
   sudo docker stop wyrwood
   sudo ls /srv/wyrd/wyrwood/backups
   cd /srv/wyrd
   sudo mv wyrwood/state wyrwood/state.failed
   sudo mkdir wyrwood/state
   sudo tar --extract --gzip --acls --xattrs --numeric-owner --file wyrwood/backups/<archive> --directory wyrwood/state
   ```

5. Downgrade the Ubuntu agents. The playbook does not downgrade a package:

   ```sh
   ~/.local/share/venvs/ansible/bin/ansible wyrwood_agents --become -m ansible.builtin.apt -a 'name=wyrwood=<earlier version> allow_downgrade=true update_cache=true'
   ```

6. Start the earlier controller. The same run starts any agent the downgrade left stopped:

   ```sh
   ~/.local/share/venvs/ansible/bin/ansible-playbook site.yml --tags wyrd,wyrwood_agent
   ```

7. Downgrade tinomen-dev's agent:

   ```sh
   ~/.local/share/venvs/ansible/bin/ansible-playbook site.yml --limit tinomen-dev.internal
   ```

8. Check that the runner has its token: on docker-infra, `sudo wyrwood agent containers` shows `homelab-runner` with a valid token.
9. Turn Apply on and run it:

   ```sh
   gh workflow enable apply.yml -R TheLangleys/homelab
   gh workflow run apply.yml -R TheLangleys/homelab -f preview=false
   ```

## When docker-infra's agent does not come back

Apply fails at **Wait until this run can sign in over SSH** or **Wait until this run can read OpenBao**, and later Apply jobs stay queued, because the runner needs OpenBao to register.

From a [workstation](../README.md#run), sign in to docker-infra and look:

```sh
ssh agent@docker-infra.internal
sudo wyrwood agent status
sudo journalctl -u wyrwood-agent -n 100
sudo docker logs --tail 100 wyrwood
```

| What you find | What to do |
| --- | --- |
| The controller does not stay up, or logs `openbao login failed` | Fix the cause its log names, by pull request if it is configuration, and run `~/.local/share/venvs/ansible/bin/ansible-playbook site.yml --tags wyrd,wyrwood_agent`, or [go back](#go-back-to-the-earlier-version) |
| The agent and controller versions differ | `~/.local/share/venvs/ansible/bin/ansible-playbook site.yml --tags wyrd,wyrwood_agent` |
| The versions match and the agent is not connected or holds no token | `sudo systemctl restart wyrwood-agent` |

When the agent holds the runner's token again, run `sudo docker restart homelab-runner` if the queued job does not start, then run Apply as above.
