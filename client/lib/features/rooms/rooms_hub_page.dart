import 'dart:async';

import '../../theme/apple_hig_widgets.dart';
import '../../theme/cadence_theme.dart';
import '../../theme/material_compat.dart';
import '../home/widgets/space_cards.dart' show showCadenceFormModal;
import 'widgets/room_list_card.dart';
import 'widgets/room_modals.dart';

enum RoomsModeFilter { all, duo, party }

/// Joined rooms with creation and invitations in separate sheets.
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
          scrollable: true,
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(dialogCtx).colorScheme.error,
              ),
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
          if (viewport.maxWidth < 260 || viewport.maxHeight < 120) {
            return const SizedBox.shrink();
          }
          final isWideHeader = viewport.maxWidth - 2 * horizontalPad >= 640;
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
                      _buildFilterRow(),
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
      color: theme.colorScheme.primary,
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      onPressed:
          widget.loadingSummaries ? null : () => unawaited(widget.onRefresh()),
      icon: widget.loadingSummaries
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.refresh_rounded, size: 21),
    );

    final title = Text(
      '房间',
      style: CadenceTypography.largeTitle(
        context.cadence,
        compact: widget.isCompactLandscape,
      ),
    );
    final join = TextButton.icon(
      key: const ValueKey('rooms_join_btn'),
      onPressed: widget.busy ? null : _openJoinModal,
      icon: const Icon(Icons.login_rounded, size: 18),
      label: const Text('加入房间'),
    );
    final create = FilledButton.icon(
      key: const ValueKey('rooms_create_btn'),
      style: FilledButton.styleFrom(shape: const StadiumBorder()),
      onPressed: widget.busy ? null : _openCreateModal,
      icon: const Icon(Icons.add_rounded, size: 18),
      label: const Text('创建房间'),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(fit: BoxFit.scaleDown, child: title),
              ),
            ),
            refreshBtn,
            widget.serverStatusCapsule,
            if (widget.mobileThemeToggle != null) widget.mobileThemeToggle!,
            if (isWideHeader) ...[
              const SizedBox(width: 12),
              join,
              const SizedBox(width: 8),
              create,
            ],
          ],
        ),
        if (!isWideHeader) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: join),
              const SizedBox(width: 8),
              Expanded(child: create),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildFilterRow() {
    final duoCount = widget.rooms.where((r) => r.isDuo).length;
    final partyCount = widget.rooms.where((r) => r.isParty).length;
    return AppleSlidingSegmentedControl<RoomsModeFilter>(
      expand: true,
      groupValue: _filter,
      onValueChanged: (value) => setState(() => _filter = value),
      children: {
        RoomsModeFilter.all: Text(
          '全部 (${widget.rooms.length})',
          key: const ValueKey('rooms_filter_all'),
        ),
        RoomsModeFilter.duo: Text(
          '情侣房 ($duoCount)',
          key: const ValueKey('rooms_filter_duo'),
        ),
        RoomsModeFilter.party: Text(
          '多人房 ($partyCount)',
          key: const ValueKey('rooms_filter_party'),
        ),
      },
    );
  }

  Widget _buildRoomsList(BuildContext context, List<RoomDisplayItem> rooms) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final useTwoColumns = constraints.maxWidth >= 760 && rooms.length > 1;
        const gap = 16.0;
        final cardWidth = useTwoColumns
            ? (constraints.maxWidth - gap) / 2
            : constraints.maxWidth;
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
    return AppleEmptyState(
      key: const ValueKey('rooms_empty_state'),
      icon: Icons.meeting_room_outlined,
      title: '还没有加入任何房间',
      description: '创建情侣房或多人房，或用好友的邀请码加入房间。',
      primaryAction: FilledButton(
        key: const ValueKey('rooms_empty_create_btn'),
        onPressed: widget.busy ? null : _openCreateModal,
        style: FilledButton.styleFrom(shape: const StadiumBorder()),
        child: const Text('创建房间'),
      ),
      secondaryAction: TextButton(
        key: const ValueKey('rooms_empty_join_btn'),
        onPressed: widget.busy ? null : _openJoinModal,
        child: const Text('加入房间'),
      ),
    );
  }

  Widget _buildEmptyFilterState(BuildContext context) {
    final duo = _filter == RoomsModeFilter.duo;
    return AppleEmptyState(
      icon: duo ? Icons.favorite_outline_rounded : Icons.groups_outlined,
      title: duo ? '暂无已加入的情侣房' : '暂无已加入的多人房',
      primaryAction: TextButton(
        onPressed: () => setState(() => _filter = RoomsModeFilter.all),
        child: const Text('查看全部房间'),
      ),
    );
  }
}
