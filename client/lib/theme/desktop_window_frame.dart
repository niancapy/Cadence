import 'dart:async';

import '../core/platform/desktop_window_chrome_controller.dart';
import 'apple_hig_widgets.dart';
import 'cadence_theme.dart';
import 'material_compat.dart';

class DesktopWindowFrame extends StatelessWidget {
  final DesktopWindowChromeController controller;
  final bool? forceEnabled;
  final String title;
  final Widget child;

  const DesktopWindowFrame({
    super.key,
    required this.controller,
    required this.child,
    this.forceEnabled,
    this.title = 'Cadence',
  });

  @override
  Widget build(BuildContext context) {
    if (!(forceEnabled ?? DesktopWindowChromeController.supported)) {
      return child;
    }
    unawaited(controller.syncBrightness(Theme.of(context).brightness));

    // MaterialApp.builder sits above the Navigator's tooltip overlay.
    return Overlay.wrap(
      child: LayoutBuilder(builder: (context, constraints) {
        final ready =
            constraints.maxWidth >= 260 && constraints.maxHeight >= 120;
        return Column(
          key: const ValueKey('desktop_window_frame'),
          children: [
            ListenableBuilder(
              listenable: controller,
              builder: (context, _) => ready && !controller.isFullscreen
                  ? CadenceDesktopTitleBar(controller: controller, title: title)
                  : const SizedBox.shrink(),
            ),
            Expanded(child: child),
          ],
        );
      }),
    );
  }
}

class CadenceDesktopTitleBar extends StatelessWidget {
  final DesktopWindowChromeController controller;
  final String title;

  const CadenceDesktopTitleBar({
    super.key,
    required this.controller,
    this.title = 'Cadence',
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      if (constraints.maxWidth < 260 || constraints.maxHeight < 38) {
        return const SizedBox.shrink();
      }
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      return Material(
        key: const ValueKey('desktop_title_bar'),
        color: context.cadence.surfacePanel,
        child: SizedBox(
          height: 38,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: GestureDetector(
                      key: const ValueKey('desktop_title_bar_drag_area'),
                      behavior: HitTestBehavior.opaque,
                      onPanStart: (_) => controller.startDragging(),
                      onDoubleTap: controller.toggleMaximize,
                      child: Row(
                        children: [
                          const SizedBox(width: 14),
                          Icon(Icons.graphic_eq_rounded,
                              size: 16, color: colors.primary),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelMedium!.copyWith(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  _WindowButton(
                    key: const ValueKey('desktop_window_minimize_btn'),
                    tooltip: '最小化',
                    icon: Icons.remove_rounded,
                    onPressed: controller.minimize,
                  ),
                  _WindowButton(
                    key: const ValueKey('desktop_window_maximize_btn'),
                    tooltip: controller.isMaximized ? '还原' : '最大化',
                    icon: controller.isMaximized
                        ? Icons.filter_none_rounded
                        : Icons.crop_square_rounded,
                    onPressed: controller.toggleMaximize,
                  ),
                  _WindowButton(
                    key: const ValueKey('desktop_window_close_btn'),
                    tooltip: '关闭',
                    icon: Icons.close_rounded,
                    onPressed: controller.requestClose,
                    destructive: true,
                  ),
                ],
              ),
              const Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: IgnorePointer(child: AppleHairlineDivider()),
              ),
            ],
          ),
        ),
      );
    });
  }
}

class _WindowButton extends StatelessWidget {
  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;
  final bool destructive;

  const _WindowButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.destructive = false,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      width: 44,
      height: 38,
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon, size: 16),
        style: ButtonStyle(
          padding: const WidgetStatePropertyAll(EdgeInsets.zero),
          shape: const WidgetStatePropertyAll(LinearBorder()),
          animationDuration: const Duration(milliseconds: 150),
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.hovered) ||
                states.contains(WidgetState.focused) ||
                states.contains(WidgetState.pressed)) {
              return destructive ? colors.error : colors.surfaceContainer;
            }
            return Colors.transparent;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) =>
              destructive && states.isNotEmpty
                  ? Colors.white
                  : colors.onSurfaceVariant),
        ),
      ),
    );
  }
}
