# sDash — notes pour Claude

- **Toujours communiquer avec l'utilisateur en français.** L'interface, les commentaires
  et les messages de commit sont aussi en français.
- Application Flutter (Android d'abord) : tableau de bord domotique.
- Direction artistique demandée par l'utilisateur : **fonctionnel, clair, simple
  d'utilisation**. Interface à plat (ni texture, ni flou, ni dégradé décoratif), tons chauds,
  thème clair et thème sombre (Réglages → Affichage, automatique par défaut). Ne pas
  réintroduire les anciens styles « verre » et « cuir » (restés dans l'historique git).
  - Couleurs uniquement par rôle : `context.colors` / `context.text` (`lib/ui/theme.dart`),
    jamais de couleur en dur dans un widget.
  - Tuile ambrée = appareil allumé, tuile neutre = éteint (`ToggleTile`, `Tile`).
  - Commandes directes : boutons − / + pour le chauffage, ▲ ■ ▼ pour les volets ; zones
    tactiles d'au moins 44 px à la taille normale ; contraste AA.
  - Taille de l'affichage (Réglages → Affichage, `lib/ui/zoom.dart`) : toute l'interface est
    mise à l'échelle. En automatique : 80 % sur téléphone (demandé par l'utilisateur, l'affichage
    tablette y était trop gros), 90 % sur tablette 7", 100 % au-delà. Les tailles des widgets
    restent pensées pour la tablette murale ; ne pas les réduire « à la main » pour le téléphone.
  - Composants dans `lib/ui/widgets/` (`controls.dart`, `tiles.dart`, `device_tiles.dart`) ;
    chaque page commence par `PageHeader` (via `AppPage`).
- Vérifications avant de pousser : `flutter analyze` et `flutter test` (les tests d'affichage
  de `test/app_test.dart` parcourent toutes les pages sur 5 tailles d'écran, dont un téléphone en paysage).
- Formatage : `dart format -l 120 lib test`.
- Les sources domotiques implémentent `HomeBackend` (`lib/data/home_backend.dart`) ;
  le mode démo (`DemoBackend`) est la source par défaut.
- L'APK est produit par `.github/workflows/build-apk.yml` (artefact `sdash-apk`) et publié
  en Release (`sdash.apk`) à chaque envoi sur la branche par défaut.
- Le README est une **vitrine** de l'appli, demandée par l'utilisateur : promesse, raisons de l'adopter, fonctionnalités illustrées, prise en main, questions fréquentes, famille sPack. Le pratique va dans `docs/GUIDE.md`, le technique dans `docs/DEVELOPPEMENT.md`. Ton publicitaire mais vrai : n'annoncer que ce que l'appli fait réellement.
- Logo : sDash et sPhone (autre application de l'utilisateur) forment sa marque « s » ; il a
  demandé que leurs logos aient un point commun tout en étant bien distincts. Règles : même
  carré arrondi orange `#C2571A`, même trait clair à bouts ronds, le dessin de chaque application est **centré** dans le carré, et **le point ambre est posé ensuite dans l'angle en haut à droite**, toujours au même endroit et de la même taille (l'utilisateur a demandé de ne pas décaler le dessin pour faire de la place au point). Seul le dessin change : maison
  pour sDash, téléphone pour sPhone ; le « S » seul est le signe de la marque (c'était
  l'ancien logo de sDash). À plat, sans texture ni dégradé.
  Source : `tools/logo/generer_logo.py` (identique dans les dépôts sDash, sPhone et sDrop, à garder synchronisé)
  → `docs/logo/*.svg`, puis `tools/logo/exporter.py` → PNG (mipmaps Android, icônes web,
  `assets/branding/logo.png`). Le fond de l'icône adaptative Android est la couleur
  `sdash_icon_background` (`values/colors.xml`).
