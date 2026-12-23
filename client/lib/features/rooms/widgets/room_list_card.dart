import '../../../core/comic/comic_models.dart';
import '../../../core/protocol/ws_models.dart';
import '../../../core/sync/space_credentials_store.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../../home/widgets/mihon_poster_card.dart';

/// View-model merging locally persisted [SavedSpace] credentials with optional
/// live [RoomSummaryItem] data returned by `POST /api/v1/space/summaries`.
@immutable
class RoomDisplayItem {
  final SavedSpace saved;
  final RoomSummaryItem? summary;
  final bool offlineFallback;

  const RoomDisplayItem({
    required this.saved,
    this.summary,
    this.offlineFallback = false,
  });

  SpaceCredentials get credentials => saved.credentials;
  String get spaceId => credentials.spaceId;
  SessionMode get mode => summary?.status == RoomSummaryStatus.ok
      ? summary!.mode
      : credentials.mode;
  bool get isDuo => mode == SessionMode.duoPrivate;
  bool get isParty => mode == SessionMode.partyRoom;

  String get spaceName {
    final live = summary?.status == RoomSummaryStatus.ok
        ? summary!.spaceName.trim()
        : '';
    if (live.isNotEmpty) return live;
    if (credentials.spaceName.trim().isNotEmpty) {
      return credentials.spaceName.trim();
    }
    return isDuo ? '我们的情侣房' : '多人房间';
  }

  String get description {
    if (summary?.status == RoomSummaryStatus.ok) {
      return summary!.description.trim();
    }
    return credentials.description.trim();
  }

  String get controlMode => summary?.status == RoomSummaryStatus.ok
      ? summary!.controlMode
      : credentials.controlMode;

  bool get isLocked => summary?.status == RoomSummaryStatus.ok
      ? summary!.isLocked
      : saved.isLocked;

  String get ownerId {
    if (summary?.status == RoomSummaryStatus.ok &&
        summary!.ownerId.isNotEmpty) {
      return summary!.ownerId;
    }
    return credentials.ownerId;
  }

  bool get isOwner =>
      ownerId.isNotEmpty && ownerId == credentials.deviceId;

  String get presenterId => summary?.status == RoomSummaryStatus.ok
      ? summary!.presenterId
      : saved.presenterId;

  String get presenterNickname => summary?.status == RoomSummaryStatus.ok
      ? summary!.presenterNickname
      : saved.presenterNickname;

  int get onlineCount => summary?.status == RoomSummaryStatus.ok
      ? summary!.onlineCount
      : saved.onlineCount;

  int get memberCount => summary?.status == RoomSummaryStatus.ok
      ? summary!.memberCount
      : saved.memberCount;

  int get maxMembers => summary?.status == RoomSummaryStatus.ok
      ? summary!.maxMembers
      : saved.maxMembers;

  bool get isPlaying =>
      summary?.status == RoomSummaryStatus.ok && summary!.isPlaying;

  String get pauseReason => summary?.status == RoomSummaryStatus.ok
      ? summary!.pauseReason
      : '';

  SharedMediaDescriptor? get lastMedia =>
      summary?.status == RoomSummaryStatus.ok
          ? summary!.lastMedia
          : saved.lastMedia;

  ComicMedia? get lastComic => summary?.status == RoomSummaryStatus.ok
      ? summary!.lastComic
      : saved.lastComic;

  bool get hasMedia => lastMedia != null || lastComic != null;

  RoomSummaryStatus get status =>
      summary?.status ??
      (offlineFallback ? RoomSummaryStatus.offline : RoomSummaryStatus.ok);

  bool get canCopyInviteCode {
    final code = credentials.inviteCode;
    if (code == null || code.trim().isEmpty) return false;
    if (isDuo && isLocked) return false;
    return true;
  }
}

/// Restrained, borderless Material 3 tonal card representing one joined room
/// in the Rooms Hub.
class RoomListCard extends StatelessWidget {
  final RoomDisplayItem item;
  final bool busy;
  final VoidCallback onEnter;
  final VoidCallback? onCopyCode;
  final VoidCallback onLeave;

  const RoomListCard({
    super.key,
    required this.item,
    required this.busy,
    required this.onEnter,
    required this.onLeave,
    this.onCopyCode,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final tokens = context.cadence;
    final isDuo = item.isDuo;
    final badgeBg = isDuo
        ? colorScheme.tertiaryContainer
        : colorScheme.secondaryContainer;
    final badgeFg = isDuo
        ? colorScheme.onTertiaryContainer
        : colorScheme.onSecondaryContainer;
    final isInvalid = item.status == RoomSummaryStatus.notFound ||
        item.status == RoomSummaryStatus.unauthorized;
    final isCompact = MediaQuery.sizeOf(context).width < 460;

    return CadenceHoverSurface(
      key: ValueKey('room_card_${item.spaceId}'),
      borderRadius: 18,
      enableScale: false,
      onTap: busy ? null : onEnter,
      child: Padding(
        padding: EdgeInsets.all(isCompact ? 16 : 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _TonalBadge(
                        icon: isDuo
                            ? Icons.favorite_rounded
                            : Icons.groups_rounded,
                        label: isDuo ? '情侣房' : '多人房',
                        background: badgeBg,
                        foreground: badgeFg,
                      ),
                      if (isDuo)
                        _TonalBadge(
                          icon: item.isLocked
                              ? Icons.lock_outline_rounded
                              : Icons.hourglass_bottom_rounded,
                          label: item.isLocked ? '2/2 已锁房' : '待配对',
                          background: colorScheme.surfaceContainerHigh,
                          foreground: colorScheme.onSurfaceVariant,
                        )
                      else ...[
                        _TonalBadge(
                          icon: item.controlMode == 'HOST_ONLY'
                              ? Icons.shield_outlined
                              : Icons.sync_alt_rounded,
                          label: item.controlMode == 'HOST_ONLY'
                              ? '主持人模式'
                              : '共同操作',
                          background: colorScheme.surfaceContainerHigh,
                          foreground: colorScheme.onSurfaceVariant,
                        ),
                        if (item.isLocked)
                          _TonalBadge(
                            icon: Icons.lock_outline_rounded,
                            label: '已锁房',
                            background: colorScheme.surfaceContainerHigh,
                            foreground: tokens.semanticWarning,
                          ),
                      ],
                      if (isInvalid)
                        _TonalBadge(
                          icon: Icons.warning_amber_rounded,
                          label: item.status == RoomSummaryStatus.notFound
                              ? '房间已失效'
                              : '凭证异常',
                          background: colorScheme.errorContainer,
                          foreground: colorScheme.onErrorContainer,
                        ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  key: ValueKey('room_card_menu_${item.spaceId}'),
                  tooltip: '房间操作',
                  icon: Icon(
                    Icons.more_horiz_rounded,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  onSelected: (action) {
                    if (action == 'copy') {
                      onCopyCode?.call();
                    } else if (action == 'leave') {
                      onLeave();
                    }
                  },
                  itemBuilder: (_) => [
                    if (item.canCopyInviteCode && onCopyCode != null)
                      PopupMenuItem<String>(
                        key: ValueKey('room_card_copy_${item.spaceId}'),
                        value: 'copy',
                        child: Row(
                          children: [
                            const Icon(Icons.copy_rounded, size: 17),
                            const SizedBox(width: 10),
                            Text(
                              '复制邀请码 (${CadenceTypography.formatRoomCode(item.credentials.inviteCode!)})',
                            ),
                          ],
                        ),
                      ),
                    PopupMenuItem<String>(
                      key: ValueKey('room_card_leave_${item.spaceId}'),
                      value: 'leave',
                      child: Row(
                        children: [
                          Icon(
                            Icons.logout_rounded,
                            size: 17,
                            color: colorScheme.error,
                          ),
                          const SizedBox(width: 10),
                          Text(
                            isDuo ? '移出本机列表' : '退出并移出房间',
                            style: TextStyle(color: colorScheme.error),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              item.spaceName,
              style: theme.textTheme.titleMedium,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            if (item.description.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                item.description,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            if (item.hasMedia) ...[
              const SizedBox(height: 14),
              _RoomMediaPreview(item: item),
            ],
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildOnlineRow(context, tokens),
                      if (isDuo &&
                          item.canCopyInviteCode &&
                          onCopyCode != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          '邀请码 ${CadenceTypography.formatRoomCode(item.credentials.inviteCode!)}',
                          style: CadenceTypography.tabular(
                            (theme.textTheme.labelSmall ?? const TextStyle())
                                .copyWith(color: colorScheme.tertiary),
                          ),
                        ),
                      ] else if (!isDuo) ...[
                        const SizedBox(height: 4),
                        _buildPartyRolesLine(context),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton.tonal(
                  key: ValueKey('room_card_enter_${item.spaceId}'),
                  onPressed: busy ? null : onEnter,
                  child: const Text('进入房间'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOnlineRow(BuildContext context, CadenceTokens tokens) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final online = item.onlineCount;
    final dotColor = item.offlineFallback
        ? colorScheme.outline
        : online > 0
            ? tokens.semanticSuccess
            : colorScheme.outline;
    final label = item.offlineFallback
        ? '离线缓存 · 共 ${item.memberCount}/${item.maxMembers} 席'
        : online > 0
            ? '在线 $online/${item.maxMembers} 人'
            : '当前无人在线 (${item.memberCount}/${item.maxMembers})';

    return Row(
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(
            color: dotColor,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            label,
            style: CadenceTypography.tabular(
              theme.textTheme.labelMedium ?? const TextStyle(),
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  Widget _buildPartyRolesLine(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final parts = <String>[
      if (item.isOwner) '我是房主',
      if (item.presenterId.isNotEmpty)
        '主持人：${item.presenterNickname.isNotEmpty ? item.presenterNickname : (item.presenterId == item.credentials.deviceId ? item.credentials.nickname : item.presenterId)}'
      else if (!item.offlineFallback)
        '暂无在线主持人',
    ];
    if (parts.isEmpty) return const SizedBox.shrink();
    return Text(
      parts.join(' · '),
      style: theme.textTheme.labelSmall?.copyWith(
        color: colorScheme.onSurfaceVariant,
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}

class _RoomMediaPreview extends StatelessWidget {
  final RoomDisplayItem item;

  const _RoomMediaPreview({required this.item});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final comic = item.lastComic;
    final video = item.lastMedia;
    final isComic = comic != null;
    final title = isComic
        ? (comic.title.isNotEmpty ? comic.title : comic.book.mediaId)
        : (video?.title.isNotEmpty == true ? video!.title : '未命名影片');
    final sub = isComic
        ? '${comic.chapterTitle.isNotEmpty ? comic.chapterTitle : comic.position.chapterId} · 第 ${comic.position.pageIndex + 1} 页'
        : (video?.episodeTitle.isNotEmpty == true ? video!.episodeTitle : '当前剧集');
    final statusBadge = item.pauseReason == 'ALL_OFFLINE'
        ? '全员离线已暂停'
        : item.isPlaying
            ? '播放中'
            : (isComic ? '共读中' : '已暂停');

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(7),
            child: SizedBox(
              width: 38,
              height: 54,
              child: isComic
                  ? DecoratedBox(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFF3A2730), Color(0xFF674754)],
                        ),
                      ),
                      child: Icon(
                        Icons.auto_stories_outlined,
                        size: 18,
                        color: Colors.white.withValues(alpha: 0.78),
                      ),
                    )
                  : VideoPosterArtwork(
                      mediaId: video?.mediaId ?? item.spaceId,
                      showMonogram: true,
                    ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: isComic
                            ? colorScheme.tertiaryContainer
                            : colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        isComic ? '漫画' : '影视',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: isComic
                              ? colorScheme.onTertiaryContainer
                              : colorScheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        statusBadge,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: item.pauseReason == 'ALL_OFFLINE'
                              ? context.cadence.semanticWarning
                              : colorScheme.onSurfaceVariant,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (!isComic && video != null)
                      Text(
                        CadenceTypography.formatDuration(
                          Duration(milliseconds: video.startPositionMs),
                        ),
                        style: CadenceTypography.tabular(
                          (theme.textTheme.labelSmall ?? const TextStyle())
                              .copyWith(
                            color: colorScheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  title,
                  style: theme.textTheme.titleSmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 1),
                Text(
                  sub,
                  style: CadenceTypography.tabular(
                    theme.textTheme.bodySmall ?? const TextStyle(),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TonalBadge extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color background;
  final Color foreground;

  const _TonalBadge({
    required this.icon,
    required this.label,
    required this.background,
    required this.foreground,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12.5, color: foreground),
          const SizedBox(width: 4),
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: foreground,
                  fontWeight: FontWeight.w600,
                ),
          ),
        ],
      ),
    );
  }
}
