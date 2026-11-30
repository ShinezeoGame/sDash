import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state/home_controller.dart';
import '../state/home_scope.dart';
import 'navigation.dart';
import 'pages/climate_page.dart';
import 'pages/covers_page.dart';
import 'pages/dashboard_page.dart';
import 'pages/devices_page.dart';
import 'pages/lights_page.dart';
import 'pages/settings_page.dart';
import 'theme.dart';

/// Structure de l'application : navigation (à gauche sur tablette, en bas sur
/// téléphone) et page active.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  AppSection _section = AppSection.dashboard;
  StreamSubscription<AppMessage>? _messages;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messages ??= HomeScope.read(context).messages.listen(_showMessage);
  }

  @override
  void dispose() {
    _messages?.cancel();
    super.dispose();
  }

  void _showMessage(AppMessage message) {
    if (!mounted) return;
    final c = context.colors;
    final wide = MediaQuery.sizeOf(context).width >= 700;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          width: wide ? 520 : null,
          duration: Duration(seconds: message.isError ? 5 : 3),
          content: Row(
            children: [
              Icon(
                message.isError ? Icons.error_outline_rounded : Icons.check_circle_rounded,
                color: message.isError ? c.danger : c.success,
              ),
              const SizedBox(width: 12),
              Expanded(child: Text(message.text)),
            ],
          ),
        ),
      );
  }

  void _go(AppSection section) {
    if (section == _section) return;
    HapticFeedback.selectionClick();
    setState(() => _section = section);
  }

  Widget _page(AppSection section) => switch (section) {
    AppSection.dashboard => const DashboardPage(),
    AppSection.lights => const LightsPage(),
    AppSection.climate => const ClimatePage(),
    AppSection.covers => const CoversPage(),
    AppSection.devices => const DevicesPage(),
    AppSection.settings => const SettingsPage(),
  };

  void _setNavHidden(bool hidden) {
    final home = HomeScope.read(context);
    HapticFeedback.selectionClick();
    home.updateSettings(home.settings.copyWith(navHidden: hidden));
  }

  @override
  Widget build(BuildContext context) {
    final home = HomeScope.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 700;
    final navHidden = home.settings.navHidden;
    final dark = Theme.of(context).brightness == Brightness.dark;

    final page = Padding(
      padding: wide ? const EdgeInsets.fromLTRB(24, 20, 24, 0) : const EdgeInsets.fromLTRB(14, 12, 14, 0),
      child: !home.ready
          ? const Center(child: CircularProgressIndicator())
          : AnimatedSwitcher(
              duration: const Duration(milliseconds: 160),
              layoutBuilder: (current, previous) => Stack(fit: StackFit.expand, children: [...previous, ?current]),
              child: KeyedSubtree(key: ValueKey(_section), child: _page(_section)),
            ),
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      // Barres système assorties au thème quand le plein écran est désactivé.
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
        statusBarBrightness: dark ? Brightness.dark : Brightness.light,
        systemNavigationBarColor: context.colors.background,
        systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
      ),
      child: Scaffold(
        body: SafeArea(
          child: ShellNav(
            current: _section,
            goTo: _go,
            child: Stack(
              children: [
                Positioned.fill(
                  child: wide
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (!navHidden)
                              _NavRail(selected: _section, onSelect: _go, onHide: () => _setNavHidden(true)),
                            Expanded(child: page),
                          ],
                        )
                      : Column(
                          children: [
                            Expanded(child: page),
                            if (!navHidden)
                              _BottomNav(selected: _section, onSelect: _go, onHide: () => _setNavHidden(true)),
                          ],
                        ),
                ),
                // Menu masqué : un petit bouton discret le fait réapparaître.
                if (navHidden) Positioned(left: 8, bottom: 8, child: _ShowNavButton(onTap: () => _setNavHidden(false))),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NavRail extends StatelessWidget {
  const _NavRail({required this.selected, required this.onSelect, required this.onHide});

  final AppSection selected;
  final ValueChanged<AppSection> onSelect;
  final VoidCallback onHide;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      width: 96,
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(right: BorderSide(color: c.border)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Écran bas (téléphone en paysage) : entrées resserrées pour que tout tienne sans défiler.
          final dense = constraints.maxHeight < 520;
          final gap = dense ? 4.0 : 6.0;
          Widget item(AppSection s) => _NavItem(
            key: ValueKey('nav-${s.name}'),
            section: s,
            selected: s == selected,
            dense: dense,
            onTap: () => onSelect(s),
          );
          return SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: IntrinsicHeight(
                child: Column(
                  // Toutes les entrées ont la même largeur, quelle que soit la longueur du libellé.
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final s in AppSection.values.where((s) => s != AppSection.settings)) ...[
                      item(s),
                      SizedBox(height: gap),
                    ],
                    const Spacer(),
                    item(AppSection.settings),
                    SizedBox(height: gap),
                    _HideNavButton(
                      onTap: onHide,
                      icon: Icons.keyboard_double_arrow_left_rounded,
                      height: dense ? 36 : 44,
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _BottomNav extends StatelessWidget {
  const _BottomNav({required this.selected, required this.onSelect, required this.onHide});

  final AppSection selected;
  final ValueChanged<AppSection> onSelect;
  final VoidCallback onHide;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.border)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      child: Row(
        children: [
          for (final s in AppSection.values)
            Expanded(
              child: _NavItem(
                key: ValueKey('nav-${s.name}'),
                section: s,
                selected: s == selected,
                onTap: () => onSelect(s),
              ),
            ),
          SizedBox(
            width: 32,
            child: _HideNavButton(onTap: onHide, icon: Icons.keyboard_double_arrow_down_rounded),
          ),
        ],
      ),
    );
  }
}

/// Petit bouton « Masquer le menu », discret, au bout de la barre de navigation.
class _HideNavButton extends StatelessWidget {
  const _HideNavButton({required this.onTap, required this.icon, this.height = 44});

  final VoidCallback onTap;
  final IconData icon;
  final double height;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Tooltip(
      message: 'Masquer le menu',
      child: Semantics(
        button: true,
        label: 'Masquer le menu',
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            height: height,
            child: Icon(icon, size: 22, color: c.textFaint),
          ),
        ),
      ),
    );
  }
}

/// Menu masqué : petit bouton rond, en bas à gauche, qui le fait réapparaître.
class _ShowNavButton extends StatelessWidget {
  const _ShowNavButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Tooltip(
      message: 'Afficher le menu',
      child: Semantics(
        button: true,
        label: 'Afficher le menu',
        excludeSemantics: true,
        child: Material(
          color: c.surface,
          shape: CircleBorder(side: BorderSide(color: c.border)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox(width: 44, height: 44, child: Icon(Icons.menu_rounded, size: 22, color: c.textMuted)),
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({super.key, required this.section, required this.selected, required this.onTap, this.dense = false});

  final AppSection section;
  final bool selected;
  final VoidCallback onTap;

  /// Entrée resserrée (rail sur un écran bas).
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Semantics(
      button: true,
      selected: selected,
      label: section.label,
      excludeSemantics: true,
      child: Material(
        color: selected ? c.accentSoft : c.accentSoft.withValues(alpha: 0),
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: dense ? 5 : 9, horizontal: 2),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(section.icon, size: 26, color: selected ? c.accent : c.textMuted),
                const SizedBox(height: 4),
                // Sur un téléphone étroit, le libellé rétrécit au lieu d'être coupé.
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    section.label,
                    maxLines: 1,
                    softWrap: false,
                    style: context.text.caption.copyWith(
                      fontSize: 12.5,
                      color: selected ? c.text : c.textMuted,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
