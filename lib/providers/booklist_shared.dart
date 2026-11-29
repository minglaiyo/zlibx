// Shared helpers for the booklist controllers (split out of
// booklists_controller.dart; booklist_detail_provider.dart adopts them
// in the next round): the load-generation guard, the account partition
// for cache keys, and the solver session resolution. The two
// controllers' solver fetches look alike but differ in endpoint,
// parsing and failure handling — only the session check is shared;
// the fetch methods themselves stay in their controllers.
import 'booklists_state.dart';

/// Load-generation guard: every fresh load (tab switch, search, retry,
/// refresh) bumps the generation, and every in-flight load carries the
/// generation it started with. A response for an old generation is
/// dropped. The guard is dead once its owner is disposed.
class GenerationTracker {
  bool _alive = true;
  int _generation = 0;

  bool get isAlive => _alive;

  int get current => _generation;

  /// Bump to a new generation and return it.
  int bump() => ++_generation;

  bool isCurrent(int generation) => _alive && generation == _generation;

  /// The owner is (re)building: in-flight work may proceed again.
  void markAlive() => _alive = true;

  /// The owner is disposed: every in-flight load is stale from now on.
  void dispose() => _alive = false;
}

/// Cache partition for a booklist tab: the own-lists and favorites tabs
/// are account-scoped (the same URL serves another account's lists
/// after a switch); discover is public. [userId] is the signed-in
/// account's id, or null when logged out.
String? accountIdForBooklistTab(BooklistTab tab, String? userId) =>
    tab == BooklistTab.discover ? null : (userId ?? 'signed-out');

/// Resolve the login session a solver fetch needs. Returns null when a
/// session is required but missing; the caller decides what that means
/// (the lists controller shows the login prompt). When no session is
/// needed (the public discover tab), returns an empty session instead
/// of null, so the caller can pass its fields straight through.
({String? userId, String? userKey})? solverSession({
  required bool needsSession,
  required String? userId,
  required String? userKey,
}) {
  if (!needsSession) return (userId: null, userKey: null);
  if (userId == null || userKey == null || userKey.isEmpty) return null;
  return (userId: userId, userKey: userKey);
}
