# Homelab repository instructions

## Dependency updates release cooldown

This repository may update dependencies from GitHub repositories owned by `wyrd-company`, `boblangley`, or `TheLangleys` as soon as a release is published. This is an explicit exception to the [dependency security standard](https://github.com/wyrd-company/skills/blob/main/standards/references/dependency-security.md).

## Automate deployment steps in Ansible

Merging to `main` deploys through the [Apply workflow](.github/workflows/apply.yml), so manual host steps turn an automated deploy into an error-prone checklist. Put every prerequisite, backup, preflight check, migration, ordering and verification step that Ansible can perform on managed hosts into the role or playbook in the same pull request, rather than asking the operator to run it by hand before or after merging. Do not leave host work as manual instructions because it is a one-time upgrade step or because upstream release notes describe it as manual—for example, if a configuration file or data directory needs to be backed up before an upgrade, add a guarded backup task to Ansible so Apply runs it before making the change.

Leave a step as manual instructions only when Ansible through the [Apply workflow](.github/workflows/apply.yml) cannot perform it:

- changing a system, host or account outside Ansible's reach, or using credentials or write permissions the Apply runner does not have (see [docs/external.md](docs/external.md));
- bootstrapping a host before Ansible can connect, or running a play the Apply workflow skips or defers on the runner host itself (see [README.md](README.md)).

When a step must stay manual, state in the pull request why Ansible cannot perform it, and record any lasting external prerequisite in [docs/external.md](docs/external.md).

## Before an upgrade pull request

Before you open a pull request that upgrades anything (a version pin, image tag, package, action or collection), read:

- the documentation for what you are upgrading: search `README.md` and `docs/` for its name. [docs/update-inventory.md](docs/update-inventory.md) lists what needs upkeep, and Wyrwood has [docs/wyrwood-upgrade.md](docs/wyrwood-upgrade.md);
- the plays in [site.yml](site.yml) and the roles that apply it, so you know what Apply does, and in what order, when the pull request merges.
