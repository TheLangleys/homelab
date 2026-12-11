#!/usr/bin/env fish
# Set up the OpenBao PKI that Xolotl's forward proxy signs capture-host certificates with
# (xolotl docs/user/forward-proxy.md, "The OpenBao PKI"). Safe to run again: it creates what is missing and
# rewrites the role and policy to the values below.
#
#   fish scripts/openbao/xolotl-proxy-pki.fish           set up, keeping an existing intermediate
#   fish scripts/openbao/xolotl-proxy-pki.fish --renew   also sign a new intermediate and make it the default
#
# The intermediate lives in namespace wyrwood, where Xolotl reads OpenBao. The CA it is signed by, root `pki`
# (Homelab Root CA), is in the root namespace. Restart Xolotl afterwards (`docker restart xolotl` on docker-infra):
# Apply does not recreate it for a change that is only in OpenBao.

argparse renew -- $argv
or exit 1

# Capture hosts, comma-separated; keep in step with capture_hosts in roles/wyrd/templates/config.toml.j2.
set -l hosts daily-cloudcode-pa.googleapis.com
set -l ns wyrwood
set -l mount pki_xolotl_proxy
set -l role xolotl-forward-proxy
set -l policy xolotl-forward-proxy
set -l approle xolotl
set -l trusted_ca_mount pki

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
# Each command names its namespace; an inherited one would move the root-namespace signing step.
set -e BAO_NAMESPACE VAULT_NAMESPACE

umask 077
set -l work (mktemp -d /dev/shm/xolotl-proxy-pki.XXXXXX)
or exit 1
function clean_work --on-event fish_exit --inherit-variable work
    rm -rf -- "$work"
end

# 1. The mount.
set -l mounts (bao secrets list -namespace=$ns -format=json)
or exit 1
if printf '%s\n' $mounts | jq -e --arg m "$mount/" 'has($m)' >/dev/null
    echo "mount $ns/$mount: exists"
else
    bao secrets enable -namespace=$ns -path=$mount -max-lease-ttl=8760h pki >/dev/null
    or exit 1
    echo "mount $ns/$mount: created"
end

# 2. The intermediate CA, signed by the trusted CA with a DNS name constraint for the capture hosts.
set -l default_issuer (bao read -namespace=$ns -format=json $mount/config/issuers 2>/dev/null | jq -r '.data.default // empty')
if test -n "$default_issuer"; and not set -q _flag_renew
    echo "intermediate: exists (issuer $default_issuer)"
else
    bao write -namespace=$ns -field=csr $mount/intermediate/generate/internal \
        common_name="xolotl forward proxy" key_type=ec key_bits=256 >"$work/csr.pem"
    or exit 1
    bao write -field=certificate $trusted_ca_mount/root/sign-intermediate \
        csr=@"$work/csr.pem" format=pem_bundle ttl=8760h \
        permitted_dns_domains=$hosts >"$work/cert.pem"
    or exit 1
    # The bundle holds the trusted CA too, imported without a key; the default must be the issuer with the key.
    set -l issuer (bao write -namespace=$ns -format=json $mount/intermediate/set-signed certificate=@"$work/cert.pem" \
        | jq -r '.data.mapping | to_entries[] | select(.value != "") | .key')
    if test (count $issuer) -ne 1
        echo "set-signed did not import exactly one issuer with a key: $issuer" >&2
        exit 1
    end
    bao write -namespace=$ns $mount/config/issuers default=$issuer >/dev/null
    or exit 1
    set default_issuer $issuer
    echo "intermediate: signed (issuer $issuer)"
end
bao read -namespace=$ns -field=certificate $mount/issuer/$default_issuer | openssl x509 -noout -enddate
or exit 1

# 3. The role: only the capture hosts, server-only, EC P-256, 24 hours, not stored.
bao write -namespace=$ns $mount/roles/$role \
    allowed_domains=$hosts \
    allow_bare_domains=true allow_subdomains=false allow_glob_domains=false \
    allow_wildcard_certificates=false allow_any_name=false allow_localhost=false \
    allow_ip_sans=false allowed_uri_sans="" allowed_other_sans="" enforce_hostnames=true \
    server_flag=true client_flag=false key_type=ec key_bits=256 \
    ttl=24h max_ttl=24h no_store=true require_cn=true >/dev/null
or exit 1
echo "role $role: written"

# 4. The policy that lets Xolotl sign through the role, and nothing else.
printf '%s\n' \
    "path \"$mount/sign/$role\" {" \
    '  capabilities = ["update"]' \
    '  allowed_parameters = {' \
    '    "csr"         = []' \
    '    "common_name" = []' \
    '  }' \
    '}' | bao policy write -namespace=$ns $policy - >/dev/null
or exit 1
echo "policy $policy: written"

# 5. Xolotl's AppRole carries the policy beside its own.
# Read first and stop on failure: writing an empty list back would take Xolotl's own policy away.
set -l role_json (bao read -namespace=$ns -format=json auth/approle/role/$approle)
or exit 1
set -l policies (printf '%s\n' $role_json | jq -r '.data.token_policies[]')
if test (count $policies) -eq 0
    echo "approle $approle: no token_policies read; not changing it" >&2
    exit 1
end
if contains -- $policy $policies
    echo "approle $approle: has $policy"
else
    bao write -namespace=$ns auth/approle/role/$approle token_policies=(string join , $policies $policy) >/dev/null
    or exit 1
    echo "approle $approle: added $policy"
end

echo "Restart Xolotl to use a new intermediate or policy: docker restart xolotl (docker-infra)."
