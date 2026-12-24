import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../plugin/js_plugin_runtime.dart';
import '../plugin/plugin_models.dart';
import '../plugin/plugin_repository_service.dart';
import '../protocol/ws_models.dart';

/// Captures the selected repository before any history, plugin or player I/O.
class VideoSourceAuthorization {
  final SharedMediaDescriptor media;
  final PluginRepositoryService? repository;
  final LegacyVideoCatalog? catalog;
  final String repoUrl;
  final int? _generation;
  late final changes = Listenable.merge([
    repository,
    if (catalog case final Listenable listenable) listenable,
  ]);

  VideoSourceAuthorization._(
      this.media, this.repository, this.catalog, this.repoUrl)
      : _generation =
            repository?.registrationGeneration(repoUrl, media.pluginId);

  factory VideoSourceAuthorization(SharedMediaDescriptor media,
      PluginRepositoryService? repository, LegacyVideoCatalog? catalog) {
    final repo = media.repoUrl.isEmpty
        ? catalog?.legacyVideoSource(media.pluginId)?.repoUrl ?? ''
        : media.repoUrl;
    final canonical = repository == null ||
            repo.isEmpty ||
            repo == PluginManifest.localRepoUrl
        ? repo
        : pluginHttpUri(repo).toString();
    return VideoSourceAuthorization._(
        media, repository, media.repoUrl.isEmpty ? catalog : null, canonical);
  }

  bool get current {
    final source = catalog?.legacyVideoSource(media.pluginId);
    return (catalog == null || source == (repoUrl: repoUrl, enabled: true)) &&
        _generation ==
            repository?.registrationGeneration(repoUrl, media.pluginId);
  }

  Future<void> check() async {
    // The send-time catalog revision only guards the asynchronous lookup.
    await repository!.checkPlaybackAuthorization(media, videoCatalog: catalog);
  }
}

/// One episode, owned only by the current playback cycle.
class VideoStreamPrefetcher {
  final VideoSourceAuthorization authorization;
  SharedMediaDescriptor get media => authorization.media;
  PluginRepositoryService? get repository => authorization.repository;
  final void Function() invalidate;
  final _cancel = CancelToken();
  final _cancelled = Completer<void>();
  Timer? _expiry;
  JsPluginRuntime? _runtime;
  PlayStreamSource? _source;

  VideoStreamPrefetcher(this.authorization, this.invalidate);

  bool matches(SharedMediaDescriptor next, PluginRepositoryService? service) =>
      media.sameEpisode(next) && identical(repository, service) && current;

  bool get current => !_cancel.isCancelled && authorization.current;

  PlayStreamSource? get source => current ? _source : null;

  void _changed() {
    if (!current) invalidate();
  }

  Future<void> start(
      Future<PlayStreamSource> Function(SharedMediaDescriptor) resolve) {
    authorization.changes.addListener(_changed);
    return Future.any([_resolve(resolve), _cancelled.future]);
  }

  Future<void> _resolve(
      Future<PlayStreamSource> Function(SharedMediaDescriptor) resolve) async {
    try {
      final service = repository;
      if (service != null) {
        await authorization.check();
        if (!current) return;
      }
      final PlayStreamSource result;
      if (service == null || authorization.repoUrl.isEmpty) {
        result = await resolve(media);
      } else {
        // Own this runtime so cancellation also prevents subsequent script calls.
        final runtime = _runtime = await service.ensureInstalled(
            repoUrl: authorization.repoUrl, pluginId: media.pluginId);
        if (!current || (runtime.manifest!.nsfw && !service.showNsfw)) return;
        result = await runtime.getPlayUrl(media.epId,
            mediaId: media.mediaId, cancelToken: _cancel);
      }
      if (current) _source = result;
    } on Exception {
      // A speculative miss must leave normal foreground resolution available.
      _source = null;
    } on StateError {
      _source = null;
    } finally {
      _runtime?.dispose();
      _runtime = null;
      // Also bound retries after a miss when position events keep arriving.
      if (!_cancel.isCancelled) {
        _expiry = Timer(const Duration(seconds: 90), invalidate);
      }
    }
  }

  void cancel() {
    authorization.changes.removeListener(_changed);
    _expiry?.cancel();
    // Dispatch HTTP cancellation before releasing the prefetch waiter.
    _cancel.cancel();
    _cancelled.complete();
    _runtime?.dispose();
    _runtime = null;
    _source = null;
  }
}
