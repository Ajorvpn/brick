// SPDX-License-Identifier: GPL-3.0-or-later

/// Optional engine capability: the tag of the outbound the live native
/// `urltest` group currently has selected.
///
/// ## Why this is a capability, not a [VpnEngine] member
///
/// `VpnEngine` is a closed contract: adding a member would force every
/// implementation (the Android bridge, the in-memory mock, and every test
/// fake) to grow a stream it does not have. This mirrors the existing
/// `PoolVpnEngine` capability pattern — callers check `engine is
/// ActiveOutboundTagSource` and degrade gracefully when it is absent.
///
/// ## Contract
///
/// - Emits a native candidate tag such as `proxy-1` while a multi-candidate
///   `urltest` pool is active, and `null` whenever no pool is active
///   (disconnected, failed, or a single-candidate session).
/// - Only opaque candidate tags travel on this stream. Never a hostname, IP
///   address, or credential — the tag maps to a country on the Dart side using
///   the ordered candidate list the session was started with.
/// - Emissions are deduplicated by the native publisher: the same tag is not
///   republished, and a switch (`proxy-1` -> `proxy-0`) is.
abstract interface class ActiveOutboundTagSource {
  /// Stream of the active native outbound tag, `null` when none is active.
  Stream<String?> get activeOutboundTag;
}

/// Optional engine capability: the exact ordered candidate ids that were
/// submitted for the most recent native `urltest` pool start.
///
/// ## Why the caller must not re-derive this order
///
/// A caller requests a pool, but the engine may submit a different one: an
/// unserializable primary is replaced by the first serializable backup (which
/// then becomes `proxy-0`), and an unserializable backup is skipped, which
/// shifts every later index. Mapping a native `proxy-<i>` tag through the
/// *requested* order would therefore name the wrong country.
///
/// Index `i` of this list is exactly the candidate the native side tags
/// `proxy-<i>`, so resolving a winning tag through it is exact by
/// construction.
abstract interface class UrlTestCandidateOrderSource {
  /// Submitted candidate ids in `proxy-<i>` order; empty when no pool was
  /// submitted (single-outbound session, rejected start, or not started yet).
  List<String> get lastUrlTestCandidateIds;
}
