import 'dart:async';
import 'package:flutter/material.dart';
import 'services/cleanup_service.dart';
import 'screens/splash_screen.dart';
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});
  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  @override
  void initState() {
    super.initState();
    CleanupService.startTimer();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'GLS',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.blue),
home: const SplashScreen(),    );
  }
}