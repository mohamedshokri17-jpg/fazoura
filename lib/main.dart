import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'riddles_data.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await Firebase.initializeApp();
    await FirebaseAnalytics.instance.logAppOpen();
  } catch (e) {
    debugPrint('Firebase init error: $e');
  }
  await MobileAds.instance.initialize();
  runApp(const FazouraApp());
}

class FazouraApp extends StatelessWidget {
  const FazouraApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'فزورة',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        fontFamily: 'Cairo',
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF4A148C),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const Directionality(
        textDirection: TextDirection.rtl,
        child: HomeScreen(),
      ),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _unlockedLevel = 0;
  int _coins = 100;
  List<Map<String, String>> _allRiddles = List.from(riddlesList);
  bool _isSyncing = false;

  @override
  void initState() {
    super.initState();
    _loadProgress();
    _syncCloudRiddles();
  }

  Future<void> _loadProgress() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _unlockedLevel = prefs.getInt('unlocked_level') ?? 0;
      _coins = prefs.getInt('coins') ?? 100;
    });
  }

  Future<void> _syncCloudRiddles() async {
    setState(() => _isSyncing = true);
    try {
      final snapshot = await FirebaseFirestore.instance
          .collection('riddles')
          .get()
          .timeout(const Duration(seconds: 6));

      if (snapshot.docs.isNotEmpty) {
        final List<Map<String, String>> cloudRiddles = [];
        for (var doc in snapshot.docs) {
          final data = doc.data();
          final q = data['question']?.toString().trim() ?? '';
          final a = data['answer']?.toString().trim() ?? '';
          final h = data['hint']?.toString().trim() ?? 'فكّر جيداً في الكلمات';
          if (q.isNotEmpty && a.isNotEmpty) {
            cloudRiddles.add({'question': q, 'answer': a, 'hint': h});
          }
        }
        if (cloudRiddles.isNotEmpty && mounted) {
          setState(() {
            _allRiddles = [...cloudRiddles, ...riddlesList];
          });
        }
      }
    } catch (e) {
      debugPrint('Cloud sync skipped: $e');
    } finally {
      if (mounted) setState(() => _isSyncing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF2E0854), Color(0xFF140328)],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(16.0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        color: Colors.amber.withOpacity(0.2),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: Colors.amber),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.monetization_on, color: Colors.amber, size: 22),
                          const SizedBox(width: 6),
                          Text(
                            '$_coins',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: Colors.amber,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Row(
                      children: [
                        if (_isSyncing)
                          const Padding(
                            padding: EdgeInsets.only(left: 8.0),
                            child: SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.amber),
                            ),
                          ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.1),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            'المرحلة ${_unlockedLevel + 1} / ${_allRiddles.length}',
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.amber.withOpacity(0.15),
                  border: Border.all(color: Colors.amber, width: 3),
                ),
                child: const Icon(Icons.lightbulb, size: 80, color: Colors.amber),
              ),
              const SizedBox(height: 20),
              const Text(
                'فَـزُّورَة',
                style: TextStyle(
                  fontSize: 48,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                  letterSpacing: 2,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'تحدّى ذكاءك مع ${_allRiddles.length} فزورة متنوعة!',
                style: const TextStyle(fontSize: 16, color: Colors.white70),
              ),
              const Spacer(),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 40),
                child: SizedBox(
                  width: double.infinity,
                  height: 60,
                  child: ElevatedButton.icon(
                    onPressed: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => Directionality(
                            textDirection: TextDirection.rtl,
                            child: GameScreen(
                              initialLevel: _unlockedLevel,
                              riddles: _allRiddles,
                            ),
                          ),
                        ),
                      );
                      _loadProgress();
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.amber,
                      foregroundColor: Colors.black,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(30),
                      ),
                    ),
                    icon: const Icon(Icons.play_arrow, size: 32),
                    label: const Text(
                      'ابدأ اللعب',
                      style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 40),
                child: SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => Directionality(
                            textDirection: TextDirection.rtl,
                            child: LevelsScreen(
                              unlockedLevel: _unlockedLevel,
                              riddles: _allRiddles,
                            ),
                          ),
                        ),
                      );
                      _loadProgress();
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white54),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(30),
                      ),
                    ),
                    icon: const Icon(Icons.grid_view),
                    label: const Text('اختيار المرحلة', style: TextStyle(fontSize: 18)),
                  ),
                ),
              ),
              const Spacer(),
            ],
          ),
        ),
      ),
    );
  }
}

class LevelsScreen extends StatelessWidget {
