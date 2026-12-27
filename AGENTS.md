# Homelab repository instructions

## Dependency updates release cooldown

This repository may update dependencies from GitHub repositories owned by `wyrd-company`, `boblangley`, or `TheLangleys` as soon as a release is published. This is an explicit exception to the [dependency security standard](https://github.com/wyrd-company/skills/blob/main/standards/references/dependency-security.md).

## Before an upgrade pull request

Merging to `main` deploys, through the [Apply workflow](.github/workflows/apply.yml). Before you open a pull request that upgrades anything (a version pin, image tag, package, action or collection), read:

- the documentation for what you are upgrading: search `README.md` and `docs/` for its name. [docs/update-inventory.md](docs/update-inventory.md) lists what needs upkeep, and Wyrwood has [docs/wyrwood-upgrade.md](docs/wyrwood-upgrade.md);
- the plays in [site.yml](site.yml) and the roles that apply it, so you know what Apply does, and in what order, when the pull request merges.
