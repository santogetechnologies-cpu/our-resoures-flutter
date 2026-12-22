import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'core/theme/app_theme.dart';
import 'core/utils/supabase_auth_storage.dart';
import 'core/utils/url_strategy.dart';
import 'features/admin/admin_dashboard_screen.dart';
import 'features/start/start_screen.dart';

void main() async {
  configureUrlStrategy();
  WidgetsFlutterBinding.ensureInitialized();

  await Supabase.initialize(
    url: 'https://ixiqxjehitfgdfomyffs.supabase.co',
    publishableKey: 'sb_publishable__sKDe2K6_6FiJyU5eY8Ehg_Kal-BBkB',
    authOptions: FlutterAuthClientOptions(
      localStorage: SafeLocalStorage(
        persistSessionKey: 'sb-ixiqxjehitfgdfomyffs-auth-token',
      ),
      pkceAsyncStorage: SafeGotrueAsyncStorage(),
    ),
  );

  // Set Mapbox Access Token on mobile platforms via build-time config or Info.plist
  if (!kIsWeb) {
    const mapboxAccessToken = String.fromEnvironment('MAPBOX_ACCESS_TOKEN');
    if (mapboxAccessToken.isNotEmpty) {
      try {
        MapboxOptions.setAccessToken(mapboxAccessToken);
      } catch (_) {}
    }
  }

  // Use portrait mobile view on handheld Android/iOS devices
  if (!kIsWeb) {
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]);
    await SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.edgeToEdge,
    );
  }

  runApp(const OurResourcesApp());
}

class AppScrollBehavior extends MaterialScrollBehavior {
  const AppScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
    PointerDeviceKind.unknown,
  };

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    return const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());
  }
}

class OurResourcesApp extends StatelessWidget {
  const OurResourcesApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ثرواتنا من أرضنا',
      debugShowCheckedModeBanner: false,
      scrollBehavior: const AppScrollBehavior(),
      theme: AppTheme.theme,
      locale: const Locale('ar', 'SA'),
      supportedLocales: const [
        Locale('ar', 'SA'),
        Locale('en', 'US'),
      ],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: child ?? const SizedBox.shrink(),
        );
      },
      onGenerateRoute: (settings) {
        final rawName = settings.name ?? '/';
        final parsed = Uri.tryParse(rawName);
        final normalizedPath =
            (parsed?.path ?? rawName).replaceAll(RegExp(r'/+$'), '');
        final isQueryAdmin = parsed?.queryParameters['page'] == 'admin' ||
            parsed?.queryParameters.containsKey('admin') == true;
        final rawFragment = parsed?.fragment.isNotEmpty == true
            ? parsed!.fragment
            : Uri.base.fragment;
        final normalizedFragment =
            rawFragment.replaceAll(RegExp(r'/+$'), '');

        if (normalizedPath == '/admin' ||
            isQueryAdmin ||
            normalizedFragment == '/admin' ||
            normalizedFragment == 'admin') {
          return MaterialPageRoute(
            settings: const RouteSettings(name: '/admin'),
            builder: (_) => const AdminDashboardScreen(),
          );
        }

        return MaterialPageRoute(
          settings: const RouteSettings(name: '/'),
          builder: (_) => const StartScreen(),
        );
      },
    );
  }
}
