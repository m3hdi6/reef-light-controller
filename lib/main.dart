import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  runApp(const ReefLightApp());
}

class ReefLightApp extends StatelessWidget {
  const ReefLightApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'کنترلر نور آکواریوم آب شور',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0A111A),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF00D2FF),
          secondary: Color(0xFF3A7BD5),
          surface: Color(0xFF121E2D),
        ),
        cardColor: const Color(0xFF121E2D),
      ),
      builder: (context, child) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: child!,
        );
      },
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _selectedIndex = 0;

  // تنظیمات اتصال به کنترلر AK001-ZJ2145
  final TextEditingController _ipController =
      TextEditingController(text: '192.168.1.100');
  final int _port = 5577;
  bool _isConnected = false;
  bool _isScanning = false;
  String _statusMessage = 'آماده اتصال';
  String _lastPacketHex = '--';

  // ۵ کانال رنگی (0 تا 255)
  double _chR = 0; // رویال بلو / قرمز
  double _chG = 120; // سفید سرد / سبز
  double _chB = 255; // آبی اکتینیک
  double _chW = 40; // بنفش / UV / سفید گرم
  double _chWW = 0; // کانال پنجم (اختیاری)
  bool _isPowerOn = true;

  // تنظیمات زمان‌بندی (طلوع و غروب ۲ ساعته)
  bool _scheduleEnabled = false;
  TimeOfDay _sunriseStart = const TimeOfDay(hour: 8, minute: 0);
  TimeOfDay _sunsetEnd = const TimeOfDay(hour: 22, minute: 0);
  int _rampHours = 2; // مدت طلوع و غروب (ساعت)
  double _moonlightIntensity = 25; // شدت نور شب (آبی)
  Timer? _scheduleTimer;

  // افکت‌های آب‌وهوا
  String _activeEffect = 'none'; // none, lightning, storm, cloudy, moonlight
  Timer? _effectTimer;
  final Random _random = Random();

  @override
  void initState() {
    super.initState();
    _loadSettings();
    _startScheduleChecker();
  }

  @override
  void dispose() {
    _scheduleTimer?.cancel();
    _effectTimer?.cancel();
    _ipController.dispose();
    super.dispose();
  }

  // ذخیره و بازیابی آی‌پی و تنظیمات
  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _ipController.text = prefs.getString('controller_ip') ?? '192.168.1.100';
      _scheduleEnabled = prefs.getBool('schedule_enabled') ?? false;
      _rampHours = prefs.getInt('ramp_hours') ?? 2;
      _moonlightIntensity = prefs.getDouble('moonlight_intensity') ?? 25;
    });
  }

  Future<void> _saveSettings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('controller_ip', _ipController.text.trim());
    await prefs.setBool('schedule_enabled', _scheduleEnabled);
    await prefs.setInt('ramp_hours', _rampHours);
    await prefs.setDouble('moonlight_intensity', _moonlightIntensity);
  }

  // محاسبه Checksum پکت Magic Home (جمع بایت‌ها به پیمانه 256)
  List<int> _addChecksum(List<int> bytes) {
    int sum = 0;
    for (var b in bytes) {
      sum += b;
    }
    return [...bytes, sum & 0xFF];
  }

  // تبدیل بایت‌ها به رشته Hex برای نمایش
  String _toHex(List<int> bytes) {
    return bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
        .join(' ');
  }

  // ارسال پکت خام TCP به پورت 5577 کنترلر AK001-ZJ2145
  Future<void> _sendRawPacket(List<int> packetWithChecksum) async {
    final ip = _ipController.text.trim();
    setState(() {
      _lastPacketHex = _toHex(packetWithChecksum);
    });

    try {
      final socket = await Socket.connect(
        ip,
        _port,
        timeout: const Duration(milliseconds: 1200),
      );
      socket.add(packetWithChecksum);
      await socket.flush();
      socket.destroy();

      if (mounted && !_isConnected) {
        setState(() {
          _isConnected = true;
          _statusMessage = 'متصل به $ip:$_port';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isConnected = false;
          _statusMessage = 'خطای اتصال به $ip (وای‌فای را بررسی کنید)';
        });
      }
    }
  }

  // ارسال رنگ فعلی ۵ کانال (فرمت استاندارد v9 کنترلرهای AK001-ZJ2145)
  Future<void> _sendColor(int r, int g, int b, int w, int ww) async {
    final payload = [0x31, r, g, b, w, ww, 0x00, 0x0F];
    final packet = _addChecksum(payload);
    await _sendRawPacket(packet);
  }

  // روشن و خاموش کردن کلی
  Future<void> _togglePower(bool on) async {
    setState(() => _isPowerOn = on);
    final payload = on ? [0x71, 0x23, 0x0F] : [0x71, 0x24, 0x0F];
    await _sendRawPacket(_addChecksum(payload));
  }

  // جستجوی خودکار کنترلر روی شبکه محلی (UDP 48899)
  Future<void> _discoverControllers() async {
    setState(() {
      _isScanning = true;
      _statusMessage = 'در حال جستجو روی پورت UDP 48899...';
    });

    try {
      final socket =
          await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.broadcastEnabled = true;

      final message = utf8.encode('HF-A11ASSISTHREAD');
      socket.send(message, InternetAddress('255.255.255.255'), 48899);

      bool found = false;
      socket.listen((RawSocketEvent event) {
        if (event == RawSocketEvent.read) {
          final dg = socket.receive();
          if (dg != null) {
            final response = utf8.decode(dg.data);
            // فرمت پاسخ: IP,MAC,MODEL
            if (response.contains(',')) {
              final ip = response.split(',')[0];
              if (mounted) {
                setState(() {
                  _ipController.text = ip;
                  _statusMessage = 'کنترلر پیدا شد: $response';
                  _isConnected = true;
                });
                _saveSettings();
                found = true;
              }
            }
          }
        }
      });

      await Future.delayed(const Duration(seconds: 3));
      socket.close();

      if (!found && mounted) {
        setState(() {
          _statusMessage = 'کنترلری پیدا نشد. IP را دستی وارد کنید.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _statusMessage = 'خطا در جستجو: $e');
      }
    } finally {
      if (mounted) {
        setState(() => _isScanning = false);
      }
    }
  }

  // --- موتور زمان‌بندی ۲۴ ساعته (طلوع و غروب تدریجی) ---
  void _startScheduleChecker() {
    _scheduleTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (_scheduleEnabled && _activeEffect == 'none') {
        _applyScheduleForCurrentTime();
      }
    });
  }

  void _applyScheduleForCurrentTime() {
    final now = TimeOfDay.now();
    final nowMin = now.hour * 60 + now.minute;
    final startMin = _sunriseStart.hour * 60 + _sunriseStart.minute;
    final endMin = _sunsetEnd.hour * 60 + _sunsetEnd.minute;
    final rampMin = _rampHours * 60;

    double factor = 0.0;
    if (nowMin >= startMin && nowMin < startMin + rampMin) {
      // فاز طلوع تدریجی
      factor = (nowMin - startMin) / rampMin;
    } else if (nowMin >= startMin + rampMin && nowMin < endMin - rampMin) {
      // فاز اوج روشنایی (روز)
      factor = 1.0;
    } else if (nowMin >= endMin - rampMin && nowMin <= endMin) {
      // فاز غروب تدریجی
      factor = (endMin - nowMin) / rampMin;
    } else {
      // فاز شب (نور مهتاب / Moonlight)
      _sendColor(0, 0, _moonlightIntensity.round(), 0, 0);
      return;
    }

    int r = (_chR * factor).round().clamp(0, 255);
    int g = (_chG * factor).round().clamp(0, 255);
    int b = max((_chB * factor).round(), _moonlightIntensity.round())
        .clamp(0, 255);
    int w = (_chW * factor).round().clamp(0, 255);
    int ww = (_chWW * factor).round().clamp(0, 255);

    _sendColor(r, g, b, w, ww);
  }

  // --- موتور افکت‌های آب‌وهوا ---
  void _stopEffect() {
    _effectTimer?.cancel();
    setState(() => _activeEffect = 'none');
    _sendColor(_chR.round(), _chG.round(), _chB.round(), _chW.round(),
        _chWW.round());
  }

  void _startEffect(String effect) {
    _effectTimer?.cancel();
    setState(() => _activeEffect = effect);

    if (effect == 'moonlight') {
      _sendColor(0, 0, _moonlightIntensity.round(), 0, 0);
    } else if (effect == 'lightning') {
      // رعد و برق: نور آبی کم‌نور با فلش‌های ناگهانی سفید
      _effectTimer =
          Timer.periodic(const Duration(milliseconds: 900), (timer) async {
        if (_random.nextDouble() < 0.35) {
          await _sendColor(255, 255, 255, 255, 0); // فلش صاعقه
          await Future.delayed(const Duration(milliseconds: 110));
          await _sendColor(0, 0, 35, 0, 0);
          if (_random.nextBool()) {
            await Future.delayed(const Duration(milliseconds: 80));
            await _sendColor(220, 235, 255, 200, 0); // فلش دوم
            await Future.delayed(const Duration(milliseconds: 70));
          }
        }
        await _sendColor(0, 0, 30, 0, 0);
      });
    } else if (effect == 'storm') {
      // طوفانی: آبی تیره متغیر با رعد و برق‌های گاه‌به‌گاه
      _effectTimer =
          Timer.periodic(const Duration(milliseconds: 1400), (timer) async {
        int baseBlue = 20 + _random.nextInt(45);
        await _sendColor(0, 10, baseBlue, 0, 0);
        if (_random.nextDouble() < 0.25) {
          await Future.delayed(const Duration(milliseconds: 200));
          await _sendColor(200, 220, 255, 180, 0);
          await Future.delayed(const Duration(milliseconds: 90));
          await _sendColor(0, 10, baseBlue, 0, 0);
        }
      });
    } else if (effect == 'cloudy') {
      // ابری: کاهش و افزایش آرام نور سفید و آبی
      double step = 0;
      _effectTimer =
          Timer.periodic(const Duration(milliseconds: 600), (timer) {
        step += 0.25;
        double cloudFactor = 0.45 + 0.4 * ((sin(step) + 1) / 2);
        _sendColor(
          (_chR * cloudFactor).round(),
          (_chG * cloudFactor).round(),
          (_chB * cloudFactor).round(),
          (_chW * cloudFactor).round(),
          (_chWW * cloudFactor).round(),
        );
      });
    }
  }

  // --- رابط کاربری تب‌ها ---
  @override
  Widget build(BuildContext context) {
    final pages = [
      _buildControlTab(),
      _buildScheduleTab(),
      _buildWeatherTab(),
      _buildWifiTab(),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('کنترلر ریف AK001-ZJ2145',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        backgroundColor: const Color(0xFF0E1726),
        actions: [
          Switch(
            value: _isPowerOn,
            activeColor: const Color(0xFF00D2FF),
            onChanged: _togglePower,
          ),
        ],
      ),
      body: pages[_selectedIndex],
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _selectedIndex,
        onTap: (i) => setState(() => _selectedIndex = i),
        type: BottomNavigationBarType.fixed,
        backgroundColor: const Color(0xFF0E1726),
        selectedItemColor: const Color(0xFF00D2FF),
        unselectedItemColor: Colors.grey,
        items: const [
          BottomNavigationBarItem(
              icon: Icon(Icons.tune), label: 'طیف نور'),
          BottomNavigationBarItem(
              icon: Icon(Icons.schedule), label: 'زمان‌بندی'),
          BottomNavigationBarItem(
              icon: Icon(Icons.thunderstorm), label: 'آب‌وهوا'),
          BottomNavigationBarItem(icon: Icon(Icons.wifi), label: 'وای‌فای'),
        ],
      ),
    );
  }

  // تب ۱: کنترل ۵ کانال نور
  Widget _buildControlTab() {
    final previewColor = Color.fromARGB(
      255,
      _chR.round(),
      max(_chG.round(), (_chW.round() * 0.7).round()),
      _chB.round(),
    );

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          height: 110,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            gradient: LinearGradient(
              colors: [previewColor, const Color(0xFF040914)],
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
            ),
            boxShadow: [
              BoxShadow(
                  color: previewColor.withOpacity(0.4),
                  blurRadius: 18,
                  spreadRadius: 2)
            ],
          ),
          alignment: Alignment.center,
          child: Text(
            _isPowerOn ? 'پیش‌نمایش طیف نور آکواریوم' : 'چراغ خاموش است',
            style: const TextStyle(
                color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
          ),
        ),
        const SizedBox(height: 16),
        _buildSlider('قرمز / رویال بلو (Ch1 - R)', _chR, Colors.redAccent,
            (v) => setState(() => _chR = v)),
        _buildSlider('سفید سرد / سبز (Ch2 - G)', _chG, Colors.greenAccent,
            (v) => setState(() => _chG = v)),
        _buildSlider('آبی اکتینیک (Ch3 - B)', _chB, Colors.lightBlueAccent,
            (v) => setState(() => _chB = v)),
        _buildSlider('بنفش / UV / سفید (Ch4 - W)', _chW, Colors.purpleAccent,
            (v) => setState(() => _chW = v)),
        _buildSlider('کانال پنجم (Ch5 - WW)', _chWW, Colors.amberAccent,
            (v) => setState(() => _chWW = v)),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('آخرین پکت ارسال‌شده (TCP 5577):',
                    style: TextStyle(color: Colors.grey, fontSize: 12)),
                const SizedBox(height: 4),
                Text(_lastPacketHex,
                    style: const TextStyle(
                        fontFamily: 'monospace',
                        color: Color(0xFF00D2FF),
                        fontSize: 13)),
              ],
            ),
          ),
        )
      ],
    );
  }

  Widget _buildSlider(String label, double value, Color color,
      ValueChanged<double> onChanged) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(fontSize: 13)),
            Text('${((value / 255) * 100).round()}% (${value.round()})',
                style: TextStyle(color: color, fontWeight: FontWeight.bold)),
          ],
        ),
        Slider(
          value: value,
          min: 0,
          max: 255,
          activeColor: color,
          onChanged: (v) {
            onChanged(v);
            _activeEffect = 'none';
          },
          onChangeEnd: (_) => _sendColor(
              _chR.round(), _chG.round(), _chB.round(), _chW.round(), _chWW.round()),
        ),
      ],
    );
  }

  // تب ۲: زمان‌بندی طلوع و غروب تدریجی
  Widget _buildScheduleTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        SwitchListTile(
          title: const Text('فعال‌سازی زمان‌بندی ۲۴ ساعته'),
          subtitle: const Text('اجرای خودکار طلوع، اوج روز، غروب و نور شب'),
          value: _scheduleEnabled,
          activeColor: const Color(0xFF00D2FF),
          onChanged: (v) {
            setState(() => _scheduleEnabled = v);
            _saveSettings();
            if (v) _applyScheduleForCurrentTime();
          },
        ),
        const Divider(),
        ListTile(
          leading: const Icon(Icons.wb_twilight, color: Colors.orangeAccent),
          title: const Text('ساعت شروع طلوع'),
          trailing: Text(_sunriseStart.format(context),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          onTap: () async {
            final t = await showTimePicker(
                context: context, initialTime: _sunriseStart);
            if (t != null) setState(() => _sunriseStart = t);
          },
        ),
        ListTile(
          leading: const Icon(Icons.nights_stay, color: Colors.indigoAccent),
          title: const Text('ساعت پایان غروب (شروع نور شب)'),
          trailing: Text(_sunsetEnd.format(context),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          onTap: () async {
            final t = await showTimePicker(
                context: context, initialTime: _sunsetEnd);
            if (t != null) setState(() => _sunsetEnd = t);
          },
        ),
        const SizedBox(height: 16),
        Text('مدت طلوع و غروب تدریجی: $_rampHours ساعت'),
        Slider(
          value: _rampHours.toDouble(),
          min: 1,
          max: 4,
          divisions: 3,
          label: '$_rampHours ساعت',
          onChanged: (v) {
            setState(() => _rampHours = v.round());
            _saveSettings();
          },
        ),
        const SizedBox(height: 12),
        Text('شدت نور شب (Moonlight): ${_moonlightIntensity.round()} / 255'),
        Slider(
          value: _moonlightIntensity,
          min: 0,
          max: 120,
          activeColor: Colors.blueAccent,
          onChanged: (v) {
            setState(() => _moonlightIntensity = v);
            _saveSettings();
          },
        ),
      ],
    );
  }

  // تب ۳: افکت‌های آب‌وهوا
  Widget _buildWeatherTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _buildEffectCard('رعد و برق', 'فلش‌های ناگهانی سفید روی نور آبی عمیق',
            Icons.flash_on, 'lightning', Colors.amber),
        _buildEffectCard('حالت طوفانی', 'تغییرات تیره آبی همراه با صاعقه ملایم',
            Icons.thunderstorm, 'storm', Colors.blueGrey),
        _buildEffectCard('حالت ابری', 'گذر آرام ابرها و تغییر لطیف شدت نور',
            Icons.cloud, 'cloudy', Colors.lightBlue),
        _buildEffectCard('نور شب (Moonlight)', 'آبی آرام برای ساعت‌های شبانه آکواریوم',
            Icons.bedtime, 'moonlight', Colors.indigoAccent),
        const SizedBox(height: 16),
        if (_activeEffect != 'none')
          ElevatedButton.icon(
            onPressed: _stopEffect,
            icon: const Icon(Icons.stop),
            label: const Text('توقف افکت و بازگشت به نور عادی'),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
          )
      ],
    );
  }

  Widget _buildEffectCard(
      String title, String sub, IconData icon, String key, Color color) {
    final active = _activeEffect == key;
    return Card(
      color: active ? color.withOpacity(0.25) : const Color(0xFF121E2D),
      child: ListTile(
        leading: Icon(icon, color: color, size: 30),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Text(sub),
        trailing: active
            ? const Icon(Icons.check_circle, color: Colors.greenAccent)
            : const Icon(Icons.play_arrow),
        onTap: () => _startEffect(key),
      ),
    );
  }

  // تب ۴: اتصال Wi-Fi و جستجوی کنترلر
  Widget _buildWifiTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('وضعیت: $_statusMessage',
                    style: TextStyle(
                        color: _isConnected
                            ? Colors.greenAccent
                            : Colors.orangeAccent,
                        fontWeight: FontWeight.bold)),
                const SizedBox(height: 12),
                TextField(
                  controller: _ipController,
                  decoration: const InputDecoration(
                    labelText: 'آدرس IP کنترلر AK001-ZJ2145',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.router),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () {
                          _saveSettings();
                          _sendColor(_chR.round(), _chG.round(), _chB.round(),
                              _chW.round(), _chWW.round());
                        },
                        icon: const Icon(Icons.link),
                        label: const Text('تست و اتصال'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _isScanning ? null : _discoverControllers,
                        icon: const Icon(Icons.search),
                        label: Text(_isScanning ? 'در حال جستجو...' : 'جستجو'),
                      ),
                    ),
                  ],
                )
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'نکته: گوشی و کنترلر AK001-ZJ2145 باید به یک مودم (شبکه Wi-Fi) متصل باشند تا پورت 5577 بدون نیاز به اینترنت در دسترس باشد.',
          style: TextStyle(color: Colors.grey, fontSize: 13),
        )
      ],
    );
  }
}
