import 'package:flutter/material.dart';

import '../data/settings.dart';

/// Facteur appliqué à toute l'interface pour un réglage et un écran donnés.
///
/// Les tailles de sDash sont pensées pour une tablette murale : en automatique, l'affichage
/// est réduit sur téléphone (petit côté < 600 points) et un peu sur les tablettes 7 pouces.
double uiScaleFor(UiSize size, Size screen) => switch (size) {
  UiSize.small => 0.7,
  UiSize.normal => 1.0,
  UiSize.large => 1.15,
  UiSize.auto => screen.shortestSide < 600 ? 0.8 : (screen.shortestSide < 720 ? 0.9 : 1.0),
};

/// Réduit ou agrandit toute l'interface d'un même facteur, comme le zoom d'un navigateur :
/// les pages se mettent en page sur une surface plus grande (ou plus petite), puis l'ensemble
/// est dessiné à la taille de l'écran. Dialogues et info-bulles suivent, car ils sont dessous.
class UiZoom extends StatelessWidget {
  const UiZoom({super.key, required this.scale, required this.child});

  final double scale;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (scale == 1) return child;
    final mq = MediaQuery.of(context);
    final data = mq.copyWith(
      size: mq.size / scale,
      devicePixelRatio: mq.devicePixelRatio * scale,
      padding: mq.padding / scale,
      viewPadding: mq.viewPadding / scale,
      viewInsets: mq.viewInsets / scale,
      systemGestureInsets: mq.systemGestureInsets / scale,
    );
    return MediaQuery(
      data: data,
      child: LayoutBuilder(
        builder: (context, constraints) => FittedBox(
          fit: BoxFit.fill,
          alignment: Alignment.topLeft,
          child: SizedBox(width: constraints.maxWidth / scale, height: constraints.maxHeight / scale, child: child),
        ),
      ),
    );
  }
}
