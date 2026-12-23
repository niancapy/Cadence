import 'dart:async';

import '../../theme/cadence_theme.dart';
import '../../theme/material_compat.dart';
import '../home/widgets/space_cards.dart' show showCadenceFormModal;
import 'widgets/room_list_card.dart';
import 'widgets/room_modals.dart';

enum RoomsModeFilter { all, duo, party }

/// Clean, Mihon-grade Rooms Hub view displaying all joined 情侣房 & 多人房
/// with zero inline forms on the main canvas.
class RoomsHubPage extends StatefulWidget {
  final List<RoomDisplayItem> rooms;
  final bool loadingSummaries;
  final bool busy;
  final bool isDesktop;
  final bool isCompactLandscape;
  final bool hasServerUrl;
  final bool offlineMode;
  final String defaultNickname;
  final String? errorText;
  final Widget serverStatusCapsule;
  final Widget? mobileThemeToggle;
  final Future<void> Function() onRefresh;
  final Future<void> Function(CreateRoomConfig config) onCreateRoom;
  final Future<void> Function(JoinRoomConfig config) onJoinRoom;
  final Future<void> Function(RoomDisplayItem item) onEnterRoom;
  final Future<void> Function(RoomDisplayItem item) onLeaveRoom;
  final ValueChanged<String> onCopyInviteCode;

  const RoomsHubPage({
    super.key,
    required this.rooms,
    required this.loadingSummaries,
    required this.busy,
    required this.isDesktop,
    required this.isCompactLandscape,
    required this.hasServerUrl,
    required this.offlineMode,
    required this.defaultNickname,
    required this.serverStatusCapsule,
    required this.onRefresh,
    required this.onCreateRoom,
    required this.onJoinRoom,
    required this.onEnterRoom,
    required this.onLeaveRoom,
    required this.onCopyInviteCode,
    this.errorText,
    this.mobileThemeToggle,
  });

  @override
  State<RoomsHubPage> createState() => _RoomsHubPageState();
}

class _RoomsHubPageState extends State<RoomsHubPage> {
  RoomsModeFilter _filter = RoomsModeFilter.all;

  Future<void> _openCreateModal() async {
    final config = await showCadenceFormModal<CreateRoomConfig>(
      context: context,
      builder: (_) => CreateRoomDialog(
        initialNickname: widget.defaultNickname,
      ),
    );
    if (config != null) {
      await widget.onCreateRoom(config);
    }
  }

  Future<void> _openJoinModal() async {
    final config = await showCadenceFormModal<JoinRoomConfig>(
      context: context,
      builder: (_) => JoinRoomDialog(
        initialNickname: widget.defaultNickname,
      ),
    );
    if (config != null) {
      await widget.onJoinRoom(config);
    }
  }

  Future<void> _confirmAndLeave(RoomDisplayItem item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) {
        final isDuo = item.isDuo;
        final title = isDuo ? '移出本机房间记录？' : '退出并移出房间？';
        final message = isDuo
            ? '仅清除本机列表中的「${item.spaceName}」记录，不会破坏服务端双人锁房状态。'
            : item.isOwner
                ? '将断开当前连接并从本机列表移除「${item.spaceName}」，房主席位会保留。'
                : '将退出「${item.spaceName}」并从本机列表中移除。';
        return AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              key: ValueKey('room_leave_confirm_btn_${item.spaceId}'),
              onPressed: () => Navigator.of(dialogCtx).pop(true),
              child: Text(isDuo ? '移除记录' : '确认退出'),
            ),
          ],
        );
      },
    );
    if (confirmed == true) {
      await widget.onLeaveRoom(item);
    }
  }

  List<RoomDisplayItem> get _filteredRooms => switch (_filter) {
        RoomsModeFilter.all => widget.rooms,
        RoomsModeFilter.duo => widget.rooms.where((r) => r.isDuo).toList(),
        RoomsModeFilter.party => widget.rooms.where((r) => r.isParty).toList(),
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final horizontalPad = widget.isDesktop ? 32.0 : 16.0;
    final topPad = widget.isCompactLandscape ? 10.0 : 18.0;
    final bottomPad = widget.isCompactLandscape ? 20.0 : 32.0;
    final visibleRooms = _filteredRooms;

    return RefreshIndicator(
      onRefresh: widget.onRefresh,
      child: LayoutBuilder(
        builder: (context, viewport) {
          final isWideHeader = viewport.maxWidth >= 680;
          return SingleChildScrollView(
            key: const ValueKey('rooms_hub_scroll'),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              horizontalPad,
              topPad,
              horizontalPad,
              bottomPad,
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1080),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildHeader(context, isWideHeader: isWideHeader),
                    if (widget.rooms.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      _buildFilterRow(context),
                    ],
                    if (widget.offlineMode && widget.rooms.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Container(
                        key: const ValueKey('rooms_offline_banner'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: colorScheme.surfaceContainer,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.cloud_off_rounded,
                              size: 16,
                              color: colorScheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                widget.hasServerUrl
                                    ? '暂时无法同步在线状态，正在展示本机已保存的房间列表'
                                    : '未配置中转服务器，正在展示本机已保存的房间列表',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (widget.errorText != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        key: const ValueKey('rooms_inline_error'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: colorScheme.errorContainer,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.error_outline_rounded,
                              size: 16,
                              color: colorScheme.onErrorContainer,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                widget.errorText!,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onErrorContainer,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    SizedBox(height: widget.isCompactLandscape ? 14 : 20),
                    if (widget.rooms.isEmpty)
                      _buildEmptyState(context)
                    else if (visibleRooms.isEmpty)
                      _buildEmptyFilterState(context)
                    else
                      _buildRoomsList(context, visibleRooms),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildHeader(BuildContext context, {required bool isWideHeader}) {
    final theme = Theme.of(context);
    final refreshBtn = IconButton(
      key: const ValueKey('rooms_refresh_btn'),
      tooltip: '刷新房间状态',
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      onPressed: widget.loadingSummaries ? null : () => unawaited(widget.onRefresh()),
      icon: widget.loadingSummaries
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.refresh_rounded, size: 21),
    );

    if (isWideHeader) {
      return Row(
        children: [
          Text('房间', style: theme.textTheme.headlineSmall),
          const Spacer(),
          refreshBtn,
          const SizedBox(width: 4),
          widget.serverStatusCapsule,
          const SizedBox(width: 10),
          OutlinedButton.icon(
            key: const ValueKey('rooms_join_btn'),
            onPressed: widget.busy ? null : _openJoinModal,
            icon: const Icon(Icons.login_rounded, size: 17),
            label: const Text('加入房间'),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            key: const ValueKey('rooms_create_btn'),
            onPressed: widget.busy ? null : _openCreateModal,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('创建房间'),
          ),
          if (widget.mobileThemeToggle != null) ...[
            const SizedBox(width: 4),
            widget.mobileThemeToggle!,
          ],
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text('房间', style: theme.textTheme.headlineSmall),
            const Spacer(),
            refreshBtn,
            widget.serverStatusCapsule,
            if (widget.mobileThemeToggle != null) widget.mobileThemeToggle!,
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                key: const ValueKey('rooms_create_btn'),
                onPressed: widget.busy ? null : _openCreateModal,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('创建房间'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                key: const ValueKey('rooms_join_btn'),
                onPressed: widget.busy ? null : _openJoinModal,
                icon: const Icon(Icons.login_rounded, size: 17),
                label: const Text('加入房间'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildFilterRow(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final duoCount = widget.rooms.where((r) => r.isDuo).length;
    final partyCount = widget.rooms.where((r) => r.isParty).length;
    final items = [
      (
        filter: RoomsModeFilter.all,
        label: '全部 (${widget.rooms.length})',
        key: const ValueKey('rooms_filter_all'),
      ),
      (
        filter: RoomsModeFilter.duo,
        label: '情侣房 ($duoCount)',
        key: const ValueKey('rooms_filter_duo'),
      ),
      (
        filter: RoomsModeFilter.party,
        label: '多人房 ($partyCount)',
        key: const ValueKey('rooms_filter_party'),
      ),
    ];

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            ChoiceChip(
              key: items[i].key,
              selected: _filter == items[i].filter,
              label: Text(
                items[i].label,
                style: CadenceTypography.tabular(
                  theme.textTheme.labelMedium?.copyWith(
                        color: _filter == items[i].filter
                            ? colorScheme.onPrimaryContainer
                            : colorScheme.onSurfaceVariant,
                      ) ??
                      const TextStyle(),
                ),
              ),
              onSelected: (_) => setState(() => _filter = items[i].filter),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRoomsList(BuildContext context, List<RoomDisplayItem> rooms) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final useTwoColumns = constraints.maxWidth >= 760 && rooms.length > 1;
        if (!useTwoColumns) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < rooms.length; i++) ...[
                if (i > 0) const SizedBox(height: 14),
                RoomListCard(
                  item: rooms[i],
                  busy: widget.busy,
                  onEnter: () => unawaited(widget.onEnterRoom(rooms[i])),
                  onCopyCode: rooms[i].credentials.inviteCode != null
                      ? () => widget.onCopyInviteCode(
                            rooms[i].credentials.inviteCode!,
                          )
                      : null,
                  onLeave: () => unawaited(_confirmAndLeave(rooms[i])),
                ),
              ],
            ],
          );
        }

        const gap = 18.0;
        final cardWidth = (constraints.maxWidth - gap) / 2;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final item in rooms)
              SizedBox(
                width: cardWidth,
                child: RoomListCard(
                  item: item,
                  busy: widget.busy,
                  onEnter: () => unawaited(widget.onEnterRoom(item)),
                  onCopyCode: item.credentials.inviteCode != null
                      ? () => widget.onCopyInviteCode(
                            item.credentials.inviteCode!,
                          )
                      : null,
                  onLeave: () => unawaited(_confirmAndLeave(item)),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Center(
      child: Container(
        key: const ValueKey('rooms_empty_state'),
        constraints: const BoxConstraints(maxWidth: 460),
        margin: const EdgeInsets.symmetric(vertical: 28),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Icon(
                Icons.meeting_room_outlined,
                size: 26,
                color: colorScheme.onPrimaryContainer,
              ),
            ),
            const SizedBox(height: 16),
            Text('还没有加入任何房间', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              '创建一个双人专属情侣房或多人放映与共读房间，也可以直接输入邀请码加入好友房间。',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 20),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 10,
              runSpacing: 10,
              children: [
                FilledButton.icon(
                  key: const ValueKey('rooms_empty_create_btn'),
                  onPressed: widget.busy ? null : _openCreateModal,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('创建房间'),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('rooms_empty_join_btn'),
                  onPressed: widget.busy ? null : _openJoinModal,
                  icon: const Icon(Icons.login_rounded, size: 17),
                  label: const Text('加入房间'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyFilterState(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final label = _filter == RoomsModeFilter.duo ? '情侣房' : '多人房';
    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 420),
        margin: const EdgeInsets.symmetric(vertical: 28),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('暂无已加入的$label', style: theme.textTheme.titleSmall),
            const SizedBox(height: 12),
            TextButton(
              onPressed: () => setState(() => _filter = RoomsModeFilter.all),
              child: const Text('查看全部房间'),
            ),
          ],
        ),
      ),
    );
  }
}
