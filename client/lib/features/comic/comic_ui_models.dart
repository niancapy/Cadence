import '../../core/comic/comic_models.dart'
    show ComicPageLoadPhase, ComicPageLoadState, ComicPaperPreset;
import '../../core/plugin/plugin_image_transform.dart';
import '../../core/plugin/plugin_models.dart'
    show ComicChapter, inheritedCoverTransform;
import '../../core/protocol/ws_models.dart';
import '../../theme/cadence_theme.dart' show ComicPaperTheme;
import '../../theme/material_compat.dart';

extension ComicPaperThemePresetMapper on ComicPaperTheme {
  ComicPaperPreset toPreset() => switch (this) {
        ComicPaperTheme.followTheme => ComicPaperPreset.followTheme,
        ComicPaperTheme.pureWhite => ComicPaperPreset.pureWhite,
        ComicPaperTheme.warmSepia => ComicPaperPreset.warmSepia,
        ComicPaperTheme.pureBlack => ComicPaperPreset.pureBlack,
      };

  static ComicPaperTheme fromPreset(ComicPaperPreset preset) => switch (preset) {
        ComicPaperPreset.followTheme => ComicPaperTheme.followTheme,
        ComicPaperPreset.pureWhite => ComicPaperTheme.pureWhite,
        ComicPaperPreset.warmSepia => ComicPaperTheme.warmSepia,
        ComicPaperPreset.pureBlack => ComicPaperTheme.pureBlack,
      };
}

/// Supported layout modes for the Cadence comic reader.
enum ComicReadingMode {
  webtoon,
  singlePage,
  doublePage;

  String get label => switch (this) {
        ComicReadingMode.webtoon => '条漫',
        ComicReadingMode.singlePage => '单页',
        ComicReadingMode.doublePage => '双页',
      };

  String get fullLabel => switch (this) {
        ComicReadingMode.webtoon => '条漫模式',
        ComicReadingMode.singlePage => '单页翻页',
        ComicReadingMode.doublePage => '双页对开',
      };
}

/// Horizontal page turn direction for paginated modes.
enum ComicReadingDirection {
  ltr,
  rtl;

  String get label => switch (this) {
        ComicReadingDirection.ltr => '从左到右',
        ComicReadingDirection.rtl => '从右到左（日漫）',
      };
}

/// Co-read synchronization mode inside a Duo or Party comic room.
enum ComicFollowMode {
  viewportFollow,
  freeRead;

  String labelFor(SessionMode sessionMode) => switch (this) {
        ComicFollowMode.viewportFollow =>
          sessionMode == SessionMode.partyRoom ? '领读跟随' : '视口跟随',
        ComicFollowMode.freeRead => '自由翻页',
      };
}

/// Visibility filter for pinned storyboard bubbles in co-read mode.
enum ComicBubbleFilter {
  all,
  hostOnly,
  hidden;

  String get label => switch (this) {
        ComicBubbleFilter.all => '全部气泡',
        ComicBubbleFilter.hostOnly => '仅看房主',
        ComicBubbleFilter.hidden => '隐藏气泡',
      };

  ComicBubbleFilter get next => switch (this) {
        ComicBubbleFilter.all => ComicBubbleFilter.hostOnly,
        ComicBubbleFilter.hostOnly => ComicBubbleFilter.hidden,
        ComicBubbleFilter.hidden => ComicBubbleFilter.all,
      };
}

/// Stable chapter metadata aligned with Track B `ComicChapter` DTO.
@immutable
class ComicChapterItem {
  final String chapterId;
  final String title;
  final int index;
  final int? pageCount;

  /// Optional Unix timestamp in milliseconds. When null, UI omits the date
  /// cleanly without placeholders or dangling separators.
  final int? updatedAtMs;

  const ComicChapterItem({
    required this.chapterId,
    required this.title,
    required this.index,
    this.pageCount,
    this.updatedAtMs,
  });

  static final RegExp _bareNumberPattern = RegExp(
    r'^[0-9０-９]+(?:[.．][0-9０-９]+)?(?:\s*[-–—~～]\s*[0-9０-９]+(?:[.．][0-9０-９]+)?)?$',
  );
  static final RegExp _hasChapterNumberPattern = RegExp(
    r'(?:'
    r'第\s*(?:[0-9０-９]+(?:[.．][0-9０-９]+)?|[一二三四五六七八九十百千万萬零〇两兩]+)(?:\s*[-–—~～至到、,，和与與&]\s*(?:第\s*)?(?:[0-9０-９]+(?:[.．][0-9０-９]+)?|[一二三四五六七八九十百千万萬零〇两兩]+))*\s*(?:话|話|章|卷|回|节|節|集|部|篇|幕|期|册|冊|折|季|弹|彈)'
    r'|^[0-9０-９]+(?:[.．][0-9０-９]+)?(?:\s*[-–—~～至到、,，和与與&]\s*[0-9０-９]+(?:[.．][0-9０-９]+)?)*\s*(?:话|話|章|卷|回|节|節|集|部|篇|幕|期|册|冊|折|季|弹|彈|番外|[.、:：\-\s])'
    r'|^(?:[\[【(（]\s*)?(?:番外|序章|序幕|楔子|特别篇|特別篇|特典|后记|後記|尾声|尾聲|附录|附錄|预告|預告|单话|單話|单章|單章|全一话|全一話|短篇|加更|彩蛋|通知|公告)'
    r'|^(?:ch(?:apter)?|ep(?:isode)?|vol(?:ume)?|part|page|no|prolog(?:ue)?|epilog(?:ue)?|extra|special|omake|bonus|oneshot|one[\s-]?shot)\b'
    r'|^#\s*[0-9０-９]'
    r')',
    caseSensitive: false,
  );

  /// User-facing chapter label formatted for clear, consistent readability:
  /// - Blank titles fall back to `第 N 话`
  /// - Bare numeric/range titles (e.g. `1`, `8-12` from zerobyw) render as `第 1 话` / `第 8-12 话`
  /// - Titles already carrying chapter/volume numbering or special chapter
  ///   prefixes (e.g. `9节`, `第１话`, `番外：雨夜`, `序章 陨落`, `Prologue`)
  ///   render verbatim without duplication
  /// - Title-only labels without numbering (including phrases like `第一场雪`)
  ///   render as `第 N 话 · <title>`
  String get displayTitle {
    final trimmed = title.trim();
    final ordinal = index >= 0 ? index + 1 : 1;
    if (trimmed.isEmpty) {
      return '第 $ordinal 话';
    }
    if (_bareNumberPattern.hasMatch(trimmed)) {
      return '第 $trimmed 话';
    }
    if (_hasChapterNumberPattern.hasMatch(trimmed)) {
      return trimmed;
    }
    return '第 $ordinal 话 · $trimmed';
  }

  /// Resolves per-chapter display titles for a comic catalog, preserving each
  /// chapter's distinguishable trimmed raw title when two or more distinct
  /// source titles collide after formatting (e.g. `"1"` and `"第 1 话"` both
  /// formatting to `"第 1 话"`).
  static Map<String, String> resolveDisplayTitles(
    Iterable<ComicChapterItem> chapters,
  ) {
    final grouped = <String, List<ComicChapterItem>>{};
    for (final chapter in chapters) {
      grouped
          .putIfAbsent(chapter.displayTitle, () => <ComicChapterItem>[])
          .add(chapter);
    }
    final resolved = <String, String>{};
    for (final entry in grouped.entries) {
      final formatted = entry.key;
      final group = entry.value;
      if (group.length <= 1) {
        resolved[group.first.chapterId] = formatted;
        continue;
      }
      final candidates = <String>{
        for (final chapter in group)
          chapter.title.trim().isNotEmpty ? chapter.title.trim() : formatted,
      };
      final preserveRaw = candidates.length > 1;
      for (final chapter in group) {
        final trimmed = chapter.title.trim();
        resolved[chapter.chapterId] =
            preserveRaw && trimmed.isNotEmpty ? trimmed : formatted;
      }
    }
    return resolved;
  }

  /// Formats [updatedAtMs] as `YYYY-MM-DD`, returning null when omitted.
  String? get formattedUpdatedAt {
    final ms = updatedAtMs;
    if (ms == null || ms <= 0 || ms > ComicChapter.maxTimestampMs) return null;
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    final month = dt.month.toString().padLeft(2, '0');
    final day = dt.day.toString().padLeft(2, '0');
    return '${dt.year}-$month-$day';
  }
}

/// Immutable comic entry for bookshelf, discovery search, detail, and resume.
@immutable
class ComicShelfEntry {
  final String pluginId;
  final String repoUrl;
  final String mediaId;
  final String title;
  final String author;
  final String statusText;
  final String description;
  final List<String> tags;
  final String coverUrl;
  /// Local-only HTTP headers for cover image loading (Red Line 6).
  /// Never persisted or transmitted in room sync payloads.
  final Map<String, String> coverHeaders;
  final PluginImageTransform? coverTransform;
  final int coverSeed;
  final ComicReadingMode defaultMode;
  final List<ComicChapterItem> chapters;

  /// Single source of truth for per-chapter read status (`read_chapter_ids`).
  final Set<String> readChapterIds;

  final String? lastChapterId;
  final int lastPageIndex;
  final int lastPageTotal;
  final double lastViewportRatio;
  final int lastReadAtMs;
  final bool isFavorited;
  final String sourceLabel;

  const ComicShelfEntry({
    required this.pluginId,
    required this.repoUrl,
    required this.mediaId,
    required this.title,
    this.author = '',
    this.statusText = '连载中',
    this.description = '',
    this.tags = const [],
    this.coverUrl = '',
    this.coverHeaders = const {},
    this.coverTransform,
    this.coverSeed = 0,
    this.defaultMode = ComicReadingMode.webtoon,
    this.chapters = const [],
    this.readChapterIds = const {},
    this.lastChapterId,
    this.lastPageIndex = 0,
    this.lastPageTotal = 0,
    this.lastViewportRatio = 0.0,
    this.lastReadAtMs = 0,
    this.isFavorited = true,
    this.sourceLabel = '内置漫画源',
  });

  /// Stable composite book key matching `(repo_url, plugin_id, media_id)`.
  String get bookKey => '$repoUrl::$pluginId::$mediaId';

  /// Unread count derived strictly from current catalog IDs minus
  /// `readChapterIds` so chapter reordering or skipped reads stay accurate.
  int get unreadCount {
    if (chapters.isEmpty) return 0;
    var count = 0;
    for (final chapter in chapters) {
      if (!readChapterIds.contains(chapter.chapterId)) {
        count++;
      }
    }
    return count;
  }

  bool isChapterRead(String chapterId) => readChapterIds.contains(chapterId);

  bool get hasProgress => lastChapterId != null && lastChapterId!.isNotEmpty;

  ComicChapterItem? get resumeChapter {
    if (chapters.isEmpty) return null;
    if (lastChapterId != null) {
      for (final chapter in chapters) {
        if (chapter.chapterId == lastChapterId) return chapter;
      }
    }
    return chapters.first;
  }

  /// Returns the collision-aware display title for [chapter] within [chapters].
  /// Matches [ComicChapterItem.resolveDisplayTitles] for single-chapter call sites.
  String chapterDisplayTitle(ComicChapterItem chapter) {
    final formatted = chapter.displayTitle;
    final trimmed = chapter.title.trim();
    final selfCandidate = trimmed.isNotEmpty ? trimmed : formatted;
    for (final other in chapters) {
      if (other.displayTitle != formatted) continue;
      final otherTrimmed = other.title.trim();
      final otherCandidate = otherTrimmed.isNotEmpty ? otherTrimmed : formatted;
      if (otherCandidate != selfCandidate) {
        return selfCandidate;
      }
    }
    return formatted;
  }

  double get resumeProgressFraction {
    if (lastPageTotal <= 0) return 0.0;
    return ((lastPageIndex + 1) / lastPageTotal).clamp(0.05, 1.0);
  }

  ComicShelfEntry copyWith({
    String? title,
    String? author,
    String? statusText,
    String? description,
    List<String>? tags,
    String? coverUrl,
    Map<String, String>? coverHeaders,
    PluginImageTransform? coverTransform,
    int? coverSeed,
    ComicReadingMode? defaultMode,
    List<ComicChapterItem>? chapters,
    Set<String>? readChapterIds,
    String? lastChapterId,
    bool clearLastChapterId = false,
    int? lastPageIndex,
    int? lastPageTotal,
    double? lastViewportRatio,
    int? lastReadAtMs,
    bool? isFavorited,
    String? sourceLabel,
  }) {
    return ComicShelfEntry(
      pluginId: pluginId,
      repoUrl: repoUrl,
      mediaId: mediaId,
      title: title ?? this.title,
      author: author ?? this.author,
      statusText: statusText ?? this.statusText,
      description: description ?? this.description,
      tags: tags ?? this.tags,
      coverUrl: coverUrl ?? this.coverUrl,
      coverHeaders: coverHeaders ?? this.coverHeaders,
      coverTransform: coverTransform ??
          inheritedCoverTransform(
              this.coverUrl, coverUrl ?? '', this.coverTransform),
      coverSeed: coverSeed ?? this.coverSeed,
      defaultMode: defaultMode ?? this.defaultMode,
      chapters: chapters ?? this.chapters,
      readChapterIds: readChapterIds ?? this.readChapterIds,
      lastChapterId:
          clearLastChapterId ? null : (lastChapterId ?? this.lastChapterId),
      lastPageIndex: lastPageIndex ?? this.lastPageIndex,
      lastPageTotal: lastPageTotal ?? this.lastPageTotal,
      lastViewportRatio: lastViewportRatio ?? this.lastViewportRatio,
      lastReadAtMs: lastReadAtMs ?? this.lastReadAtMs,
      isFavorited: isFavorited ?? this.isFavorited,
      sourceLabel: sourceLabel ?? this.sourceLabel,
    );
  }
}

/// Single page asset descriptor for the comic reader canvas.
@immutable
class ComicPageImage {
  final int index;
  final String url;
  final Map<String, String> headers;
  final PluginImageTransform? imageTransform;
  final int? width;
  final int? height;
  final String panelTitle;
  final String panelCaption;
  final bool isLoading;
  final bool isFailed;
  final String? errorMessage;
  final ComicPageLoadState? loadState;

  const ComicPageImage({
    required this.index,
    this.url = '',
    this.headers = const {},
    this.imageTransform,
    this.width,
    this.height,
    this.panelTitle = '',
    this.panelCaption = '',
    this.isLoading = false,
    this.isFailed = false,
    this.errorMessage,
    this.loadState,
  });

  ComicPageLoadPhase get effectiveLoadPhase =>
      loadState?.phase ??
      (isFailed
          ? ComicPageLoadPhase.error
          : (isLoading
              ? ComicPageLoadPhase.downloading
              : ComicPageLoadPhase.ready));

  double? get loadProgress => loadState?.progress;

  int get loadAttempt => loadState?.attempt ?? 0;

  String? get effectiveErrorMessage => errorMessage ?? loadState?.errorMessage;

  double get aspectRatio {
    final w = width;
    final h = height;
    if (w != null && h != null && w > 0 && h > 0) {
      return w / h;
    }
    return 0.72;
  }

  ComicPageImage copyWith({
    String? url,
    Map<String, String>? headers,
    int? width,
    int? height,
    String? panelTitle,
    String? panelCaption,
    bool? isLoading,
    bool? isFailed,
    String? errorMessage,
    bool clearError = false,
    ComicPageLoadState? loadState,
    bool clearLoadState = false,
  }) {
    return ComicPageImage(
      index: index,
      url: url ?? this.url,
      headers: headers ?? this.headers,
      imageTransform: imageTransform,
      width: width ?? this.width,
      height: height ?? this.height,
      panelTitle: panelTitle ?? this.panelTitle,
      panelCaption: panelCaption ?? this.panelCaption,
      isLoading: isLoading ?? this.isLoading,
      isFailed: isFailed ?? this.isFailed,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      loadState: clearLoadState ? null : (loadState ?? this.loadState),
    );
  }
}

/// Pinned storyboard bubble anchored in raw normalized `[0.0, 1.0]` page space.
///
/// The raw [normX] and [normY] coordinates are NEVER mutated for edge clamping;
/// viewport-safe alignment is handled exclusively in the render layer.
@immutable
class ComicPinBubble {
  final String id;
  final String chapterId;
  final int pageIndex;
  final double normX;
  final double normY;
  final String text;
  final String senderId;
  final String senderName;
  final String colorHex;
  final bool isHost;

  const ComicPinBubble({
    required this.id,
    required this.chapterId,
    required this.pageIndex,
    required this.normX,
    required this.normY,
    required this.text,
    required this.senderId,
    required this.senderName,
    this.colorHex = '#964F5E',
    this.isHost = false,
  });
}

/// Real-time reading position of a member in a Duo or Party comic session.
@immutable
class ComicMemberPosition {
  final String deviceId;
  final String nickname;
  final String colorHex;
  final String chapterId;
  final int pageIndex;
  final double viewportRatio;
  final bool isHost;
  final bool isPresenter;
  final bool isOnline;
  final bool isDetached;
  final String? latestComment;

  const ComicMemberPosition({
    required this.deviceId,
    required this.nickname,
    required this.colorHex,
    required this.chapterId,
    required this.pageIndex,
    this.viewportRatio = 0.0,
    this.isHost = false,
    this.isPresenter = false,
    this.isOnline = true,
    this.isDetached = false,
    this.latestComment,
  });
}

enum ComicOverlayErrorKind {
  missingPlugin,
  loadFailed,
  offline,
}

/// Non-destructive reader error card model (missing source / parse / offline).
@immutable
class ComicReaderOverlayError {
  final ComicOverlayErrorKind kind;
  final String title;
  final String message;
  final String? pluginId;
  final String? repoUrl;
  final bool canRetry;
  final bool canOpenSources;

  const ComicReaderOverlayError({
    required this.kind,
    required this.title,
    required this.message,
    this.pluginId,
    this.repoUrl,
    this.canRetry = true,
    this.canOpenSources = false,
  });
}

/// Banner shown when a co-read room switches to another chapter, offering a
/// one-tap hot-detach back to Solo on the previous chapter.
@immutable
class ComicChapterSwitchNotice {
  final String previousChapterId;
  final String previousChapterTitle;
  final int previousPageIndex;
  final String newChapterId;
  final String newChapterTitle;
  final String switchedByName;

  const ComicChapterSwitchNotice({
    required this.previousChapterId,
    required this.previousChapterTitle,
    required this.previousPageIndex,
    required this.newChapterId,
    required this.newChapterTitle,
    required this.switchedByName,
  });
}

/// Co-read room state snapshot consumed by [ComicReaderPage] and HUD overlays.
@immutable
class ComicSyncSnapshot {
  final SessionMode mode;
  final String spaceName;
  final String roomDescription;
  final String? inviteCode;
  final bool isLocked;
  final String controlMode;
  final String myDeviceId;
  final String hostDeviceId;
  final String presenterId;
  final String pauseReason;
  final bool? canManageRoomOverride;
  final bool? canControlRoomOverride;
  final bool? canTransferPresenterOverride;
  final String spaceId;
  final int? mediaSeq;
  final String leaderId;
  final ComicFollowMode followMode;
  final bool isDetached;
  final String? anchorChapterId;
  final int anchorPageIndex;
  final double anchorViewportRatio;
  final List<ComicMemberPosition> members;
  final List<ComicPinBubble> bubbles;
  final String? reconnectStatus;
  final ComicChapterSwitchNotice? chapterSwitchNotice;

  const ComicSyncSnapshot({
    this.mode = SessionMode.solo,
    this.spaceName = '',
    this.roomDescription = '',
    this.inviteCode,
    this.isLocked = false,
    this.controlMode = 'CO_CONTROL',
    this.myDeviceId = 'dev_me',
    this.hostDeviceId = '',
    this.presenterId = '',
    this.pauseReason = '',
    this.canManageRoomOverride,
    this.canControlRoomOverride,
    this.canTransferPresenterOverride,
    this.spaceId = '',
    this.mediaSeq,
    this.leaderId = '',
    this.followMode = ComicFollowMode.viewportFollow,
    this.isDetached = false,
    this.anchorChapterId,
    this.anchorPageIndex = 0,
    this.anchorViewportRatio = 0.0,
    this.members = const [],
    this.bubbles = const [],
    this.reconnectStatus,
    this.chapterSwitchNotice,
  });

  bool get isSolo => mode == SessionMode.solo;
  bool get isDuo => mode == SessionMode.duoPrivate;
  bool get isParty => mode == SessionMode.partyRoom;
  String get ownerId => hostDeviceId;
  bool get isHost => hostDeviceId.isNotEmpty && hostDeviceId == myDeviceId;
  bool get isOwner => isHost;
  bool get isPresenter =>
      isParty && presenterId.isNotEmpty && presenterId == myDeviceId;
  bool get canManageRoom => canManageRoomOverride ?? isOwner;
  bool get canControlRoom =>
      canControlRoomOverride ??
      (isSolo || controlMode == 'CO_CONTROL' || isOwner || isPresenter);
  bool get canTransferPresenter =>
      canTransferPresenterOverride ?? (isParty && (isOwner || isPresenter));

  ComicMemberPosition? get partnerMember {
    for (final member in members) {
      if (member.deviceId != myDeviceId) return member;
    }
    return null;
  }

  ComicMemberPosition? get presenterMember => members
      .where((member) => presenterId.isNotEmpty && member.deviceId == presenterId)
      .firstOrNull;

  ComicMemberPosition? get leaderMember => members
      .where((member) =>
          leaderId.isNotEmpty &&
          member.deviceId == leaderId &&
          member.isOnline &&
          !member.isDetached)
      .firstOrNull;

  ComicSyncSnapshot copyWith({
    SessionMode? mode,
    String? spaceName,
    String? roomDescription,
    String? inviteCode,
    bool clearInviteCode = false,
    bool? isLocked,
    String? controlMode,
    String? myDeviceId,
    String? hostDeviceId,
    String? presenterId,
    String? pauseReason,
    bool? canManageRoomOverride,
    bool? canControlRoomOverride,
    bool? canTransferPresenterOverride,
    String? leaderId,
    ComicFollowMode? followMode,
    bool? isDetached,
    String? anchorChapterId,
    int? anchorPageIndex,
    double? anchorViewportRatio,
    List<ComicMemberPosition>? members,
    List<ComicPinBubble>? bubbles,
    String? reconnectStatus,
    bool clearReconnectStatus = false,
    ComicChapterSwitchNotice? chapterSwitchNotice,
    bool clearChapterSwitchNotice = false,
  }) {
    return ComicSyncSnapshot(
      mode: mode ?? this.mode,
      spaceName: spaceName ?? this.spaceName,
      roomDescription: roomDescription ?? this.roomDescription,
      inviteCode: clearInviteCode ? null : (inviteCode ?? this.inviteCode),
      isLocked: isLocked ?? this.isLocked,
      controlMode: controlMode ?? this.controlMode,
      myDeviceId: myDeviceId ?? this.myDeviceId,
      hostDeviceId: hostDeviceId ?? this.hostDeviceId,
      presenterId: presenterId ?? this.presenterId,
      pauseReason: pauseReason ?? this.pauseReason,
      canManageRoomOverride:
          canManageRoomOverride ?? this.canManageRoomOverride,
      canControlRoomOverride:
          canControlRoomOverride ?? this.canControlRoomOverride,
      canTransferPresenterOverride:
          canTransferPresenterOverride ?? this.canTransferPresenterOverride,
      spaceId: spaceId,
      mediaSeq: mediaSeq,
      leaderId: leaderId ?? this.leaderId,
      followMode: followMode ?? this.followMode,
      isDetached: isDetached ?? this.isDetached,
      anchorChapterId: anchorChapterId ?? this.anchorChapterId,
      anchorPageIndex: anchorPageIndex ?? this.anchorPageIndex,
      anchorViewportRatio: anchorViewportRatio ?? this.anchorViewportRatio,
      members: members ?? this.members,
      bubbles: bubbles ?? this.bubbles,
      reconnectStatus: clearReconnectStatus
          ? null
          : (reconnectStatus ?? this.reconnectStatus),
      chapterSwitchNotice: clearChapterSwitchNotice
          ? null
          : (chapterSwitchNotice ?? this.chapterSwitchNotice),
    );
  }
}
