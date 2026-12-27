import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../config/app_config.dart';
import '../platform/external_url_launcher.dart';

class AppReleaseAsset {
  final String name;
  final int size;
  final String downloadUrl;

  const AppReleaseAsset({
    required this.name,
    required this.size,
    required this.downloadUrl,
  });
}

class AppReleaseInfo {
  final String tagName;
  final String htmlUrl;
  final String body;
  final List<AppReleaseAsset> assets;

  const AppReleaseInfo({
    required this.tagName,
    required this.htmlUrl,
    required this.body,
    required this.assets,
  });

  static String _checkedUrl(String url) {
    if ((!url.startsWith('https://github.com/') &&
            !url.startsWith('https://objects.githubusercontent.com/')) ||
        !ExternalUrlLauncher.isHttpsUrl(url)) {
      throw const FormatException();
    }
    return url;
  }

  factory AppReleaseInfo.fromJson(Object? json) {
    if (json
        case {
          'tag_name': String tag,
          'html_url': String page,
          'assets': List items,
        }) {
      final body = json['body'];
      if (body != null && body is! String) throw const FormatException();
      final assets = <AppReleaseAsset>[];
      for (final item in items) {
        if (item
            case {
              'name': String name,
              'size': int size,
              'browser_download_url': String url,
            } when name.isNotEmpty && size >= 0) {
          assets.add(AppReleaseAsset(
            name: name,
            size: size,
            downloadUrl: _checkedUrl(url),
          ));
        } else {
          throw const FormatException();
        }
      }
      return AppReleaseInfo(
        tagName: tag,
        htmlUrl: _checkedUrl(page),
        body: (body as String?)?.trim() ?? '',
        assets: assets,
      );
    }
    throw const FormatException();
  }
}

enum AppUpdateCheckStatus { upToDate, updateAvailable, error }

class AppUpdateCheckResult {
  final AppUpdateCheckStatus status;
  final AppReleaseInfo? release;
  final String? errorMessage;

  const AppUpdateCheckResult(this.status, this.release) : errorMessage = null;

  const AppUpdateCheckResult.error(this.errorMessage)
      : status = AppUpdateCheckStatus.error,
        release = null;
}

class AppUpdateService {
  AppUpdateService({Dio? dio}) : _dio = dio ?? Dio();

  final Dio _dio;
  Future<AppUpdateCheckResult>? _inFlight;

  static final _version = RegExp(
    r'^v?(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)'
    r'(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?'
    r'(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$',
  );
  static final _numeric = RegExp(r'^\d+$');

  static List<String> _identifiers(String version) {
    final match = _version.firstMatch(version);
    if (match == null) throw const FormatException();
    final pre = match[4]?.split('.') ?? const <String>[];
    for (final id in pre) {
      if (id.length > 1 && id.startsWith('0') && _numeric.hasMatch(id)) {
        throw const FormatException();
      }
    }
    return [match[1]!, match[2]!, match[3]!, ...pre];
  }

  static int compareSemanticVersions(String a, String b) {
    final left = _identifiers(a);
    final right = _identifiers(b);
    for (var i = 0; i < left.length && i < right.length; i++) {
      final x = left[i];
      final y = right[i];
      if (x == y) continue;
      final xNumeric = _numeric.hasMatch(x);
      final yNumeric = _numeric.hasMatch(y);
      if (xNumeric != yNumeric) return xNumeric ? -1 : 1;
      // Numeric identifiers have no leading zeroes and no integer size limit.
      if (xNumeric && x.length != y.length) return x.length.compareTo(y.length);
      return x.compareTo(y);
    }
    if (left.length == 3 || right.length == 3) {
      return right.length.compareTo(left.length);
    }
    return left.length.compareTo(right.length);
  }

  static AppReleaseAsset? matchAssetForPlatform(
    List<AppReleaseAsset> assets,
    TargetPlatform platform,
  ) {
    final pattern = switch (platform) {
      TargetPlatform.android => RegExp(r'^cadence-.+-android-universal\.apk$'),
      TargetPlatform.windows => RegExp(r'^cadence-.+-windows-x64\.zip$'),
      _ => null,
    };
    if (pattern == null) return null;
    for (final asset in assets) {
      if (pattern.hasMatch(asset.name)) return asset;
    }
    return null;
  }

  Future<AppUpdateCheckResult> checkForUpdate() =>
      _inFlight ??= _check().whenComplete(() => _inFlight = null);

  Future<AppUpdateCheckResult> _check() async {
    try {
      // Keep error bodies as text so malformed JSON cannot mask HTTP status.
      final response = await _dio.get<dynamic>(
        AppConfig.githubReleasesLatestApiUrl,
        options: Options(
          connectTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 10),
          followRedirects: false,
          responseType: ResponseType.plain,
        ),
      );
      if (response.statusCode != 200) return _httpError(response.statusCode);
      final data = response.data;
      final release = AppReleaseInfo.fromJson(
        data is String ? jsonDecode(data) : data,
      );
      final newer =
          compareSemanticVersions(release.tagName, AppConfig.appVersion) > 0;
      return AppUpdateCheckResult(
        newer
            ? AppUpdateCheckStatus.updateAvailable
            : AppUpdateCheckStatus.upToDate,
        release,
      );
    } on FormatException {
      return const AppUpdateCheckResult.error('发布信息格式异常，请前往发布页查看。');
    } on DioException catch (error) {
      if (error.response != null) return _httpError(error.response!.statusCode);
      return AppUpdateCheckResult.error(switch (error.type) {
        DioExceptionType.connectionTimeout ||
        DioExceptionType.receiveTimeout ||
        DioExceptionType.sendTimeout ||
        DioExceptionType.transformTimeout =>
          '检查更新超时，请稍后重试。',
        DioExceptionType.badCertificate => '无法验证更新服务器的证书。',
        _ => '无法连接更新服务器，请检查网络后重试。',
      });
    }
  }

  static AppUpdateCheckResult _httpError(int? status) =>
      AppUpdateCheckResult.error(switch (status) {
        403 || 429 => 'GitHub 请求受限，请稍后重试或打开发布页。',
        404 => '未找到最新发布版本，请前往发布页查看。',
        _ => '更新服务暂时不可用，请稍后重试。',
      });
}
