import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:camera_android/camera_android.dart';
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;

import 'config/app_config.dart';
import 'screens/auth_gate.dart';
import 'services/fcm_service.dart';

Future<void> main() async {
  print('Starting main...');
  WidgetsFlutterBinding.ensureInitialized();
  print('Widgets bound.');
  if (!kIsWeb && Platform.isAndroid) {
    CameraPlatform.instance = AndroidCamera();
  }
  print('Loading dotenv...');
  await dotenv.load(fileName: '.env');
  print('Loaded dotenv. Validating config...');
  AppConfig.validate();
  print('Config validated. Setting locale...');
  Intl.defaultLocale = 'th_TH';
  await initializeDateFormatting('th_TH');
  print('Locale set. Initializing Firebase...');

  print('Calling runApp...');
  runApp(const MyApp());

  // Initialize Firebase and FcmService in background so app starts instantly without ANR (mobile only)
  if (!kIsWeb) {
    Future.microtask(() async {
      try {
        print('Initializing Firebase in background...');
        await Firebase.initializeApp();
        print('Firebase initialized. Init FCM...');
        await FcmService.instance.init();
        print('FCM initialized.');
      } catch (e) {
        debugPrint('Firebase initialization failed: $e');
      }
    });
  }
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    final colorScheme =
        ColorScheme.fromSeed(
          seedColor: const Color(0xFF18C7B7),
          brightness: Brightness.light,
        ).copyWith(
          primary: const Color(0xFF0EB7A8),
          onPrimary: Colors.white,
          surface: Colors.white,
          onSurface: const Color(0xFF10233F),
        );

    return MaterialApp(
      title: 'Clock in TPS',
      debugShowCheckedModeBanner: false,
      localizationsDelegates: const [quill.FlutterQuillLocalizations.delegate],
      theme: ThemeData(
        colorScheme: colorScheme,
        scaffoldBackgroundColor: Colors.white,
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.white,
          foregroundColor: Color(0xFF10233F),
          surfaceTintColor: Colors.transparent,
          elevation: 0,
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xFFF5F7FA),
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 14,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFFE4E9F0)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFF0EB7A8), width: 1.5),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 48),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        ),
        dialogTheme: DialogThemeData(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
        ),
        datePickerTheme: DatePickerThemeData(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          headerBackgroundColor: const Color(0xFF2563EB),
          headerForegroundColor: Colors.white,
          headerHeadlineStyle: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
          headerHelpStyle: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: Colors.white.withValues(alpha: 0.85),
          ),
          weekdayStyle: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: Color(0xFF64748B),
          ),
          dayStyle: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
          dayForegroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return Colors.white;
            }
            if (states.contains(WidgetState.disabled)) {
              return const Color(0xFFCBD5E1);
            }
            return const Color(0xFF1E293B);
          }),
          dayBackgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return const Color(0xFF2563EB);
            }
            return null;
          }),
          todayForegroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return Colors.white;
            }
            return const Color(0xFF2563EB);
          }),
          todayBorder: const BorderSide(color: Color(0xFF2563EB), width: 1.5),
          yearForegroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return Colors.white;
            }
            return const Color(0xFF1E293B);
          }),
          yearBackgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return const Color(0xFF2563EB);
            }
            return null;
          }),
          cancelButtonStyle: TextButton.styleFrom(
            foregroundColor: const Color(0xFF64748B),
            textStyle: const TextStyle(fontWeight: FontWeight.w600),
          ),
          confirmButtonStyle: TextButton.styleFrom(
            foregroundColor: const Color(0xFF2563EB),
            textStyle: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        useMaterial3: true,
        textTheme: GoogleFonts.promptTextTheme(),
      ),
      home: const AuthGate(),
    );
  }
}
