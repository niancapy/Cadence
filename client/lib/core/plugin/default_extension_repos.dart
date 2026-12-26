import 'package:flutter/foundation.dart' show immutable;
import 'package:shared_preferences/shared_preferences.dart';

import 'plugin_models.dart';

/// Official built-in HTTPS extension repository URLs and display-name
/// disambiguation helpers.
class DefaultExtensionRepos {
  DefaultExtensionRepos._();

  /// Full official catalog (comics + videos).
  static const String fullCatalogUrl =
      'https://raw.githubusercontent.com/niancapy/cadence-extensions/main/index.v2.json';

  /// Official video-only catalog.
  static const String videoOnlyUrl =
      'https://raw.githubusercontent.com/niancapy/cadence-extensions/main/video-index.v2.json';

  /// Ordered list of official built-in HTTPS subscription URLs.
  static const List<String> urls = <String>[fullCatalogUrl, videoOnlyUrl];

  /// Per-URL one-shot seeding marker stored in [SharedPreferences].
  /// Once a URL is recorded here, deleting that repository will never cause it
  /// to be re-added on subsequent cold restarts.
  static const String seededUrlsStorageKey = 'cadence_seeded_default_repos_v1';

  static const String _fullCatalogFallbackName = 'Cadence 官方扩展仓（全量）';
  static const String _videoOnlyFallbackName = 'Cadence 官方影视仓（纯视频）';

  /// Resolves a clear, human-readable repository display name that
  /// disambiguates the two official repositories (which share the same `repo`
  /// metadata object when generated via `--merge-into`) as well as any
  /// arbitrary repositories with colliding display names.
  ///
  /// Idempotent: passing already-disambiguated metadata back in produces the
  /// same display name.
  static String resolveDisplayName(
    RepoMetadata metadata,
    Iterable<RepoMetadata> allRepositories,
  ) {
    final targetKey = _canonicalUrl(metadata.repoUrl);
    final byUrl = <String, RepoMetadata>{};
    for (final repo in allRepositories) {
      final key = _canonicalUrl(repo.repoUrl);
      if (key.isEmpty) continue;
      byUrl[key] = repo;
    }
    byUrl[targetKey] = metadata;

    // Stage 1: Resolve official fallback names and disambiguate the official
    // full-catalog / video-only pair when both share the same raw repo name.
    final stage1Names = <String, String>{};
    final fullMeta = byUrl[fullCatalogUrl];
    final videoMeta = byUrl[videoOnlyUrl];
    final officialRawNamesCollide = fullMeta != null &&
        videoMeta != null &&
        fullMeta.name.trim().isNotEmpty &&
        fullMeta.name.trim().toLowerCase() ==
            videoMeta.name.trim().toLowerCase();

    for (final entry in byUrl.entries) {
      final key = entry.key;
      final repo = entry.value;
      final trimmed = repo.name.trim();
      if (key == fullCatalogUrl) {
        if (trimmed.isEmpty) {
          stage1Names[key] = _fullCatalogFallbackName;
        } else if (officialRawNamesCollide && !trimmed.contains('全量')) {
          stage1Names[key] = '$trimmed（全量）';
        } else {
          stage1Names[key] = trimmed;
        }
      } else if (key == videoOnlyUrl) {
        if (trimmed.isEmpty) {
          stage1Names[key] = _videoOnlyFallbackName;
        } else if (officialRawNamesCollide && !trimmed.contains('纯视频')) {
          stage1Names[key] = '$trimmed（纯视频）';
        } else {
          stage1Names[key] = trimmed;
        }
      } else {
        stage1Names[key] = repo.displayName;
      }
    }

    // Stage 2: Generic fallback for any remaining colliding display names.
    final baseName = stage1Names[targetKey] ?? metadata.displayName;
    final normalizedTarget = baseName.toLowerCase();
    final collidingUrls = <String>[
      for (final entry in stage1Names.entries)
        if (entry.value.toLowerCase() == normalizedTarget) entry.key,
    ];
    if (collidingUrls.length <= 1) {
      return baseName;
    }

    final suffix = _disambiguatingSuffix(targetKey, collidingUrls);
    if (suffix.isEmpty || baseName.contains(suffix)) {
      return baseName;
    }
    return '$baseName（$suffix）';
  }

  /// Formats the repository subtitle shown in the Repositories Manager.
  ///
  /// When multiple subscribed repositories share the same host (such as the
  /// two official `raw.githubusercontent.com` indexes), includes a compact,
  /// distinguishable trailing path segment (e.g.
  /// `raw.githubusercontent.com/…/index.v2.json` vs
  /// `raw.githubusercontent.com/…/video-index.v2.json`). Otherwise returns the
  /// host alone.
  static String formatRepoSubtitle(
    String repoUrl,
    Iterable<String> allRepoUrls,
  ) {
    final canonicalTarget = _canonicalUrl(repoUrl);
    final uri = Uri.tryParse(canonicalTarget);
    if (uri == null || uri.host.isEmpty) {
      return repoUrl;
    }

    final targetHost = uri.host.toLowerCase();
    final sameHostUrls = <String>{canonicalTarget};
    for (final other in allRepoUrls) {
      final canonicalOther = _canonicalUrl(other);
      final otherUri = Uri.tryParse(canonicalOther);
      if (otherUri != null && otherUri.host.toLowerCase() == targetHost) {
        sameHostUrls.add(canonicalOther);
      }
    }

    if (sameHostUrls.length <= 1) {
      return uri.host;
    }

    final parsedByUrl = <String, Uri>{
      for (final u in sameHostUrls)
        if (Uri.tryParse(u) != null) u: Uri.parse(u),
    };
    final targetSegments =
        uri.pathSegments.where((s) => s.isNotEmpty).toList(growable: false);
    if (targetSegments.isEmpty) {
      return uri.hasQuery ? '${uri.host}?${uri.query}' : uri.host;
    }

    // Progressively widen trailing path segments starting from the filename
    // (`host/…/<filename>`) until every URL on this host is uniquely identified.
    for (var keep = 1; keep <= targetSegments.length; keep++) {
      String formatFor(Uri u) {
        final segs =
            u.pathSegments.where((s) => s.isNotEmpty).toList(growable: false);
        if (segs.isEmpty) return u.host;
        final take = keep < segs.length ? keep : segs.length;
        final tail = segs.sublist(segs.length - take).join('/');
        final prefix = take < segs.length ? '…/' : '';
        return '${u.host}/$prefix$tail';
      }

      final candidate = formatFor(uri);
      final unique = parsedByUrl.entries.every(
        (e) => e.key == canonicalTarget || formatFor(e.value) != candidate,
      );
      if (unique) {
        return candidate;
      }
    }

    final fullPath = targetSegments.join('/');
    return uri.hasQuery
        ? '${uri.host}/$fullPath?${uri.query}'
        : '${uri.host}/$fullPath';
  }

  static String _disambiguatingSuffix(
    String targetUrl,
    List<String> collidingUrls,
  ) {
    final parsed = <String, Uri>{
      for (final u in collidingUrls)
        if (Uri.tryParse(u) != null) u: Uri.parse(u),
    };
    final targetUri = parsed[targetUrl];
    if (targetUri == null) return targetUrl;

    String filenameOf(Uri u) {
      final segs = u.pathSegments.where((s) => s.isNotEmpty).toList();
      return segs.isEmpty ? '' : segs.last;
    }

    // 1. Prefer the URL filename when distinct across the colliding group.
    final targetFile = filenameOf(targetUri);
    if (targetFile.isNotEmpty) {
      final filesUnique = parsed.entries.every(
        (e) =>
            e.key == targetUrl ||
            filenameOf(e.value).toLowerCase() != targetFile.toLowerCase(),
      );
      if (filesUnique) return targetFile;
    }

    // 2. Otherwise prefer distinct hosts when hosts differ.
    if (targetUri.host.isNotEmpty) {
      final hostsUnique = parsed.entries.every(
        (e) =>
            e.key == targetUrl ||
            e.value.host.toLowerCase() != targetUri.host.toLowerCase(),
      );
      if (hostsUnique) return targetUri.host;
    }

    // 3. Expand trailing path segments until unique.
    final targetSegs =
        targetUri.pathSegments.where((s) => s.isNotEmpty).toList();
    for (var keep = 2; keep <= targetSegs.length; keep++) {
      String tailOf(Uri u) {
        final segs = u.pathSegments.where((s) => s.isNotEmpty).toList();
        if (segs.isEmpty) return u.host;
        final take = keep < segs.length ? keep : segs.length;
        return segs.sublist(segs.length - take).join('/');
      }

      final candidate = tailOf(targetUri);
      final unique = parsed.entries.every(
        (e) =>
            e.key == targetUrl ||
            tailOf(e.value).toLowerCase() != candidate.toLowerCase(),
      );
      if (unique) return candidate;
    }

    // 4. Final fallback: host + path + optional query.
    final path = targetSegs.isEmpty ? '' : '/${targetSegs.join('/')}';
    final query = targetUri.hasQuery ? '?${targetUri.query}' : '';
    return '${targetUri.host}$path$query';
  }

  static String _canonicalUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    try {
      return pluginHttpUri(trimmed).toString();
    } on FormatException {
      return trimmed;
    }
  }
}

/// Summary returned by [DefaultExtensionRepoSeeder.seedIfNeeded].
@immutable
class DefaultRepoSeedReport {
  /// Default URLs newly subscribed during this run.
  final List<String> subscribedUrls;

  /// Default URLs skipped because they were already recorded in
  /// [DefaultExtensionRepos.seededUrlsStorageKey] (respecting prior user
  /// deletions without bounce-back).
  final List<String> skippedAlreadySeededUrls;

  /// Default URLs already present in `existingRepoUrls` (upgrade path),
  /// adopted into the seeded marker without overwriting existing repo state.
  final List<String> adoptedExistingUrls;

  /// Default URLs that failed validation or subscription during this run.
  /// Failed URLs are never written to [DefaultExtensionRepos.seededUrlsStorageKey]
  /// so subsequent launches can self-heal automatically.
  final Map<String, Object> failedUrls;

  /// True when seeding was bypassed completely because local repository storage
  /// is corrupted.
  final bool skippedBecauseCorrupted;

  const DefaultRepoSeedReport({
    this.subscribedUrls = const [],
    this.skippedAlreadySeededUrls = const [],
    this.adoptedExistingUrls = const [],
    this.failedUrls = const {},
    this.skippedBecauseCorrupted = false,
  });

  bool get hasFailures => failedUrls.isNotEmpty;
}

/// One-shot, per-URL default repository seeder.
///
/// Guarantees:
/// 1. When [isStorageCorrupted] is true, exits immediately with zero storage
///    writes and zero network requests.
/// 2. Any URL already recorded in [DefaultExtensionRepos.seededUrlsStorageKey]
///    is never re-added, honoring manual user deletion across cold restarts.
/// 3. Any URL already in `existingRepoUrls` (upgrade path) is marked seeded
///    without overwriting existing repo state, installed extensions, or pins.
/// 4. Missing default URLs are validated strictly as HTTPS without fragments
///    and subscribed via `subscribeRepository`; each URL is recorded in
///    [DefaultExtensionRepos.seededUrlsStorageKey] only after succeeding, so
///    offline first-launch failures self-heal on the next online launch.
class DefaultExtensionRepoSeeder {
  const DefaultExtensionRepoSeeder();

  Future<DefaultRepoSeedReport> seedIfNeeded({
    required Future<SharedPreferences> Function() prefsProvider,
    required Iterable<String> existingRepoUrls,
    required bool isStorageCorrupted,
    required Future<void> Function(String repoUrl) subscribeRepository,
    bool Function()? isCancelled,
    List<String> defaultUrls = DefaultExtensionRepos.urls,
  }) async {
    if (isStorageCorrupted) {
      return const DefaultRepoSeedReport(skippedBecauseCorrupted: true);
    }
    if (defaultUrls.isEmpty) {
      return const DefaultRepoSeedReport();
    }

    final canonicalDefaults = <String>[];
    final seenDefaults = <String>{};
    final failed = <String, Object>{};

    for (final rawUrl in defaultUrls) {
      final Uri parsed;
      try {
        parsed = pluginHttpUri(rawUrl, trim: true);
      } on FormatException catch (error) {
        failed[rawUrl] = error;
        continue;
      }
      if (parsed.scheme != 'https' || parsed.hasFragment) {
        failed[rawUrl] = const FormatException(
          'Default repository URL must use HTTPS without fragments',
        );
        continue;
      }
      final canonical = parsed.toString();
      if (seenDefaults.add(canonical)) {
        canonicalDefaults.add(canonical);
      }
    }

    if (canonicalDefaults.isEmpty) {
      return DefaultRepoSeedReport(
        failedUrls: Map.unmodifiable(failed),
      );
    }

    final existingSet = <String>{
      for (final raw in existingRepoUrls)
        if (raw.trim().isNotEmpty) DefaultExtensionRepos._canonicalUrl(raw),
    };

    final prefs = await prefsProvider();
    final seeded = _readSeededUrls(prefs);

    final subscribed = <String>[];
    final skippedAlreadySeeded = <String>[];
    final adoptedExisting = <String>[];

    for (final url in canonicalDefaults) {
      if (isCancelled?.call() == true) break;
      if (seeded.contains(url)) {
        skippedAlreadySeeded.add(url);
        continue;
      }
      if (existingSet.contains(url)) {
        adoptedExisting.add(url);
        seeded.add(url);
        await _persistSeededUrls(prefs, seeded);
        continue;
      }
      try {
        await subscribeRepository(url);
        subscribed.add(url);
        seeded.add(url);
        await _persistSeededUrls(prefs, seeded);
      } on Object catch (error) {
        failed[url] = error;
      }
    }

    return DefaultRepoSeedReport(
      subscribedUrls: List.unmodifiable(subscribed),
      skippedAlreadySeededUrls: List.unmodifiable(skippedAlreadySeeded),
      adoptedExistingUrls: List.unmodifiable(adoptedExisting),
      failedUrls: Map.unmodifiable(failed),
    );
  }

  Set<String> _readSeededUrls(SharedPreferences prefs) {
    final result = <String>{};
    final raw = prefs.get(DefaultExtensionRepos.seededUrlsStorageKey);
    if (raw is! List) return result;
    for (final item in raw) {
      if (item is! String) continue;
      final canonical = DefaultExtensionRepos._canonicalUrl(item);
      if (canonical.isNotEmpty) {
        result.add(canonical);
      }
    }
    return result;
  }

  Future<void> _persistSeededUrls(
    SharedPreferences prefs,
    Set<String> seeded,
  ) async {
    try {
      await prefs.setStringList(
        DefaultExtensionRepos.seededUrlsStorageKey,
        seeded.toList(growable: false),
      );
    } on Object {
      // Non-fatal: subscribeRepository has already persisted the repo itself,
      // and the next launch will adopt it and retry persisting the marker.
    }
  }
}
