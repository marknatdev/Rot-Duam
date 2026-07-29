import 'package:flutter/material.dart';

import 'presentation/home_screen.dart';

class RotDuamApp extends StatelessWidget {
  const RotDuamApp({super.key, this.currentLocationLoader});

  final CurrentLocationLoader? currentLocationLoader;

  @override
  Widget build(BuildContext context) {
    const mapBlue = Color(0xFF1A73E8);
    const ink = Color(0xFF202124);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'รถด่วน · Rot Duam',
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.light,
        scaffoldBackgroundColor: const Color(0xFFF8F9FA),
        colorScheme: ColorScheme.fromSeed(
          seedColor: mapBlue,
          primary: mapBlue,
          surface: Colors.white,
          onSurface: ink,
          outline: const Color(0xFFDADCE0),
        ),
        textTheme: const TextTheme(
          displaySmall: TextStyle(
            color: ink,
            fontSize: 32,
            fontWeight: FontWeight.w600,
            height: 1.12,
          ),
          headlineSmall: TextStyle(
            color: ink,
            fontSize: 22,
            fontWeight: FontWeight.w600,
            height: 1.2,
          ),
          titleMedium: TextStyle(
            color: ink,
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
          bodyMedium: TextStyle(color: ink, fontSize: 14, height: 1.4),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: mapBlue,
            foregroundColor: Colors.white,
            minimumSize: const Size.fromHeight(48),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            textStyle: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        bottomSheetTheme: const BottomSheetThemeData(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
        ),
      ),
      home: HomeScreen(currentLocationLoader: currentLocationLoader),
    );
  }
}
