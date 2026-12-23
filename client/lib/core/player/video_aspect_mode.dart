import 'package:flutter/painting.dart';

enum VideoAspectMode {
  contain('适应', BoxFit.contain, null),
  cover('铺满', BoxFit.cover, null),
  fill('拉伸', BoxFit.fill, null),
  ratio16x9('16:9', BoxFit.fill, 16 / 9),
  ratio4x3('4:3', BoxFit.fill, 4 / 3);

  final String label;
  final BoxFit boxFit;
  final double? forcedAspectRatio;
  const VideoAspectMode(this.label, this.boxFit, this.forcedAspectRatio);

  VideoAspectMode get next => values[(index + 1) % values.length];

  /// Size the outer box because Video cannot clear a previously forced ratio.
  Size computeViewportSize(Size available) {
    final ratio = forcedAspectRatio;
    if (ratio == null) return available;
    return applyBoxFit(BoxFit.contain, Size(ratio, 1), available).destination;
  }
}
