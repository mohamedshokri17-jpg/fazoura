import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:share_plus/share_plus.dart';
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
          seedColor: const Color(0xFF00BFA5),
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

class _HomeScreenState extends State<HomeScreen> with SingleTickerProviderStateMixin {
  int _unlockedLevel = 0;
  int _coins = 100;
  int _streakDays = 1;
  bool _soundEnabled = true;
  String _playerName = 'بطل فزورة';
  String _playerId = '';
  String _newsTicker = 'أهلاً بك في فزورة! تحدّى ذكاءك وتصدّر قائمة الأبطال 🏆';
  bool _maintenanceMode = false;
  int _hintCost = 30;
  int _instantSolveCost = 120;

  List<Map<String, String>> _allRiddles = List.from(riddlesList);
  List<Map<String, dynamic>> _customCategories = [];
  bool _isSyncing = false;
  int _secretTapCount = 0;
  late AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
    _loadLocalData();
    _syncAllCloudData();
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  String _getPlayerRank(int level) {
    if (level < 20) return 'مستكشف مبتدئ 🌱';
    if (level < 100) return 'مفكّر بارع 💡';
    if (level < 300) return 'خبير الألغاز 🏆';
    return 'أسطورة فزورة 👑';
  }

  Future<void> _loadLocalData() async {
    final prefs = await SharedPreferences.getInstance();
    int level = prefs.getInt('unlocked_level') ?? 0;
    int coins = prefs.getInt('coins') ?? 100;
    int streak = prefs.getInt('streak_days') ?? 1;
    bool sound = prefs.getBool('sound_enabled') ?? true;
    String pName = prefs.getString('player_name') ?? '';
    String pId = prefs.getString('player_id') ?? '';

    if (pId.isEmpty) {
      pId = 'player_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(999)}';
      await prefs.setString('player_id', pId);
    }
    if (pName.isEmpty) {
      pName = 'بطل_${Random().nextInt(9000) + 1000}';
      await prefs.setString('player_name', pName);
    }

    final today = DateTime.now().toIso8601String().substring(0, 10);
    final lastDate = prefs.getString('last_login_date') ?? '';

    if (lastDate != today) {
      if (lastDate.isNotEmpty) {
        final yesterday = DateTime.now().subtract(const Duration(days: 1)).toIso8601String().substring(0, 10);
        streak = (lastDate == yesterday) ? streak + 1 : 1;
      }
      final dailyReward = min(100, 20 + (streak * 10));
      coins += dailyReward;
      await prefs.setString('last_login_date', today);
      await prefs.setInt('streak_days', streak);
      await prefs.setInt('coins', coins);

      if (mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _showMoneyGunCelebration('هدية الحضور اليومي! 🎁', 'سلسلة حضورك: $streak يوم 🔥\nحصلت على +$dailyReward عملة!');
        });
      }
    }

    setState(() {
      _unlockedLevel = level;
      _coins = coins;
      _streakDays = streak;
      _soundEnabled = sound;
      _playerName = pName;
      _playerId = pId;
    });
    _updateLeaderboardProfile();
  }

  Future<void> _updateLeaderboardProfile() async {
    if (_playerId.isEmpty) return;
    try {
      await FirebaseFirestore.instance.collection('players').doc(_playerId).set({
        'id': _playerId,
        'name': _playerName,
        'coins': _coins,
        'level': _unlockedLevel + 1,
        'rank': _getPlayerRank(_unlockedLevel),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (_) {}
  }

  Future<void> _syncAllCloudData() async {
    setState(() => _isSyncing = true);
    try {
      final configDoc = await FirebaseFirestore.instance.collection('app_config').doc('settings').get().timeout(const Duration(seconds: 5));
      if (configDoc.exists) {
        final cfg = configDoc.data()!;
        final prefs = await SharedPreferences.getInstance();

        final globalGiftId = cfg['global_gift_id']?.toString() ?? '';
        final globalGiftAmount = (cfg['global_gift_amount'] as num?)?.toInt() ?? 0;
        final lastClaimedGift = prefs.getString('last_global_gift_id') ?? '';

        if (globalGiftId.isNotEmpty && globalGiftId != lastClaimedGift && globalGiftAmount > 0) {
          _coins += globalGiftAmount;
          await prefs.setInt('coins', _coins);
          await prefs.setString('last_global_gift_id', globalGiftId);
          if (mounted) {
            _showMoneyGunCelebration('هدية من قائد اللعبة! 👑🔫💸', 'أرسل لك القائد هدية فاخرة بقيمة +$globalGiftAmount عملة ذهبية!');
          }
        }

        if (mounted) {
          setState(() {
            _newsTicker = cfg['news_ticker']?.toString() ?? _newsTicker;
            _maintenanceMode = cfg['maintenance_mode'] == true;
            _hintCost = (cfg['hint_cost'] as num?)?.toInt() ?? 30;
            _instantSolveCost = (cfg['instant_solve_cost'] as num?)?.toInt() ?? 120;
          });
        }
      }

      final catSnap = await FirebaseFirestore.instance.collection('custom_categories').get().timeout(const Duration(seconds: 5));
      if (catSnap.docs.isNotEmpty && mounted) {
        setState(() {
          _customCategories = catSnap.docs.map((d) => d.data()).toList();
        });
      }

      final snapshot = await FirebaseFirestore.instance.collection('riddles').get().timeout(const Duration(seconds: 6));
      if (snapshot.docs.isNotEmpty) {
        final List<Map<String, String>> cloudRiddles = [];
        for (var doc in snapshot.docs) {
          final data = doc.data();
          final q = data['question']?.toString().trim() ?? '';
          final a = data['answer']?.toString().trim() ?? '';
          final h = data['hint']?.toString().trim() ?? 'فكّر جيداً في الكلمات';
          final c = data['category']?.toString().trim() ?? 'عامة';
          final diff = data['difficulty']?.toString().trim() ?? 'سهل';
          if (q.isNotEmpty && a.isNotEmpty) {
            cloudRiddles.add({'id': doc.id, 'question': q, 'answer': a, 'hint': h, 'category': c, 'difficulty': diff});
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

  void _showMoneyGunCelebration(String title, String message) {
    showDialog(
      context: context,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: const Color(0xFF162B32),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: const BorderSide(color: Color(0xFFFFB300), width: 2.5),
          ),
          title: Column(
            children: [
              const Text('🔫💸 🧈✨ 🧰💎', style: TextStyle(fontSize: 32)),
              const SizedBox(height: 8),
              Text(title, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFFFB300), fontWeight: FontWeight.bold)),
            ],
          ),
          content: Text(message, textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, height: 1.5)),
          actions: [
            Center(
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF00BFA5), foregroundColor: Colors.black),
                onPressed: () => Navigator.pop(context),
                child: const Text('استلام المكافأة 🎉', style: TextStyle(fontWeight: FontWeight.bold)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _onSecretIconTap() async {
    _secretTapCount++;
    if (_secretTapCount >= 25) {
      _secretTapCount = 0;
      _promptAdminPin();
    }
  }

  Future<void> _promptAdminPin() async {
    final pinController = TextEditingController();
    showDialog(
      context: context,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: const Color(0xFF162B32),
          title: const Text('بوابة القائد السرية 👑', style: TextStyle(color: Color(0xFFFFB300))),
          content: TextField(
            controller: pinController,
            obscureText: true,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(hintText: 'أدخل الرقم السري للقائد'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFFB300), foregroundColor: Colors.black),
              onPressed: () async {
                final entered = pinController.text.trim();
                Navigator.pop(context);
                if (entered.isEmpty) return;
                try {
                  final doc = await FirebaseFirestore.instance.collection('app_config').doc('settings').get();
                  final realPin = doc.data()?['admin_pin']?.toString().trim() ?? '';
                  if (realPin.isNotEmpty && entered == realPin && mounted) {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const Directionality(
                          textDirection: TextDirection.rtl,
                          child: AdminCommanderScreen(),
                        ),
                      ),
                    );
                  } else if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('الرقم السري غير صحيح!'), backgroundColor: Colors.redAccent),
                    );
                  }
                } catch (_) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('تأكد من اتصال الإنترنت للتحقق من صلاحية القائد')),
                    );
                  }
                }
              },
              child: const Text('دخول القيادة'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_maintenanceMode) {
      return Scaffold(
        body: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(24),
          decoration: const BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF0F2027), Color(0xFF203A43)])),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              GestureDetector(
                onTap: _onSecretIconTap,
                child: const Icon(Icons.engineering, size: 80, color: Color(0xFFFFB300)),
              ),
              const SizedBox(height: 20),
              const Text('تحديثات وتطوير جاري 🛠️', style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold, color: Color(0xFFFFB300))),
              const SizedBox(height: 12),
              const Text('يقوم قائد اللعبة الآن بإضافة فوازير ومكافآت جديدة.. سنعود خلال دقائق!', textAlign: TextAlign.center, style: TextStyle(fontSize: 16, height: 1.5)),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF0F2027), Color(0xFF203A43), Color(0xFF162B32)],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              if (_newsTicker.isNotEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  color: const Color(0xFFFFB300).withOpacity(0.18),
                  child: Row(
                    children: [
                      const Icon(Icons.campaign, color: Color(0xFFFFB300), size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _newsTicker,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Color(0xFFFFB300)),
                        ),
                      ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFB300).withOpacity(0.18),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: const Color(0xFFFFB300)),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.monetization_on, color: Color(0xFFFFB300), size: 18),
                              const SizedBox(width: 4),
                              Text('$_coins', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Color(0xFFFFB300))),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                          decoration: BoxDecoration(
                            color: Colors.deepOrange.withOpacity(0.2),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: Colors.deepOrangeAccent),
                          ),
                          child: Text('$_streakDays 🔥', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.orangeAccent)),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        Stack(
                          children: [
                            IconButton(
                              tooltip: 'صندوق البريد والهدايا',
                              icon: const Icon(Icons.mail_outline, color: Color(0xFFFFB300)),
                              onPressed: () async {
                                await Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => Directionality(
                                      textDirection: TextDirection.rtl,
                                      child: PlayerMailboxScreen(playerId: _playerId, playerName: _playerName),
                                    ),
                                  ),
                                );
                                _loadProgressAndSync();
                              },
                            ),
                            if (_unreadMailCount > 0)
                              Positioned(
                                right: 8,
                                top: 8,
                                child: Container(
                                  width: 10,
                                  height: 10,
                                  decoration: const BoxDecoration(color: Colors.redAccent, shape: BoxShape.circle),
                                ),
                              ),
                          ],
                        ),
                        IconButton(
                          icon: Icon(_soundEnabled ? Icons.volume_up : Icons.volume_off, color: const Color(0xFF00BFA5)),
                          onPressed: () async {
                            final prefs = await SharedPreferences.getInstance();
                            setState(() => _soundEnabled = !_soundEnabled);
                            await prefs.setBool('sound_enabled', _soundEnabled);
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              GestureDetector(
                onTap: _onSecretIconTap,
                child: ScaleTransition(
                  scale: Tween<double>(begin: 0.96, end: 1.04).animate(CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut)),
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFF00BFA5).withOpacity(0.15),
                      border: Border.all(color: const Color(0xFF00BFA5), width: 3),
                      boxShadow: [BoxShadow(color: const Color(0xFF00BFA5).withOpacity(0.35), blurRadius: 20)],
                    ),
                    child: const Icon(Icons.psychology, size: 52, color: Color(0xFF00BFA5)),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              const Text('فَـزُّورَة', style: TextStyle(fontSize: 36, fontWeight: FontWeight.bold, color: Colors.white, letterSpacing: 2)),
              InkWell(
                onTap: _changePlayerNameDialog,
                child: Container(
                  margin: const EdgeInsets.only(top: 4),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  decoration: BoxDecoration(color: Colors.white.withOpacity(0.08), borderRadius: BorderRadius.circular(16)),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Widget _buildMenuButton({
    required String title,
    required String subtitle,
    required IconData icon,
    required Color color,
    required Color textColor,
    Color? borderColor,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(20),
          border: borderColor != null ? Border.all(color: borderColor, width: 1.5) : null,
          boxShadow: [BoxShadow(color: color.withOpacity(0.25), blurRadius: 10, offset: const Offset(0, 3))],
        ),
        child: Row(
          children: [
            Icon(icon, size: 30, color: borderColor ?? textColor),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: textColor)),
                  Text(subtitle, style: TextStyle(fontSize: 11, color: textColor.withOpacity(0.85))),
                ],
              ),
            ),
            Icon(Icons.arrow_forward_ios, size: 16, color: borderColor ?? textColor),
          ],
        ),
      ),
    );
  }
}

const List<Map<String, String>> builtInSportsRiddles = [
  {'question': 'لقب أُطلق على أسطورة البرازيل رونالدو نازاريو؟', 'answer': 'الظاهرة', 'hint': 'فاز بكأس العالم مرتين مع البرازيل', 'category': 'كورة'},
  {'question': 'نادي إسباني يُلقب بالنادي الملكي وأكثر من حقق دوري الأبطال؟', 'answer': 'ريال مدريد', 'hint': 'يرتدي القميص الأبيض الشهير', 'category': 'كورة'},
  {'question': 'أول منتخب عربي وإفريقي يصل لنصف نهائي كأس العالم 2022؟', 'answer': 'المغرب', 'hint': 'يلقبون بأسود الأطلس', 'category': 'كورة'},
  {'question': 'لاعب مصري يُلقب بالملك المصري ويلعب في ليفربول؟', 'answer': 'محمد صلاح', 'hint': 'بدأ مسيرته في المقاولون العرب', 'category': 'كورة'},
  {'question': 'نادي سعودي يُلقب بالزعيم وأكثر من حقق دوري أبطال آسيا؟', 'answer': 'الهلال', 'hint': 'مقره العاصمة الرياض ويرتدي الأزرق', 'category': 'كورة'},
  {'question': 'نادي مصري يُلقب بنادي القرن في إفريقيا؟', 'answer': 'الأهلي', 'hint': 'يرتدي القميص الأحمر', 'category': 'كورة'},
  {'question': 'بطولة كروية عالمية تقام كل أربع سنوات؟', 'answer': 'كأس العالم', 'hint': 'أهم بطولة ينظمها الاتحاد الدولي فيفا', 'category': 'كورة'},
  {'question': 'عدد لاعبي فريق كرة القدم الأساسيين داخل الملعب؟', 'answer': 'أحد عشر', 'hint': 'عشرة لاعبين وحارس مرمى', 'category': 'كورة'},
];

const List<Map<String, String>> builtInProverbsRiddles = [
  {'question': 'أكمل المثل: اللي ما يعرف الصقر ...؟', 'answer': 'يشويه', 'hint': 'يُقال لمن يجهل قيمة الشيء الثمين', 'category': 'أمثال'},
  {'question': 'أكمل المثل: القرش الأبيض ينفع في اليوم ...؟', 'answer': 'الأسود', 'hint': 'يحث على الادخار لوقت الشدة', 'category': 'أمثال'},
  {'question': 'أكمل المثل: عصفور في اليد خير من عشرة على ...؟', 'answer': 'الشجرة', 'hint': 'القناعة بما تملكه أفضل من انتظار البعيد', 'category': 'أمثال'},
  {'question': 'أكمل المثل: الباب اللي يجيك منه الريح سده و...؟', 'answer': 'استريح', 'hint': 'الابتعاد عن مصدر المشاكل راحة', 'category': 'أمثال'},
  {'question': 'أكمل المثل: الصديق وقت ...؟', 'answer': 'الضيق', 'hint': 'الصديق الحقيقي يظهر عند الشدائد', 'category': 'أمثال'},
  {'question': 'أكمل المثل: من جدّ وجد ومن زرع ...؟', 'answer': 'حصد', 'hint': 'الاجتهاد يؤدي للنجاح', 'category': 'أمثال'},
  {'question': 'أكمل المثل: الجار قبل ...؟', 'answer': 'الدار', 'hint': 'اختيار الجيران الطيبين قبل شراء البيت', 'category': 'أمثال'},
  {'question': 'أكمل المثل: الوقت كالسيف إن لم تقطعه ...؟', 'answer': 'قطعك', 'hint': 'يحث على استغلال الوقت وعدم إضاعته', 'category': 'أمثال'},
];

class CategoriesScreen extends StatelessWidget {
  final int unlockedLevel;
  final List<Map<String, String>> riddles;
  final List<String> customCategories;
  final bool soundEnabled;
  final int hintCost;
  final int solveCost;

  const CategoriesScreen({
    super.key,
    required this.unlockedLevel,
    required this.riddles,
    required this.customCategories,
    required this.soundEnabled,
    required this.hintCost,
    required this.solveCost,
  });

  @override
  Widget build(BuildContext context) {
    final List<Map<String, dynamic>> categories = [
      {'name': 'تحدي الكرة والبطولات ⚽', 'filter': 'كورة', 'icon': Icons.sports_soccer, 'color': const Color(0xFF00C853)},
      {'name': 'أمثال شعبية وحكم عربي 🗣️', 'filter': 'أمثال', 'icon': Icons.format_quote, 'color': const Color(0xFFFFB300)},
      {'name': 'معلومات عامة وألغاز ذكاء 💡', 'filter': 'عامة', 'icon': Icons.lightbulb, 'color': const Color(0xFF00BFA5)},
      {'name': 'إسلاميات ودين 🕌', 'filter': 'دين', 'icon': Icons.mosque, 'color': const Color(0xFF2E7D32)},
      {'name': 'فنون وثقافة 🎨', 'filter': 'فنون', 'icon': Icons.palette, 'color': const Color(0xFF8E24AA)},
      for (var c in customCategories)
        {'name': '$c ✨', 'filter': c, 'icon': Icons.star, 'color': const Color(0xFFFF7043)},
      {'name': 'الرحلة الكاملة (الكل)', 'filter': 'all', 'icon': Icons.all_inclusive, 'color': const Color(0xFF0288D1)},
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('اختر القسم المفضل'), backgroundColor: const Color(0xFF0F2027)),
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF0F2027), Color(0xFF203A43)],
          ),
        ),
        child: ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: categories.length,
          itemBuilder: (context, index) {
            final cat = categories[index];
            final filter = cat['filter'] as String;
            List<Map<String, String>> activeList;

            if (filter == 'كورة') {
              final cloudSports = riddles.where((r) => (r['category'] ?? '').contains('كورة') || (r['category'] ?? '').contains('رياضة')).toList();
              activeList = [...cloudSports, ...builtInSportsRiddles];
            } else if (filter == 'أمثال') {
              final cloudProverbs = riddles.where((r) => (r['category'] ?? '').contains('أمثال')).toList();
              activeList = [...cloudProverbs, ...builtInProverbsRiddles];
            } else if (filter == 'all') {
              activeList = [...riddles, ...builtInSportsRiddles, ...builtInProverbsRiddles];
            } else {
              final filtered = riddles.where((r) {
                final rCat = r['category'] ?? '';
                final q = r['question'] ?? '';
                if (rCat.contains(filter)) return true;
                if (filter == 'دين' && (q.contains('نبي') || q.contains('سورة') || q.contains('قرآن') || q.contains('صلاة') || q.contains('صحابي'))) return true;
                if (filter == 'فنون' && (q.contains('شاعر') || q.contains('فيلم') || q.contains('لوحة') || q.contains('موسيقى'))) return true;
                return filter == 'عامة';
              }).toList();
              activeList = filtered.isEmpty ? riddles : filtered;
            }

            final startLevel = filter == 'all' ? min(unlockedLevel, activeList.length - 1) : 0;

            return Card(
              color: const Color(0xFF1E3A4C).withOpacity(0.85),
              margin: const EdgeInsets.only(bottom: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: BorderSide(color: (cat['color'] as Color).withOpacity(0.7), width: 1.5),
              ),
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                leading: CircleAvatar(
                  radius: 26,
                  backgroundColor: (cat['color'] as Color).withOpacity(0.2),
                  child: Icon(cat['icon'] as IconData, color: cat['color'] as Color, size: 30),
                ),
                title: Text(cat['name'] as String, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                subtitle: Text('عدد الفوازير: ${activeList.length}', style: const TextStyle(color: Colors.white70)),
                trailing: const Icon(Icons.play_circle_fill, color: Color(0xFF00BFA5), size: 34),
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => Directionality(
                        textDirection: TextDirection.rtl,
                        child: GameScreen(
                          initialLevel: startLevel,
                          riddles: activeList,
                          isMainCampaign: filter == 'all',
                          soundEnabled: soundEnabled,
                          hintCost: hintCost,
                          solveCost: solveCost,
                        ),
                      ),
                    ),
                  );
                },
              ),
            );
          },
        ),
      ),
    );
  }
}
                      Text('$_playerName (${_getPlayerRank(_unlockedLevel)})', style: const TextStyle(fontSize: 13, color: Color(0xFFFFB300), fontWeight: FontWeight.bold)),
                      const SizedBox(width: 6),
                      const Icon(Icons.edit, size: 14, color: Colors.white70),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
                  children: [
                    _buildMenuButton(
                      title: 'الأقسام والتحدي الفردي',
                      subtitle: 'كورة • أمثال شعبية • دين • فنون • ألغاز',
                      icon: Icons.category,
                      color: const Color(0xFF00BFA5),
                      textColor: Colors.black,
                      onTap: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => Directionality(
                              textDirection: TextDirection.rtl,
                              child: CategoriesScreen(
                                unlockedLevel: _unlockedLevel,
                                riddles: _allRiddles,
                                customCategories: _customCategories,
                                soundEnabled: _soundEnabled,
                                hintCost: _hintCost,
                                solveCost: _solveCost,
                              ),
                            ),
                          ),
                        );
                        _loadProgressAndSync();
                      },
                    ),
                    const SizedBox(height: 10),
                    _buildMenuButton(
                      title: 'تحدي الأصدقاء والأسرة (2-4 لاعبين)',
                      subtitle: 'تنافس مباشر على نفس الجوال ومنصة تتويج',
                      icon: Icons.groups,
                      color: const Color(0xFFFFB300),
                      textColor: Colors.black,
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => Directionality(
                              textDirection: TextDirection.rtl,
                              child: PartySetupScreen(riddles: _allRiddles),
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 10),
                    _buildMenuButton(
                      title: 'أبطال فزورة والمتصدرين 🏆',
                      subtitle: 'اعرف مركزك ونافس على سبايك الذهب والجوائز',
                      icon: Icons.emoji_events,
                      color: const Color(0xFF1E3A4C),
                      textColor: Colors.white,
                      borderColor: const Color(0xFFFFB300),
                      onTap: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => Directionality(
                              textDirection: TextDirection.rtl,
                              child: LeaderboardScreen(
                                currentPlayerId: _playerId,
                                currentPlayerName: _playerName,
                                onNameChanged: _changePlayerNameDialog,
                              ),
                            ),
                          ),
                        );
                        _loadProgressAndSync();
                      },
                    ),
                    const SizedBox(height: 10),
                    _buildMenuButton(
                      title: 'مجلس اللاعبين والدردشة المباشرة 💬',
                      subtitle: 'تحدّى اللاعبين برسائل شيك ومحمية',
                      icon: Icons.forum,
                      color: const Color(0xFF1E3A4C),
                      textColor: Colors.white,
                      borderColor: const Color(0xFF00BFA5),
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => Directionality(
                              textDirection: TextDirection.rtl,
                              child: LiveChatScreen(playerId: _playerId, playerName: _playerName),
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 10),
                    _buildMenuButton(
                      title: 'ركن الأطفال الشامل (5 ألعاب) 🦁',
                      subtitle: 'أصوات الحيوانات • أين صوتي • تركيب • تلوين • حروف',
                      icon: Icons.child_care,
                      color: const Color(0xFF26A69A),
                      textColor: Colors.white,
                      onTap: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const Directionality(
                              textDirection: TextDirection.rtl,
                              child: KidsHubScreen(),
                            ),
                          ),
                        );
                        _loadProgressAndSync();
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
  Widget _buildMenuButton({
    required String title,
    required String subtitle,
    required IconData icon,
    required Color color,
    required Color textColor,
    Color? borderColor,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(20),
          border: borderColor != null ? Border.all(color: borderColor, width: 1.5) : null,
          boxShadow: [BoxShadow(color: color.withOpacity(0.25), blurRadius: 10, offset: const Offset(0, 3))],
        ),
        child: Row(
          children: [
            Icon(icon, size: 30, color: borderColor ?? textColor),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: textColor)),
                  Text(subtitle, style: TextStyle(fontSize: 11, color: textColor.withOpacity(0.85))),
                ],
              ),
            ),
            Icon(Icons.arrow_forward_ios, size: 16, color: borderColor ?? textColor),
          ],
        ),
      ),
    );
  }
}

const List<Map<String, String>> builtInSportsRiddles = [
  {'question': 'لقب أُطلق على أسطورة البرازيل رونالدو نازاريو؟', 'answer': 'الظاهرة', 'hint': 'فاز بكأس العالم مرتين مع البرازيل', 'category': 'كورة'},
  {'question': 'نادي إسباني يُلقب بالنادي الملكي وأكثر من حقق دوري الأبطال؟', 'answer': 'ريال مدريد', 'hint': 'يرتدي القميص الأبيض الشهير', 'category': 'كورة'},
  {'question': 'أول منتخب عربي وإفريقي يصل لنصف نهائي كأس العالم 2022؟', 'answer': 'المغرب', 'hint': 'يلقبون بأسود الأطلس', 'category': 'كورة'},
  {'question': 'لاعب مصري يُلقب بالملك المصري ويلعب في ليفربول؟', 'answer': 'محمد صلاح', 'hint': 'بدأ مسيرته في المقاولون العرب', 'category': 'كورة'},
  {'question': 'نادي سعودي يُلقب بالزعيم وأكثر من حقق دوري أبطال آسيا؟', 'answer': 'الهلال', 'hint': 'مقره العاصمة الرياض ويرتدي الأزرق', 'category': 'كورة'},
  {'question': 'نادي مصري يُلقب بنادي القرن في إفريقيا؟', 'answer': 'الأهلي', 'hint': 'يرتدي القميص الأحمر', 'category': 'كورة'},
  {'question': 'بطولة كروية عالمية تقام كل أربع سنوات؟', 'answer': 'كأس العالم', 'hint': 'أهم بطولة ينظمها الاتحاد الدولي فيفا', 'category': 'كورة'},
  {'question': 'عدد لاعبي فريق كرة القدم الأساسيين داخل الملعب؟', 'answer': 'أحد عشر', 'hint': 'عشرة لاعبين وحارس مرمى', 'category': 'كورة'},
];

const List<Map<String, String>> builtInProverbsRiddles = [
  {'question': 'أكمل المثل: اللي ما يعرف الصقر ...؟', 'answer': 'يشويه', 'hint': 'يُقال لمن يجهل قيمة الشيء الثمين', 'category': 'أمثال'},
  {'question': 'أكمل المثل: القرش الأبيض ينفع في اليوم ...؟', 'answer': 'الأسود', 'hint': 'يحث على الادخار لوقت الشدة', 'category': 'أمثال'},
  {'question': 'أكمل المثل: عصفور في اليد خير من عشرة على ...؟', 'answer': 'الشجرة', 'hint': 'القناعة بما تملكه أفضل من انتظار البعيد', 'category': 'أمثال'},
  {'question': 'أكمل المثل: الباب اللي يجيك منه الريح سده و...؟', 'answer': 'استريح', 'hint': 'الابتعاد عن مصدر المشاكل راحة', 'category': 'أمثال'},
  {'question': 'أكمل المثل: الصديق وقت ...؟', 'answer': 'الضيق', 'hint': 'الصديق الحقيقي يظهر عند الشدائد', 'category': 'أمثال'},
  {'question': 'أكمل المثل: من جدّ وجد ومن زرع ...؟', 'answer': 'حصد', 'hint': 'الاجتهاد يؤدي للنجاح', 'category': 'أمثال'},
  {'question': 'أكمل المثل: الجار قبل ...؟', 'answer': 'الدار', 'hint': 'اختيار الجيران الطيبين قبل شراء البيت', 'category': 'أمثال'},
  {'question': 'أكمل المثل: الوقت كالسيف إن لم تقطعه ...؟', 'answer': 'قطعك', 'hint': 'يحث على استغلال الوقت وعدم إضاعته', 'category': 'أمثال'},
];

class CategoriesScreen extends StatelessWidget {
  final int unlockedLevel;
  final List<Map<String, String>> riddles;
  final List<String> customCategories;
  final bool soundEnabled;
  final int hintCost;
  final int solveCost;

  const CategoriesScreen({
    super.key,
    required this.unlockedLevel,
    required this.riddles,
    required this.customCategories,
    required this.soundEnabled,
    required this.hintCost,
    required this.solveCost,
  });

  @override
  Widget build(BuildContext context) {
    final List<Map<String, dynamic>> categories = [
      {'name': 'تحدي الكرة والبطولات ⚽', 'filter': 'كورة', 'icon': Icons.sports_soccer, 'color': const Color(0xFF00C853)},
      {'name': 'أمثال شعبية وحكم عربي 🗣️', 'filter': 'أمثال', 'icon': Icons.format_quote, 'color': const Color(0xFFFFB300)},
      {'name': 'معلومات عامة وألغاز ذكاء 💡', 'filter': 'عامة', 'icon': Icons.lightbulb, 'color': const Color(0xFF00BFA5)},
      {'name': 'إسلاميات ودين 🕌', 'filter': 'دين', 'icon': Icons.mosque, 'color': const Color(0xFF2E7D32)},
      {'name': 'فنون وثقافة 🎨', 'filter': 'فنون', 'icon': Icons.palette, 'color': const Color(0xFF8E24AA)},
      for (var c in customCategories)
        {'name': '$c ✨', 'filter': c, 'icon': Icons.star, 'color': const Color(0xFFFF7043)},
      {'name': 'الرحلة الكاملة (الكل)', 'filter': 'all', 'icon': Icons.all_inclusive, 'color': const Color(0xFF0288D1)},
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('اختر القسم المفضل'), backgroundColor: const Color(0xFF0F2027)),
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF0F2027), Color(0xFF203A43)],
          ),
        ),
        child: ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: categories.length,
          itemBuilder: (context, index) {
            final cat = categories[index];
            final filter = cat['filter'] as String;
            List<Map<String, String>> activeList;

            if (filter == 'كورة') {
              final cloudSports = riddles.where((r) => (r['category'] ?? '').contains('كورة') || (r['category'] ?? '').contains('رياضة')).toList();
              activeList = [...cloudSports, ...builtInSportsRiddles];
            } else if (filter == 'أمثال') {
              final cloudProverbs = riddles.where((r) => (r['category'] ?? '').contains('أمثال')).toList();
              activeList = [...cloudProverbs, ...builtInProverbsRiddles];
            } else if (filter == 'all') {
              activeList = [...riddles, ...builtInSportsRiddles, ...builtInProverbsRiddles];
            } else {
              final filtered = riddles.where((r) {
                final rCat = r['category'] ?? '';
                final q = r['question'] ?? '';
                if (rCat.contains(filter)) return true;
                if (filter == 'دين' && (q.contains('نبي') || q.contains('سورة') || q.contains('قرآن') || q.contains('صلاة') || q.contains('صحابي'))) return true;
                if (filter == 'فنون' && (q.contains('شاعر') || q.contains('فيلم') || q.contains('لوحة') || q.contains('موسيقى'))) return true;
                return filter == 'عامة';
              }).toList();
              activeList = filtered.isEmpty ? riddles : filtered;
            }

            final startLevel = filter == 'all' ? min(unlockedLevel, activeList.length - 1) : 0;

            return Card(
              color: const Color(0xFF1E3A4C).withOpacity(0.85),
              margin: const EdgeInsets.only(bottom: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: BorderSide(color: (cat['color'] as Color).withOpacity(0.7), width: 1.5),
              ),
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                leading: CircleAvatar(
                  radius: 26,
                  backgroundColor: (cat['color'] as Color).withOpacity(0.2),
                  child: Icon(cat['icon'] as IconData, color: cat['color'] as Color, size: 30),
                ),
                title: Text(cat['name'] as String, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                subtitle: Text('عدد الفوازير: ${activeList.length}', style: const TextStyle(color: Colors.white70)),
                trailing: const Icon(Icons.play_circle_fill, color: Color(0xFF00BFA5), size: 34),
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => Directionality(
                        textDirection: TextDirection.rtl,
                        child: GameScreen(
                          initialLevel: startLevel,
                          riddles: activeList,
                          isMainCampaign: filter == 'all',
                          soundEnabled: soundEnabled,
                          hintCost: hintCost,
                          solveCost: solveCost,
                        ),
                      ),
                    ),
                  );
                },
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
  final bool isMainCampaign;
  final bool soundEnabled;
  final int hintCost;
  final int solveCost;

  const GameScreen({
    super.key,
    required this.initialLevel,
    required this.riddles,
    this.isMainCampaign = true,
    this.soundEnabled = true,
    this.hintCost = 30,
    this.solveCost = 120,
  });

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
  bool _isSolved = false;

  int _sessionSolvedCount = 0;
  int _sessionTotalSeconds = 0;
  int _sessionHintsUsed = 0;

  static const int _maxSeconds = 45;
  int _secondsLeft = _maxSeconds;
  Timer? _timer;
  final FlutterTts _tts = FlutterTts();

  BannerAd? _bannerAd;
  bool _isBannerLoaded = false;
  RewardedAd? _rewardedAd;

  final String _bannerAdUnitId = 'ca-app-pub-3940256099942544/6300978111';
  final String _rewardedAdUnitId = 'ca-app-pub-3940256099942544/5224354917';

  @override
  void initState() {
    super.initState();
    _currentLevel = widget.initialLevel;
    _initTts();
    _loadDataAndInitLevel();
    _loadBannerAd();
    _loadRewardedAd();
  }

  Future<void> _initTts() async {
    await _tts.setLanguage('ar-SA');
    await _tts.setSpeechRate(0.55);
  }

  Future<void> _playEffect(String phrase) async {
    if (!widget.soundEnabled) return;
    SystemSound.play(SystemSoundType.click);
    if (phrase.isNotEmpty) {
      await _tts.speak(phrase);
    }
  }

  Future<void> _loadDataAndInitLevel() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _coins = prefs.getInt('coins') ?? 100;
    });
    _setupLevel();
  }

  void _startTimer() {
    _timer?.cancel();
    setState(() => _secondsLeft = _maxSeconds);
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || _isSolved) {
        timer.cancel();
        return;
      }
      if (_secondsLeft > 0) {
        setState(() => _secondsLeft--);
      } else {
        timer.cancel();
        _onTimeOut();
      }
    });
  }

  void _onTimeOut() {
    HapticFeedback.heavyImpact();
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: const Color(0xFF162B32),
          title: const Text('انتهى الوقت! ⏳', style: TextStyle(color: Color(0xFFFFB300))),
          content: const Text('يمكنك إعادة المحاولة أو إرسال الفزورة لصديقك على واتساب ليساعدك!'),
          actions: [
            TextButton.icon(
              onPressed: () {
                final riddle = widget.riddles[_currentLevel];
                Share.share('تحدّي فزورة 🤔:\n${riddle['question']}\n\nتعرف حلها؟ ساعدني!');
              },
              icon: const Icon(Icons.share, color: Color(0xFF25D366)),
              label: const Text('اسأل صديقك', style: TextStyle(color: Color(0xFF25D366))),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF00BFA5), foregroundColor: Colors.black),
              onPressed: () {
                Navigator.pop(context);
                _setupLevel();
              },
              child: const Text('حاول مجدداً'),
            ),
          ],
        ),
      ),
    );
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
      _isSolved = false;
    });
    _startTimer();
  }

  void _loadBannerAd() {
    _bannerAd = BannerAd(
      adUnitId: _bannerAdUnitId,
      size: AdSize.banner,
      request: const AdRequest(),
      listener: BannerAdListener(
        onAdLoaded: (_) => setState(() => _isBannerLoaded = true),
        onAdFailedToLoad: (ad, error) => ad.dispose(),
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
          setState(() => _coins += 50);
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
    if (_isSolved || _usedPoolIndices.contains(poolIndex)) return;
    final emptySlot = _userAnswer.indexOf('');
    if (emptySlot == -1) return;

    HapticFeedback.lightImpact();
    _playEffect('');
    setState(() {
      _userAnswer[emptySlot] = _letterPool[poolIndex];
      _usedPoolIndices.add(poolIndex);
    });

    if (!_userAnswer.contains('')) {
      _checkAnswer();
    }
  }

  void _onAnswerSlotTap(int slotIndex) {
    if (_isSolved || _userAnswer[slotIndex].isEmpty) return;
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

  Future<void> _checkAnswer({bool usedInstantSolve = false}) async {
    final riddle = widget.riddles[_currentLevel];
    final expected = riddle['answer']!.replaceAll(' ', '');
    final entered = _userAnswer.join('');

    if (entered == expected) {
      _timer?.cancel();
      final timeSpent = _maxSeconds - _secondsLeft;
      _sessionSolvedCount++;
      _sessionTotalSeconds += timeSpent;

      final diff = riddle['difficulty'] ?? 'سهل';
      final reward = diff == 'صعب' ? 50 : (diff == 'متوسط' ? 35 : 20);

      final prefs = await SharedPreferences.getInstance();
      final nextLevel = _currentLevel + 1;
      final savedUnlocked = prefs.getInt('unlocked_level') ?? 0;

      setState(() {
        _isSolved = true;
        if (!usedInstantSolve) _coins += reward;
      });
      await prefs.setInt('coins', _coins);
      if (widget.isMainCampaign && nextLevel > savedUnlocked && nextLevel < widget.riddles.length) {
        await prefs.setInt('unlocked_level', nextLevel);
      }

      _playEffect('أحسنت! إجابة صحيحة');

      if (_sessionSolvedCount % 5 == 0 && mounted) {
        _showPersonalityAnalysisDialog();
      }
    } else {
      HapticFeedback.heavyImpact();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('إجابة غير صحيحة، راجع الحروف وحاول مرة أخرى!'),
          backgroundColor: Colors.redAccent,
          duration: Duration(seconds: 1),
        ),
      );
    }
  }

  void _showPersonalityAnalysisDialog() {
    final avgTime = _sessionTotalSeconds / _sessionSolvedCount;
    String title;
    String desc;

    if (avgTime <= 15 && _sessionHintsUsed == 0) {
      title = 'صائد الألغاز السريع ⚡';
      desc = 'تتمتع بسرعة بديهة عالية وقدرة مذهلة على الربط الفوري دون مساعدة!';
    } else if (_sessionHintsUsed == 0) {
      title = 'المفكّر الاستراتيجي الهادي 🧠';
      desc = 'تفضّل التحليل العميق والدقة على التسرع، وتعتمد على عقلك للوصول للحل.';
    } else {
      title = 'المستكشف الذكي والمثابر 🌟';
      desc = 'تعرف كيف تستثمر الأدوات المتاحة بذكاء ولا تستسلم أمام أي تحدٍّ!';
    }

    showDialog(
      context: context,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: const Color(0xFF162B32),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: const BorderSide(color: Color(0xFF00BFA5), width: 2),
          ),
          title: const Text('تحليل أسلوب تفكيرك ✨', textAlign: TextAlign.center, style: TextStyle(color: Color(0xFFFFB300))),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Color(0xFF00BFA5))),
              const SizedBox(height: 12),
              Text(desc, textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, height: 1.5)),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF25D366), foregroundColor: Colors.white),
                onPressed: () {
                  Share.share('حصلت على لقب "$title" في لعبة فزورة! 🎉 هل تقدر تكسر رقمي وتكتشف أسلوب تفكيرك؟');
                },
                icon: const Icon(Icons.share),
                label: const Text('شارك نتيجتك على واتساب'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('متابعة اللعب', style: TextStyle(color: Color(0xFFFFB300))),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _useHint() async {
    if (_showHint || _isSolved) return;
    if (_coins < widget.hintCost) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('رصيدك غير كافٍ! شاهد إعلاناً للحصول على 50 عملة.')),
      );
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _coins -= widget.hintCost;
      _showHint = true;
      _sessionHintsUsed++;
    });
    await prefs.setInt('coins', _coins);
  }

  Future<void> _solveRiddleInstant() async {
    if (_isSolved) return;
    if (_coins < widget.solveCost) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('الحل الفوري يتطلب ${widget.solveCost} عملة! اضغط على (+50 عملة) لمشاهدة إعلان.'),
          duration: const Duration(seconds: 3),
        ),
      );
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _coins -= widget.solveCost;
      _sessionHintsUsed++;
    });
    await prefs.setInt('coins', _coins);

    final riddle = widget.riddles[_currentLevel];
    final cleanAnswer = riddle['answer']!.replaceAll(' ', '');
    setState(() {
      _userAnswer = cleanAnswer.split('');
    });
    await _checkAnswer(usedInstantSolve: true);
  }

  void _goToNextRiddle() {
    if (_currentLevel + 1 < widget.riddles.length) {
      setState(() => _currentLevel++);
      _setupLevel();
    } else {
      Navigator.pop(context);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _tts.stop();
    _bannerAd?.dispose();
    _rewardedAd?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final riddle = widget.riddles[_currentLevel];
    final timerColor = _secondsLeft > 15 ? const Color(0xFF00BFA5) : Colors.redAccent;

    return Scaffold(
      appBar: AppBar(
        title: Text('فزورة ${_currentLevel + 1}'),
        backgroundColor: const Color(0xFF0F2027),
        actions: [
          Container(
            margin: const EdgeInsets.symmetric(vertical: 10),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: timerColor.withOpacity(0.18),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: timerColor),
            ),
            child: Row(
              children: [
                Icon(Icons.timer, color: timerColor, size: 18),
                const SizedBox(width: 4),
                Text('$_secondsLeft ث', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: timerColor)),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: [
                const Icon(Icons.monetization_on, color: Color(0xFFFFB300)),
                const SizedBox(width: 4),
                Text('$_coins', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFFFFB300))),
              ],
            ),
          ),
        ],
      ),
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF0F2027), Color(0xFF203A43), Color(0xFF162B32)],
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
                      padding: const EdgeInsets.all(22),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E3A4C).withOpacity(0.75),
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: const Color(0xFF00BFA5).withOpacity(0.7), width: 1.5),
                        boxShadow: [BoxShadow(color: const Color(0xFF00BFA5).withOpacity(0.15), blurRadius: 16)],
                      ),
                      child: Text(
                        riddle['question']!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 22, height: 1.5, fontWeight: FontWeight.bold),
                      ),
                    ),
                    if (_showHint && !_isSolved) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFB300).withOpacity(0.18),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text('تلميح: ${riddle['hint']}', style: const TextStyle(color: Color(0xFFFFB300), fontSize: 16)),
                      ),
                    ],
                    const SizedBox(height: 22),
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
                                  ? Colors.white.withOpacity(0.08)
                                  : (_isSolved ? const Color(0xFF00BFA5) : const Color(0xFFFFB300)),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: _isSolved ? const Color(0xFF00BFA5) : const Color(0xFFFFB300)),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              _userAnswer[index],
                              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Colors.black),
                            ),
                          ),
                        );
                      }),
                    ),
                    const SizedBox(height: 22),
                    if (_isSolved) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: const Color(0xFF00BFA5).withOpacity(0.15),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: const Color(0xFF00BFA5), width: 2),
                        ),
                        child: Column(
                          children: [
                            const Text('تم حل الفزورة! 🎉', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Color(0xFF00BFA5))),
                            const SizedBox(height: 8),
                            Text('الإجابة: ${riddle['answer']}', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold, color: Colors.white)),
                            const SizedBox(height: 8),
                            Text('المعلومة: ${riddle['hint']}', textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, color: Color(0xFFFFB300), height: 1.4)),
                            const SizedBox(height: 16),
                            SizedBox(
                              width: double.infinity,
                              height: 50,
                              child: ElevatedButton.icon(
                                onPressed: _goToNextRiddle,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF00BFA5),
                                  foregroundColor: Colors.black,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(25)),
                                ),
                                icon: const Icon(Icons.arrow_forward),
                                label: const Text('اقرأ المعلومة واضغط للفزورة التالية', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ] else ...[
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
                                color: isUsed ? Colors.white10 : const Color(0xFF1E3A4C),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: isUsed ? Colors.transparent : const Color(0xFF00BFA5).withOpacity(0.5)),
                              ),
                              alignment: Alignment.center,
                              child: Text(isUsed ? '' : _letterPool[index], style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                            ),
                          );
                        }),
                      ),
                      const SizedBox(height: 22),
                      Wrap(
                        spacing: 8,
                        runSpacing: 10,
                        alignment: WrapAlignment.center,
                        children: [
                          ElevatedButton.icon(
                            onPressed: _useHint,
                            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF264653)),
                            icon: const Icon(Icons.lightbulb_outline, color: Color(0xFFFFB300)),
                            label: Text('تلميح (${widget.hintCost})'),
                          ),
                          ElevatedButton.icon(
                            onPressed: _solveRiddleInstant,
                            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE76F51)),
                            icon: const Icon(Icons.auto_fix_high, color: Colors.white),
                            label: Text('حل الفزورة (${widget.solveCost})'),
                          ),
                          ElevatedButton.icon(
                            onPressed: _showRewardedAd,
                            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2A9D8F)),
                            icon: const Icon(Icons.video_library),
                            label: const Text('+50 عملة'),
                          ),
                          ElevatedButton.icon(
                            onPressed: () {
                              Share.share('تحدّي فزورة 🤔:\n${riddle['question']}\n\nتعرف حلها؟ ساعدني في حلها!');
                            },
                            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF25D366), foregroundColor: Colors.white),
                            icon: const Icon(Icons.share),
                            label: const Text('اسأل صديقك واتساب'),
                          ),
                        ],
                      ),
                    ],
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
class PartySetupScreen extends StatefulWidget {
  final List<Map<String, String>> riddles;
  const PartySetupScreen({super.key, required this.riddles});

  @override
  State<PartySetupScreen> createState() => _PartySetupScreenState();
}

class _PartySetupScreenState extends State<PartySetupScreen> {
  int _playerCount = 2;
  final List<TextEditingController> _controllers = [
    TextEditingController(text: 'اللاعب 1'),
    TextEditingController(text: 'اللاعب 2'),
    TextEditingController(text: 'اللاعب 3'),
    TextEditingController(text: 'اللاعب 4'),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('إعداد الجلسة الجماعية'), backgroundColor: const Color(0xFF0F2027)),
      body: Container(
        padding: const EdgeInsets.all(20),
        decoration: const BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF0F2027), Color(0xFF203A43)])),
        child: Column(
          children: [
            const Text('اختر عدد المتنافسين:', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [2, 3, 4].map((count) {
                final selected = _playerCount == count;
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: ChoiceChip(
                    label: Text('$count لاعبين', style: TextStyle(color: selected ? Colors.black : Colors.white, fontWeight: FontWeight.bold)),
                    selected: selected,
                    selectedColor: const Color(0xFFFFB300),
                    onSelected: (_) => setState(() => _playerCount = count),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 20),
            ...List.generate(_playerCount, (i) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: TextField(
                  controller: _controllers[i],
                  decoration: InputDecoration(
                    labelText: 'اسم المتنافس ${i + 1}',
                    filled: true,
                    fillColor: Colors.white.withOpacity(0.08),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                ),
              );
            }),
            const Spacer(),
            SizedBox(
              width: double.infinity,
              height: 56,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF00BFA5), foregroundColor: Colors.black),
                onPressed: () {
                  final names = List.generate(_playerCount, (i) => _controllers[i].text.trim().isEmpty ? 'اللاعب ${i + 1}' : _controllers[i].text.trim());
                  Navigator.pushReplacement(
                    context,
                    MaterialPageRoute(
                      builder: (_) => Directionality(
                        textDirection: TextDirection.rtl,
                        child: PartyGameScreen(players: names, riddles: [...widget.riddles, ...builtInSportsRiddles, ...builtInProverbsRiddles]),
                      ),
                    ),
                  );
                },
                icon: const Icon(Icons.sports_esports, size: 28),
                label: const Text('ابدأ التحدي الجماعي (10 جولات)', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class PartyGameScreen extends StatefulWidget {
  final List<String> players;
  final List<Map<String, String>> riddles;
  const PartyGameScreen({super.key, required this.players, required this.riddles});

  @override
  State<PartyGameScreen> createState() => _PartyGameScreenState();
}

class _PartyGameScreenState extends State<PartyGameScreen> {
  late List<int> _scores;
  late List<Map<String, String>> _partyRiddles;
  int _round = 0;
  bool _showAnswer = false;

  @override
  void initState() {
    super.initState();
    _scores = List.filled(widget.players.length, 0);
    _partyRiddles = List.from(widget.riddles)..shuffle();
  }

  void _awardPoint(int playerIndex) {
    setState(() {
      if (playerIndex >= 0) _scores[playerIndex] += 10;
      if (_round + 1 < 10) {
        _round++;
        _showAnswer = false;
      } else {
        _showPodium();
      }
    });
  }

  void _showPodium() {
    final ranking = List.generate(widget.players.length, (i) => {'name': widget.players[i], 'score': _scores[i]});
    ranking.sort((a, b) => (b['score'] as int).compareTo(a['score'] as int));

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: const Color(0xFF162B32),
          title: const Text('منصة التتويج 🏆', textAlign: TextAlign.center, style: TextStyle(color: Color(0xFFFFB300), fontSize: 24)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: List.generate(ranking.length, (i) {
              return ListTile(
                leading: CircleAvatar(backgroundColor: i == 0 ? const Color(0xFFFFB300) : Colors.white24, child: Text('${i + 1}', style: const TextStyle(color: Colors.black, fontWeight: FontWeight.bold))),
                title: Text(ranking[i]['name'] as String, style: const TextStyle(fontWeight: FontWeight.bold)),
                trailing: Text('${ranking[i]['score']} نقطة', style: const TextStyle(color: Color(0xFF00BFA5), fontWeight: FontWeight.bold)),
              );
            }),
          ),
          actions: [
            ElevatedButton(
              onPressed: () {
                Navigator.pop(context);
                Navigator.pop(context);
              },
              child: const Text('إنهاء الجلسة'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final current = _partyRiddles[_round];
    return Scaffold(
      appBar: AppBar(title: Text('جولة ${_round + 1} من 10'), backgroundColor: const Color(0xFF0F2027)),
      body: Container(
        padding: const EdgeInsets.all(20),
        decoration: const BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF0F2027), Color(0xFF203A43)])),
        child: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: const Color(0xFF1E3A4C),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: const Color(0xFFFFB300)),
              ),
              child: Text(current['question']!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, height: 1.5)),
            ),
            const SizedBox(height: 16),
            if (_showAnswer)
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: const Color(0xFF00BFA5).withOpacity(0.2), borderRadius: BorderRadius.circular(14)),
                child: Text('الإجابة الصحيحة: ${current['answer']}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Color(0xFF00BFA5))),
              )
            else
              ElevatedButton.icon(
                onPressed: () => setState(() => _showAnswer = true),
                icon: const Icon(Icons.visibility),
                label: const Text('اكشف الإجابة للحكم'),
              ),
            const Spacer(),
            const Text('من أجاب أسرع؟ اضغط على اسمه لمنحه +10 نقاط:', style: TextStyle(color: Colors.white70)),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: List.generate(widget.players.length, (i) {
                return ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF00BFA5), foregroundColor: Colors.black, padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14)),
                  onPressed: () => _awardPoint(i),
                  child: Text('${widget.players[i]} (${_scores[i]})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                );
              }),
            ),
            const SizedBox(height: 10),
            TextButton(onPressed: () => _awardPoint(-1), child: const Text('لا أحد أجاب - التالي', style: TextStyle(color: Colors.white54))),
          ],
        ),
      ),
    );
  }
}

class LeaderboardScreen extends StatelessWidget {
  final String currentPlayerId;
  final String currentPlayerName;
  final VoidCallback onNameChanged;

  const LeaderboardScreen({
    super.key,
    required this.currentPlayerId,
    required this.currentPlayerName,
    required this.onNameChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('أبطال فزورة والمتصدرين 🏆'),
        backgroundColor: const Color(0xFF0F2027),
        actions: [
          TextButton.icon(
            onPressed: onNameChanged,
            icon: const Icon(Icons.edit, color: Color(0xFFFFB300), size: 18),
            label: const Text('تغيير اسمي', style: TextStyle(color: Color(0xFFFFB300))),
          ),
        ],
      ),
      body: Container(
        decoration: const BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF0F2027), Color(0xFF203A43)])),
        child: StreamBuilder<QuerySnapshot>(
          stream: FirebaseFirestore.instance.collection('players').orderBy('level', descending: true).limit(20).snapshots(),
          builder: (context, snapshot) {
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator(color: Color(0xFF00BFA5)));
            }
            final docs = snapshot.data!.docs;
            if (docs.isEmpty) {
              return const Center(child: Text('كن أول الأبطال في القائمة!'));
            }
            return ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: docs.length,
              itemBuilder: (context, index) {
                final data = docs[index].data() as Map<String, dynamic>;
                final name = data['name']?.toString() ?? 'لاعب';
                final level = (data['level'] ?? 0) + 1;
                final isMe = docs[index].id == currentPlayerId;
                Color rankColor = Colors.white24;
                if (index == 0) rankColor = const Color(0xFFFFD700);
                if (index == 1) rankColor = const Color(0xFFC0C0C0);
                if (index == 2) rankColor = const Color(0xFFCD7F32);

                return Card(
                  color: isMe ? const Color(0xFF00BFA5).withOpacity(0.25) : const Color(0xFF1E3A4C),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(color: index < 3 ? rankColor : Colors.transparent, width: 1.5),
                  ),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: rankColor,
                      child: Text('${index + 1}', style: const TextStyle(color: Colors.black, fontWeight: FontWeight.bold)),
                    ),
                    title: Text(isMe ? '$name (أنت)' : name, style: const TextStyle(fontWeight: FontWeight.bold)),
                    subtitle: Text('وصل للمرحلة $level'),
                    trailing: index < 3
                        ? Icon(Icons.emoji_events, color: rankColor, size: 28)
                        : Text('#${index + 1}', style: const TextStyle(color: Colors.white54)),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class LiveChatScreen extends StatefulWidget {
  final String playerId;
  final String playerName;
  const LiveChatScreen({super.key, required this.playerId, required this.playerName});

  @override
  State<LiveChatScreen> createState() => _LiveChatScreenState();
}

class _LiveChatScreenState extends State<LiveChatScreen> {
  final TextEditingController _msgController = TextEditingController();
  DateTime _lastSent = DateTime.fromMillisecondsSinceEpoch(0);
  final List<String> _blockedIds = [];

  final List<String> _quickPhrases = [
    'أهلاً بالجميع في فزورة! 👋',
    'مين يتحداني في قسم الكورة؟ ⚽',
    'فزورة المرحلة دي صعبة مين حلها؟ 🤔',
    'مبروك للأبطال المتصدرين اليوم! 🏆',
  ];

  final List<String> _bannedWords = ['شتم', 'كلب', 'حمار', 'غبي', 'تفو', 'قذر', 'وسخ', 'http', 'www', '010', '011', '012', '05'];

  Future<void> _sendMessage(String text, {bool isLocked = false}) async {
    if (isLocked) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('المجلس مغلق مؤقتاً من قِبل قائد اللعبة 🔒')));
      return;
    }
    final clean = text.trim();
    if (clean.isEmpty) return;

    if (DateTime.now().difference(_lastSent).inSeconds < 5) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('انتظر 5 ثوانٍ بين كل رسالة والأخرى')));
      return;
    }

    for (var bad in _bannedWords) {
      if (clean.toLowerCase().contains(bad)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('يرجى الالتزام بالآداب العامة داخل مجلس اللاعبين'), backgroundColor: Colors.redAccent),
        );
        return;
      }
    }

    _lastSent = DateTime.now();
    _msgController.clear();

    await FirebaseFirestore.instance.collection('chat_messages').add({
      'senderId': widget.playerId,
      'senderName': widget.playerName,
      'text': clean.length > 80 ? clean.substring(0, 80) : clean,
      'isAdmin': false,
      'timestamp': FieldValue.serverTimestamp(),
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('مجلس اللاعبين المباشر 💬'), backgroundColor: const Color(0xFF0F2027)),
      body: StreamBuilder<DocumentSnapshot>(
        stream: FirebaseFirestore.instance.collection('app_config').doc('settings').snapshots(),
        builder: (context, configSnap) {
          final configData = configSnap.data?.data() as Map<String, dynamic>? ?? {};
          final isLocked = configData['chat_locked'] == true;
          final pinnedNotice = configData['pinned_chat']?.toString() ?? '';

          return Container(
            decoration: const BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF0F2027), Color(0xFF203A43)])),
            child: Column(
              children: [
                if (pinnedNotice.isNotEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    color: const Color(0xFFFFB300).withOpacity(0.2),
                    child: Text('👑 رسالة القائد: $pinnedNotice', textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFFFB300), fontWeight: FontWeight.bold)),
                  ),
                Expanded(
                  child: StreamBuilder<QuerySnapshot>(
                    stream: FirebaseFirestore.instance.collection('chat_messages').orderBy('timestamp', descending: true).limit(40).snapshots(),
                    builder: (context, snap) {
                      if (!snap.hasData) return const Center(child: CircularProgressIndicator(color: Color(0xFF00BFA5)));
                      final docs = snap.data!.docs.where((d) {
                        final m = d.data() as Map<String, dynamic>;
                        return !_blockedIds.contains(m['senderId']);
                      }).toList();

                      return ListView.builder(
                        reverse: true,
                        padding: const EdgeInsets.all(12),
                        itemCount: docs.length,
                        itemBuilder: (context, i) {
                          final m = docs[i].data() as Map<String, dynamic>;
                          final isAdmin = m['isAdmin'] == true;
                          return Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: isAdmin ? const Color(0xFFFFB300).withOpacity(0.2) : const Color(0xFF1E3A4C),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: isAdmin ? const Color(0xFFFFB300) : Colors.white12),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        isAdmin ? '👑 قائد اللعبة' : (m['senderName']?.toString() ?? 'لاعب'),
                                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: isAdmin ? const Color(0xFFFFB300) : const Color(0xFF00BFA5)),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(m['text']?.toString() ?? '', style: const TextStyle(fontSize: 15)),
                                    ],
                                  ),
                                ),
                                if (!isAdmin && m['senderId'] != widget.playerId)
                                  IconButton(
                                    tooltip: 'إخفاء رسائل هذا الشخص',
                                    icon: const Icon(Icons.block, size: 18, color: Colors.white38),
                                    onPressed: () => setState(() => _blockedIds.add(m['senderId'] ?? '')),
                                  ),
                              ],
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
                SizedBox(
                  height: 42,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    children: _quickPhrases.map((phrase) {
                      return Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: ActionChip(
                          backgroundColor: const Color(0xFF1E3A4C),
                          label: Text(phrase, style: const TextStyle(fontSize: 12)),
                          onPressed: () => _sendMessage(phrase, isLocked: isLocked),
                        ),
                      );
                    }).toList(),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(10),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _msgController,
                          enabled: !isLocked,
                          maxLength: 80,
                          decoration: InputDecoration(
                            counterText: '',
                            hintText: isLocked ? 'المجلس مغلق مؤقتاً...' : 'اكتب رسالة محترمة...',
                            filled: true,
                            fillColor: Colors.white.withOpacity(0.08),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      CircleAvatar(
                        backgroundColor: const Color(0xFF00BFA5),
                        child: IconButton(
                          icon: const Icon(Icons.send, color: Colors.black),
                          onPressed: () => _sendMessage(_msgController.text, isLocked: isLocked),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
class PlayerMailboxScreen extends StatefulWidget {
  final String playerId;
  final String playerName;
  const PlayerMailboxScreen({super.key, required this.playerId, required this.playerName});

  @override
  State<PlayerMailboxScreen> createState() => _PlayerMailboxScreenState();
}

class _PlayerMailboxScreenState extends State<PlayerMailboxScreen> {
  bool _showMoneyRain = false;
  final FlutterTts _tts = FlutterTts();

  Future<void> _claimGift(DocumentSnapshot doc) async {
    final data = doc.data() as Map<String, dynamic>;
    final int amount = (data['coins'] ?? 0) as int;
    final String giftLabel = data['giftType']?.toString() ?? 'هدية من القائد';

    final prefs = await SharedPreferences.getInstance();
    final currentCoins = prefs.getInt('coins') ?? 100;
    await prefs.setInt('coins', currentCoins + amount);
    await doc.reference.update({'claimed': true});

    HapticFeedback.heavyImpact();
    setState(() => _showMoneyRain = true);
    await _tts.setLanguage('ar-SA');
    await _tts.speak('مبروك! استلمت $giftLabel بقيمة $amount عملة ذهبية');

    Future.delayed(const Duration(seconds: 3), () {
      if (mounted) setState(() => _showMoneyRain = false);
    });
  }

  @override
  void dispose() {
    _tts.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('صندوق البريد والهدايا 📬'), backgroundColor: const Color(0xFF0F2027)),
      body: Stack(
        children: [
          Container(
            decoration: const BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF0F2027), Color(0xFF203A43)])),
            child: StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance
                  .collection('player_mail')
                  .where('toPlayerId', whereIn: [widget.playerId, 'ALL'])
                  .snapshots(),
              builder: (context, snapshot) {
                if (!snapshot.hasData) return const Center(child: CircularProgressIndicator(color: Color(0xFFFFB300)));
                final docs = snapshot.data!.docs;
                if (docs.isEmpty) {
                  return const Center(child: Text('لا توجد رسائل أو هدايا حالياً 📭', style: TextStyle(fontSize: 18, color: Colors.white70)));
                }
                return ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: docs.length,
                  itemBuilder: (context, i) {
                    final m = docs[i].data() as Map<String, dynamic>;
                    final claimed = m['claimed'] == true;
                    final coins = (m['coins'] ?? 0) as int;
                    final giftType = m['giftType']?.toString() ?? 'صندوق هدية 🎁';

                    return Card(
                      color: const Color(0xFF1E3A4C),
                      margin: const EdgeInsets.only(bottom: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                        side: BorderSide(color: claimed ? Colors.white24 : const Color(0xFFFFB300), width: 1.5),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text('👑 رسالة من قائد اللعبة', style: TextStyle(color: Color(0xFFFFB300), fontWeight: FontWeight.bold)),
                                Text(giftType, style: const TextStyle(color: Color(0xFF00BFA5), fontWeight: FontWeight.bold)),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(m['message']?.toString() ?? '', style: const TextStyle(fontSize: 16, height: 1.4)),
                            if (coins > 0) ...[
                              const SizedBox(height: 12),
                              SizedBox(
                                width: double.infinity,
                                child: ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: claimed ? Colors.white24 : const Color(0xFFFFB300),
                                    foregroundColor: Colors.black,
                                  ),
                                  onPressed: claimed ? null : () => _claimGift(docs[i]),
                                  icon: Icon(claimed ? Icons.check_circle : Icons.card_giftcard),
                                  label: Text(claimed ? 'تم استلام الهدية ($coins عملة)' : 'استلم الهدية الآن (+$coins عملة) 🔫💸', style: const TextStyle(fontWeight: FontWeight.bold)),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
          if (_showMoneyRain)
            IgnorePointer(
              child: Container(
                width: double.infinity,
                height: double.infinity,
                color: Colors.black38,
                alignment: Alignment.center,
                child: const Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text('🔫💸💰🧈✨⭐', style: TextStyle(fontSize: 46)),
                    SizedBox(height: 12),
                    Text('مطر الذهب والنجوم من القائد!', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: Color(0xFFFFB300))),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class AdminCommanderScreen extends StatefulWidget {
  const AdminCommanderScreen({super.key});

  @override
  State<AdminCommanderScreen> createState() => _AdminCommanderScreenState();
}

class _AdminCommanderScreenState extends State<AdminCommanderScreen> {
  final TextEditingController _tickerController = TextEditingController();
  final TextEditingController _pinnedChatController = TextEditingController();
  final TextEditingController _catNameController = TextEditingController();
  final TextEditingController _qController = TextEditingController();
  final TextEditingController _aController = TextEditingController();
  final TextEditingController _hController = TextEditingController();
  final TextEditingController _newPinController = TextEditingController();

  String _selectedCat = 'عامة';
  String _selectedDiff = 'سهل';

  Future<void> _sendLuxuryGiftToAll(String giftType, int coins) async {
    await FirebaseFirestore.instance.collection('player_mail').add({
      'toPlayerId': 'ALL',
      'giftType': giftType,
      'coins': coins,
      'message': 'هدية ملكية من قائد اللعبة لجميع الأبطال! استمتعوا باللعب 🎉',
      'claimed': false,
      'timestamp': FieldValue.serverTimestamp(),
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تم إطلاق $giftType (+$coins عملة) لجميع اللاعبين! 🔫💸')));
    }
  }

  Future<void> _sendPrivateGift(String playerId, String playerName) async {
    final msgCtrl = TextEditingController(text: 'تحية خاصة من القائد لك يا بطل!');
    final coinsCtrl = TextEditingController(text: '500');
    String selectedGift = 'سبيكة ذهب خالص 🧈✨';

    showDialog(
      context: context,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: const Color(0xFF162B32),
          title: Text('مراسلة وإهداء: $playerName 👑', style: const TextStyle(color: Color(0xFFFFB300), fontSize: 18)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: msgCtrl, decoration: const InputDecoration(labelText: 'رسالتك الخاصة للاعب')),
                const SizedBox(height: 10),
                TextField(controller: coinsCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'كمية العملات (غير محدودة ♾️)')),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  children: [
                    ActionChip(label: const Text('كيس ذهب 150 💰'), onPressed: () { coinsCtrl.text = '150'; selectedGift = 'كيس ذهب ملكي 💰'; }),
                    ActionChip(label: const Text('سبيكة 500 🧈'), onPressed: () { coinsCtrl.text = '500'; selectedGift = 'سبيكة ذهب خالص 🧈✨'; }),
                    ActionChip(label: const Text('صندوق كنز 1000 🧰'), onPressed: () { coinsCtrl.text = '1000'; selectedGift = 'صندوق الكنز الأسطوري 🧰💎'; }),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF00BFA5), foregroundColor: Colors.black),
              onPressed: () async {
                final amount = int.tryParse(coinsCtrl.text.trim()) ?? 0;
                await FirebaseFirestore.instance.collection('player_mail').add({
                  'toPlayerId': playerId,
                  'giftType': selectedGift,
                  'coins': amount,
                  'message': msgCtrl.text.trim(),
                  'claimed': false,
                  'timestamp': FieldValue.serverTimestamp(),
                });
                if (mounted) {
                  Navigator.pop(context);
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تم إرسال الرسالة والهدية (+$amount) إلى $playerName بنجاح!')));
                }
              },
              child: const Text('إرسال الآن 🚀'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('غرفة قيادة القائد 👑 (صلاحيات ∞)'),
          backgroundColor: const Color(0xFF0F2027),
          bottom: const TabBar(
            isScrollable: true,
            indicatorColor: Color(0xFFFFB300),
            tabs: [
              Tab(text: 'الهدايا والمكافآت 🧈'),
              Tab(text: 'الأقسام والفوازير ✍️'),
              Tab(text: 'اللاعبون والبريد 👥'),
              Tab(text: 'الدردشة والإعدادات ⚙️'),
            ],
          ),
        ),
        body: Container(
          decoration: const BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF0F2027), Color(0xFF203A43)])),
          child: TabBarView(
            children: [
              ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  const Text('إطلاق هدايا فاخرة لجميع اللاعبين (رصيدك ∞):', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Color(0xFFFFB300))),
                  const SizedBox(height: 12),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF00BFA5), foregroundColor: Colors.black, padding: const EdgeInsets.all(14)),
                    onPressed: () => _sendLuxuryGiftToAll('كيس ذهب ملكي 💰', 150),
                    icon: const Icon(Icons.monetization_on),
                    label: const Text('إرسال كيس ذهب (+150 عملة) للجميع 💰'),
                  ),
                  const SizedBox(height: 10),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFFB300), foregroundColor: Colors.black, padding: const EdgeInsets.all(14)),
                    onPressed: () => _sendLuxuryGiftToAll('سبيكة ذهب خالص 🧈✨', 500),
                    icon: const Icon(Icons.workspace_premium),
                    label: const Text('إرسال سبيكة ذهب (+500 عملة) للجميع 🧈'),
                  ),
                  const SizedBox(height: 10),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE76F51), foregroundColor: Colors.white, padding: const EdgeInsets.all(14)),
                    onPressed: () => _sendLuxuryGiftToAll('صندوق الكنز الأسطوري 🧰💎', 1000),
                    icon: const Icon(Icons.redeem),
                    label: const Text('إرسال صندوق كنز (+1000 عملة) للجميع 🧰💎'),
                  ),
                  const Divider(height: 32),
                  const Text('توزيع جوائز أبطال المتصدرين (الأول والثاني والثالث):', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 10),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1E3A4C), foregroundColor: const Color(0xFFFFB300), padding: const EdgeInsets.all(14)),
                    onPressed: () async {
                      final top = await FirebaseFirestore.instance.collection('players').orderBy('level', descending: true).limit(3).get();
                     final prizes =[1000,500,150];
                      final titles = ['المركز الأول - صندوق كنز 🧰💎', 'المركز الثاني - سبيكة ذهب 🧈', 'المركز الثالث - كيس ذهب 💰'];
                      for (int i = 0; i < top.docs.length; i++) {
                        await FirebaseFirestore.instance.collection('player_mail').add({
                          'toPlayerId': top.docs[i].id,
                          'giftType': titles[i],
                          'coins': prizes[i],
                          'message': 'مبروك فوزك بـ ${titles[i]} في ترتيب أبطال فزورة!',
                          'claimed': false,
                          'timestamp': FieldValue.serverTimestamp(),
                        });
                      }
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم إرسال جوائز المراكز الثلاثة الأولى بنجاح! 🏆')));
                      }
                    },
                    icon: const Icon(Icons.emoji_events),
                    label: const Text('توزيع جوائز المراكز الثلاثة الأولى الآن 🏆'),
                  ),
                ],
              ),
              ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  const Text('1. إضافة قسم جديد للعبة:', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Color(0xFF00BFA5))),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(child: TextField(controller: _catNameController, decoration: const InputDecoration(hintText: 'اسم القسم (مثلاً: سيارات، تاريخ)'))),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        onPressed: () async {
                          final name = _catNameController.text.trim();
                          if (name.isEmpty) return;
                          await FirebaseFirestore.instance.collection('custom_categories').add({'name': name});
                          _catNameController.clear();
                          if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تم إضافة قسم "$name" بنجاح!')));
                        },
                        child: const Text('إضافة القسم ➕'),
                      ),
                    ],
                  ),
                  const Divider(height: 28),
                  const Text('2. إضافة فزورة جديدة بمستوى صعوبة:', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Color(0xFFFFB300))),
                  const SizedBox(height: 8),
                  TextField(controller: _qController, decoration: const InputDecoration(labelText: 'نص الفزورة')),
                  TextField(controller: _aController, decoration: const InputDecoration(labelText: 'الإجابة الصحيحة')),
                  TextField(controller: _hController, decoration: const InputDecoration(labelText: 'التلميح / المعلومة')),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      DropdownButton<String>(
                        value: _selectedCat,
                        items: ['عامة', 'كورة', 'أمثال', 'دين', 'فنون'].map((e) => DropdownMenuItem(value: e, child: Text('القسم: $e'))).toList(),
                        onChanged: (v) => setState(() => _selectedCat = v!),
                      ),
                      const SizedBox(width: 16),
                      DropdownButton<String>(
                        value: _selectedDiff,
                        items: ['سهل', 'متوسط', 'صعب'].map((e) => DropdownMenuItem(value: e, child: Text('الصعوبة: $e'))).toList(),
                        onChanged: (v) => setState(() => _selectedDiff = v!),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF00BFA5), foregroundColor: Colors.black),
                    onPressed: () async {
                      if (_qController.text.trim().isEmpty || _aController.text.trim().isEmpty) return;
                      await FirebaseFirestore.instance.collection('riddles').add({
                        'question': _qController.text.trim(),
                        'answer': _aController.text.trim(),
                        'hint': _hController.text.trim().isEmpty ? 'فكّر جيداً' : _hController.text.trim(),
                        'category': _selectedCat,
                        'difficulty': _selectedDiff,
                      });
                      _qController.clear();
                      _aController.clear();
                      _hController.clear();
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم نشر الفزورة فوراً لجميع اللاعبين! 🚀')));
                    },
                    icon: const Icon(Icons.publish),
                    label: const Text('نشر الفزورة الآن'),
                  ),
                  const Divider(height: 28),
                  const Text('3. الفوازير السحابية المنشورة (اضغط للحذف):', style: TextStyle(fontWeight: FontWeight.bold)),
                  StreamBuilder<QuerySnapshot>(
                    stream: FirebaseFirestore.instance.collection('riddles').snapshots(),
                    builder: (context, snap) {
                      if (!snap.hasData) return const SizedBox();
                      return Column(
                        children: snap.data!.docs.map((doc) {
                          final d = doc.data() as Map<String, dynamic>;
                          return ListTile(
                            title: Text(d['question']?.toString() ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text('${d['category']} • ${d['difficulty'] ?? 'سهل'}'),
                            trailing: IconButton(
                              icon: const Icon(Icons.delete, color: Colors.redAccent),
                              onPressed: () => doc.reference.delete(),
                            ),
                          );
                        }).toList(),
                      );
                    },
                  ),
                ],
              ),
          stream: FirebaseFirestore.instance.collection('riddles').snapshots(),
                    builder: (context, snap) {
                      if (!snap.hasData) return const SizedBox();
                      return Column(
                        children: snap.data!.docs.map((doc) {
                          final d = doc.data() as Map<String, dynamic>;
                          return ListTile(
                            title: Text(d['question']?.toString() ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text('${d['category']} • ${d['difficulty'] ?? 'سهل'}'),
                            trailing: IconButton(
                              icon: const Icon(Icons.delete, color: Colors.redAccent),
                              onPressed: () => doc.reference.delete(),
                            ),
                          );
                        }).toList(),
                      );
                    },
                  ),
                ],
              ),
              StreamBuilder<QuerySnapshot>(
                stream: FirebaseFirestore.instance.collection('players').orderBy('level', descending: true).snapshots(),
                builder: (context, snap) {
                  if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                  final docs = snap.data!.docs;
                  return ListView.builder(
                    padding: const EdgeInsets.all(14),
                    itemCount: docs.length,
                    itemBuilder: (context, i) {
                      final p = docs[i].data() as Map<String, dynamic>;
                      final pName = p['name']?.toString() ?? 'لاعب';
                      return Card(
                        color: const Color(0xFF1E3A4C),
                        child: ListTile(
                          title: Text(pName, style: const TextStyle(fontWeight: FontWeight.bold)),
                          subtitle: Text('المرحلة: ${(p['level'] ?? 0) + 1}'),
                          trailing: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFFB300), foregroundColor: Colors.black),
                            onPressed: () => _sendPrivateGift(docs[i].id, pName),
                            icon: const Icon(Icons.send, size: 16),
                            label: const Text('رسالة / هدية'),
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
              ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  TextField(controller: _tickerController, decoration: const InputDecoration(labelText: 'نص الشريط الإخباري العلوي 📢')),
                  ElevatedButton(
                    onPressed: () async {
                      await FirebaseFirestore.instance.collection('app_config').doc('settings').set({'news_ticker': _tickerController.text.trim()}, SetOptions(merge: true));
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم تحديث الشريط الإخباري!')));
                    },
                    child: const Text('تحديث الشريط الإخباري'),
                  ),
                  const SizedBox(height: 12),
                  TextField(controller: _pinnedChatController, decoration: const InputDecoration(labelText: 'رسالة مثبتة باسم القائد في الدردشة 👑')),
                  ElevatedButton(
                    onPressed: () async {
                      await FirebaseFirestore.instance.collection('app_config').doc('settings').set({'pinned_chat': _pinnedChatController.text.trim()}, SetOptions(merge: true));
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم تثبيت رسالة القائد في الدردشة!')));
                    },
                    child: const Text('نشر الرسالة المثبتة'),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
                          onPressed: () => FirebaseFirestore.instance.collection('app_config').doc('settings').set({'chat_locked': true}, SetOptions(merge: true)),
                          child: const Text('إغلاق الدردشة 🔒'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(backgroundColor: Colors.green),
                          onPressed: () => FirebaseFirestore.instance.collection('app_config').doc('settings').set({'chat_locked': false}, SetOptions(merge: true)),
                          child: const Text('فتح الدردشة 🔓'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(backgroundColor: Colors.orange),
                          onPressed: () => FirebaseFirestore.instance.collection('app_config').doc('settings').set({'maintenance_mode': true}, SetOptions(merge: true)),
                          child: const Text('تشغيل وضع الصيانة 🛠️'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(backgroundColor: Colors.teal),
                          onPressed: () => FirebaseFirestore.instance.collection('app_config').doc('settings').set({'maintenance_mode': false}, SetOptions(merge: true)),
                          child: const Text('إيقاف الصيانة ✅'),
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 24),
                  TextField(controller: _newPinController, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'تغيير الرقم السري للقائد 🔑')),
                  ElevatedButton(
                    onPressed: () async {
                      final p = _newPinController.text.trim();
                      if (p.length < 4) return;
                      await FirebaseFirestore.instance.collection('app_config').doc('settings').set({'admin_pin': p}, SetOptions(merge: true));
                      _newPinController.clear();
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم تغيير الرقم السري بنجاح!')));
                    },
                    child: const Text('حفظ الرقم السري الجديد'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

const List<Map<String, dynamic>> kidsAnimalsList = [
              
           
             
  {'ar': 'أسد', 'en': 'Lion', 'letter': 'أ', 'emoji': '🦁', 'sound': 'زئير الأسد.. ووووواااااع!', 'fact': 'الأسد هو ملك الغابة القوي ويعيش مع عائلته في مجموعات.', 'color': Color(0xFFFF8F00)},
  {'ar': 'بطة', 'en': 'Duck', 'letter': 'ب', 'emoji': '🦆', 'sound': 'صوت البطة.. كواك كواك!', 'fact': 'البطة تحب السباحة في البحيرة وتملك قدمين تساعدانها على العوم.', 'color': Color(0xFFFBC02D)},
  {'ar': 'تمساح', 'en': 'Crocodile', 'letter': 'ت', 'emoji': '🐊', 'sound': 'صوت التمساح.. غررررر!', 'fact': 'التمساح يعيش في الأنهار ويملك فكاً قوياً وجلداً سميكاً.', 'color': Color(0xFF2E7D32)},
  {'ar': 'ثعلب', 'en': 'Fox', 'letter': 'ث', 'emoji': '🦊', 'sound': 'صوت الثعلب.. ييب ييب!', 'fact': 'الثعلب حيوان ذكي وسريع وله ذيل كثيف وجميل.', 'color': Color(0xFFE65100)},
  {'ar': 'جمل', 'en': 'Camel', 'letter': 'ج', 'emoji': '🐪', 'sound': 'رغاء الجمل.. غووووو!', 'fact': 'الجمل سفينة الصحراء ويستطيع تحمل العطش لأيام طويلة.', 'color': Color(0xFF8D6E63)},
  {'ar': 'حصان', 'en': 'Horse', 'letter': 'ح', 'emoji': '🐴', 'sound': 'صهيل الحصان.. إيهههههه!', 'fact': 'الحصان سريع جداً وذكي ويحب الركض في المراعي الخضراء.', 'color': Color(0xFFD84315)},
  {'ar': 'خروف', 'en': 'Sheep', 'letter': 'خ', 'emoji': '🐑', 'sound': 'ثغاء الخروف.. ماء ماء!', 'fact': 'الخروف يغطي جسمه الصوف الدافئ الذي نصنع منه الملابس الشتوية.', 'color': Color(0xFF78909C)},
  {'ar': 'ديك', 'en': 'Rooster', 'letter': 'د', 'emoji': '🐓', 'sound': 'صياح الديك.. كوكو كوكوووو!', 'fact': 'الديك يستيقظ مبكراً عند الفجر ليوقظ المزرعة بصوته الجميل.', 'color': Color(0xFFE53935)},
  {'ar': 'ذئب', 'en': 'Wolf', 'letter': 'ذ', 'emoji': '🐺', 'sound': 'عواء الذئب.. أووووووو!', 'fact': 'الذئب يعيش في الجبال والغابات ويتمتع بحاسة سمع حادة.', 'color': Color(0xFF546E7A)},
  {'ar': 'زرافة', 'en': 'Giraffe', 'letter': 'ز', 'emoji': '🦒', 'sound': 'همهمة الزرافة.. همممم!', 'fact': 'الزرافة أطول حيوان في العالم وتأكل أوراق الأشجار العالية.', 'color': Color(0xFFFFA000)},
  {'ar': 'سمكة', 'en': 'Fish', 'letter': 'س', 'emoji': '🐠', 'sound': 'فقاعات السمكة.. بلوب بلوب!', 'fact': 'السمكة تتنفس تحت الماء وتسبح برشاقة بألوانها الزاهية.', 'color': Color(0xFF00ACC1)},
  {'ar': 'ضفدع', 'en': 'Frog', 'letter': 'ض', 'emoji': '🐸', 'sound': 'نقيق الضفدع.. ريبيت ريبيت!', 'fact': 'الضفدع يقفز عالياً ويعيش قرب البرك والأنهار.', 'color': Color(0xFF43A047)},
  {'ar': 'عصفور', 'en': 'Bird', 'letter': 'ع', 'emoji': '🐦', 'sound': 'تغريد العصفور.. صوصو صوصو!', 'fact': 'العصفور يطير بجناحيه في السماء ويبني عشه الصغير فوق الأشجار.', 'color': Color(0xFF039BE5)},
  {'ar': 'فيل', 'en': 'Elephant', 'letter': 'ف', 'emoji': '🐘', 'sound': 'صوت الفيل.. بووووووو!', 'fact': 'الفيل أضخم حيوان على اليابسة ويستخدم خرطومه الطويل للشرب والأكل.', 'color': Color(0xFF5C6BC0)},
  {'ar': 'قطة', 'en': 'Cat', 'letter': 'ق', 'emoji': '🐱', 'sound': 'مواء القطة.. مياو مياو!', 'fact': 'القطة حيوان أليف لطيف ونظيف يحب اللعب والقفز بخفة.', 'color': Color(0xFFEC407A)},
  {'ar': 'كلب', 'en': 'Dog', 'letter': 'ك', 'emoji': '🐶', 'sound': 'نباح الكلب.. هو هو هو!', 'fact': 'الكلب صديق وفيّ للإنسان ويتمتع بحاسة شم قوية جداً.', 'color': Color(0xFF6D4C41)},
  {'ar': 'نحلة', 'en': 'Bee', 'letter': 'ن', 'emoji': '🐝', 'sound': 'طنين النحلة.. ززززززز!', 'fact': 'النحلة النشيطة تجمع رحيق الأزهار وتصنع لنا العسل اللذيذ.', 'color': Color(0xFFFDD835)},
  {'ar': 'بطريق', 'en': 'Penguin', 'letter': 'ط', 'emoji': '🐧', 'sound': 'صوت البطريق.. كواك كواك!', 'fact': 'البطريق طائر جميل يعيش في الثلج ويسبح بمهارة في الماء البارد.', 'color': Color(0xFF3949AB)},
];

class KidsHubScreen extends StatelessWidget {
  const KidsHubScreen({super.key});

  @override
  Widget build(BuildContext context) {
  final activities = [
      {'title': 'عالم الحيوانات والأصوات 🦁', 'sub': '18 حيواناً وطائراً بالصوت والنطق العربي والإنجليزي', 'icon': Icons.pets, 'color': const Color(0xFFFF8F00), 'screen': const KidsAnimalsScreen()},
      {'title': 'لعبة أين صوتي؟ 🎧', 'sub': 'اسمع صوت الحيوان واختر صورته الصحيحة', 'icon': Icons.hearing, 'color': const Color(0xFF00BFA5), 'screen': const WhereIsMySoundScreen()},
      {'title': 'تركيب الصور باللمس 🧩', 'sub': 'اسحب القطع المبعثرة بيدك وركّب صورة الحيوان', 'icon': Icons.extension, 'color': const Color(0xFF7E57C2), 'screen': KidsPuzzleScreen(animal: kidsAnimalsList[0])},
     {'title': 'دفتر التلوين السحري 🎨', 'sub': 'لوّن الحيوانات والأشكال بأجمل الألوان الزاهية', 'icon': Icons.brush, 'color': const Color(0xFFEC407A), 'screen': const KidsColoringScreen()},
      {'title': 'الحروف والأرقام مع الحيوانات 🔤', 'sub': 'تعلّم الحروف العربية والأرقام بالصوت والصورة', 'icon': Icons.abc, 'color': const Color(0xFF039BE5), 'screen': const KidsLettersNumbersScreen()},
];
    return Scaffold(
      appBar: AppBar(title: const Text('ركن الأطفال التعليمي 🎈'), backgroundColor: const Color(0xFF0F2027)),
      body: Container(
        decoration: const BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF132A33), Color(0xFF1E3F4D)])),
        child: ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: activities.length,
          itemBuilder: (context, index) {
            final item = activities[index];
            final color = item['color'] as Color;
            return Card(
              color: const Color(0xFF1E3A4C),
              margin: const EdgeInsets.only(bottom: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22), side: BorderSide(color: color, width: 2)),
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                leading: CircleAvatar(radius: 28, backgroundColor: color.withOpacity(0.25), child: Icon(item['icon'] as IconData, color: color, size: 32)),
                title: Text(item['title'] as String, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                subtitle: Text(item['sub'] as String, style: const TextStyle(color: Colors.white70, fontSize: 13)),
                trailing: Icon(Icons.arrow_forward_ios, color: color),
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => Directionality(textDirection: TextDirection.rtl, child: item['screen'] as Widget)),
                  );
                },
              ),
            );
          },
        ),
      ),
    );
  }
}

class KidsAnimalsScreen extends StatefulWidget {
  const KidsAnimalsScreen({super.key});

  @override
  State<KidsAnimalsScreen> createState() => _KidsAnimalsScreenState();
}

class _KidsAnimalsScreenState extends State<KidsAnimalsScreen> {
  final FlutterTts _tts = FlutterTts();
  int _selectedIndex = 0;

  Future<void> _speakAnimal(Map<String, dynamic> animal) async {
    HapticFeedback.mediumImpact();
    await _tts.setLanguage('ar-SA');
    await _tts.setSpeechRate(0.5);
    await _tts.speak('${animal['ar']}.. ${animal['sound']}');
  }

  Future<void> _speakEnglish(String word) async {
    await _tts.setLanguage('en-US');
    await _tts.setSpeechRate(0.45);
    await _tts.speak(word);
  }

  @override
  void dispose() {
    _tts.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current = kidsAnimalsList[_selectedIndex];
    final cardColor = current['color'] as Color;

    return Scaffold(
      appBar: AppBar(title: const Text('عالم الحيوانات والأصوات 🦁'), backgroundColor: const Color(0xFF0F2027)),
      body: Container(
        decoration: const BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF132A33), Color(0xFF1E3F4D)])),
        child: Column(
          children: [
            Container(
              margin: const EdgeInsets.all(14),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: cardColor.withOpacity(0.22),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: cardColor, width: 2.5),
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      GestureDetector(onTap: () => _speakAnimal(current), child: Text(current['emoji'], style: const TextStyle(fontSize: 68))),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(current['ar'], style: const TextStyle(fontSize: 26, fontWeight: FontWeight.bold, color: Colors.white)),
                                IconButton(icon: const Icon(Icons.volume_up, color: Color(0xFFFFB300), size: 28), onPressed: () => _speakAnimal(current)),
                              ],
                            ),
                            InkWell(
                              onTap: () => _speakEnglish(current['en']),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                decoration: BoxDecoration(color: Colors.white.withOpacity(0.15), borderRadius: BorderRadius.circular(12)),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(current['en'], style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Color(0xFFFFB300))),
                                    const SizedBox(width: 6),
                                    const Icon(Icons.record_voice_over, size: 18, color: Colors.white),
                                  ],
                                ),
                              ),
                            ),
                          ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(current['fact'], style: const TextStyle(fontSize: 14, color: Colors.white, height: 1.4)),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFFB300), foregroundColor: Colors.black, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
                        onPressed: () {
                          Navigator.push(context, MaterialPageRoute(builder: (_) => Directionality(textDirection: TextDirection.rtl, child: KidsPuzzleScreen(animal: current))));
                        },
                        icon: const Icon(Icons.extension),
                        label: Text('ركّب صورة الـ ${current['ar']} بيدك 🧩', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: GridView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, crossAxisSpacing: 10, mainAxisSpacing: 10, childAspectRatio: 0.95),
                  itemCount: kidsAnimalsList.length,
                  itemBuilder: (context, index) {
                    final item = kidsAnimalsList[index];
                    final isSelected = index == _selectedIndex;
                    final itemColor = item['color'] as Color;
                    return GestureDetector(
                      onTap: () {
                        setState(() => _selectedIndex = index);
                        _speakAnimal(item);
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        decoration: BoxDecoration(
                          color: isSelected ? itemColor.withOpacity(0.4) : const Color(0xFF1E3A4C),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: isSelected ? const Color(0xFFFFB300) : itemColor.withOpacity(0.5), width: isSelected ? 3 : 1.5),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(item['emoji'], style: const TextStyle(fontSize: 42)),
                            const SizedBox(height: 4),
                            Text(item['ar'], style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                            Text(item['en'], style: const TextStyle(fontSize: 11, color: Colors.white70)),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );
    }
  }

  class WhereIsMySoundScreen extends StatefulWidget {
    const WhereIsMySoundScreen({super.key});

    @override
    State<WhereIsMySoundScreen> createState() => _WhereIsMySoundScreenState();
  }

  class _WhereIsMySoundScreenState extends State<WhereIsMySoundScreen> {
    final FlutterTts _tts = FlutterTts();
    late Map<String, dynamic> _targetAnimal;
    late List<Map<String, dynamic>> _options;
    int _stars = 0;

    @override
    void initState() {
      super.initState();
      _nextRound();
    }

    void _nextRound() {
      final shuffled = List<Map<String, dynamic>>.from(kidsAnimalsList)..shuffle();
      _options = shuffled.take(3).toList();
      _targetAnimal = _options[Random().nextInt(3)];
      setState(() {});
      _playTargetSound();
    }

    Future<void> _playTargetSound() async {
      await _tts.setLanguage('ar-SA');
      await _tts.setSpeechRate(0.5);
      await _tts.speak('من أنا؟ اسمع صوتي.. ${_targetAnimal['sound']}');
    }

    Future<void> _onOptionTap(Map<String, dynamic> chosen) async {
      if (chosen['ar'] == _targetAnimal['ar']) {
        HapticFeedback.mediumImpact();
        setState(() => _stars++);
        await _tts.speak('شاطر! أنا ${_targetAnimal['ar']}!');
        await Future.delayed(const Duration(seconds: 1));
        if (mounted) _nextRound();
      } else {
        HapticFeedback.heavyImpact();
        await _tts.speak('حاول مرة أخرى يا بطل!');
      }
    }

    @override
    void dispose() {
      _tts.stop();
      super.dispose();
    }

    @override
    Widget build(BuildContext context) {
      return Scaffold(
        appBar: AppBar(
          title: const Text('لعبة أين صوتي؟ 🎧'),
          backgroundColor: const Color(0xFF0F2027),
          actions: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Center(child: Text('$_stars ⭐', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Color(0xFFFFB300)))),
            ),
          ],
        ),
        body: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(20),
          decoration: const BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF132A33), Color(0xFF1E3F4D)])),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Text('اضغط لسماع الصوت ثم اختر الحيوان الصحيح:', textAlign: TextAlign.center, style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
              const SizedBox(height: 20),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFFB300), foregroundColor: Colors.black, padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30))),
                onPressed: _playTargetSound,
                icon: const Icon(Icons.volume_up, size: 34),
                label: const Text('اسمع الصوت مرة أخرى 🔊', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              ),
              const SizedBox(height: 36),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: _options.map((animal) {
                  return GestureDetector(
                    onTap: () => _onOptionTap(animal),
                    child: Container(
                      width: 100,
                      height: 120,
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E3A4C),
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: const Color(0xFF00BFA5), width: 2.5),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(animal['emoji'], style: const TextStyle(fontSize: 54)),
                          const SizedBox(height: 4),
                          Text(animal['ar'], style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
      );
    }
  }

  class KidsPuzzleScreen extends StatefulWidget {
    final Map<String, dynamic> animal;
    const KidsPuzzleScreen({super.key, required this.animal});

    @override
    State<KidsPuzzleScreen> createState() => _KidsPuzzleScreenState();
  }

  class _KidsPuzzleScreenState extends State<KidsPuzzleScreen> {
    final List<bool> _placed = [false, false, false, false];
    late List<int> _shuffledPieces;
    final FlutterTts _tts = FlutterTts();

    final List<Alignment> _quadrantAlignments = const [
      Alignment.topRight,
      Alignment.topLeft,
      Alignment.bottomRight,
      Alignment.bottomLeft,
    ];

    @override
    void initState() {
      super.initState();
      _shuffledPieces = [0, 1, 2, 3]..shuffle();
    }

    @override
    void dispose() {
      _tts.stop();
      super.dispose();
    }

    Future<void> _onPieceCompleted(int index) async {
      HapticFeedback.mediumImpact();
      setState(() => _placed[index] = true);

      if (_placed.every((e) => e)) {
        final prefs = await SharedPreferences.getInstance();
        final currentCoins = prefs.getInt('coins') ?? 100;
        await prefs.setInt('coins', currentCoins + 20);

        await _tts.setLanguage('ar-SA');
        await _tts.speak('ممتاز يا بطل! ركبت صورة ${widget.animal['ar']} بنجاح!');
      }
    }

    Widget _buildPieceVisual(int pieceIndex, double size) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: (widget.animal['color'] as Color).withOpacity(0.3),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFFFB300), width: 2),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: OverflowBox(
            maxWidth: size * 2,
            maxHeight: size * 2,
            alignment: _quadrantAlignments[pieceIndex],
            child: SizedBox(
              width: size * 2,
              height: size * 2,
              child: Center(child: Text(widget.animal['emoji'], style: TextStyle(fontSize: size * 1.55))),
            ),
          ),
        ),
      );
    }

    @override
    Widget build(BuildContext context) {
      final isComplete = _placed.every((e) => e);
      const double pieceSize = 100;

      return Scaffold(
        appBar: AppBar(title: Text('ركّب صورة الـ ${widget.animal['ar']} 🧩'), backgroundColor: const Color(0xFF0F2027)),
      body: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: const BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF132A33), Color(0xFF1E3F4D)])),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: Colors.white.withOpacity(0.1), borderRadius: BorderRadius.circular(16)),
                  child: Column(
                    children: [
                      const Text('الشكل الكامل', style: TextStyle(fontSize: 12, color: Colors.white70)),
                      Text(widget.animal['emoji'], style: const TextStyle(fontSize: 44)),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                const Expanded(child: Text('اسحب كل قطعة من الأسفل وضعها في مكانها الصحيح!', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold))),
              ],
            ),
            const SizedBox(height: 18),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.black26,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: isComplete ? const Color(0xFF00BFA5) : const Color(0xFFFFB300), width: 3),
              ),
              child: Column(
                children: [
                  Row(mainAxisSize: MainAxisSize.min, children: [_buildDropSlot(0, pieceSize), const SizedBox(width: 6), _buildDropSlot(1, pieceSize)]),
                  const SizedBox(height: 6),
                  Row(mainAxisSize: MainAxisSize.min, children: [_buildDropSlot(2, pieceSize), const SizedBox(width: 6), _buildDropSlot(3, pieceSize)]),
                ],
              ),
            ),
            const SizedBox(height: 20),
            if (isComplete) ...[
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: const Color(0xFF00BFA5).withOpacity(0.2), borderRadius: BorderRadius.circular(20), border: Border.all(color: const Color(0xFF00BFA5), width: 2)),
                child: Column(
                  children: [
                    Text('رائع يا بطل! أكملت صورة ${widget.animal['ar']} 🎉 (+20 عملة)', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Color(0xFF00BFA5))),
                    const SizedBox(height: 10),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFFB300), foregroundColor: Colors.black),
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.pets),
                      label: const Text('اختر حيواناً آخر', style: TextStyle(fontWeight: FontWeight.bold)),
                    ),
                  ],
                ),
              ),
            ] else ...[
              const Text('اسحب القطع من هنا:', style: TextStyle(color: Color(0xFFFFB300), fontWeight: FontWeight.bold)),
              const SizedBox(height: 10),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                alignment: WrapAlignment.center,
                children: _shuffledPieces.where((idx) => !_placed[idx]).map((idx) {
                  return Draggable<int>(
                    data: idx,
                    feedback: Material(color: Colors.transparent, child: _buildPieceVisual(idx, pieceSize * 0.9)),
                    childWhenDragging: Opacity(opacity: 0.25, child: _buildPieceVisual(idx, pieceSize * 0.78)),
                    child: _buildPieceVisual(idx, pieceSize * 0.78),
                  );
                }).toList(),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildDropSlot(int slotIndex, double size) {
    return DragTarget<int>(
      onWillAcceptWithDetails: (details) => details.data == slotIndex,
      onAcceptWithDetails: (_) => _onPieceCompleted(slotIndex),
      builder: (context, candidateData, rejectedData) {
        if (_placed[slotIndex]) return _buildPieceVisual(slotIndex, size);
        final isHovering = candidateData.isNotEmpty;
        return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: isHovering ? const Color(0xFF00BFA5).withOpacity(0.35) : Colors.white.withOpacity(0.07),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: isHovering ? const Color(0xFF00BFA5) : Colors.white24, width: 2),
          ),
          alignment: Alignment.center,
          child: Text('${slotIndex + 1}', style: const TextStyle(color: Colors.white30, fontSize: 22, fontWeight: FontWeight.bold)),
        );
      },
    );
  }
}

class KidsColoringScreen extends StatefulWidget {
  const KidsColoringScreen({super.key});

  @override
  State<KidsColoringScreen> createState() => _KidsColoringScreenState();
}

class _KidsColoringScreenState extends State<KidsColoringScreen> {
  Color _selectedColor = Colors.amber;
  final List<Color> _partColors = List.filled(6, Colors.white);

  final List<Color> _palette = const [
    Colors.amber,
    Colors.redAccent,
    Colors.lightGreenAccent,
    Colors.lightBlueAccent,
    Colors.pinkAccent,
    Colors.orangeAccent,
    Colors.purpleAccent,
    Colors.tealAccent,
  ];

  void _paintPart(int index) {
    HapticFeedback.lightImpact();
    setState(() => _partColors[index] = _selectedColor);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('دفتر التلوين السحري 🎨'),
        backgroundColor: const Color(0xFF0F2027),
        actions: [
          IconButton(
            tooltip: 'مسح الألوان',
            icon: const Icon(Icons.refresh, color: Color(0xFFFFB300)),
            onPressed: () => setState(() => _partColors.fillRange(0, 6, Colors.white)),
          ),
        ],
      ),
      body: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: const BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF132A33), Color(0xFF1E3F4D)])),
        child: Column(
          children: [
            const Text('اختر لوناً من الأسفل ثم المس أي جزء في الدبدوب لتلوينه!', textAlign: TextAlign.center, style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            const Spacer(),
            Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _colorCircle(0, 56, 'أذن'),
                    const SizedBox(width: 50),
                    _colorCircle(1, 56, 'أذن'),
                  ],
                ),
                GestureDetector(
                  onTap: () => _paintPart(2),
                  child: Container(
                    width: 140,
                    height: 120,
                    decoration: BoxDecoration(color: _partColors[2], shape: BoxShape.circle, border: Border.all(color: Colors.black87, width: 3)),
                    alignment: Alignment.center,
                    child: const Text('👀\n👃', textAlign: TextAlign.center, style: TextStyle(fontSize: 28)),
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _colorCircle(3, 60, 'يد'),
                    const SizedBox(width: 8),
                    GestureDetector(
                      onTap: () => _paintPart(4),
                      child: Container(
                        width: 160,
                        height: 150,
                        decoration: BoxDecoration(color: _partColors[4], borderRadius: BorderRadius.circular(70), border: Border.all(color: Colors.black87, width: 3)),
                        alignment: Alignment.center,
                        child: const Text('❤️', style: TextStyle(fontSize: 40)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _colorCircle(5, 60, 'يد'),
                  ],
                ),
              ],
            ),
            const Spacer(),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: _palette.map((color) {
                final isSelected = _selectedColor == color;
                return GestureDetector(
                  onTap: () => setState(() => _selectedColor = color),
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                      border: Border.all(color: isSelected ? Colors.white : Colors.black54, width: isSelected ? 4 : 2),
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  Widget _colorCircle(int idx, double size, String label) {
    return GestureDetector(
      onTap: () => _paintPart(idx),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: _partColors[idx], shape: BoxShape.circle, border: Border.all(color: Colors.black87, width: 3)),
        alignment: Alignment.center,
        child: Text(label, style: const TextStyle(color: Colors.black54, fontSize: 12, fontWeight: FontWeight.bold)),
      ),
    );
  }
}
                             
                 class KidsLettersNumbersScreen extends StatefulWidget {
  const KidsLettersNumbersScreen({super.key});

  @override
  State<KidsLettersNumbersScreen> createState() => _KidsLettersNumbersScreenState();
}

class _KidsLettersNumbersScreenState extends State<KidsLettersNumbersScreen> {
  final FlutterTts _tts = FlutterTts();
  bool _showNumbers = false;

  Future<void> _speak(String text) async {
    HapticFeedback.lightImpact();
    await _tts.setLanguage('ar-SA');
    await _tts.setSpeechRate(0.5);
    await _tts.speak(text);
  }

  @override
  void dispose() {
    _tts.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('الحروف والأرقام مع الحيوانات 🔤'), backgroundColor: const Color(0xFF0F2027)),
      body: Container(
        decoration: const BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF132A33), Color(0xFF1E3F4D)])),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  ChoiceChip(
                    label: const Text('الحروف العربية (أ - ط)', style: TextStyle(fontWeight: FontWeight.bold)),
                    selected: !_showNumbers,
                    selectedColor: const Color(0xFFFFB300),
                    onSelected: (_) => setState(() => _showNumbers = false),
                  ),
                  const SizedBox(width: 12),
                  ChoiceChip(
                    label: const Text('الأرقام (1 - 10)', style: TextStyle(fontWeight: FontWeight.bold)),
                    selected: _showNumbers,
                    selectedColor: const Color(0xFF00BFA5),
                    onSelected: (_) => setState(() => _showNumbers = true),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _showNumbers
                  ? ListView.builder(
                      padding: const EdgeInsets.all(14),
                      itemCount: 10,
                      itemBuilder: (context, index) {
                        final num = index + 1;
                        final animal = kidsAnimalsList[index % kidsAnimalsList.length];
                        final emojis = List.filled(num, animal['emoji']).join(' ');
                        return Card(
                          color: const Color(0xFF1E3A4C),
                          margin: const EdgeInsets.only(bottom: 10),
                          child: ListTile(
                            leading: CircleAvatar(backgroundColor: const Color(0xFF00BFA5), child: Text('$num', style: const TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 20))),
                            title: Text(emojis, style: const TextStyle(fontSize: 24)),
                            subtitle: Text('الرقم $num - ${animal['ar']}', style: const TextStyle(color: Colors.white70)),
                            trailing: const Icon(Icons.volume_up, color: Color(0xFFFFB300)),
                            onTap: () => _speak('الرقم $num.. $num ${animal['ar']}'),
                          ),
                        );
                      },
                    )
                  : GridView.builder(
                      padding: const EdgeInsets.all(14),
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, crossAxisSpacing: 12, mainAxisSpacing: 12, childAspectRatio: 1.15),
                      itemCount: kidsAnimalsList.length,
                      itemBuilder: (context, index) {
                        final item = kidsAnimalsList[index];
                        return GestureDetector(
                          onTap: () => _speak('حرف ${item['letter']}.. ${item['ar']}'),
                          child: Container(
                            decoration: BoxDecoration(
                              color: const Color(0xFF1E3A4C),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: item['color'] as Color, width: 2),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(item['letter'], style: const TextStyle(fontSize: 38, fontWeight: FontWeight.bold, color: Color(0xFFFFB300))),
                                    const SizedBox(width: 12),
                                    Text(item['emoji'], style: const TextStyle(fontSize: 44)),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text('${item['letter']} - ${item['ar']}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
              
