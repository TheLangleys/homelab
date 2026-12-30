#!/usr/bin/env fish
# Set up the OpenBao SSH certificate authority and role that sign each workspace's Kynes client certificate
# (kynes docs/user/keep-keys-in-openbao.md, "Set up an SSH certificate authority"). Safe to run again: it keeps an
# existing authority and rewrites the role to the values below.
#
#   fish scripts/openbao/kynes-ssh-ca.fish
#
# Wyrwood's agents sign from one SSH mount, `ssh` of namespace wyrwood, whose default key Gelato trusts. This adds a
# second key (issuer) to that mount for Kynes alone, so that no certificate for one service is good for the other.
#
# A certificate has one principal, the workspace's Wyrwood binding value `kynes_client`, and Kynes takes it as the
# client's name. OpenBao reads the value from the AppRole alias of the token that asks, so a workspace can name only
# itself. A token without the value gets no certificate.

set -l ns wyrwood
set -l mount ssh
set -l issuer kynes-clients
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

# 1. The certificate authority. The mount's first key becomes its default, which is Gelato's, so that must exist first.
set -l default_before (bao read -namespace=$ns -field=default $mount/config/issuers)
if test -z "$default_before"
    echo "mount $ns/$mount has no default issuer; not adding one for Kynes" >&2
    exit 1
end
set -l issuers (bao list -namespace=$ns -format=json -detailed $mount/issuers)
or exit 1
if printf '%s\n' $issuers | jq -e --arg n $issuer 'any(.data.key_info[]; .issuer_name == $n)' >/dev/null
    echo "issuer $issuer: exists"
else
    bao write -namespace=$ns $mount/issuers/import/$issuer generate_signing_key=true key_type=ed25519 >/dev/null
    or exit 1
    echo "issuer $issuer: created"
end
if test (bao read -namespace=$ns -field=default $mount/config/issuers) != "$default_before"
    echo "the default issuer of $ns/$mount changed; Gelato trusts the default, so restore $default_before" >&2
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

# 3. The role: user certificates for one hour, the caller's own name as the only principal and no extensions. An empty
# allowed_critical_options allows any option, and Kynes refuses a certificate that has one, so the Wyrwood policy in
# docs/external.md limits what a request may ask for. Wyrwood renews a certificate before it expires.
set -l principal "{{identity.entity.aliases.$accessor.metadata.binding_$value}}"
bao write -namespace=$ns $mount/roles/$role \
    key_type=ca issuer_ref=$issuer allow_user_certificates=true allow_host_certificates=false \
    allowed_users_template=true allowed_users="$principal" \
    default_user_template=true default_user="$principal" \
    allowed_extensions="" \
    ttl=1h max_ttl=1h >/dev/null
or exit 1
echo "role $ns/$mount/roles/$role: written"

set -l public_key (bao read -namespace=$ns -field=public_key $mount/issuer/$issuer)
or exit 1
echo "Trust this certificate authority in Kynes (Clients): $BAO_ADDR/v1/$ns/$mount/issuer/$issuer/public_key"
printf '%s\n' "$public_key" | ssh-keygen -l -f -
