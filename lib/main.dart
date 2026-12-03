import 'package:material_ui/material_ui.dart';

import 'app_state.dart';
import 'ui/home_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final app = await AppState.create();
  runApp(LogisticsManagerApp(app: app));
}

class LogisticsManagerApp extends StatelessWidget {
  const LogisticsManagerApp({super.key, required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Logistics Manager',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFF1B6EF3),
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorSchemeSeed: const Color(0xFF1B6EF3),
        brightness: Brightness.dark,
        useMaterial3: true,
      ),
      home: HomePage(app: app),
    );
  }
}
