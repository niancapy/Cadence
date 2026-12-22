import 'package:flutter/material.dart';

import '../../core/config/app_config.dart';
import '../../core/player/local_player_controller.dart';
import '../../core/protocol/ws_models.dart';
import '../../core/sync/space_api_client.dart';
import '../../core/sync/sync_session_controller.dart';
import '../watch_room/watch_page.dart';

class HomeHubPage extends StatefulWidget {
  final LocalPlayerController localPlayer;
  final SyncSessionController syncSession;
  final String deviceId;

  const HomeHubPage({
    super.key,
    required this.localPlayer,
    required this.syncSession,
    required this.deviceId,
  });

  @override
  State<HomeHubPage> createState() => _HomeHubPageState();
}

class _HomeHubPageState extends State<HomeHubPage> {
  final _api = SpaceApiClient();
  final _serverCtrl = TextEditingController(text: AppConfig.defaultServerUrl);
  final _nicknameCtrl = TextEditingController(text: '念念');
  final _joinCodeCtrl = TextEditingController();
  SharedMediaDescriptor? _savedSoloMedia;
  bool _busy = false;

  static const _demoEpisode = SharedMediaDescriptor(
    pluginId: 'mock_vod_demo',
    repoUrl: '',
    mediaId: 'bbb_demo',
    lineIndex: 0,
    epId: 'bbb_hls_1080p',
    title: 'Big Buck Bunny 开源测试片',
    episodeTitle: '第01集',
  );

  @override
  void initState() {
    super.initState();
    _refreshSoloHistory();
  }

  Future<void> _refreshSoloHistory() async {
    final saved = await widget.localPlayer.loadSavedSoloProgress();
    if (mounted) setState(() => _savedSoloMedia = saved);
  }

  Future<void> _openSolo({SharedMediaDescriptor? resumeItem}) async {
    widget.syncSession.detachToSoloMode();
    await widget.localPlayer.openAndPlaySolo(resumeItem ?? _demoEpisode);
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => WatchPage(
          localPlayer: widget.localPlayer,
          syncSession: widget.syncSession,
          deviceId: widget.deviceId,
        ),
      ),
    );
    _refreshSoloHistory();
  }

  Future<void> _createAndEnterSpace(SessionMode targetMode) async {
    setState(() => _busy = true);
    try {
      final creds = await _api.createSpace(
        serverBaseUrl: _serverCtrl.text.trim(),
        mode: targetMode,
        deviceId: widget.deviceId,
        nickname: _nicknameCtrl.text.trim().isEmpty ? '我' : _nicknameCtrl.text.trim(),
      );
      widget.syncSession.attachSpace(creds);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => WatchPage(
            localPlayer: widget.localPlayer,
            syncSession: widget.syncSession,
            deviceId: widget.deviceId,
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('连接同步服务器失败（单人模式不受影响）: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _joinByCode() async {
    final code = _joinCodeCtrl.text.trim();
    if (code.isEmpty) return;
    setState(() => _busy = true);
    try {
      final creds = await _api.joinSpaceByCode(
        serverBaseUrl: _serverCtrl.text.trim(),
        code: code,
        deviceId: widget.deviceId,
        nickname: _nicknameCtrl.text.trim().isEmpty ? '伙伴' : _nicknameCtrl.text.trim(),
      );
      widget.syncSession.attachSpace(creds);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => WatchPage(
            localPlayer: widget.localPlayer,
            syncSession: widget.syncSession,
            deviceId: widget.deviceId,
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('加入空间失败: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _serverCtrl.dispose();
    _nicknameCtrl.dispose();
    _joinCodeCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Cadence · 单人 / 私密双人 / 好友放映厅'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          // 1. Mode 1 Card: Pure Solo Mode (Zero Server Required)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.person_rounded, color: Colors.tealAccent),
                      SizedBox(width: 8),
                      Text(
                        '单人独立使用（零服务器依赖）',
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '直接运行本地 QuickJS 插件源播放并保存本地历史；观看途中随时可点右上角「拉人一起看」无缝升级为双人或多人同步。',
                    style: TextStyle(color: Colors.white70, fontSize: 13.5),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: () => _openSolo(),
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: const Text('单人直接播放测试片'),
                      ),
                      if (_savedSoloMedia != null)
                        OutlinedButton.icon(
                          onPressed: () => _openSolo(resumeItem: _savedSoloMedia),
                          icon: const Icon(Icons.history_rounded),
                          label: Text(
                            '续播: ${_savedSoloMedia!.title} (${(_savedSoloMedia!.startPositionMs / 1000).round()}s)',
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 16),

          // Optional Relay Server & Nickname Settings (only needed for Duo / Party modes)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '同步空间连接设置（仅双人/多人模式需要）',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: _serverCtrl,
                          decoration: const InputDecoration(
                            labelText: '自建 Go 中转服地址',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: _nicknameCtrl,
                          decoration: const InputDecoration(
                            labelText: '我的昵称',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Mode 2 & Mode 3 Creation Buttons + Join Code Bar
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: _busy
                            ? null
                            : () => _createAndEnterSpace(SessionMode.duoPrivate),
                        icon: const Icon(Icons.favorite_rounded, color: Colors.pinkAccent),
                        label: const Text('创建私密双人房（满2人永久锁死+记忆续播）'),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: _busy
                            ? null
                            : () => _createAndEnterSpace(SessionMode.partyRoom),
                        icon: const Icon(Icons.groups_rounded, color: Colors.lightBlueAccent),
                        label: const Text('创建好友多人房（支持房主控场/锁房）'),
                      ),
                    ],
                  ),
                  const Divider(height: 28),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _joinCodeCtrl,
                          decoration: const InputDecoration(
                            hintText: '输入 6 位配对码 / 房间邀请码加入...',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          onSubmitted: (_) => _joinByCode(),
                        ),
                      ),
                      const SizedBox(width: 12),
                      FilledButton(
                        onPressed: _busy ? null : _joinByCode,
                        child: const Text('加入空间'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
