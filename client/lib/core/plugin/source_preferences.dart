import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Normalized language catalog & Chinese display names for 30+ BCP-47 tags.
class ExtensionLanguageCatalog {
  static const String allLanguagesSentinel = '__all__';
  static const Set<String> defaultEnabledLanguageKeys = {
    'zh',
    'all',
    'en',
    'ja',
  };

  static const Map<String, String> _displayNames = {
    'all': '多语言',
    'zh': '中文',
    'zh-Hans': '简体中文',
    'zh-Hant': '繁体中文',
    'en': '英语',
    'ja': '日语',
    'ko': '韩语',
    'fr': '法语',
    'es': '西班牙语',
    'es-419': '拉美西班牙语',
    'pt': '葡萄牙语',
    'pt-BR': '巴西葡萄牙语',
    'de': '德语',
    'it': '意大利语',
    'ru': '俄语',
    'ar': '阿拉伯语',
    'id': '印尼语',
    'th': '泰语',
    'vi': '越南语',
    'tr': '土耳其语',
    'pl': '波兰语',
    'uk': '乌克兰语',
    'nl': '荷兰语',
    'cs': '捷克语',
    'ro': '罗马尼亚语',
    'hu': '匈牙利语',
    'el': '希腊语',
    'he': '希伯来语',
    'hi': '印地语',
    'ms': '马来语',
    'fil': '菲律宾语',
    'tl': '塔加洛语',
    'my': '缅甸语',
    'fa': '波斯语',
    'sv': '瑞典语',
    'da': '丹麦语',
    'fi': '芬兰语',
    'no': '挪威语',
    'nb': '挪威语',
    'bg': '保加利亚语',
    'hr': '克罗地亚语',
    'sk': '斯洛伐克语',
    'sr': '塞尔维亚语',
    'ca': '加泰罗尼亚语',
    'mn': '蒙古语',
    'bn': '孟加拉语',
    'sw': '斯瓦希里语',
    'ta': '泰米尔语',
    'is': '冰岛语',
    'ur': '乌尔都语',
    'af': '南非荷兰语',
    'am': '阿姆哈拉语',
    'az': '阿塞拜疆语',
    'be': '白俄罗斯语',
    'bs': '波斯尼亚语',
    'cy': '威尔士语',
    'eo': '世界语',
    'et': '爱沙尼亚语',
    'eu': '巴斯克语',
    'ga': '爱尔兰语',
    'gl': '加利西亚语',
    'gu': '古吉拉特语',
    'ha': '豪萨语',
    'hy': '亚美尼亚语',
    'ig': '伊博语',
    'jv': '爪哇语',
    'ka': '格鲁吉亚语',
    'kk': '哈萨克语',
    'km': '高棉语',
    'kn': '卡纳达语',
    'ku': '库尔德语',
    'ky': '吉尔吉斯语',
    'la': '拉丁语',
    'lo': '老挝语',
    'lt': '立陶宛语',
    'lv': '拉脱维亚语',
    'mk': '马其顿语',
    'ml': '马拉雅拉姆语',
    'mr': '马拉地语',
    'mt': '马耳他语',
    'ne': '尼泊尔语',
    'nn': '挪威尼诺斯克语',
    'or': '奥里亚语',
    'pa': '旁遮普语',
    'ps': '普什图语',
    'si': '僧伽罗语',
    'sl': '斯洛文尼亚语',
    'so': '索马里语',
    'sq': '阿尔巴尼亚语',
    'su': '巽他语',
    'te': '泰卢固语',
    'tg': '塔吉克语',
    'tk': '土库曼语',
    'uz': '乌兹别克语',
    'xh': '科萨语',
    'yi': '意第绪语',
    'yo': '约鲁巴语',
    'zu': '祖鲁语',
    'yue': '粤语',
    'wuu': '吴语',
  };

  static final RegExp _asciiLettersOnly = RegExp(r'^[a-z]+$');

  /// Normalizes BCP-47 tags for grouping/filtering (e.g. `zh-Hans` -> `zh-Hans`,
  /// `en-US` -> `en`, `pt-BR` -> `pt-BR`, `ast-Latn-ES` -> `ast-Latn-ES`, empty -> `all`).
  static String normalizeTag(String rawLang) {
    final cleaned = rawLang.trim().replaceAll('_', '-');
    if (cleaned.isEmpty) return 'all';
    if (cleaned == allLanguagesSentinel) return allLanguagesSentinel;
    final lower = cleaned.toLowerCase();
    if (lower == 'all' || lower == 'multi') return 'all';
    if (lower == 'zh') return 'zh';
    if (lower == 'zh-hans' ||
        lower == 'zh-cn' ||
        lower == 'zh-sg' ||
        lower.startsWith('zh-hans-')) {
      return 'zh-Hans';
    }
    if (lower == 'zh-hant' ||
        lower == 'zh-tw' ||
        lower == 'zh-hk' ||
        lower == 'zh-mo' ||
        lower.startsWith('zh-hant-')) {
      return 'zh-Hant';
    }
    if (lower == 'jp' || lower == 'ja' || lower.startsWith('ja-')) {
      return 'ja';
    }
    if (lower == 'pt-br' || lower.startsWith('pt-br-')) {
      return 'pt-BR';
    }
    if (lower == 'es-419' || lower.startsWith('es-419-')) {
      return 'es-419';
    }
    if (lower == 'en' || lower.startsWith('en-')) {
      return 'en';
    }
    if (lower == 'ko' || lower.startsWith('ko-')) {
      return 'ko';
    }
    final parts = lower.split('-').where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return 'all';
    if (parts.length == 1) return parts.first;
    final primary = parts.first;
    if (_displayNames.containsKey(primary)) {
      return primary;
    }
    final formatted = <String>[primary];
    var afterSingleton = false;
    for (var i = 1; i < parts.length; i++) {
      final subtag = parts[i];
      if (afterSingleton) {
        formatted.add(subtag);
        continue;
      }
      if (subtag.length == 1) {
        afterSingleton = true;
        formatted.add(subtag);
      } else if (subtag.length == 4 && _asciiLettersOnly.hasMatch(subtag)) {
        formatted.add('${subtag[0].toUpperCase()}${subtag.substring(1)}');
      } else if (subtag.length == 2 && _asciiLettersOnly.hasMatch(subtag)) {
        formatted.add(subtag.toUpperCase());
      } else {
        formatted.add(subtag);
      }
    }
    return formatted.join('-');
  }

  /// Broad language bucket key used by default presets (`zh-Hans`/`zh-Hant` -> `zh`).
  static String broadGroupKey(String rawLang) {
    final normalized = normalizeTag(rawLang);
    if (normalized == allLanguagesSentinel) return allLanguagesSentinel;
    if (normalized == 'zh' ||
        normalized == 'zh-Hans' ||
        normalized == 'zh-Hant') {
      return 'zh';
    }
    final dash = normalized.indexOf('-');
    if (dash > 0) {
      return normalized.substring(0, dash).toLowerCase();
    }
    return normalized;
  }

  /// Human-readable Chinese label (e.g. `zh-Hans` -> `简体中文`, `zh-Hant` -> `繁体中文`,
  /// `zh` -> `中文`, `all` -> `多语言`, `en` -> `英语`, `ja` -> `日语`, `ko` -> `韩语`).
  /// Never exposes raw BCP-47 uppercase codes; falls back to `'其他语言'` while
  /// [normalizeTag] preserves the exact filter key.
  static String displayName(String rawLang) {
    final normalized = normalizeTag(rawLang);
    final direct = _displayNames[normalized];
    if (direct != null) return direct;
    final broad = _displayNames[broadGroupKey(normalized)];
    if (broad != null) return broad;
    return '其他语言';
  }

  /// Short micro-badge text (e.g. `中文` / `简中` / `繁中` / `多语言` / `EN` / `JA` / `KO`).
  static String shortBadgeLabel(String rawLang) {
    final normalized = normalizeTag(rawLang);
    return switch (normalized) {
      'all' => '多语言',
      'zh' => '中文',
      'zh-Hans' => '简中',
      'zh-Hant' => '繁中',
      _ => normalized.toUpperCase(),
    };
  }

  static final RegExp _optionalLangControlChars = RegExp(
    r'[\x00-\x1f\x7f\u00A0\u1680\u2000-\u200B\u2028\u2029\u202F\u205F\u3000\uFEFF]',
  );
  static final RegExp _optionalLangTagPattern = RegExp(
    r'^[A-Za-z]{2,8}(?:[-_][A-Za-z0-9]{1,8})*$',
  );

  /// Mihon-style concise badge label:
  /// `zh`->`中文`, `zh-Hans`->`简中`, `zh-Hant`->`繁中`, `ja`->`日本語`,
  /// `en`->`English`, `ko`->`한국어`, `all`->`多语言`, others -> `displayName(tag)`.
  static String mihonBadgeLabel(String rawLang) {
    final normalized = normalizeTag(rawLang);
    return switch (normalized) {
      allLanguagesSentinel || 'all' => '多语言',
      'zh' => '中文',
      'zh-Hans' => '简中',
      'zh-Hant' => '繁中',
      'ja' => '日本語',
      'en' => 'English',
      'ko' => '한국어',
      _ => displayName(normalized),
    };
  }

  /// Strictly validates an optional BCP-47-like language field from third-party
  /// manifests (`guoapp` / v1). Returns `null` if null/empty, normalized tag if
  /// valid, or throws [FormatException] on non-string / control chars / illegal
  /// syntax.
  static String? tryNormalizeOptionalTag(Object? raw) {
    if (raw == null) return null;
    if (raw is! String || _optionalLangControlChars.hasMatch(raw)) {
      throw const FormatException('Invalid language tag');
    }
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.length > 35 || !_optionalLangTagPattern.hasMatch(trimmed)) {
      throw const FormatException('Invalid language tag');
    }
    return normalizeTag(trimmed);
  }

  /// Stable Mihon-style sort rank prioritizing Chinese -> Multi -> EN -> JA -> KO -> alpha.
  static int sortRank(String rawLang) {
    final normalized = normalizeTag(rawLang);
    return switch (normalized) {
      'zh' => 0,
      'zh-Hans' => 1,
      'zh-Hant' => 2,
      'all' => 3,
      'en' => 4,
      'ja' => 5,
      'ko' => 6,
      _ => 100,
    };
  }

  static int compareLangs(String a, String b) {
    final rankCmp = sortRank(a).compareTo(sortRank(b));
    if (rankCmp != 0) return rankCmp;
    return normalizeTag(a)
        .toLowerCase()
        .compareTo(normalizeTag(b).toLowerCase());
  }

  /// Matches [rawLang] against persisted [enabledKeys].
  /// Supports `allLanguagesSentinel`, exact tags (`zh-Hans`), and broad keys (`zh`).
  static bool matchesSelection(String rawLang, Set<String> enabledKeys) {
    if (enabledKeys.isEmpty) return false;
    if (enabledKeys.contains(allLanguagesSentinel)) return true;
    final normalized = normalizeTag(rawLang);
    final broad = broadGroupKey(normalized);
    for (final rawKey in enabledKeys) {
      if (rawKey == allLanguagesSentinel) return true;
      final key = normalizeTag(rawKey);
      if (key == normalized || key == broad) return true;
    }
    return false;
  }
}

@immutable
class LastUsedSourceRecord {
  final String repoUrl;
  final String pluginId;
  final int usedAtMs;

  const LastUsedSourceRecord({
    required this.repoUrl,
    required this.pluginId,
    required this.usedAtMs,
  });

  String get key => '$repoUrl::$pluginId';

  factory LastUsedSourceRecord.fromJson(Map<String, dynamic> json) {
    final repoUrl = json['repo_url'];
    final pluginId = json['plugin_id'];
    final usedAtMs = json['used_at_ms'];
    if (repoUrl is! String ||
        pluginId is! String ||
        pluginId.trim().isEmpty ||
        usedAtMs is! num) {
      throw const FormatException('Invalid last used source record');
    }
    return LastUsedSourceRecord(
      repoUrl: repoUrl,
      pluginId: pluginId,
      usedAtMs: usedAtMs.toInt(),
    );
  }

  Map<String, dynamic> toJson() => {
        'repo_url': repoUrl,
        'plugin_id': pluginId,
        'used_at_ms': usedAtMs,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LastUsedSourceRecord &&
          other.repoUrl == repoUrl &&
          other.pluginId == pluginId &&
          other.usedAtMs == usedAtMs;

  @override
  int get hashCode => Object.hash(repoUrl, pluginId, usedAtMs);
}

enum GlobalSearchScope { all, pinnedOnly }

class SourcePreferencesController extends ChangeNotifier {
  static const String pinnedStorageKey = 'cadence_source_pinned_v1';
  static const String lastUsedStorageKey = 'cadence_source_last_used_v1';
  static const String enabledLanguagesStorageKey =
      'cadence_enabled_languages_v1';
  static const String globalSearchPrefsStorageKey =
      'cadence_global_search_prefs_v1';

  final Future<SharedPreferences> Function() _prefsProvider;
  final int Function() _nowMs;

  bool _loaded = false;
  final LinkedHashSet<String> _pinnedSourceKeys = LinkedHashSet<String>();
  LastUsedSourceRecord? _lastUsedSource;
  Set<String> _enabledLanguageKeys =
      Set<String>.from(ExtensionLanguageCatalog.defaultEnabledLanguageKeys);
  GlobalSearchScope _globalSearchScope = GlobalSearchScope.all;
  bool _globalSearchOnlyHasResults = false;

  SourcePreferencesController({
    Future<SharedPreferences> Function()? prefsProvider,
    int Function()? nowMs,
  })  : _prefsProvider = prefsProvider ?? SharedPreferences.getInstance,
        _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  static String sourceKey(String repoUrl, String pluginId) =>
      '$repoUrl::$pluginId';

  bool get isLoaded => _loaded;
  Set<String> get pinnedSourceKeys => Set.unmodifiable(_pinnedSourceKeys);
  LastUsedSourceRecord? get lastUsedSource => _lastUsedSource;
  Set<String> get enabledLanguageKeys => Set.unmodifiable(_enabledLanguageKeys);
  bool get isAllLanguagesEnabled => _enabledLanguageKeys
      .contains(ExtensionLanguageCatalog.allLanguagesSentinel);
  GlobalSearchScope get globalSearchScope => _globalSearchScope;
  bool get globalSearchOnlyHasResults => _globalSearchOnlyHasResults;

  Future<void> load() async {
    final prefs = await _prefsProvider();

    _pinnedSourceKeys.clear();
    try {
      final rawPinned = prefs.getStringList(pinnedStorageKey);
      if (rawPinned != null) {
        for (final entry in rawPinned) {
          if (entry.contains('::') && entry.trim().isNotEmpty) {
            _pinnedSourceKeys.add(entry);
          }
        }
      }
    } catch (_) {
      _pinnedSourceKeys.clear();
    }

    _lastUsedSource = null;
    try {
      final rawLastUsed = prefs.getString(lastUsedStorageKey);
      if (rawLastUsed != null && rawLastUsed.isNotEmpty) {
        final decoded = jsonDecode(rawLastUsed);
        if (decoded is Map<String, dynamic>) {
          _lastUsedSource = LastUsedSourceRecord.fromJson(decoded);
        } else if (decoded is Map) {
          _lastUsedSource = LastUsedSourceRecord.fromJson(
            Map<String, dynamic>.from(decoded),
          );
        }
      }
    } catch (_) {
      _lastUsedSource = null;
    }

    _enabledLanguageKeys =
        Set<String>.from(ExtensionLanguageCatalog.defaultEnabledLanguageKeys);
    try {
      final rawLangs = prefs.getStringList(enabledLanguagesStorageKey);
      if (rawLangs != null) {
        final normalized = <String>{};
        for (final tag in rawLangs) {
          if (tag == ExtensionLanguageCatalog.allLanguagesSentinel) {
            normalized
              ..clear()
              ..add(ExtensionLanguageCatalog.allLanguagesSentinel);
            break;
          }
          if (tag.trim().isNotEmpty) {
            normalized.add(ExtensionLanguageCatalog.normalizeTag(tag));
          }
        }
        _enabledLanguageKeys = normalized;
      }
    } catch (_) {
      _enabledLanguageKeys =
          Set<String>.from(ExtensionLanguageCatalog.defaultEnabledLanguageKeys);
    }

    _globalSearchScope = GlobalSearchScope.all;
    _globalSearchOnlyHasResults = false;
    try {
      final rawSearch = prefs.getString(globalSearchPrefsStorageKey);
      if (rawSearch != null && rawSearch.isNotEmpty) {
        final decoded = jsonDecode(rawSearch);
        if (decoded is Map) {
          final scopeValue = decoded['scope'];
          if (scopeValue == 'pinnedOnly') {
            _globalSearchScope = GlobalSearchScope.pinnedOnly;
          }
          final onlyResults = decoded['only_has_results'];
          if (onlyResults is bool) {
            _globalSearchOnlyHasResults = onlyResults;
          }
        }
      }
    } catch (_) {
      _globalSearchScope = GlobalSearchScope.all;
      _globalSearchOnlyHasResults = false;
    }

    _loaded = true;
    notifyListeners();
  }

  bool isPinned(String repoUrl, String pluginId) =>
      _pinnedSourceKeys.contains(sourceKey(repoUrl, pluginId));

  Future<void> togglePin(String repoUrl, String pluginId) =>
      setPinned(repoUrl, pluginId, !isPinned(repoUrl, pluginId));

  Future<void> setPinned(String repoUrl, String pluginId, bool pinned) async {
    final key = sourceKey(repoUrl, pluginId);
    final changed = pinned
        ? _pinnedSourceKeys.add(key)
        : _pinnedSourceKeys.remove(key);
    if (!changed) return;
    notifyListeners();
    await _persistPinned();
  }

  Future<void> recordLastUsed(String repoUrl, String pluginId) async {
    final next = LastUsedSourceRecord(
      repoUrl: repoUrl,
      pluginId: pluginId,
      usedAtMs: _nowMs(),
    );
    _lastUsedSource = next;
    notifyListeners();
    final prefs = await _prefsProvider();
    await prefs.setString(lastUsedStorageKey, jsonEncode(next.toJson()));
  }

  Future<void> clearLastUsedIf(
    bool Function(LastUsedSourceRecord) predicate,
  ) async {
    final current = _lastUsedSource;
    if (current == null || !predicate(current)) return;
    _lastUsedSource = null;
    notifyListeners();
    final prefs = await _prefsProvider();
    await prefs.remove(lastUsedStorageKey);
  }

  Future<void> removeByRepo(String repoUrl) async {
    final prefix = '$repoUrl::';
    final beforePinned = _pinnedSourceKeys.length;
    _pinnedSourceKeys.removeWhere((k) => k.startsWith(prefix));
    final pinnedChanged = _pinnedSourceKeys.length != beforePinned;

    final lastUsedChanged = _lastUsedSource?.repoUrl == repoUrl;
    if (lastUsedChanged) {
      _lastUsedSource = null;
    }

    if (!pinnedChanged && !lastUsedChanged) return;
    notifyListeners();
    if (pinnedChanged) {
      await _persistPinned();
    }
    if (lastUsedChanged) {
      final prefs = await _prefsProvider();
      await prefs.remove(lastUsedStorageKey);
    }
  }

  Future<void> removeBySource(String repoUrl, String pluginId) async {
    final key = sourceKey(repoUrl, pluginId);
    final pinnedChanged = _pinnedSourceKeys.remove(key);
    final lastUsedChanged = _lastUsedSource?.key == key;
    if (lastUsedChanged) {
      _lastUsedSource = null;
    }

    if (!pinnedChanged && !lastUsedChanged) return;
    notifyListeners();
    if (pinnedChanged) {
      await _persistPinned();
    }
    if (lastUsedChanged) {
      final prefs = await _prefsProvider();
      await prefs.remove(lastUsedStorageKey);
    }
  }

  Future<void> setEnabledLanguageKeys(Set<String> keys) async {
    final normalized = <String>{};
    if (keys.contains(ExtensionLanguageCatalog.allLanguagesSentinel)) {
      normalized.add(ExtensionLanguageCatalog.allLanguagesSentinel);
    } else {
      for (final tag in keys) {
        if (tag.trim().isNotEmpty) {
          normalized.add(ExtensionLanguageCatalog.normalizeTag(tag));
        }
      }
    }
    if (setEquals(_enabledLanguageKeys, normalized)) return;
    _enabledLanguageKeys = normalized;
    notifyListeners();
    await _persistEnabledLanguages();
  }

  Future<void> toggleLanguageKey(
    String langKey, {
    required Iterable<String> allAvailableKeys,
  }) async {
    final target = ExtensionLanguageCatalog.normalizeTag(langKey);
    final available = <String>{
      for (final key in allAvailableKeys)
        if (key.trim().isNotEmpty &&
            key != ExtensionLanguageCatalog.allLanguagesSentinel)
          ExtensionLanguageCatalog.normalizeTag(key),
      target,
    };

    if (isAllLanguagesEnabled) {
      final next = Set<String>.from(available)..remove(target);
      if (target == 'zh') {
        next.removeWhere(
          (k) => ExtensionLanguageCatalog.broadGroupKey(k) == 'zh',
        );
      }
      await setEnabledLanguageKeys(next);
      return;
    }

    final next = Set<String>.from(_enabledLanguageKeys);
    if (next.contains(target)) {
      next.remove(target);
    } else {
      final broad = ExtensionLanguageCatalog.broadGroupKey(target);
      if (broad != target && next.contains(broad)) {
        next.remove(broad);
        for (final key in available) {
          if (key != target &&
              ExtensionLanguageCatalog.broadGroupKey(key) == broad) {
            next.add(key);
          }
        }
      } else {
        next.add(target);
      }
    }
    await setEnabledLanguageKeys(next);
  }

  Future<void> selectAllLanguages() => setEnabledLanguageKeys(
        const {ExtensionLanguageCatalog.allLanguagesSentinel},
      );

  Future<void> resetLanguagesToDefault() => setEnabledLanguageKeys(
        ExtensionLanguageCatalog.defaultEnabledLanguageKeys,
      );

  Future<void> setGlobalSearchScope(GlobalSearchScope scope) async {
    if (_globalSearchScope == scope) return;
    _globalSearchScope = scope;
    notifyListeners();
    await _persistGlobalSearchPrefs();
  }

  Future<void> setGlobalSearchOnlyHasResults(bool value) async {
    if (_globalSearchOnlyHasResults == value) return;
    _globalSearchOnlyHasResults = value;
    notifyListeners();
    await _persistGlobalSearchPrefs();
  }

  Future<void> _persistPinned() async {
    final prefs = await _prefsProvider();
    await prefs.setStringList(pinnedStorageKey, _pinnedSourceKeys.toList());
  }

  Future<void> _persistEnabledLanguages() async {
    final prefs = await _prefsProvider();
    final sorted = _enabledLanguageKeys.toList()
      ..sort(ExtensionLanguageCatalog.compareLangs);
    await prefs.setStringList(enabledLanguagesStorageKey, sorted);
  }

  Future<void> _persistGlobalSearchPrefs() async {
    final prefs = await _prefsProvider();
    await prefs.setString(
      globalSearchPrefsStorageKey,
      jsonEncode({
        'scope': _globalSearchScope == GlobalSearchScope.pinnedOnly
            ? 'pinnedOnly'
            : 'all',
        'only_has_results': _globalSearchOnlyHasResults,
      }),
    );
  }
}
