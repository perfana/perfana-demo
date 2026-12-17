#!/bin/sh
# Runs in the nginx container before nginx starts (mounted into /docker-entrypoint.d/).
# Points nginx at the container's DNS server, so the upstream names (perfana-web,
# keycloak, ...) resolve at request time. Podman's resolver is the network gateway,
# not 127.0.0.11 as in Docker, so the address is read from /etc/resolv.conf.
set -eu

ns=$(awk '/^nameserver/ { print $2; exit }' /etc/resolv.conf 2>/dev/null || true)
printf 'resolver %s valid=10s ipv6=off;\n' "${ns:-127.0.0.11}" > /etc/nginx/resolver.conf
