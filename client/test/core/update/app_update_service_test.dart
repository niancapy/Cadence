import 'dart:convert';

import 'package:cadence_client/core/config/app_config.dart';
import 'package:cadence_client/core/update/app_update_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

const _page = 'https://github.com/niancapy/Cadence/releases/tag/v0.5.0';
const _apk = 'cadence-v0.5.0-android-universal.apk';
const _zip = 'cadence-v0.5.0-windows-x64.zip';

Map<String, Object> _release({
  String tag = 'v999.0.0',
  String page = _page,
  String download = 'https://objects.githubusercontent.com/download',
}) =>
    {
      'tag_name': tag,
      'html_url': page,
      'body': '更新说明',
      'assets': [
        for (final name in [
          'SHA256SUMS.txt',
          'cadence-v1-android-arm.apk',
          _apk,
          _zip
        ])
          {'name': name, 'size': 100, 'browser_download_url': download},
      ],
    };

class _Adapter implements HttpClientAdapter {
  final ResponseBody Function(RequestOptions) respond;
  _Adapter(this.respond);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async =>
      respond(options);

  @override
  void close({bool force = false}) {}
}

AppUpdateService _service(
  Object data, {
  int status = 200,
  DioExceptionType? failure,
  void Function(RequestOptions)? onRequest,
}) {
  final dio = Dio();
  dio.httpClientAdapter = _Adapter((options) {
    onRequest?.call(options);
    if (failure != null) {
      throw DioException(
        requestOptions: options,
        type: failure,
        message: 'private network details',
      );
    }
    return ResponseBody.fromString(
      data is String ? data : jsonEncode(data),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType]
      },
    );
  });
  return AppUpdateService(dio: dio);
}

void main() {
  const compare = AppUpdateService.compareSemanticVersions;

  test('SemVer precedence, optional v, build metadata and unbounded numbers',
      () {
    expect(compare('v0.4.0', 'v0.4.0'), 0);
    expect(compare('v0.4.0+2', '0.4.0'), 0);
    expect(compare('1.0.0-rc.1+001', 'v1.0.0-rc.1+build.5'), 0);
    const versions = [
      'v0.4.0',
      'v0.4.1',
      'v0.5.0-rc.1',
      'v0.5.0',
      'v0.9.9',
      '1.0.0-0',
      '1.0.0-99999999999999999999',
      '1.0.0-100000000000000000000',
      '1.0.0-01a',
      '1.0.0-A',
      '1.0.0-alpha',
      '1.0.0-alpha.1',
      '1.0.0-alpha.beta',
      '1.0.0-beta',
      '1.0.0-beta.2',
      '1.0.0-beta.11',
      '1.0.0-rc.1',
      'v1.0.0',
      '10.0.0',
      '100000000000000000000.0.0',
    ];
    for (var i = 0; i < versions.length; i++) {
      for (final other in versions.skip(i + 1)) {
        expect(compare(versions[i], other), isNegative);
        expect(compare(other, versions[i]), isPositive);
      }
    }
  });

  test('rejects malformed core, pre-release and build identifiers', () {
    for (final invalid in [
      '',
      'vv1.2.3',
      '1.0',
      '1.2.3.4',
      '01.2.3',
      '0.02.3',
      '1.2.03',
      '1.0.0-',
      '1.0.0-01',
      '1.0.0-x.00',
      '1.0.0-a..b',
      '1.0.0-a_b',
      '1.0.0+',
      '1.0.0+abc.',
      '1.0.0+x+y',
      '1.0.0\n',
    ]) {
      expect(() => compare(invalid, '1.0.0'), throwsFormatException,
          reason: invalid);
    }
  });

  test('matches official packages only, falling back to the release page',
      () async {
    final result = await _service(jsonEncode(_release())).checkForUpdate();
    expect(result.status, AppUpdateCheckStatus.updateAvailable);
    final release = result.release!;
    final assets = release.assets;
    const match = AppUpdateService.matchAssetForPlatform;
    expect(match(assets, TargetPlatform.android)?.name, _apk);
    expect(match(assets, TargetPlatform.windows)?.name, _zip);
    expect(match(assets.take(2).toList(), TargetPlatform.android), isNull);
    expect(match(assets, TargetPlatform.iOS), isNull);
    expect(release.htmlUrl, _page);
  });

  test('rejects unsafe download and page URLs before exposing the release',
      () async {
    for (final url in [
      'http://github.com/a',
      'https://github.com.evil.example/a',
      'https://evil.example/github.com/',
      'https://github.com@evil.example/a',
      'https://user@github.com/a',
      'https://@github.com/a',
      'https://github.com:444/a',
      'https://github.com\\@evil.example/a',
      'https://github.com/a\nb',
      'https://github.com/a%0Db',
      'https://objects.githubusercontent.com/a\x7f',
    ]) {
      for (final data in [_release(page: url), _release(download: url)]) {
        final result = await _service(data).checkForUpdate();
        expect(result.status, AppUpdateCheckStatus.error, reason: url);
        expect(result.release, isNull);
        expect(result.errorMessage, isNot(contains(url)));
      }
    }
  });

  test('sanitizes network, timeout, HTTP and malformed response errors',
      () async {
    Future<void> expectError(AppUpdateService service, String hint) async {
      final result = await service.checkForUpdate();
      expect(result.status, AppUpdateCheckStatus.error);
      expect(result.errorMessage, contains(hint));
      expect(result.errorMessage, isNot(contains('private')));
    }

    await expectError(
        _service('', failure: DioExceptionType.connectionError), '网络');
    for (final timeout in [
      DioExceptionType.connectionTimeout,
      DioExceptionType.receiveTimeout
    ]) {
      await expectError(_service('', failure: timeout), '超时');
    }
    for (final status in [403, 429]) {
      await expectError(_service('private', status: status), '请求受限');
    }
    await expectError(_service('private', status: 404), '未找到');
    await expectError(_service('private', status: 500), '暂时不可用');
    for (final data in [
      '{private',
      '[]',
      {},
      _release(tag: 'private'),
      {
        ..._release(),
        'assets': [42]
      },
      {..._release(), 'body': 42},
    ]) {
      await expectError(_service(data), '格式异常');
    }
  });

  test('double taps share one request, completion allows a fresh check',
      () async {
    final requests = <RequestOptions>[];
    final service = _service(_release(tag: AppConfig.displayVersion),
        onRequest: requests.add);
    final first = service.checkForUpdate();
    expect(service.checkForUpdate(), same(first));
    expect((await first).status, AppUpdateCheckStatus.upToDate);
    final request = requests.single;
    expect(request.uri.toString(), AppConfig.githubReleasesLatestApiUrl);
    expect(request.connectTimeout, const Duration(seconds: 8));
    expect(request.receiveTimeout, const Duration(seconds: 10));
    expect(request.followRedirects, isFalse);
    expect(request.responseType, ResponseType.plain);
    await service.checkForUpdate();
    expect(requests, hasLength(2));
    final older = await _service(_release(tag: '0.0.0')).checkForUpdate();
    expect(older.status, AppUpdateCheckStatus.upToDate);
  });
}
