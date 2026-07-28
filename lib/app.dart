import 'package:flutter/material.dart';

import 'presentation/home_screen.dart';

class RotDuamApp extends StatelessWidget {
  const RotDuamApp({super.key});

  @override
  Widget build(BuildContext context) {
    const appleBlue = Color(0xFF0071E3);
    const nearBlack = Color(0xFF1D1D1F);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'รถด่วน · Rot Duam',
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.light,
        scaffoldBackgroundColor: const Color(0xFFF5F5F7),
        colorScheme: ColorScheme.fromSeed(
          seedColor: appleBlue,
          primary: appleBlue,
          surface: Colors.white,
          onSurface: nearBlack,
        ),
        textTheme: const TextTheme(
          displaySmall: TextStyle(
            color: nearBlack,
            fontSize: 34,
            fontWeight: FontWeight.w700,
            height: 1.08,
            letterSpacing: -0.8,
          ),
          headlineSmall: TextStyle(
            color: nearBlack,
            fontSize: 22,
            fontWeight: FontWeight.w700,
            height: 1.15,
            letterSpacing: -0.35,
          ),
          titleMedium: TextStyle(
            color: nearBlack,
            fontSize: 17,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.25,
          ),
          bodyMedium: TextStyle(
            color: nearBlack,
            fontSize: 15,
            height: 1.35,
            letterSpacing: -0.2,
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: appleBlue,
            foregroundColor: Colors.white,
            minimumSize: const Size.fromHeight(50),
            shape: const StadiumBorder(),
            textStyle: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        bottomSheetTheme: const BottomSheetThemeData(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
        ),
      ),
      home: const HomeScreen(),
    );
  }
}
