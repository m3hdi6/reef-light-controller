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
  String _statusMessage = 'آماده اتصال (ابتدا با Magic Home به مودم وصل شود)';
  String _lastPacketHex = '--';

  // حالت سازگاری پکت برای فریم‌ورهای مختلف AK001-ZJ2145
  // 0: 0x00, 0x0F (استاندارد قدیمی)
  // 1: 0x01, 0x0F (تعیین صریح کانال RGB)
  // 2: 0xF0, 0x0F (فرمت جدیدتر Magic Home v9 RGB)
  int _packetMode = 1;

  // کنترل رنگ با دایره RGB (HSV)
  double _hue = 210.0; // آبی اکتینیک پیش‌فرض
  double _saturation = 1.0;
  double _brightness = 1.0;
  bool _isPowerOn = true;

  // زمان‌بندی ۲۴ ساعته (طلوع و غروب ۲ ساعته)
  bool _scheduleEnabled = false;
  TimeOfDay _sunriseStart = const TimeOfDay(hour: 8, minute: 0);
  TimeOfDay _sunsetEnd = const TimeOfDay(hour: 22, minute: 0);
  int _rampHours = 2;
  double _moonlightIntensity = 25;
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

  Color get _currentColor =>
      HSVColor.fromAHSV(1.0, _hue, _saturation, _brightness).toColor();

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _ipController.text = prefs.getString('controller_ip') ?? '192.168.1.100';
      _scheduleEnabled = prefs.getBool('schedule_enabled') ?? false;
      _rampHours = prefs.getInt('ramp_hours') ?? 2;
      _moonlightIntensity = prefs.getDouble('moonlight_intensity') ?? 25;
      _packetMode = prefs.getInt('packet_mode') ?? 1;
    });
  }

  Future<void> _saveSettings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('controller_ip', _ipController.text.trim());
    await prefs.setBool('schedule_enabled', _scheduleEnabled);
    await prefs.setInt('ramp_hours', _rampHours);
    await prefs.setDouble('moonlight_intensity', _moonlightIntensity);
    await prefs.setInt('packet_mode', _packetMode);
  }

  List<int> _addChecksum(List<int> bytes) {
    int sum = 0;
    for (var b in bytes) {
      sum += b;
    }
    return [...bytes, sum & 0xFF];
  }

  String _toHex(List<int> bytes) {
    return bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
        .join(' ');
  }

  Future<void> _sendRawPacket(List<int> packetWithChecksum) async {
    final ip = _ipController.text.trim();
    if (mounted) {
      setState(() {
        _lastPacketHex = _toHex(packetWithChecksum);
      });
    }

    Socket? socket;
    try {
      socket = await Socket.connect(
        ip,
        _port,
        timeout: const Duration(milliseconds: 1200),
      );
      socket.add(packetWithChecksum);
      await socket.flush();
      await Future.delayed(const Duration(milliseconds: 50));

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
    } finally {
      socket?.destroy();
    }
  }

  // ارسال پکت ۳ کاناله RGB
  Future<void> _sendRGB(int r, int g, int b) async {
    final byte6 = _packetMode == 1 ? 0x01 : (_packetMode == 2 ? 0xF0 : 0x00);
    final payload = [
      0x31,
      r.clamp(0, 255),
      g.clamp(0, 255),
      b.clamp(0, 255),
      0x00,
      byte6,
      0x0F,
    ];
    await _sendRawPacket(_addChecksum(payload));
  }

  Future<void> _sendCurrentColor() async {
    final c = _currentColor;
    await _sendRGB(c.red, c.green, c.blue);
  }

  Future<void> _togglePower(bool on) async {
    setState(() => _isPowerOn = on);
    final payload = on ? [0x71, 0x23, 0x0F] : [0x71, 0x24, 0x0F];
    await _sendRawPacket(_addChecksum(payload));
  }

  Future<void> _discoverControllers() async {
    setState(() {
      _isScanning = true;
      _statusMessage = 'در حال جستجو روی شبکه محلی (UDP 48899)...';
    });

    try {
      final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.broadcastEnabled = true;
      socket.send(
        utf8.encode('HF-A11ASSISTHREAD'),
        InternetAddress('255.255.255.255'),
        48899,
      );

      bool found = false;
      socket.listen((event) {
        if (event == RawSocketEvent.read) {
          final dg = socket.receive();
          if (dg != null) {
            final response = utf8.decode(dg.data);
            if (response.contains(',')) {
              final ip = response.split(',')[0].trim();
              if (mounted) {
                setState(() {
                  _ipController.text = ip;
                  _statusMessage = 'کنترلر پیدا شد: $ip';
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

  // --- موتور زمان‌بندی ۲۴ ساعته ---
  void _startScheduleChecker() {
    _scheduleTimer = Timer.periodic(const Duration(seconds: 45), (_) {
      if (_scheduleEnabled && _activeEffect == 'none' && _isPowerOn) {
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
      factor = (nowMin - startMin) / rampMin; // طلوع تدریجی
    } else if (nowMin >= startMin + rampMin && nowMin < endMin - rampMin) {
      factor = 1.0; // اوج روز
    } else if (nowMin >= endMin - rampMin && nowMin <= endMin) {
      factor = (endMin - nowMin) / rampMin; // غروب تدریجی
    } else {
      _sendRGB(0, 0, _moonlightIntensity.round()); // نور شب
      return;
    }

    final c = _currentColor;
    final r = (c.red * factor).round();
    final g = (c.green * factor).round();
    final b = max((c.blue * factor).round(), _moonlightIntensity.round());
    _sendRGB(r, g, b);
  }

  // --- موتور افکت‌های آب‌وهوا با فاصله ایمن ---
  void _stopEffect() {
    _effectTimer?.cancel();
    setState(() => _activeEffect = 'none');
    _sendCurrentColor();
  }

  void _startEffect(String effect) {
    _effectTimer?.cancel();
    setState(() => _activeEffect = effect);

    if (effect == 'moonlight') {
      _sendRGB(0, 0, _moonlightIntensity.round());
    } else if (effect == 'lightning') {
      _effectTimer =
          Timer.periodic(const Duration(milliseconds: 1800), (timer) async {
        if (_random.nextDouble() < 0.45) {
          await _sendRGB(255, 255, 255);
          await Future.delayed(const Duration(milliseconds: 180));
          await _sendRGB(0, 0, 35);
        } else {
          await _sendRGB(0, 0, 28);
        }
      });
    } else if (effect == 'storm') {
      _effectTimer =
          Timer.periodic(const Duration(milliseconds: 2200), (timer) async {
        int baseBlue = 20 + _random.nextInt(50);
        await _sendRGB(0, 10, baseBlue);
        if (_random.nextDouble() < 0.30) {
          await Future.delayed(const Duration(milliseconds: 250));
          await _sendRGB(200, 220, 255);
          await Future.delayed(const Duration(milliseconds: 180));
          await _sendRGB(0, 10, baseBlue);
        }
      });
    } else if (effect == 'cloudy') {
      double step = 0;
      _effectTimer =
          Timer.periodic(const Duration(milliseconds: 1200), (timer) {
        step += 0.3;
        double cloudFactor = 0.4 + 0.5 * ((sin(step) + 1) / 2);
        final c = _currentColor;
        _sendRGB(
          (c.red * cloudFactor).round(),
          (c.green * cloudFactor).round(),
          (c.blue * cloudFactor).round(),
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      _buildColorWheelTab(),
      _buildScheduleTab(),
      _buildWeatherTab(),
      _buildWifiTab(),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'کنترلر ریف RGB (AK001-ZJ2145)',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
        ),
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
          BottomNavigationBarItem(icon: Icon(Icons.color_lens), label: 'رنگ RGB'),
          BottomNavigationBarItem(icon: Icon(Icons.schedule), label: 'زمان‌بندی'),
          BottomNavigationBarItem(
              icon: Icon(Icons.thunderstorm), label: 'آب‌وهوا'),
          BottomNavigationBarItem(icon: Icon(Icons.wifi), label: 'وای‌فای'),
        ],
      ),
    );
  }

  // تب ۱: دایره رنگ تعاملی RGB
  Widget _buildColorWheelTab() {
    final c = _currentColor;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Center(
          child: ColorWheelPicker(
            size: 250,
            onColorChanged: (hue, sat) {
              setState(() {
                _hue = hue;
                _saturation = sat;
                _activeEffect = 'none';
              });
            },
            onColorChangeEnd: _sendCurrentColor,
          ),
        ),
        const SizedBox(height: 16),
        Container(
          height: 54,
          decoration: BoxDecoration(
            color: _isPowerOn ? c : Colors.black26,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white24),
          ),
          alignment: Alignment.center,
          child: Text(
            'R: ${c.red}   |   G: ${c.green}   |   B: ${c.blue}',
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.bold,
              fontSize: 15,
              shadows: [Shadow(color: Colors.black, blurRadius: 6)],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text('شدت روشنایی: ${(_brightness * 100).round()}%'),
        Slider(
          value: _brightness,
          min: 0.05,
          max: 1.0,
          activeColor: c,
          onChanged: (v) {
            setState(() {
              _brightness = v;
              _activeEffect = 'none';
            });
          },
          onChangeEnd: (_) => _sendCurrentColor(),
        ),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('آخرین پکت ارسال‌شده (TCP 5577):',
                    style: TextStyle(color: Colors.grey, fontSize: 12)),
                const SizedBox(height: 4),
                Text(
                  _lastPacketHex,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    color: Color(0xFF00D2FF),
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // تب ۲: زمان‌بندی
  Widget _buildScheduleTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        SwitchListTile(
          title: const Text('فعال‌سازی زمان‌بندی ۲۴ ساعته'),
          subtitle: const Text('طلوع، اوج روز، غروب و نور شب با رنگ انتخابی'),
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
          title: const Text('شروع طلوع'),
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
          title: const Text('پایان غروب (شروع نور شب)'),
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
        Text('شدت نور شب (آبی): ${_moonlightIntensity.round()} / 255'),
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

  // تب ۳: آب‌وهوا
  Widget _buildWeatherTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _buildEffectCard('رعد و برق', 'فلش سفید روی نور آبی عمیق',
            Icons.flash_on, 'lightning', Colors.amber),
        _buildEffectCard('حالت طوفانی', 'آبی متغیر با صاعقه‌های ملایم',
            Icons.thunderstorm, 'storm', Colors.blueGrey),
        _buildEffectCard('حالت ابری', 'کاهش و افزایش آرام شدت نور',
            Icons.cloud, 'cloudy', Colors.lightBlue),
        _buildEffectCard('نور شب (Moonlight)', 'آبی آرام برای شب آکواریوم',
            Icons.bedtime, 'moonlight', Colors.indigoAccent),
        const SizedBox(height: 16),
        if (_activeEffect != 'none')
          ElevatedButton.icon(
            onPressed: _stopEffect,
            icon: const Icon(Icons.stop),
            label: const Text('توقف افکت و بازگشت به رنگ عادی'),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
          ),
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

  // تب ۴: وای‌فای و انتخاب فرمت پکت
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
                Text(
                  'وضعیت: $_statusMessage',
                  style: TextStyle(
                    color:
                        _isConnected ? Colors.greenAccent : Colors.orangeAccent,
                    fontWeight: FontWeight.bold,
                  ),
                ),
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
                DropdownButtonFormField<int>(
                  value: _packetMode,
                  decoration: const InputDecoration(
                    labelText: 'فرمت پکت RGB (اگر رنگ عوض نشد تغییر دهید)',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(
                        value: 0, child: Text('حالت 1: بایت 0x00, 0x0F')),
                    DropdownMenuItem(
                        value: 1, child: Text('حالت 2: بایت 0x01, 0x0F (پیشنهادی)')),
                    DropdownMenuItem(
                        value: 2, child: Text('حالت 3: بایت 0xF0, 0x0F')),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      setState(() => _packetMode = v);
                      _saveSettings();
                      _sendCurrentColor();
                    }
                  },
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () {
                          _saveSettings();
                          _sendCurrentColor();
                        },
                        icon: const Icon(Icons.link),
                        label: const Text('تست و ارسال رنگ'),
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
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'راهنما: کنترلر را یک‌بار با اپ Magic Home به مودم وصل کنید. هنگام استفاده از این اپ، برنامه Magic Home را ببندید تا پورت TCP 5577 آزاد باشد.',
          style: TextStyle(color: Colors.grey, fontSize: 13),
        ),
      ],
    );
  }
}

// ویجت دایره رنگ تعاملی RGB
class ColorWheelPicker extends StatelessWidget {
  final double size;
  final void Function(double hue, double saturation) onColorChanged;
  final VoidCallback onColorChangeEnd;

  const ColorWheelPicker({
    super.key,
    required this.size,
    required this.onColorChanged,
    required this.onColorChangeEnd,
  });

  void _handleTouch(Offset localPos) {
    final center = Offset(size / 2, size / 2);
    final dx = localPos.dx - center.dx;
    final dy = localPos.dy - center.dy;
    final dist = sqrt(dx * dx + dy * dy);
    final radius = size / 2;

    final sat = (dist / radius).clamp(0.0, 1.0);
    double angle = atan2(dy, dx) * 180 / pi;
    if (angle < 0) angle += 360;

    onColorChanged(angle, sat);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onPanStart: (d) => _handleTouch(d.localPosition),
      onPanUpdate: (d) => _handleTouch(d.localPosition),
      onPanEnd: (_) => onColorChangeEnd(),
      onTapDown: (d) => _handleTouch(d.localPosition),
      onTapUp: (_) => onColorChangeEnd(),
      child: CustomPaint(
        size: Size(size, size),
        painter: _ColorWheelPainter(),
      ),
    );
  }
}

class _ColorWheelPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;

    final sweepGradient = SweepGradient(
      colors: const [
        Color(0xFFFF0000),
        Color(0xFFFFFF00),
        Color(0xFF00FF00),
        Color(0xFF00FFFF),
        Color(0xFF0000FF),
        Color(0xFFFF00FF),
        Color(0xFFFF0000),
      ],
    );
    canvas.drawCircle(
      center,
      radius,
      Paint()..shader = sweepGradient.createShader(Offset.zero & size),
    );

    final radialGradient = RadialGradient(
      colors: [Colors.white, Colors.white.withOpacity(0.0)],
    );
    canvas.drawCircle(
      center,
      radius,
      Paint()..shader = radialGradient.createShader(Offset.zero & size),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
