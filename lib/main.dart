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
    );class LevelsScreen extends StatelessWidget {
  final int unlockedLevel;
  final List<Map<String, String>> riddles;
  const LevelsScreen({super.key, required this.unlockedLevel, required this.riddles});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('المراحل'),
        backgroundColor: const Color(0xFF2E0854),
      ),
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF2E0854), Color(0xFF140328)],
          ),
        ),
        child: GridView.builder(
          padding: const EdgeInsets.all(16),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 5,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
          ),
          itemCount: riddles.length,
          itemBuilder: (context, index) {
            final isUnlocked = index <= unlockedLevel;
            return InkWell(
              onTap: isUnlocked
                  ? () {
                      Navigator.pushReplacement(
                        context,
                        MaterialPageRoute(
                          builder: (_) => Directionality(
                            textDirection: TextDirection.rtl,
                            child: GameScreen(initialLevel: index, riddles: riddles),
                          ),
                        ),
                      );
                    }
                  : null,
              child: Container(
                decoration: BoxDecoration(
                  color: isUnlocked ? Colors.amber : Colors.white.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                alignment: Alignment.center,
                child: isUnlocked
                    ? Text(
                        '${index + 1}',
                        style: const TextStyle(
                          color: Colors.black,
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      )
                    : const Icon(Icons.lock, color: Colors.white38, size: 20),
              ),
            );
          },
        ),
      ),
    );
  }
}

class GameScreen extends StatefulWidget {
  final int initialLevel;
  final List<Map<String, String>> riddles;
  const GameScreen({super.key, required this.initialLevel, required this.riddles});

  @override
  State<GameScreen> createState() => _GameScreenState();
}

class _GameScreenState extends State<GameScreen> {
  late int _currentLevel;
  int _coins = 100;
  List<String> _userAnswer = [];
  List<String> _letterPool = [];
  List<int> _usedPoolIndices = [];
  bool _showHint = false;

  BannerAd? _bannerAd;
  bool _isBannerLoaded = false;
  RewardedAd? _rewardedAd;

  final String _bannerAdUnitId = 'ca-app-pub-3940256099942544/6300978111';
  final String _rewardedAdUnitId = 'ca-app-pub-3940256099942544/5224354917';

  @override
  void initState() {
    super.initState();
    _currentLevel = widget.initialLevel;
    _loadDataAndInitLevel();
    _loadBannerAd();
    _loadRewardedAd();
  }

  Future<void> _loadDataAndInitLevel() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _coins = prefs.getInt('coins') ?? 100;
    });
    _setupLevel();
  }

  void _setupLevel() {
    final riddle = widget.riddles[_currentLevel];
    final cleanAnswer = riddle['answer']!.replaceAll(' ', '');
    final chars = cleanAnswer.split('');

    const arabicAlphabet = 'ابتثجحخدذرزسشصضطظعغفقكلمنهوي';
    final random = Random();
    final pool = List<String>.from(chars);
    while (pool.length < max(12, chars.length + 4)) {
      pool.add(arabicAlphabet[random.nextInt(arabicAlphabet.length)]);
    }
    pool.shuffle(random);

    setState(() {
      _userAnswer = List.filled(chars.length, '');
      _letterPool = pool;
      _usedPoolIndices = [];
      _showHint = false;
    });
  }

  void _loadBannerAd() {
    _bannerAd = BannerAd(
      adUnitId: _bannerAdUnitId,
      size: AdSize.banner,
      request: const AdRequest(),
      listener: BannerAdListener(
        onAdLoaded: (_) => setState(() => _isBannerLoaded = true),
        onAdFailedToLoad: (ad, error) {
          ad.dispose();
        },
      ),
    )..load();
  }

  void _loadRewardedAd() {
    RewardedAd.load(
      adUnitId: _rewardedAdUnitId,
      request: const AdRequest(),
      rewardedAdLoadCallback: RewardedAdLoadCallback(
        onAdLoaded: (ad) => _rewardedAd = ad,
        onAdFailedToLoad: (_) => _rewardedAd = null,
      ),
    );
  }

  void _showRewardedAd() {
    if (_rewardedAd != null) {
      _rewardedAd!.show(
        onUserEarnedReward: (_, reward) async {
          final prefs = await SharedPreferences.getInstance();
          setState(() {
            _coins += 50;
          });
          await prefs.setInt('coins', _coins);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('حصلت على 50 عملة ذهبية!')),
            );
          }
          _loadRewardedAd();
        },
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('جاري تجهيز الإعلان، حاول بعد لحظات...')),
      );
      _loadRewardedAd();
    }
  }

  void _onPoolLetterTap(int poolIndex) {
    if (_usedPoolIndices.contains(poolIndex)) return;
    final emptySlot = _userAnswer.indexOf('');
    if (emptySlot == -1) return;

    HapticFeedback.lightImpact();
    setState(() {
      _userAnswer[emptySlot] = _letterPool[poolIndex];
      _usedPoolIndices.add(poolIndex);
    });

    if (!_userAnswer.contains('')) {
      _checkAnswer();
    }
  }

  void _onAnswerSlotTap(int slotIndex) {
    if (_userAnswer[slotIndex].isEmpty) return;
    final letter = _userAnswer[slotIndex];
    final poolIdx = _usedPoolIndices.firstWhere(
      (idx) => _letterPool[idx] == letter,
      orElse: () => -1,
    );

    setState(() {
      _userAnswer[slotIndex] = '';
      if (poolIdx != -1) _usedPoolIndices.remove(poolIdx);
    });
  }

  Future<void> _checkAnswer() async {
    final riddle = widget.riddles[_currentLevel];
    final expected = riddle['answer']!.replaceAll(' ', '');
    final entered = _userAnswer.join('');

    if (entered == expected) {
      final prefs = await SharedPreferences.getInstance();
      final nextLevel = _currentLevel + 1;
      final savedUnlocked = prefs.getInt('unlocked_level') ?? 0;

      setState(() {
        _coins += 20;
      });
      await prefs.setInt('coins', _coins);
      if (nextLevel > savedUnlocked && nextLevel < widget.riddles.length) {
        await prefs.setInt('unlocked_level', nextLevel);
      }

      try {
        await FirebaseAnalytics.instance.logLevelEnd(
          levelName: 'level_${_currentLevel + 1}',
          success: 1,
        );
      } catch (_) {}

      if (!mounted) return;
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            backgroundColor: const Color(0xFF2E0854),
            title: const Text('إجابة صحيحة! 🎉', style: TextStyle(color: Colors.amber)),
            content: Text('أحسنت! الإجابة هي: ${riddle['answer']}\nربحت +20 عملة ذهبية.'),
            actions: [
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: Colors.amber, foregroundColor: Colors.black),
                onPressed: () {
                  Navigator.pop(context);
                  if (_currentLevel + 1 < widget.riddles.length) {
                    setState(() => _currentLevel++);
                    _setupLevel();
                  } else {
                    Navigator.pop(context);
                  }
                },
                child: const Text('الفزورة التالية'),
              ),
            ],
          ),
        ),
      );
    } else {
      HapticFeedback.heavyImpact();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('إجابة غير صحيحة، حاول مرة أخرى!'),
          backgroundColor: Colors.redAccent,
          duration: Duration(seconds: 1),
        ),
      );
    }
  }

  Future<void> _useHint() async {
    if (_showHint) return;
    if (_coins < 30) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('رصيدك غير كافٍ! شاهد إعلاناً للحصول على عملات.')),
      );
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _coins -= 30;
      _showHint = true;
    });
    await prefs.setInt('coins', _coins);
  }

  Future<void> _solveRiddle() async {
    if (_coins < 60) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تحتاج 60 عملة! اضغط على (+50 عملة مجاناً) لمشاهدة إعلان.')),
      );
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _coins -= 60;
    });
    await prefs.setInt('coins', _coins);

    final riddle = widget.riddles[_currentLevel];
    final cleanAnswer = riddle['answer']!.replaceAll(' ', '');
    setState(() {
      _userAnswer = cleanAnswer.split('');
    });
    await Future.delayed(const Duration(milliseconds: 400));
    _checkAnswer();
  }

  @override
  void dispose() {
    _bannerAd?.dispose();
    _rewardedAd?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final riddle = widget.riddles[_currentLevel];
    return Scaffold(
      appBar: AppBar(
        title: Text('فزورة رقم ${_currentLevel + 1}'),
        backgroundColor: const Color(0xFF2E0854),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                const Icon(Icons.monetization_on, color: Colors.amber),
                const SizedBox(width: 4),
                Text('$_coins', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.amber)),
              ],
            ),
          ),
        ],
      ),
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF2E0854), Color(0xFF140328)],
          ),
        ),
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.08),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: Colors.amber.withOpacity(0.5)),
                      ),
                      child: Text(
                        riddle['question']!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 22, height: 1.5, fontWeight: FontWeight.bold),
                      ),
                    ),
                    if (_showHint) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.amber.withOpacity(0.2),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          'تلميح: ${riddle['hint']}',
                          style: const TextStyle(color: Colors.amber, fontSize: 16),
                        ),
                      ),
                    ],
                    const SizedBox(height: 24),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      children: List.generate(_userAnswer.length, (index) {
                        return GestureDetector(
                          onTap: () => _onAnswerSlotTap(index),
                          child: Container(
                            width: 44,
                            height: 48,
                            decoration: BoxDecoration(
                              color: _userAnswer[index].isEmpty
                                  ? Colors.white.withOpacity(0.1)
                                  : Colors.amber,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: Colors.amber),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              _userAnswer[index],
                              style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.bold,
                                color: Colors.black,
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
                    const SizedBox(height: 28),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      children: List.generate(_letterPool.length, (index) {
                        final isUsed = _usedPoolIndices.contains(index);
                        return GestureDetector(
                          onTap: () => _onPoolLetterTap(index),
                          child: Container(
                            width: 46,
                            height: 46,
                            decoration: BoxDecoration(
                              color: isUsed ? Colors.white10 : const Color(0xFF6A1B9A),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: isUsed ? Colors.transparent : Colors.purpleAccent),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              isUsed ? '' : _letterPool[index],
                              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                            ),
                          ),
                        );
                      }),
                    ),
                    const SizedBox(height: 24),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      alignment: WrapAlignment.center,
                      children: [
                        ElevatedButton.icon(
                          onPressed: _useHint,
                          style: ElevatedButton.styleFrom(backgroundColor: Colors.deepPurple),
                          icon: const Icon(Icons.lightbulb_outline, color: Colors.amber),
                          label: const Text('تلميح (30)'),
                        ),
                        ElevatedButton.icon(
                          onPressed: _solveRiddle,
                          style: ElevatedButton.styleFrom(backgroundColor: Colors.orange.shade800),
                          icon: const Icon(Icons.auto_fix_high, color: Colors.white),
                          label: const Text('حل الفزورة (60)'),
                        ),
                        ElevatedButton.icon(
                          onPressed: _showRewardedAd,
                          style: ElevatedButton.styleFrom(backgroundColor: Colors.green.shade700),
                          icon: const Icon(Icons.video_library),
                          label: const Text('+50 عملة مجاناً'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (_isBannerLoaded && _bannerAd != null)
              SizedBox(
                width: _bannerAd!.size.width.toDouble(),
                height: _bannerAd!.size.height.toDouble(),
                child: AdWidget(ad: _bannerAd!),
              ),
          ],
        ),
      ),
    );
  }
}
