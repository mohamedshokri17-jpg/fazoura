import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'riddles_data.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
    await MobileAds.instance.initialize();
  }
  runApp(const FazouraApp());
}

class FazouraApp extends StatelessWidget {
  const FazouraApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'فزورة',
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF141E30),
        primaryColor: const Color(0xFFF39C12),
      ),
      home: const Directionality(
        textDirection: TextDirection.rtl,
        child: FazouraGameScreen(),
      ),
    );
  }
}

class FazouraGameScreen extends StatefulWidget {
  const FazouraGameScreen({super.key});

  @override
  State<FazouraGameScreen> createState() => _FazouraGameScreenState();
}

class _FazouraGameScreenState extends State<FazouraGameScreen> {
  final List<Riddle> allRiddles = generate1000Riddles();
  int levelIndex = 0;
  int coins = 100;
  bool hintUsed = false;
  bool isLoading = true;

  List<String> shuffledLetters = [];
  List<String?> selectedLetters = [];
  List<int?> selectedSourceIndices = [];

  BannerAd? _bannerAd;
  bool _isBannerLoaded = false;
  RewardedAd? _rewardedAd;

  String get _bannerAdUnitId => Platform.isAndroid
      ? 'ca-app-pub-3940256099942544/6300978111'
      : 'ca-app-pub-3940256099942544/2934735716';

  String get _rewardedAdUnitId => Platform.isAndroid
      ? 'ca-app-pub-3940256099942544/5224354917'
      : 'ca-app-pub-3940256099942544/1712485313';

  @override
  void initState() {
    super.initState();
    _initGame();
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      _loadBannerAd();
      _loadRewardedAd();
    }
  }

  void _loadBannerAd() {
    _bannerAd = BannerAd(
      adUnitId: _bannerAdUnitId,
      size: AdSize.banner,
      request: const AdRequest(),
      listener: BannerAdListener(
        onAdLoaded: (_) => setState(() => _isBannerLoaded = true),
        onAdFailedToLoad: (ad, _) => ad.dispose(),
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

  String _normalizeArabic(String text) {
    return text
        .replaceAll(' ', '')
        .replaceAll(RegExp(r'[أإآ]'), 'ا')
        .replaceAll('ة', 'ه')
        .replaceAll('ى', 'ي');
  }

  Future<void> _initGame() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      levelIndex = prefs.getInt('saved_level') ?? 0;
      coins = prefs.getInt('saved_coins') ?? 100;
      if (levelIndex >= allRiddles.length) levelIndex = 0;
      isLoading = false;
    });
    _setupLevel();
  }

  Future<void> _saveProgress() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('saved_level', levelIndex);
    await prefs.setInt('saved_coins', coins);
  }

  void _setupLevel() {
    final answer = _normalizeArabic(allRiddles[levelIndex].answer);
    const extraArabicLetters = 'ابتثجحخدذرزسشصضطظعغفقكلمنهوي';
    final random = Random();

    List<String> letters = answer.split('');
    int gridSize = answer.length > 10 ? 14 : 12;
    while (letters.length < gridSize) {
      letters.add(extraArabicLetters[random.nextInt(extraArabicLetters.length)]);
    }
    letters.shuffle();

    setState(() {
      shuffledLetters = letters;
      selectedLetters = List<String?>.filled(answer.length, null);
      selectedSourceIndices = List<int?>.filled(answer.length, null);
      hintUsed = false;
    });
  }

  void _onLetterTap(int gridIndex) {
    if (selectedSourceIndices.contains(gridIndex)) return;
    int emptySlot = selectedLetters.indexOf(null);
    if (emptySlot == -1) return;

    setState(() {
      selectedLetters[emptySlot] = shuffledLetters[gridIndex];
      selectedSourceIndices[emptySlot] = gridIndex;
    });

    if (!selectedLetters.contains(null)) {
      _checkAnswer();
    }
  }

  void _onSlotTap(int slotIndex) {
    if (selectedLetters[slotIndex] == null) return;
    setState(() {
      selectedLetters[slotIndex] = null;
      selectedSourceIndices[slotIndex] = null;
    });
  }

  void _checkAnswer() {
    String userWord = selectedLetters.join('');
    String correctWord = _normalizeArabic(allRiddles[levelIndex].answer);

    if (userWord == correctWord) {
      Future.delayed(const Duration(milliseconds: 300), () {
        setState(() {
          coins += 20;
          levelIndex = (levelIndex + 1) % allRiddles.length;
        });
        _saveProgress();
        _setupLevel();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('أحسنت! إجابة صحيحة +20 عملة 🎉', textAlign: TextAlign.center),
            backgroundColor: Colors.green,
            duration: Duration(seconds: 1),
          ),
        );
      });
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('إجابة خاطئة! اضغط على الحروف لإزالتها', textAlign: TextAlign.center),
          backgroundColor: Colors.redAccent,
          duration: Duration(seconds: 1),
        ),
      );
    }
  }void _revealLetter() {
    if (coins < 20) {
      _showAdDialog();
      return;
    }

    String correctWord = _normalizeArabic(allRiddles[levelIndex].answer);
    int targetSlot = -1;

    for (int i = 0; i < correctWord.length; i++) {
      if (selectedLetters[i] != correctWord[i]) {
        targetSlot = i;
        break;
      }
    }

    if (targetSlot == -1) return;

    String neededChar = correctWord[targetSlot];
    int gridIdx = -1;

    for (int i = 0; i < shuffledLetters.length; i++) {
      if (shuffledLetters[i] == neededChar && !selectedSourceIndices.contains(i)) {
        gridIdx = i;
        break;
      }
    }

    if (gridIdx != -1) {
      setState(() {
        coins -= 20;
        selectedLetters[targetSlot] = neededChar;
        selectedSourceIndices[targetSlot] = gridIdx;
      });
      _saveProgress();

      if (!selectedLetters.contains(null)) {
        _checkAnswer();
      }
    }
  }

  void _buyHint() {
    if (hintUsed) return;
    if (coins >= 30) {
      setState(() {
        coins -= 30;
        hintUsed = true;
      });
      _saveProgress();
    } else {
      _showAdDialog();
    }
  }

  void _watchRewardedAd() {
    if (_rewardedAd != null) {
      _rewardedAd!.show(
        onUserEarnedReward: (_, reward) {
          setState(() => coins += 50);
          _saveProgress();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('تمت إضافة 50 عملة لرصيدك! 🪙')),
          );
        },
      );
      _rewardedAd = null;
      _loadRewardedAd();
    } else {
      setState(() => coins += 50);
      _saveProgress();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تمت إضافة 50 عملة لرصيدك! 🪙')),
      );
      _loadRewardedAd();
    }
  }

  void _showAdDialog() {
    showDialog(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: const Color(0xFF1F2E4D),
          title: const Text('احصل على عملات مجانية!'),
          content: const Text('شاهد إعلاناً قصيراً واحصل على 50 عملة ذهبية مجاناً.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('إلغاء', style: TextStyle(color: Colors.grey)),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.amber.shade700),
              onPressed: () {
                Navigator.pop(context);
                _watchRewardedAd();
              },
              icon: const Icon(Icons.play_circle_fill),
              label: const Text('شاهد إعلان (+50)'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _bannerAd?.dispose();
    _rewardedAd?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final currentRiddle = allRiddles[levelIndex];

    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F172A),
        centerTitle: true,
        title: const Text(
          'فزورة',
          style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: Colors.amber),
        ),
        leading: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.blueGrey.shade800,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              '${levelIndex + 1}/${allRiddles.length}',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
            ),
          ),
        ),
        actions: [
          GestureDetector(
            onTap: _showAdDialog,
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: Colors.amber.shade700,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                children: [
                  const Icon(Icons.monetization_on, color: Colors.white, size: 20),
                  const SizedBox(width: 4),
                  Text('$coins', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                  const SizedBox(width: 4),
                  const Icon(Icons.add_circle, size: 16, color: Colors.white),
                ],
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFF243B55), Color(0xFF141E30)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: Colors.amber.withOpacity(0.5), width: 1.5),
                      ),
                      child: Column(
                        children: [
                          const Icon(Icons.psychology, color: Colors.amber, size: 34),
                          const SizedBox(height: 8),
                          Text(
                            currentRiddle.question,
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 19, height: 1.5, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                    if (hintUsed)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        decoration: BoxDecoration(
                          color: Colors.amber.withOpacity(0.15),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.amber),
                        ),
                        child: Text(
                          '💡 تلميح: ${currentRiddle.hint}',
                          style: const TextStyle(color: Colors.amber, fontSize: 15),
                        ),
                      ),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      alignment: WrapAlignment.center,
                      children: List.generate(selectedLetters.length, (index) {
                        return GestureDetector(
                          onTap: () => _onSlotTap(index),
                          child: Container(
                            width: 38,
                            height: 44,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: selectedLetters[index] != null
                                  ? Colors.amber.shade700
                                  : const Color(0xFF1E293B),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: Colors.amber, width: 1.5),
                            ),
                            child: Text(
                              selectedLetters[index] ?? '',
                              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.white),
                            ),
                          ),
                        );
                      }),
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      children: [
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(backgroundColor: Colors.deepPurple),
                          onPressed: _revealLetter,
                          icon: const Icon(Icons.auto_fix_high, size: 18),
                          label: const Text('كشف حرف (20 🪙)'),
                        ),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(backgroundColor: Colors.teal.shade700),
                          onPressed: _buyHint,
                          icon: const Icon(Icons.lightbulb_outline, size: 18),
                          label: const Text('تلميح (30 🪙)'),
                        ),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(backgroundColor: Colors.blueGrey.shade700),
                          onPressed: _setupLevel,
                          icon: const Icon(Icons.refresh, size: 18),
                          label: const Text('إعادة'),
                        ),
                      ],
                    ),
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: shuffledLetters.length,
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 6,
                        crossAxisSpacing: 8,
                        mainAxisSpacing: 8,
                      ),
                      itemBuilder: (context, index) {
                        bool isUsed = selectedSourceIndices.contains(index);
                        return GestureDetector(
                          onTap: isUsed ? null : () => _onLetterTap(index),
                          child: Container(
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: isUsed ? Colors.grey.shade800 : const Color(0xFF334155),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              isUsed ? '' : shuffledLetters[index],
                              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.white),
                            ),
                          ),
                        );
                      },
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
