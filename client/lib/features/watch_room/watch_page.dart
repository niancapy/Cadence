import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/config/app_config.dart';
import '../../core/player/local_player_controller.dart';
import '../../core/protocol/ws_models.dart';
import '../../core/sync/space_api_client.dart';
import '../../core/sync/sync_session_controller.dart';

class WatchPage extends StatefulWidget {
  final LocalPlayerController localPlayer;
  final SyncSessionController syncSession;
  final String deviceId;

  const WatchPage({
    super.key,
    required this.localPlayer,
    required this.syncSession,
    required this.deviceId,
  });

  @override
  State<WatchPage> createState() => _WatchPageState();
}

class _WatchPageState extends State<WatchPage> with WidgetsBindingObserver {
  late final VideoController _videoController;
  final TextEditingController _bubbleInput = TextEditingController();
  final List<FloatingBubbleItem> _activeBubbles = [];
  StreamSubscription<FloatingBubbleItem>? _bubbleSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _videoController = VideoController(widget.localPlayer.player);
    _bubbleSub = widget.syncSession.incomingBubbles.listen(_pushFloatingBubble);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final inBg =
        state == AppLifecycleState.paused || state == AppLifecycleState.inactive;
    widget.syncSession.notifyAppLifecycle(inBackground: inBg);
  }

  Color _parseHexColor(String hex) {
    final cleaned = hex.replaceFirst('#', '');
    final val = int.tryParse('FF$cleaned', radix: 16) ?? 0xFF60A5FA;
    return Color(val);
  }

  void _pushFloatingBubble(FloatingBubbleItem item) {
    if (!mounted) return;
    setState(() => _activeBubbles.add(item));
    Timer(const Duration(milliseconds: 3800), () {
      if (!mounted) return;
      setState(() => _activeBubbles.removeWhere((b) => b.id == item.id));
    });
  }

  void _sendQuickBubble(String text) {
    if (text.trim().isEmpty) return;
    widget.syncSession.sendChatBubble(text);
    _pushFloatingBubble(FloatingBubbleItem(
      id: 'local_${DateTime.now().microsecondsSinceEpoch}',
      senderNickname: widget.syncSession.myNickname,
      colorHex: widget.syncSession.isDuoPrivate ? '#F472B6' : '#60A5FA',
      content: text.trim(),
    ));
    _bubbleInput.clear();
  }

  Future<void> _showHotPromoteSheet() async {
    final api = SpaceApiClient();
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '无缝升级为一起看（不中断当前播放进度）',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                ListTile(
                  leading: const Icon(Icons.favorite_rounded, color: Colors.pinkAccent),
                  title: const Text('升级为「私密双人空间」'),
                  subtitle: const Text('生成 2 人专属配对码，伴侣进入后自动永久锁房并对齐当前秒数'),
                  onTap: () async {
                    Navigator.pop(ctx);
                    final creds = await api.createSpace(
                      serverBaseUrl: AppConfig.defaultServerUrl,
                      mode: SessionMode.duoPrivate,
                      deviceId: widget.deviceId,
                      nickname: '我',
                    );
                    widget.syncSession.attachSpace(
                      creds,
                      promoteCurrentPlayback: true,
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.groups_rounded, color: Colors.lightBlueAccent),
                  title: const Text('升级为「好友多人放映厅」'),
                  subtitle: const Text('生成多人房间码，支持多位好友随时空降跟播与房主控场'),
                  onTap: () async {
                    Navigator.pop(ctx);
                    final creds = await api.createSpace(
                      serverBaseUrl: AppConfig.defaultServerUrl,
                      mode: SessionMode.partyRoom,
                      deviceId: widget.deviceId,
                      nickname: '房主',
                    );
                    widget.syncSession.attachSpace(
                      creds,
                      promoteCurrentPlayback: true,
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _bubbleSub?.cancel();
    _bubbleInput.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.syncSession;
    final lp = widget.localPlayer;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowRight): () {
          lp.seekByUser(lp.player.state.position + const Duration(seconds: 10));
        },
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () {
          final target = lp.player.state.position - const Duration(seconds: 10);
          lp.seekByUser(target.isNegative ? Duration.zero : target);
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: SafeArea(
            child: AnimatedBuilder(
              animation: Listenable.merge([session, lp]),
              builder: (context, _) {
                return Stack(
                  children: [
                    // 1. Video Surface (shared across Solo, Duo & Party without recreation!)
                    Positioned.fill(
                      child: Video(controller: _videoController),
                    ),

                    // 2. Adaptive Top Bar per Mode (Solo vs Private Duo vs Party Room)
                    Positioned(
                      top: 14,
                      left: 14,
                      right: 200,
                      child: _buildAdaptiveTopHud(session),
                    ),

                    // 3. Top-Right Floating Bubbles (active in Duo & Party modes)
                    if (!session.isSolo)
                      Positioned(
                        top: 14,
                        right: 14,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: _activeBubbles.map((b) {
                            final tagColor = _parseHexColor(b.colorHex);
                            return Container(
                              margin: const EdgeInsets.only(bottom: 8),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 7,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.74),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: tagColor.withValues(alpha: 0.7),
                                ),
                              ),
                              child: Text(
                                '${b.senderNickname}: ${b.content}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13.5,
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ),

                    // 4. Detached Catch-Up Pill (Party HOST_ONLY mode)
                    if (!session.isSolo && session.isDetached)
                      Positioned(
                        bottom: 74,
                        left: 0,
                        right: 0,
                        child: Center(
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: Colors.amber.shade700,
                              foregroundColor: Colors.black,
                            ),
                            onPressed: session.resyncToRoom,
                            icon: const Icon(Icons.bolt_rounded, size: 18),
                            label: const Text('已暂离房间进度 · 点击一键追上大部队'),
                          ),
                        ),
                      ),

                    // 5. Adaptive Bottom Bar
                    Positioned(
                      left: 16,
                      right: 16,
                      bottom: 16,
                      child: _buildAdaptiveBottomBar(session),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAdaptiveTopHud(SyncSessionController session) {
    // MODE A: Pure Solo Mode -> Clean, distraction-free header + 1-tap Hot Promote
    if (session.isSolo) {
      return Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          IconButton.filledTonal(
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back_rounded, size: 18),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.black54,
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Text(
              '单人本地播放',
              style: TextStyle(color: Colors.white70, fontSize: 12.5),
            ),
          ),
          ActionChip(
            backgroundColor: Colors.black54,
            avatar: const Icon(Icons.group_add_rounded, size: 16, color: Colors.tealAccent),
            label: const Text(
              '拉人一起看',
              style: TextStyle(color: Colors.white, fontSize: 12.5),
            ),
            onPressed: _showHotPromoteSheet,
          ),
        ],
      );
    }

    // MODE B: Private Duo Space (1v1 Intimate HUD)
    if (session.isDuoPrivate) {
      final partner = session.duoPartner;
      final code = session.activeCredentials?.inviteCode;
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.black54,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.pinkAccent.withValues(alpha: 0.45)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.favorite_rounded, size: 14, color: Colors.pinkAccent),
                const SizedBox(width: 6),
                Text(
                  partner == null
                      ? '等待伴侣输入配对码 ${code ?? ""} (绑定后自动永久锁房)'
                      : '${partner.nickname} · ${partner.isOnline ? partner.state : "离线"}',
                  style: const TextStyle(color: Colors.white, fontSize: 12.5),
                ),
              ],
            ),
          ),
          ActionChip(
            backgroundColor: Colors.black54,
            avatar: const Icon(Icons.auto_awesome_rounded, size: 15, color: Colors.amberAccent),
            label: const Text('戳一戳', style: TextStyle(color: Colors.white, fontSize: 12)),
            onPressed: session.sendDuoPoke,
          ),
          ActionChip(
            backgroundColor: Colors.black54,
            label: const Text('退回独看', style: TextStyle(color: Colors.white70, fontSize: 12)),
            onPressed: session.detachToSoloMode,
          ),
          if (session.latestNotice != null) _buildNoticeChip(session.latestNotice!),
        ],
      );
    }

    // MODE C: Multi-Peer Party Room (3~N Friends HUD)
    final onlineMembers = session.members.where((m) => m.isOnline).toList();
    final code = session.activeCredentials?.inviteCode;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: Colors.black54,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                session.isRoomLocked ? Icons.lock_rounded : Icons.groups_rounded,
                color: session.isRoomLocked ? Colors.amberAccent : Colors.white70,
                size: 16,
              ),
              const SizedBox(width: 6),
              Text(
                '${session.spaceName} (${onlineMembers.length}人)${code != null && !session.isRoomLocked ? " · 房间码:$code" : ""}',
                style: const TextStyle(color: Colors.white, fontSize: 12.5),
              ),
              const SizedBox(width: 6),
              ...onlineMembers.map((m) {
                final c = _parseHexColor(m.colorHex);
                return Container(
                  margin: const EdgeInsets.only(left: 4),
                  width: 22,
                  height: 22,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: c, shape: BoxShape.circle),
                  child: Text(
                    m.nickname.characters.first,
                    style: const TextStyle(
                      color: Colors.black,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                );
              }),
            ],
          ),
        ),
        ActionChip(
          backgroundColor: Colors.black54,
          label: Text(
            session.controlMode == 'HOST_ONLY' ? '房主控场' : '自由协同',
            style: const TextStyle(color: Colors.white, fontSize: 12),
          ),
          onPressed: session.isHost ? session.toggleControlMode : null,
        ),
        if (session.isHost)
          ActionChip(
            backgroundColor: Colors.black54,
            label: Text(
              session.isRoomLocked ? '已锁房' : '锁房',
              style: const TextStyle(color: Colors.white, fontSize: 12),
            ),
            onPressed: session.toggleRoomLock,
          ),
        if (session.isWaitingRoomReady)
          ActionChip(
            backgroundColor: Colors.indigo.withValues(alpha: 0.85),
            label: Text(
              session.barrierProgress == null
                  ? '缓冲对齐中...'
                  : '就绪(${session.barrierProgress!.readyCount}/${session.barrierProgress!.targetCount}) · 点此先开播',
              style: const TextStyle(color: Colors.white, fontSize: 12),
            ),
            onPressed: session.canControlRoom ? session.forceStartBarrier : null,
          ),
        ActionChip(
          backgroundColor: Colors.black54,
          label: const Text('退回独看', style: TextStyle(color: Colors.white70, fontSize: 12)),
          onPressed: session.detachToSoloMode,
        ),
        if (session.latestNotice != null) _buildNoticeChip(session.latestNotice!),
      ],
    );
  }

  Widget _buildNoticeChip(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white12,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(text, style: const TextStyle(color: Colors.white70, fontSize: 12)),
    );
  }

  Widget _buildAdaptiveBottomBar(SyncSessionController session) {
    return Row(
      children: [
        ElevatedButton.icon(
          onPressed: () {
            session.loadMedia(
              const SharedMediaDescriptor(
                pluginId: 'mock_vod_demo',
                repoUrl: '',
                mediaId: 'bbb_demo',
                lineIndex: 0,
                epId: 'bbb_hls_1080p',
                title: 'Big Buck Bunny 联调测试片',
                episodeTitle: '第01集',
              ),
            );
          },
          icon: const Icon(Icons.play_circle_outline),
          label: Text(session.isSolo ? '加载测试片' : '同步加载测试片'),
        ),
        if (!session.isSolo) ...[
          const SizedBox(width: 12),
          Expanded(
            child: TextField(
              controller: _bubbleInput,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                hintText: session.isDuoPrivate
                    ? '给对方发个悄悄话气泡（回车发送）...'
                    : '发个房间轻弹幕（全房可见，回车发送）...',
                hintStyle: const TextStyle(color: Colors.white54),
                filled: true,
                fillColor: Colors.black54,
                contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide.none,
                ),
              ),
              onSubmitted: _sendQuickBubble,
            ),
          ),
        ],
      ],
    );
  }
}
