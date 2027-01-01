"""Whether a server address leads through the internet unencrypted.

The same rules as in the apps (`FamioApiClient.transportSecurity`). Only the
standard library, so that `tool/ha_address_test.py` runs without Home
Assistant.
"""

from __future__ import annotations

import ipaddress
from urllib.parse import urlsplit

# Name endings that exist only inside a home network: no public DNS answers
# for them. Not ".box" alone, which is a public top-level domain.
_HOME_SUFFIXES = (
    ".local",
    ".lan",
    ".home.arpa",
    ".home",
    ".internal",
    ".localdomain",
    ".fritz.box",
)

_HOME_NETWORKS = tuple(
    ipaddress.ip_network(net)
    for net in (
        "10.0.0.0/8",
        "172.16.0.0/12",
        "192.168.0.0/16",
        "169.254.0.0/16",
        "127.0.0.0/8",
        "100.64.0.0/10",  # e.g. Tailscale, which encrypts on its own
        "::1/128",
        "fc00::/7",
        "fe80::/10",
    )
)


def sends_in_clear(url: str) -> bool:
    """Plain HTTP to somewhere outside the home network: on the way everybody
    could read the password and the family's data."""
    parts = urlsplit(url)
    if parts.scheme == "https":
        return False
    host = (parts.hostname or "").rstrip(".")
    try:
        # Without the zone of a link-local address ("fe80::1%eth0").
        address = ipaddress.ip_address(host.partition("%")[0])
    except ValueError:
        return "." in host and not any(
            host.endswith(s) or host == s[1:] for s in _HOME_SUFFIXES
        )
    mapped = getattr(address, "ipv4_mapped", None)
    if mapped is not None:
        address = mapped
    return not any(
        address.version == net.version and address in net for net in _HOME_NETWORKS
    )
