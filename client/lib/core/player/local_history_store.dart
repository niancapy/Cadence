import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../protocol/ws_models.dart';

/// Outcome of a linearizable `prefs.reload()` check against the platform backend.
enum BackendSyncOutcome {
  /// `prefs` is still the active singleton, no store write was in flight or
  /// committed across the `prefs.reload()` round-trip, and `_preferenceCache`
  /// is linearized with the real platform backend across all three keys.
  synced,

  /// `prefs` is still the active singleton, but a history store write is
  /// currently in flight (`historyInFlightWrites > 0`), an unrelated auxiliary
  /// store write is in flight with a non-ambiguous history cache, or writes
  /// kept mutating across max attempts. Callers MUST NOT treat
  /// `_preferenceCache` as a clean backend snapshot (do not overwrite
  /// `lastConfirmedEncoded` or declare an external clear).
  deferredToInFlight,

  /// `SharedPreferences.getInstance()` was replaced (e.g. `resetStatic()`).
  /// Callers MUST abort immediately with 0 writes to the new platform backend.
  detached,
}

/// Ordered per-token in-flight tracker for an auxiliary `SharedPreferences`
/// store (`LocalComicStore`, `VideoPreferencesStore`, `RoomPreferencesStore`).
///
/// Guarantees:
/// 1. Each write gets a strictly increasing `token`; if a newer overlapping
///    write fails (`committed == false`), removing its `token` immediately
///    exposes the remaining valid in-flight write (or falls back to
///    `lastConfirmed`) so a rejected value can never linger or pollute future
///    saves.
/// 2. If an older write (`token < _latestStartedToken`) completes after a
///    newer same-key write, flags overlap convergence so once the store's
///    in-flight list drains, `_preferenceCache` and `lastConfirmed` are
///    re-synced with the real platform backend.
class AuxStoreInFlightTracker<T> {
  int _seq = 0;
  int _latestStartedToken = 0;
  int _latestCommittedToken = 0;
  final List<({int token, T value})> _entries = <({int token, T value})>[];
  bool _needsOverlapConvergence = false;

  bool get hasInFlight => _entries.isNotEmpty;
  int get latestStartedToken => _latestStartedToken;
  int get latestCommittedToken => _latestCommittedToken;

  /// `true` ONLY when an in-flight write is strictly newer than the latest
  /// committed write (`_entries.last.token > _latestCommittedToken`).
  ///
  /// If a newer write `B` (including `LocalComicStore.reset()`) has already
  /// committed while an older write `A` only has a delayed receipt still in
  /// flight (`A.token < _latestCommittedToken`), callers MUST read the newer
  /// confirmed value (`lastConfirmed*`) instead of stale `A`.
  bool get hasNewerInFlight =>
      _entries.isNotEmpty && _entries.last.token > _latestCommittedToken;

  T get latestInFlight => _entries.last.value;

  int begin(T value) {
    final token = ++_seq;
    _latestStartedToken = token;
    _entries.add((token: token, value: value));
    return token;
  }

  /// Records that [token] committed successfully and returns `true` when no
  /// strictly newer token has already committed (safe to update `lastConfirmed`
  /// immediately).
  bool markCommitted(int token) {
    if (token >= _latestCommittedToken) {
      _latestCommittedToken = token;
      return true;
    }
    return false;
  }

  /// Removes [token] from the ordered in-flight list. Returns `true` when
  /// same-key overlap convergence should run now that the list is empty.
  bool end(int token, {required bool committed}) {
    _entries.removeWhere((e) => e.token == token);
    if (committed && token < _latestStartedToken) {
      _needsOverlapConvergence = true;
    }
    if (_entries.isEmpty && _needsOverlapConvergence) {
      _needsOverlapConvergence = false;
      return true;
    }
    return false;
  }
}

/// Lightweight per-`SharedPreferences` coordinator shared across
/// [LocalHistoryStore], `SoloHistoryController`, `RecentActivityStore`,
/// `LocalComicStore`, `VideoPreferencesStore`, and `RoomPreferencesStore`.
///
/// Guarantees:
/// 1. History writes bracket platform mutations with [beginHistoryWrite] /
///    [endHistoryWrite], and auxiliary store writes (`LocalComicStore`,
///    `VideoPreferencesStore`, `RoomPreferencesStore`) bracket with
///    [beginOtherStoreWrite] / [endOtherStoreWrite], tracking separate in-flight
///    counters and advancing [anyStoreCommitEpoch].
/// 2. [syncWithBackend] refuses to issue `prefs.reload()` while any history
///    write is in flight (`historyInFlightWrites > 0`). When only auxiliary
///    store writes are in flight (`otherStoreInFlightWrites > 0`) and a history
///    key exhibits an ambiguous null cache (`hadNonNullOnBackend == true &&
///    cache == null`), it probes the real platform backend via linearizable
///    `prefs.reload()` and marks [needsPostWriteCacheSync] so the finishing
///    auxiliary store heals `_preferenceCache` after commit — distinguishing
///    real external clears from stale empty reload snapshots without guessing.
/// 3. Once linearized, invokes all registered store reconcilers in unison so
///    external `prefs.clear()` / `prefs.remove()` and newer commits are
///    observed atomically across all three history stores.
class SharedPrefsSyncCoord {
  static const int maxReloadAttempts = 6;
  static const String _recentListKey = 'cadence_solo_recent_history_v1';
  static const String _recentActivityKey = 'cadence_recent_activity_v1';
  static const String _comicLibraryKey = 'cadence_comic_library';
  static const String _videoPrefsKey = 'cadence_video_preferences_v1';
  static const String _roomServerKey = 'cadence_sync_server_url_v1';
  static const String _roomNicknameKey = 'cadence_sync_nickname_v1';
  static const String _roomEffectsKey = 'cadence_duo_intimate_effects_v1';
  static final Expando<SharedPrefsSyncCoord> _byPrefs =
      Expando<SharedPrefsSyncCoord>('cadence_shared_prefs_sync_coord');
  static final List<void Function(SharedPreferences, bool)> _reconcilers =
      <void Function(SharedPreferences, bool)>[];
  static final List<bool Function(SharedPreferences)>
      _ambiguousNullHistoryCheckers = <bool Function(SharedPreferences)>[];
  static bool Function(SharedPreferences, SharedMediaDescriptor)?
      _pendingAdultTitleChecker;
  static String? Function(SharedPreferences)? _recentListAuthoritativeRawReader;

  SharedPrefsSyncCoord._();

  int anyStoreCommitEpoch = 0;
  int historyCommitEpoch = 0;
  int otherStoreCommitEpoch = 0;
  int historyInFlightWrites = 0;
  int otherStoreInFlightWrites = 0;
  int get activeInFlightWrites =>
      historyInFlightWrites + otherStoreInFlightWrites;

  bool recentListHadNonNull = false;
  bool recentActivityHadNonNull = false;
  bool needsPostWriteCacheSync = false;
  bool cacheDriftedByExhaustedReload = false;
  int activeStaleReloadRetries = 0;
  int activeComicFailureRecoveries = 0;
  int activeVideoPrefsFailureRecoveries = 0;
  int activeRoomPrefsFailureRecoveries = 0;

  bool hasConfirmedComic = false;
  bool comicHadNonNull = false;
  String? lastConfirmedComicRaw;
  final AuxStoreInFlightTracker<String?> comicInFlight =
      AuxStoreInFlightTracker<String?>();

  bool hasConfirmedVideoPrefs = false;
  bool videoPrefsHadNonNull = false;
  String? lastConfirmedVideoPrefsRaw;
  final AuxStoreInFlightTracker<String> videoPrefsInFlight =
      AuxStoreInFlightTracker<String>();

  bool hasConfirmedRoomPrefs = false;
  String? lastConfirmedRoomServer;
  String? lastConfirmedRoomNickname;
  bool? lastConfirmedRoomEffects;
  final AuxStoreInFlightTracker<
      ({String server, String nickname, bool effects})> roomPrefsInFlight =
      AuxStoreInFlightTracker<
          ({String server, String nickname, bool effects})>();

  final List<void Function()> _postSyncListeners = <void Function()>[];

  void addPostSyncListener(void Function() listener) {
    if (!_postSyncListeners.contains(listener)) {
      _postSyncListeners.add(listener);
    }
  }

  void removePostSyncListener(void Function() listener) {
    _postSyncListeners.remove(listener);
  }

  void _notifyPostSyncListeners() {
    if (_postSyncListeners.isEmpty) return;
    for (final listener in List<void Function()>.of(_postSyncListeners)) {
      listener();
    }
  }

  static SharedPrefsSyncCoord forPrefs(SharedPreferences prefs) {
    var coord = _byPrefs[prefs];
    if (coord == null) {
      coord = SharedPrefsSyncCoord._();
      _byPrefs[prefs] = coord;
    }
    return coord;
  }

  static void registerReconciler(
    void Function(SharedPreferences, bool pairedHistoryCleared) reconciler,
  ) {
    if (!_reconcilers.contains(reconciler)) {
      _reconcilers.add(reconciler);
    }
  }

  static void registerAmbiguousNullHistoryChecker(
    bool Function(SharedPreferences) checker,
  ) {
    if (!_ambiguousNullHistoryCheckers.contains(checker)) {
      _ambiguousNullHistoryCheckers.add(checker);
    }
  }

  static void registerPendingAdultTitleChecker(
    bool Function(SharedPreferences, SharedMediaDescriptor) checker,
  ) {
    _pendingAdultTitleChecker = checker;
  }

  static void registerRecentListAuthoritativeRawReader(
    String? Function(SharedPreferences) reader,
  ) {
    _recentListAuthoritativeRawReader = reader;
  }

  static bool hasPendingAdultTitle(
    SharedPreferences prefs,
    SharedMediaDescriptor media,
  ) =>
      _pendingAdultTitleChecker?.call(prefs, media) ?? false;

  static ({bool hasAuthoritative, String? raw}) readAuthoritativeRecentListRaw(
    SharedPreferences prefs,
  ) {
    final reader = _recentListAuthoritativeRawReader;
    if (reader == null) return (hasAuthoritative: false, raw: null);
    final result = reader(prefs);
    // Sentinel '\u0000__UNCONFIRMED__' distinguishes unconfirmed from confirmed-null.
    if (result == _unconfirmedSentinel) {
      return (hasAuthoritative: false, raw: null);
    }
    return (hasAuthoritative: true, raw: result);
  }

  static const String _unconfirmedSentinel = '\u0000__UNCONFIRMED__';
  static String get unconfirmedSentinel => _unconfirmedSentinel;

  static Future<bool> isBoundPrefsActive(SharedPreferences boundPrefs) async {
    final activePrefs = await SharedPreferences.getInstance();
    return identical(activePrefs, boundPrefs);
  }

  void beginHistoryWrite() {
    historyInFlightWrites++;
    historyCommitEpoch++;
    anyStoreCommitEpoch++;
  }

  bool endHistoryWrite({required bool committed}) {
    if (committed) {
      historyCommitEpoch++;
      anyStoreCommitEpoch++;
    }
    if (historyInFlightWrites > 0) {
      historyInFlightWrites--;
    }
    if (activeInFlightWrites == 0 && needsPostWriteCacheSync) {
      needsPostWriteCacheSync = false;
      return true;
    }
    return false;
  }

  void beginOtherStoreWrite() {
    otherStoreInFlightWrites++;
    otherStoreCommitEpoch++;
    anyStoreCommitEpoch++;
  }

  bool endOtherStoreWrite({required bool committed}) {
    if (committed) {
      otherStoreCommitEpoch++;
      anyStoreCommitEpoch++;
    }
    if (otherStoreInFlightWrites > 0) {
      otherStoreInFlightWrites--;
    }
    if (activeInFlightWrites == 0 && needsPostWriteCacheSync) {
      needsPostWriteCacheSync = false;
      return true;
    }
    return false;
  }

  /// Safely drains a deferred post-write cache sync once all in-flight writes
  /// finish (including when the final write fails), notifying post-sync
  /// listeners without masking the caller's own exception.
  Future<void> drainPostWriteCacheSync(SharedPreferences prefs) async {
    try {
      if (!await isBoundPrefsActive(prefs)) return;
      await syncWithBackend(prefs);
    } on Object {
      // Never mask the caller's original write error.
    }
  }

  /// Probes the real platform backend for `cadence_comic_library` when an
  /// unconfirmed in-flight comic write exists (`comicInFlight.hasNewerInFlight`),
  /// distinguishing a write already committed on platform with a delayed
  /// receipt (R20 P0-1 / R24 P0-2) from a write paused before platform
  /// execution that may still be rejected (R23 P0-1).
  ///
  /// Uses the same cross-key [anyStoreCommitEpoch] linearizable retry loop as
  /// [syncWithBackend]: if all writes drain while our `prefs.reload()` was
  /// suspended and any store committed in the interim, retries until the whole
  /// `_preferenceCache` converges across comic, room, video, and history keys.
  Future<({bool detached, String? raw})> probeComicBackendRaw(
    SharedPreferences prefs,
  ) async {
    var countedStaleRetry = false;
    try {
      for (var attempt = 0; attempt < maxReloadAttempts; attempt++) {
        final epochBefore = anyStoreCommitEpoch;
        final committedBefore = comicInFlight.latestCommittedToken;
        await prefs.reload();
        if (!countedStaleRetry &&
            (anyStoreCommitEpoch != epochBefore || activeInFlightWrites > 0)) {
          countedStaleRetry = true;
          activeStaleReloadRetries++;
        }
        if (!await isBoundPrefsActive(prefs)) {
          return (detached: true, raw: null);
        }
        if (activeInFlightWrites > 0) {
          needsPostWriteCacheSync = true;
          if (comicInFlight.latestCommittedToken != committedBefore &&
              hasConfirmedComic) {
            return (detached: false, raw: lastConfirmedComicRaw);
          }
          return (detached: false, raw: prefs.getString(_comicLibraryKey));
        }
        if (anyStoreCommitEpoch == epochBefore) {
          cacheDriftedByExhaustedReload = false;
          needsPostWriteCacheSync = false;
          _reconcileAuxiliaryFromSyncedPrefs(prefs);
          _reconcileHistoryStoresFromSyncedPrefs(prefs);
          _notifyPostSyncListeners();
          return (detached: false, raw: prefs.getString(_comicLibraryKey));
        }
        if (!countedStaleRetry) {
          countedStaleRetry = true;
          activeStaleReloadRetries++;
        }
      }
      cacheDriftedByExhaustedReload = true;
      if (!await isBoundPrefsActive(prefs)) {
        return (detached: true, raw: null);
      }
      return (
        detached: false,
        raw: hasConfirmedComic
            ? lastConfirmedComicRaw
            : prefs.getString(_comicLibraryKey),
      );
    } finally {
      if (countedStaleRetry && activeStaleReloadRetries > 0) {
        activeStaleReloadRetries--;
      }
    }
  }

  /// Coordinated failure recovery replacing bare `prefs.reload()` in
  /// `LocalComicStore` / `VideoPreferencesStore` / `RoomPreferencesStore` /
  /// `SoloHistoryController.clearHistory` `finally` blocks:
  /// - Tracks per-store failure recovery counts so concurrent readers of the
  ///   failing store never consume a dirty pre-recovery cache before the reload
  ///   finishes, without masking unrelated stores or committed-in-flight probes.
  /// - If another key has an in-flight write (`activeInFlightWrites > 0`),
  ///   reloads to restore the failed key's cache and marks
  ///   [needsPostWriteCacheSync] so the last in-flight write heals the full
  ///   cache upon completion.
  /// - Otherwise runs linearizable [syncWithBackend], automatically retrying if
  ///   another key commits during the suspended `reload()`.
  Future<void> reloadAfterKeyFailure(
    SharedPreferences prefs, {
    bool isComic = false,
    bool isVideoPrefs = false,
    bool isRoomPrefs = false,
  }) async {
    if (isComic) activeComicFailureRecoveries++;
    if (isVideoPrefs) activeVideoPrefsFailureRecoveries++;
    if (isRoomPrefs) activeRoomPrefsFailureRecoveries++;
    try {
      if (activeInFlightWrites > 0) {
        final epochBefore = anyStoreCommitEpoch;
        var countedStaleRetry = false;
        try {
          await prefs.reload();
          if (!countedStaleRetry &&
              (anyStoreCommitEpoch != epochBefore ||
                  activeInFlightWrites > 0)) {
            countedStaleRetry = true;
            activeStaleReloadRetries++;
          }
          if (!await isBoundPrefsActive(prefs)) return;
          if (activeInFlightWrites > 0) {
            needsPostWriteCacheSync = true;
            return;
          }
          if (anyStoreCommitEpoch != epochBefore) {
            if (!countedStaleRetry) {
              countedStaleRetry = true;
              activeStaleReloadRetries++;
            }
            await syncWithBackend(prefs);
          }
        } finally {
          if (countedStaleRetry && activeStaleReloadRetries > 0) {
            activeStaleReloadRetries--;
          }
        }
        return;
      }
      await syncWithBackend(prefs);
    } finally {
      if (isComic && activeComicFailureRecoveries > 0) {
        activeComicFailureRecoveries--;
      }
      if (isVideoPrefs && activeVideoPrefsFailureRecoveries > 0) {
        activeVideoPrefsFailureRecoveries--;
      }
      if (isRoomPrefs && activeRoomPrefsFailureRecoveries > 0) {
        activeRoomPrefsFailureRecoveries--;
      }
    }
  }

  bool _hasAmbiguousNullHistoryCache(SharedPreferences prefs) {
    for (final checker in _ambiguousNullHistoryCheckers) {
      if (checker(prefs)) return true;
    }
    final listRaw = prefs.getString(_recentListKey);
    if ((listRaw == null || listRaw.isEmpty) && recentListHadNonNull) {
      return true;
    }
    final actRaw = prefs.getString(_recentActivityKey);
    if ((actRaw == null || actRaw.isEmpty) && recentActivityHadNonNull) {
      return true;
    }
    return false;
  }

  void _reconcileHistoryStoresFromSyncedPrefs(SharedPreferences prefs) {
    final listRaw = prefs.getString(_recentListKey);
    final actRaw = prefs.getString(_recentActivityKey);
    final pairedHistoryCleared = (listRaw == null || listRaw.isEmpty) &&
        (actRaw == null || actRaw.isEmpty) &&
        (recentListHadNonNull || recentActivityHadNonNull);
    for (final reconcile in _reconcilers) {
      reconcile(prefs, pairedHistoryCleared);
    }
  }

  void _reconcileAuxiliaryFromSyncedPrefs(SharedPreferences prefs) {
    if (!comicInFlight.hasInFlight) {
      final comicRaw = prefs.getString(_comicLibraryKey);
      if (comicRaw == null || comicRaw.isEmpty) {
        if (comicHadNonNull) {
          hasConfirmedComic = true;
          comicHadNonNull = false;
          lastConfirmedComicRaw = null;
        }
      } else {
        hasConfirmedComic = true;
        comicHadNonNull = true;
        lastConfirmedComicRaw = comicRaw;
      }
    }

    if (!videoPrefsInFlight.hasInFlight) {
      final vPrefsRaw = prefs.getString(_videoPrefsKey);
      if (vPrefsRaw == null || vPrefsRaw.isEmpty) {
        if (videoPrefsHadNonNull) {
          hasConfirmedVideoPrefs = true;
          videoPrefsHadNonNull = false;
          lastConfirmedVideoPrefsRaw = null;
        }
      } else {
        hasConfirmedVideoPrefs = true;
        videoPrefsHadNonNull = true;
        lastConfirmedVideoPrefsRaw = vPrefsRaw;
      }
    }

    if (!roomPrefsInFlight.hasInFlight) {
      hasConfirmedRoomPrefs = true;
      lastConfirmedRoomServer = prefs.getString(_roomServerKey);
      lastConfirmedRoomNickname = prefs.getString(_roomNicknameKey);
      lastConfirmedRoomEffects = prefs.getBool(_roomEffectsKey);
    }
  }

  /// Probes the real platform backend when no history write is in flight
  /// (`historyInFlightWrites == 0`), an auxiliary store write is in flight,
  /// and `_preferenceCache` shows an ambiguous null for a previously non-null
  /// history key (which could be either a real external `prefs.clear()` or a
  /// stale empty `prefs.reload()` snapshot).
  Future<BackendSyncOutcome> _verifyAmbiguousHistoryAgainstBackend(
    SharedPreferences prefs,
  ) async {
    var countedStaleRetry = false;
    try {
      for (var attempt = 0; attempt < maxReloadAttempts; attempt++) {
        if (historyInFlightWrites > 0) {
          return BackendSyncOutcome.deferredToInFlight;
        }
        final historyEpochBefore = historyCommitEpoch;
        final otherEpochBefore = otherStoreCommitEpoch;
        await prefs.reload();
        if (!countedStaleRetry &&
            (historyCommitEpoch != historyEpochBefore ||
                otherStoreCommitEpoch != otherEpochBefore ||
                activeInFlightWrites > 0)) {
          countedStaleRetry = true;
          activeStaleReloadRetries++;
        }
        if (!await isBoundPrefsActive(prefs)) {
          return BackendSyncOutcome.detached;
        }
        if (otherStoreInFlightWrites > 0) {
          needsPostWriteCacheSync = true;
        }
        if (historyInFlightWrites > 0) {
          needsPostWriteCacheSync = true;
          return BackendSyncOutcome.deferredToInFlight;
        }
        if (otherStoreInFlightWrites == 0 &&
            otherStoreCommitEpoch != otherEpochBefore) {
          // An auxiliary store committed during our reload; retry once more now
          // that all writes drained so `_preferenceCache` reflects its commit.
          if (!countedStaleRetry) {
            countedStaleRetry = true;
            activeStaleReloadRetries++;
          }
          needsPostWriteCacheSync = true;
          continue;
        }
        if (historyCommitEpoch == historyEpochBefore) {
          _reconcileHistoryStoresFromSyncedPrefs(prefs);
          if (otherStoreInFlightWrites == 0) {
            cacheDriftedByExhaustedReload = false;
            needsPostWriteCacheSync = false;
            _reconcileAuxiliaryFromSyncedPrefs(prefs);
            _notifyPostSyncListeners();
          }
          return BackendSyncOutcome.synced;
        }
        if (!countedStaleRetry) {
          countedStaleRetry = true;
          activeStaleReloadRetries++;
        }
      }
      cacheDriftedByExhaustedReload = true;
      return await isBoundPrefsActive(prefs)
          ? BackendSyncOutcome.deferredToInFlight
          : BackendSyncOutcome.detached;
    } finally {
      if (countedStaleRetry && activeStaleReloadRetries > 0) {
        activeStaleReloadRetries--;
      }
    }
  }

  Future<BackendSyncOutcome> syncWithBackend(SharedPreferences prefs) async {
    if (historyInFlightWrites > 0) {
      if (!await isBoundPrefsActive(prefs)) {
        return BackendSyncOutcome.detached;
      }
      return BackendSyncOutcome.deferredToInFlight;
    }
    if (otherStoreInFlightWrites > 0) {
      if (!await isBoundPrefsActive(prefs)) {
        return BackendSyncOutcome.detached;
      }
      if (_hasAmbiguousNullHistoryCache(prefs)) {
        return _verifyAmbiguousHistoryAgainstBackend(prefs);
      }
      return BackendSyncOutcome.deferredToInFlight;
    }
    var countedStaleRetry = false;
    try {
      for (var attempt = 0; attempt < maxReloadAttempts; attempt++) {
        if (historyInFlightWrites > 0) {
          return BackendSyncOutcome.deferredToInFlight;
        }
        if (otherStoreInFlightWrites > 0) {
          if (_hasAmbiguousNullHistoryCache(prefs)) {
            return await _verifyAmbiguousHistoryAgainstBackend(prefs);
          }
          return BackendSyncOutcome.deferredToInFlight;
        }
        final epochBefore = anyStoreCommitEpoch;
        await prefs.reload();
        if (!countedStaleRetry &&
            (anyStoreCommitEpoch != epochBefore || activeInFlightWrites > 0)) {
          countedStaleRetry = true;
          activeStaleReloadRetries++;
        }
        if (!await isBoundPrefsActive(prefs)) {
          return BackendSyncOutcome.detached;
        }
        if (activeInFlightWrites > 0) {
          // `prefs.reload()` rolled back `_preferenceCache` while another write
          // was already in flight; schedule a post-write cache sync once all
          // active writes drain.
          needsPostWriteCacheSync = true;
          return BackendSyncOutcome.deferredToInFlight;
        }
        if (anyStoreCommitEpoch == epochBefore) {
          cacheDriftedByExhaustedReload = false;
          needsPostWriteCacheSync = false;
          _reconcileAuxiliaryFromSyncedPrefs(prefs);
          _reconcileHistoryStoresFromSyncedPrefs(prefs);
          _notifyPostSyncListeners();
          return BackendSyncOutcome.synced;
        }
        if (!countedStaleRetry) {
          countedStaleRetry = true;
          activeStaleReloadRetries++;
        }
      }
      cacheDriftedByExhaustedReload = true;
      return await isBoundPrefsActive(prefs)
          ? BackendSyncOutcome.deferredToInFlight
          : BackendSyncOutcome.detached;
    } finally {
      if (countedStaleRetry && activeStaleReloadRetries > 0) {
        activeStaleReloadRetries--;
      }
    }
  }
}

class LocalHistoryStore {
  const LocalHistoryStore();

  static const _key = 'cadence_solo_last_media';
  static const _legacyAdultKey = 'cadence_solo_last_media_adult';
  static const _recentListKey = 'cadence_solo_recent_history_v1';
  static final Expando<_LastMediaState> _stateByPrefs =
      Expando<_LastMediaState>('cadence_solo_last_media_state');

  static _LastMediaState _stateFor(SharedPreferences prefs) {
    SharedPrefsSyncCoord.registerReconciler(reconcileFromSyncedPrefs);
    SharedPrefsSyncCoord.registerAmbiguousNullHistoryChecker(
      hasAmbiguousNullCache,
    );
    var state = _stateByPrefs[prefs];
    if (state == null) {
      state = _LastMediaState();
      _stateByPrefs[prefs] = state;
    }
    return state;
  }

  /// Marks this key as confirmed-empty after a successful coordinated deletion
  /// (`clearHistory`), so deferred authoritative reads never fall back to a
  /// stale pre-clear `_preferenceCache` snapshot rolled back by a suspended
  /// `prefs.reload()`.
  static void markConfirmedEmptyFor(SharedPreferences prefs) {
    final state = _stateFor(prefs);
    state.commitEpoch++;
    state.hasConfirmed = true;
    state.lastConfirmedEncoded = null;
    state.hadNonNullOnBackend = false;
    if (state.inFlightCount == 0) {
      state.inFlightEncoded = null;
    }
  }

  static int commitEpochFor(SharedPreferences prefs) =>
      _stateByPrefs[prefs]?.commitEpoch ?? 0;

  static bool needsBackendSync(SharedPreferences prefs) {
    final state = _stateByPrefs[prefs];
    if (state != null && (state.hadNonNullOnBackend || state.hasConfirmed)) {
      return true;
    }
    return prefs.getString(_key) != null;
  }

  static bool hasAmbiguousNullCache(SharedPreferences prefs) {
    final state = _stateByPrefs[prefs];
    if (state == null || state.inFlightCount > 0 || !state.hadNonNullOnBackend) {
      return false;
    }
    final raw = prefs.getString(_key);
    return raw == null || raw.isEmpty;
  }

  static void reconcileFromSyncedPrefs(
    SharedPreferences prefs,
    bool pairedHistoryCleared,
  ) {
    final state = _stateByPrefs[prefs];
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) {
      if (state != null) {
        state.hasConfirmed = true;
        state.lastConfirmedEncoded = null;
        state.hadNonNullOnBackend = false;
      }
    } else {
      final target = state ?? _stateFor(prefs);
      target.hasConfirmed = true;
      target.lastConfirmedEncoded = raw;
      target.hadNonNullOnBackend = true;
    }
  }

  Future<SharedMediaDescriptor?> load() async => (await loadRecord())?.media;

  /// Synchronously decodes the single-key record from [prefs].
  ///
  /// When [preferAuthoritative] is `true` (e.g. `syncWithBackend` deferred to
  /// an in-flight write on another key or hit its retry cap), decodes from this
  /// instance's in-flight or last confirmed in-memory payload instead of stale
  /// cache data.
  static ({SharedMediaDescriptor media, bool isAdult})? decodeRecordSync(
    SharedPreferences prefs, {
    bool preferAuthoritative = false,
  }) {
    final existingState = _stateByPrefs[prefs];
    final String? raw;
    if (preferAuthoritative && existingState != null) {
      if (existingState.inFlightCount > 0 &&
          existingState.inFlightEncoded != null) {
        raw = existingState.inFlightEncoded;
      } else if (existingState.hasConfirmed) {
        raw = existingState.lastConfirmedEncoded;
      } else {
        raw = prefs.getString(_key);
      }
    } else {
      raw = prefs.getString(_key);
    }
    if (raw == null || raw.isEmpty) return null;
    if (!preferAuthoritative) {
      final state = _stateFor(prefs);
      state.hadNonNullOnBackend = true;
      if (!state.hasConfirmed) {
        state.hasConfirmed = true;
        state.lastConfirmedEncoded = raw;
      }
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        throw const FormatException('Invalid JSON root');
      }
      final map = Map<String, dynamic>.from(decoded);
      final media = SharedMediaDescriptor.fromJson(map);
      final rawAdult = map['is_adult'];
      final isAdult = rawAdult is bool
          ? rawAdult
          : (prefs.getBool(_legacyAdultKey) == true);
      return (media: media, isAdult: isAdult);
    } on FormatException {
      debugPrint('Cadence: invalid JSON in local playback history');
    } on TypeError {
      debugPrint('Cadence: invalid fields in local playback history');
    }
    return null;
  }

  /// Atomically reads both the latest media descriptor and its co-located
  /// `is_adult` rating from the single `cadence_solo_last_media` JSON record.
  ///
  /// Uses [SharedPrefsSyncCoord.syncWithBackend] whenever this instance has
  /// prior state or cross-store commits so late-returning `prefs.reload()`
  /// snapshots (including snapshots byte-equal to `lastConfirmedEncoded` after
  /// external `clear()` / `remove()`) never resurrect deleted progress, while
  /// falling back to authoritative in-memory state when another key is in
  /// flight.
  ///
  /// Backward compatibility:
  /// - New records always embed `"is_adult": true | false` inside the JSON
  ///   payload, so a stale legacy `cadence_solo_last_media_adult` key can
  ///   never contaminate a newer non-adult record.
  /// - Legacy records lacking `"is_adult"` fall back to the legacy boolean
  ///   key if present.
  static Future<({SharedMediaDescriptor media, bool isAdult})?>
      loadRecord() async {
    final prefs = await SharedPreferences.getInstance();
    final coord = SharedPrefsSyncCoord.forPrefs(prefs);
    var preferAuthoritative = false;
    if (needsBackendSync(prefs) || coord.anyStoreCommitEpoch > 0) {
      final outcome = await coord.syncWithBackend(prefs);
      if (outcome == BackendSyncOutcome.detached) return null;
      preferAuthoritative = outcome == BackendSyncOutcome.deferredToInFlight;
    }
    return decodeRecordSync(prefs, preferAuthoritative: preferAuthoritative);
  }

  /// Atomically writes [media] and its co-located `is_adult` boolean in ONE
  /// single `SharedPreferences.setString` operation on `cadence_solo_last_media`.
  ///
  /// Never writes or removes a second preference key, eliminating split-write
  /// failures and cross-title contamination by construction. Aborts with 0
  /// writes if the [SharedPreferences] singleton is replaced while syncing.
  static Future<void> saveWithAdult(
    SharedMediaDescriptor media, {
    required bool isAdult,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final coord = SharedPrefsSyncCoord.forPrefs(prefs);
    var preferAuthoritative = false;
    if (needsBackendSync(prefs) ||
        coord.anyStoreCommitEpoch > 0 ||
        prefs.getString(_recentListKey) != null) {
      final outcome = await coord.syncWithBackend(prefs);
      if (outcome == BackendSyncOutcome.detached) return;
      preferAuthoritative = outcome == BackendSyncOutcome.deferredToInFlight;
    }
    // Zero-await synchronous decode & monotonic adult check before writing.
    final existing =
        decodeRecordSync(prefs, preferAuthoritative: preferAuthoritative);
    final sameTitleAdult = existing != null &&
        existing.media.sameTitle(media) &&
        existing.isAdult;
    final resolvedAdult = isAdult ||
        sameTitleAdult ||
        _isMarkedAdultInRecentHistorySync(
          prefs,
          media,
          preferAuthoritative: preferAuthoritative,
        );
    final payload = <String, dynamic>{
      ...media.toJson(),
      'is_adult': resolvedAdult,
    };
    final encoded = jsonEncode(payload);

    final state = _stateFor(prefs);
    state.inFlightCount++;
    state.inFlightEncoded = encoded;
    coord.beginHistoryWrite();
    var committed = false;
    var needsCacheHeal = false;
    try {
      if (!await prefs.setString(_key, encoded)) {
        throw StateError('Failed to save local progress');
      }
      committed = true;
      state.commitEpoch++;
      state.hasConfirmed = true;
      state.lastConfirmedEncoded = encoded;
      state.hadNonNullOnBackend = true;
    } finally {
      state.inFlightCount--;
      if (state.inFlightCount == 0) {
        state.inFlightEncoded = null;
      }
      needsCacheHeal = coord.endHistoryWrite(committed: committed);
      if (!committed && needsCacheHeal) {
        await coord.drainPostWriteCacheSync(prefs);
        needsCacheHeal = false;
      }
    }
    if (needsCacheHeal) {
      await coord.drainPostWriteCacheSync(prefs);
    }
  }

  static bool _isMarkedAdultInRecentHistorySync(
    SharedPreferences prefs,
    SharedMediaDescriptor media, {
    bool preferAuthoritative = false,
  }) {
    if (SharedPrefsSyncCoord.hasPendingAdultTitle(prefs, media)) {
      return true;
    }
    final String? raw;
    if (preferAuthoritative) {
      final auth = SharedPrefsSyncCoord.readAuthoritativeRecentListRaw(prefs);
      raw = auth.hasAuthoritative ? auth.raw : prefs.getString(_recentListKey);
    } else {
      raw = prefs.getString(_recentListKey);
    }
    if (raw == null || raw.isEmpty) return false;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return false;
      for (final item in decoded) {
        if (item is! Map || item['is_adult'] != true) continue;
        final mediaRaw = item['media'];
        if (mediaRaw is! Map) continue;
        try {
          final entryMedia = SharedMediaDescriptor.fromJson(
            Map<String, dynamic>.from(mediaRaw),
          );
          if (entryMedia.sameTitle(media)) return true;
        } on Object {
          // Skip malformed item safely.
        }
      }
    } on Object {
      // Ignore malformed recent list.
    }
    return false;
  }

  /// Returns true when any persisted or pending/authoritative entry in
  /// `cadence_solo_recent_history_v1` for the same logical title (`repoUrl`,
  /// `pluginId`, `mediaId`) is marked `is_adult: true`.
  static Future<bool> isMarkedAdultInRecentHistory(
    SharedMediaDescriptor media,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final coord = SharedPrefsSyncCoord.forPrefs(prefs);
    var preferAuthoritative =
        coord.needsPostWriteCacheSync || coord.cacheDriftedByExhaustedReload;
    if (coord.anyStoreCommitEpoch > 0 ||
        preferAuthoritative ||
        prefs.getString(_recentListKey) != null) {
      final outcome = await coord.syncWithBackend(prefs);
      if (outcome == BackendSyncOutcome.detached) return false;
      preferAuthoritative = outcome == BackendSyncOutcome.deferredToInFlight;
    }
    return _isMarkedAdultInRecentHistorySync(
      prefs,
      media,
      preferAuthoritative: preferAuthoritative,
    );
  }

  Future<void> save(SharedMediaDescriptor media) =>
      saveWithAdult(media, isAdult: false);
}

class _LastMediaState {
  int commitEpoch = 0;
  int inFlightCount = 0;
  bool hasConfirmed = false;
  bool hadNonNullOnBackend = false;
  String? lastConfirmedEncoded;
  String? inFlightEncoded;
}
