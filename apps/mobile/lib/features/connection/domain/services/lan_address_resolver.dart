// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

/// Interface-name prefixes that identify a LAN-capable interface on Android:
/// Wi-Fi (`wlan0`, `swlan0`), Wi-Fi hotspot (`ap0`), Wi-Fi Direct (`p2p0`),
/// Ethernet (`eth0`) and USB tethering (`rndis0`, `usb0`).
///
/// Cellular interfaces (`rmnet*`, `ccmni*`, `pdp*`) are deliberately excluded:
/// their carrier-assigned address is not reachable by other devices on the
/// user's network, so presenting it as a LAN address would be misleading.
const List<String> _lanInterfacePrefixes = <String>[
  'wlan',
  'swlan',
  'ap',
  'wifi',
  'eth',
  'p2p',
  'rndis',
  'usb',
  'bridge',
];

/// Resolves the device's LAN IPv4 address, or `null` when no LAN interface
/// has one (for example on mobile data only).
///
/// Uses `dart:io`'s [NetworkInterface.list] — no plugin, no permission.
Future<String?> resolveLanIpv4Address() async {
  try {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    );
    for (final iface in interfaces) {
      final name = iface.name.toLowerCase();
      if (!_lanInterfacePrefixes.any(name.startsWith)) continue;
      for (final address in iface.addresses) {
        if (address.type != InternetAddressType.IPv4) continue;
        if (address.isLoopback || address.isLinkLocal) continue;
        return address.address;
      }
    }
    return null;
  } on Object {
    return null;
  }
}
