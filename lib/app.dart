import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'data/settings.dart';
import 'state/home_controller.dart';
import 'state/home_scope.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';
import 'ui/zoom.dart';

class SDashApp extends StatefulWidget {
  const SDashApp({super.key, required this.controller});

  final HomeController controller;

  @override
  State<SDashApp> createState() => _SDashAppState();
}

class _SDashAppState extends State<SDashApp> {
  static final _light = buildTheme(Brightness.light);
  static final _dark = buildTheme(Brightness.dark);

  late AppThemeMode _mode = widget.controller.settings.theme;
  late UiSize _size = widget.controller.settings.uiSize;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  /// L'application entière n'est reconstruite que si le thème ou la taille choisis changent.
  void _onControllerChanged() {
    final mode = widget.controller.settings.theme;
    final size = widget.controller.settings.uiSize;
    if (mode != _mode || size != _size) {
      setState(() {
        _mode = mode;
        _size = size;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return HomeScope(
      controller: widget.controller,
      child: MaterialApp(
        title: 'sDash',
        debugShowCheckedModeBanner: false,
        theme: _light,
        darkTheme: _dark,
        themeMode: switch (_mode) {
          AppThemeMode.auto => ThemeMode.system,
          AppThemeMode.light => ThemeMode.light,
          AppThemeMode.dark => ThemeMode.dark,
        },
        locale: const Locale('fr', 'FR'),
        supportedLocales: const [Locale('fr', 'FR')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) =>
            UiZoom(scale: uiScaleFor(_size, MediaQuery.sizeOf(context)), child: child ?? const SizedBox()),
        home: const Shell(),
      ),
    );
  }
}
