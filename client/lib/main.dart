import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:uuid/uuid.dart';

import 'core/player/local_player_controller.dart';
import 'core/plugin/plugin_models.dart';
import 'core/sync/sync_session_controller.dart';
import 'features/home/home_hub_page.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  runApp(const ProviderScope(child: DuoSyncApp()));
}

class DuoSyncApp extends StatefulWidget {
  const DuoSyncApp({super.key});

  @override
  State<DuoSyncApp> createState() => _DuoSyncAppState();
}

class _DuoSyncAppState extends State<DuoSyncApp> {
  late final String _deviceId;
  late final Player _player;
  late final LocalPlayerController _localPlayer;
  late final SyncSessionController _syncSession;

  @override
  void initState() {
    super.initState();
    _deviceId = 'dev_${const Uuid().v4().substring(0, 8)}';
    _player = Player();

    // Base layer: works 100% standalone offline without any server connection!
    _localPlayer = LocalPlayerController(
      player: _player,
      resolveStream: (descriptor) async {
        // Route descriptor.pluginId -> JsPluginRuntime.getPlayUrl(descriptor.epId)
        return const PlayStreamSource(
          url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8',
          format: 'hls',
          headers: {'User-Agent': 'DuoSync/0.3'},
        );
      },
    );

    // Optional overlay layer: starts in SessionMode.solo (zero network connections)
    _syncSession = SyncSessionController(localPlayer: _localPlayer);
  }

  @override
  void dispose() {
    _syncSession.dispose();
    _localPlayer.dispose();
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'DuoSync',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true),
      home: HomeHubPage(
        localPlayer: _localPlayer,
        syncSession: _syncSession,
        deviceId: _deviceId,
      ),
    );
  }
}
