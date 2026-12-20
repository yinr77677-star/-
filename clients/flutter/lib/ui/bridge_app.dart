import 'package:material_ui/material_ui.dart';

import 'common.dart';
import '../application/contract.dart';
import 'dashboard.dart';
import 'onboarding.dart';

/// The composition root owns and initializes the presenter.
class BridgeApp extends StatelessWidget {
  const BridgeApp({super.key, required this.presenter});

  final BridgePresenter presenter;

  @override
  Widget build(BuildContext context) {
    return BridgeScope(presenter: presenter, child: const _Application());
  }
}

class _Application extends StatelessWidget {
  const _Application();

  static final _light = _theme(Brightness.light);
  static final _dark = _theme(Brightness.dark);

  static ThemeData _theme(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final scheme =
        ColorScheme.fromSeed(
          seedColor: const Color(0xff1464e8),
          brightness: brightness,
        ).copyWith(
          primary: dark ? const Color(0xff90c2ff) : const Color(0xff135ed4),
          secondary: dark ? const Color(0xff68dfc7) : const Color(0xff007863),
          surface: dark ? const Color(0xff1e2632) : Colors.white,
          surfaceContainerLow: dark
              ? const Color(0xff263140)
              : const Color(0xfff3f7fc),
          outlineVariant: dark
              ? const Color(0xff36404c)
              : const Color(0xffe2e8f0),
        );
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(11),
    );
    final fieldBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(11),
      borderSide: BorderSide(color: scheme.outlineVariant),
    );
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      fontFamilyFallback: const [
        'PingFang SC',
        'Microsoft YaHei UI',
        'Noto Sans CJK SC',
        'WenQuanYi Micro Hei',
        'Apple Color Emoji',
        'Segoe UI Emoji',
        'Noto Color Emoji',
      ],
      scaffoldBackgroundColor: dark
          ? const Color(0xff131a24)
          : const Color(0xfff2f5fa),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
      iconButtonTheme: const IconButtonThemeData(
        style: ButtonStyle(iconSize: WidgetStatePropertyAll(20)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: shape,
          minimumSize: const Size(76, 42),
          padding: const EdgeInsets.symmetric(horizontal: 18),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: shape,
          minimumSize: const Size(62, 40),
          side: BorderSide(color: scheme.outlineVariant),
          padding: const EdgeInsets.symmetric(horizontal: 13),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerLow,
        border: fieldBorder,
        enabledBorder: fieldBorder,
        focusedBorder: fieldBorder.copyWith(
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 15,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final phase = context.presenter.phase;
    // An account transition also tears down any dialog containing contact data.
    return MaterialApp(
      key: ValueKey(phase),
      title: '消息桥',
      debugShowCheckedModeBanner: false,
      theme: _light,
      darkTheme: _dark,
      locale: const Locale('zh', 'CN'),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('zh', 'CN')],
      home: Scaffold(
        body: phase == BridgePhase.panel
            ? const Dashboard()
            : const Onboarding(),
      ),
    );
  }
}
