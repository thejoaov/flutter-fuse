const starter = r'''import 'package:material_ui/material_ui.dart';

ThemeData starterTheme(bool dark) {
  final colors =
      ColorScheme.fromSeed(
        seedColor: const Color(0xff6548d8),
        brightness: dark ? Brightness.dark : Brightness.light,
      ).copyWith(
        primary: Color(dark ? 0xffb9a9ff : 0xff6245d6),
        surface: Color(dark ? 0xff17152a : 0xffffffff),
        onSurface: Color(dark ? 0xfff5f2ff : 0xff211b39),
        onSurfaceVariant: Color(dark ? 0xffbdb7d6 : 0xff65617a),
        outlineVariant: Color(dark ? 0xff39334f : 0xffe9e7f1),
      );
  return ThemeData(
    colorScheme: colors,
    scaffoldBackgroundColor: colors.surface,
    bottomNavigationBarTheme: BottomNavigationBarThemeData(
      elevation: 0,
      backgroundColor: colors.surface,
      selectedItemColor: colors.primary,
      unselectedItemColor: colors.onSurfaceVariant,
      selectedLabelStyle: const TextStyle(
        fontWeight: FontWeight.w600,
        fontSize: 13,
      ),
      unselectedLabelStyle: const TextStyle(
        fontWeight: FontWeight.w500,
        fontSize: 13,
      ),
    ),
  );
}

class AppFrame extends StatelessWidget {
  const AppFrame({
    super.key,
    required this.name,
    required this.onToggle,
    required this.child,
  });
  final String name;
  final VoidCallback onToggle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 16, 14),
                  child: Row(
                    children: [
                      CustomPaint(
                        size: const Size(27, 36),
                        painter: _FuseMark(),
                      ),
                      const SizedBox(width: 7),
                      const Text(
                        'Fuse',
                        style: TextStyle(
                          fontSize: 27,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -1.2,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Text(
                        '/',
                        style: TextStyle(
                          fontSize: 21,
                          color: colors.outlineVariant,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 16,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: onToggle,
                        icon: Icon(
                          semanticLabel: dark
                              ? 'Use light theme'
                              : 'Use dark theme',
                          dark
                              ? Icons.light_mode_outlined
                              : Icons.dark_mode_outlined,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(child: child),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class PageBody extends StatelessWidget {
  const PageBody({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Material(
    child: DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
      ),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 6, 20, 32),
        children: children,
      ),
    ),
  );
}

class Heading extends StatelessWidget {
  const Heading(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: const TextStyle(
      fontSize: 25,
      height: 1.25,
      letterSpacing: -.8,
      fontWeight: FontWeight.w700,
    ),
  );
}

class _FuseMark extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint();
    canvas.drawPath(
      Path()
        ..moveTo(4, 12)
        ..lineTo(26, 12)
        ..lineTo(4, 36)
        ..close(),
      pen..color = const Color(0xffb5a5ff),
    );
    canvas.drawPath(
      Path()
        ..moveTo(4, 12)
        ..lineTo(20, 12)
        ..lineTo(4, 31)
        ..close(),
      pen..color = const Color(0xff4f37bd),
    );
    canvas.drawPath(
      Path()
        ..lineTo(27, 0)
        ..lineTo(0, 31)
        ..close(),
      pen..color = const Color(0xff836ef9),
    );
  }

  @override
  bool shouldRepaint(_FuseMark oldDelegate) => false;
}
''';
