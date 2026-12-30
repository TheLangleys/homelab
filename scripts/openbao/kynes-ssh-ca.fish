#!/usr/bin/env fish
# Set up the OpenBao SSH role that signs each workspace's Kynes client certificate
# (kynes docs/user/keep-keys-in-openbao.md, "Set up an SSH certificate authority"). Safe to run again: it rewrites
# the role to the values below.
#
#   fish scripts/openbao/kynes-ssh-ca.fish
#
# The role is on mount `ssh` of namespace wyrwood, whose certificate authority Gelato also trusts. That is the one
# mount Wyrwood's agents sign with (its openbao.ssh-mount), so the mount and its key must exist already.
#
# A certificate has one principal, the workspace's Wyrwood binding value `kynes_client`, and Kynes takes it as the
# client's name. OpenBao reads the value from the AppRole alias of the token that asks, so a workspace can name only
# itself. A token without the value gets no certificate.

set -l ns wyrwood
set -l mount ssh
set -l role kynes-client
set -l approle_mount approle
set -l value kynes_client

read --local --silent --prompt-str 'OpenBao root token: ' token
or exit 1
test -n "$token"
or exit 1
# Override the Wyrwood socket address a devcontainer may inherit.
set -x BAO_ADDR https://openbao.internal:8200
set -x BAO_TOKEN "$token"
set -x VAULT_ADDR $BAO_ADDR
set -x VAULT_TOKEN "$token"
set -e token
# Each command names its namespace.
set -e BAO_NAMESPACE VAULT_NAMESPACE

# 1. The certificate authority. Replacing its key would lock everyone out of Gelato, so a missing one is an error.
set -l public_key (bao read -namespace=$ns -field=public_key $mount/config/ca)
if test -z "$public_key"
    echo "mount $ns/$mount has no certificate authority; not creating one" >&2
    exit 1
end

# 2. The accessor of the AppRole mount that Wyrwood's bindings log in to. The template below names it.
set -l auths (bao auth list -namespace=$ns -format=json)
or exit 1
set -l accessor (printf '%s\n' $auths | jq -er --arg m "$approle_mount/" '.[$m].accessor')
or begin
    echo "namespace $ns has no auth mount $approle_mount" >&2
    exit 1
end

# 3. The role: user certificates for one hour, the caller's own name as the only principal, no critical options
# (Kynes refuses a certificate that has one) and no extensions. Wyrwood renews a certificate before it expires.
set -l principal "{{identity.entity.aliases.$accessor.metadata.binding_$value}}"
bao write -namespace=$ns $mount/roles/$role \
    key_type=ca allow_user_certificates=true allow_host_certificates=false \
    allowed_users_template=true allowed_users="$principal" \
    default_user_template=true default_user="$principal" \
    allowed_critical_options="" allowed_extensions="" \
    ttl=1h max_ttl=1h >/dev/null
or exit 1
echo "role $ns/$mount/roles/$role: written"

echo "Trust this certificate authority in Kynes (Clients): $BAO_ADDR/v1/$ns/$mount/public_key"
printf '%s\n' "$public_key" | ssh-keygen -l -f -
