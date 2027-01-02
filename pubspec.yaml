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
      title: 'کنترلر نور آکواریوم ریف',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF070D19),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF00E5FF),
          secondary: Color(0xFF1E88E5),
          surface: Color(0xFF0F1B2E),
        ),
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

  // تنظیمات اتصال (AK001-ZJ2145)
  final TextEditingController _ipController =
      TextEditingController(text: '192.168.1.100');
  final int _port = 5577;
  bool _isConnected = false;
  bool _isScanning = false;
  String _statusMessage = 'آماده اتصال (IP را وارد کنید یا جستجو بزنید)';
  String _lastPacketHex = '--';

  // 1: 0x01 | 2: 0xF0 | 3: 0x00
  int _packetMode = 1;

  // رنگ و روشنایی RGB
  double _hue = 215.0;
  double _saturation = 1.0;
  double _brightness = 1.0;
  bool _isPowerOn = true;

  // زمان‌بندی و شدت اوج روز
  bool _scheduleEnabled = false;
  TimeOfDay _sunriseStart = const TimeOfDay(hour: 8, minute: 0);
  TimeOfDay _sunsetEnd = const TimeOfDay(hour: 22, minute: 0);
  int _rampHours = 2;
  double _peakIntensity = 0.80;
  double _moonlightIntensity = 20;
  Timer? _scheduleTimer;

  // افکت‌های آب‌وهوا
  String _activeEffect = 'none';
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
    final sunHour = prefs.getInt('sunrise_hour') ?? 8;
    final sunMin = prefs.getInt('sunrise_minute') ?? 0;
    final setHour = prefs.getInt('sunset_hour') ?? 22;
    final setMin = prefs.getInt('sunset_minute') ?? 0;

    if (!mounted) return;
    setState(() {
      _ipController.text = prefs.getString('controller_ip') ?? '192.168.1.100';
      _scheduleEnabled = prefs.getBool('schedule_enabled') ?? false;
      _isPowerOn = prefs.getBool('power_on') ?? true;
      _rampHours = prefs.getInt('ramp_hours') ?? 2;
      _peakIntensity = prefs.getDouble('peak_intensity') ?? 0.80;
      _moonlightIntensity = prefs.getDouble('moonlight_intensity') ?? 20;
      _packetMode = prefs.getInt('packet_mode') ?? 1;
      _hue = prefs.getDouble('hue') ?? 215.0;
      _saturation = prefs.getDouble('saturation') ?? 1.0;
      _brightness = prefs.getDouble('brightness') ?? 1.0;
      _sunriseStart = TimeOfDay(hour: sunHour, minute: sunMin);
      _sunsetEnd = TimeOfDay(hour: setHour, minute: setMin);
    });
  }

  Future<void> _saveSettings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('controller_ip', _ipController.text.trim());
    await prefs.setBool('schedule_enabled', _scheduleEnabled);
    await prefs.setBool('power_on', _isPowerOn);
    await prefs.setInt('ramp_hours', _rampHours);
    await prefs.setDouble('peak_intensity', _peakIntensity);
    await prefs.setDouble('moonlight_intensity', _moonlightIntensity);
    await prefs.setInt('packet_mode', _packetMode);
    await prefs.setDouble('hue', _hue);
    await prefs.setDouble('saturation', _saturation);
    await prefs.setDouble('brightness', _brightness);
    await prefs.setInt('sunrise_hour', _sunriseStart.hour);
    await prefs.setInt('sunrise_minute', _sunriseStart.minute);
    await prefs.setInt('sunset_hour', _sunsetEnd.hour);
    await prefs.setInt('sunset_minute', _sunsetEnd.minute);
  }

  List<int> _addChecksum(List<int> bytes) {
    int sum = 0;
    for (final b in bytes) {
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
      setState(() => _lastPacketHex = _toHex(packetWithChecksum));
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
      await Future.delayed(const Duration(milliseconds: 40));

      if (mounted && !_isConnected) {
        setState(() {
          _isConnected = true;
          _statusMessage = 'متصل به $ip:$_port';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isConnected = false;
          _statusMessage = 'خطای اتصال به $ip (شبکه را بررسی کنید)';
        });
      }
    } finally {
      socket?.destroy();
    }
  }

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
    await _saveSettings();
  }

  Future<void> _togglePower(bool on) async {
    setState(() => _isPowerOn = on);
    await _saveSettings();
    final payload = on ? [0x71, 0x23, 0x0F] : [0x71, 0x24, 0x0F];
    await _sendRawPacket(_addChecksum(payload));
  }

  Future<void> _discoverControllers() async {
    setState(() {
      _isScanning = true;
      _statusMessage = 'در حال جستجوی کنترلر روی شبکه...';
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
            final response = utf8.decode(dg.data, allowMalformed: true);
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
        setState(() => _statusMessage = 'کنترلری پیدا نشد. IP را دستی وارد کنید.');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _statusMessage = 'خطا در جستجو: $e');
      }
    } finally {
      if (mounted) setState(() => _isScanning = false);
    }
  }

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
    final rampMin = max(1, _rampHours * 60);

    double factor = 0.0;
    if (nowMin >= startMin && nowMin < startMin + rampMin) {
      factor = (nowMin - startMin) / rampMin;
    } else if (nowMin >= startMin + rampMin && nowMin < endMin - rampMin) {
      factor = 1.0;
    } else if (nowMin >= endMin - rampMin && nowMin <= endMin) {
      factor = (endMin - nowMin) / rampMin;
    } else {
      _sendRGB(0, 0, _moonlightIntensity.round());
      return;
    }

    final effectiveFactor = factor * _peakIntensity;
    final c = _currentColor;
    final r = (c.red * effectiveFactor).round().clamp(0, 255);
    final g = (c.green * effectiveFactor).round().clamp(0, 255);
    final b = max(
      (c.blue * effectiveFactor).round(),
      _moonlightIntensity.round(),
    ).clamp(0, 255);

    _sendRGB(r, g, b);
  }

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
          Timer.periodic(const Duration(milliseconds: 1800), (_) async {
        if (_random.nextDouble() < 0.45) {
          await _sendRGB(255, 255, 255);
          await Future.delayed(const Duration(milliseconds: 180));
          await _sendRGB(0, 0, 35);
        } else {
          await _sendRGB(0, 0, 25);
        }
      });
    } else if (effect == 'storm') {
      _effectTimer =
          Timer.periodic(const Duration(milliseconds: 2200), (_) async {
        final baseBlue = 20 + _random.nextInt(50);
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
          Timer.periodic(const Duration(milliseconds: 1200), (_) {
        step += 0.3;
        final cloudFactor = 0.4 + 0.5 * ((sin(step) + 1) / 2);
        final c = _currentColor;
        _sendRGB(
          (c.red * cloudFactor).round(),
          (c.green * cloudFactor).round(),
          (c.blue * cloudFactor).round(),
        );
      });
    }
  }

  String _formatTime(TimeOfDay t) {
    final h = t.hour.toString().padLeft(2, '0');
    final m = t.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  Future<void> _pickTime({required bool isSunrise}) async {
    final initial = isSunrise ? _sunriseStart : _sunsetEnd;
    final picked = await showTimePicker(context: context, initialTime: initial);
    if (picked == null) return;

    setState(() {
      if (isSunrise) {
        _sunriseStart = picked;
      } else {
        _sunsetEnd = picked;
      }
    });
    await _saveSettings();
    if (_scheduleEnabled && _activeEffect == 'none' && _isPowerOn) {
      _applyScheduleForCurrentTime();
    }
  }

  Widget _buildAppLogo() {
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.cyanAccent.withOpacity(0.45), width: 1.2),
        boxShadow: const [
          BoxShadow(
            color: Color(0x4400E5FF),
            blurRadius: 8,
            spreadRadius: 1,
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(11),
        child: Image.asset(
          'assets/logo.png',
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => Container(
            color: const Color(0xFF0D47A1),
            child: const Icon(Icons.waves, size: 20, color: Colors.white),
          ),
        ),
      ),
    );
  }

  Widget _buildBackground() {
    return Stack(
      children: [
        Positioned.fill(
          child: Image.asset(
            'assets/bg.jpg',
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0xFF081326),
                    Color(0xFF051122),
                    Color(0xFF030A14),
                  ],
                ),
              ),
            ),
          ),
        ),
        Positioned.fill(
          child: Container(
            color: const Color(0xFF050D18).withOpacity(0.72),
          ),
        ),
        Positioned.fill(
          child: Opacity(
            opacity: 0.10,
            child: CustomPaint(painter: _CausticPainter()),
          ),
        ),
      ],
    );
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
        backgroundColor: const Color(0xFF091424),
        title: Row(
          children: [
            _buildAppLogo(),
            const SizedBox(width: 10),
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'کنترلر هوشمند ریف',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                ),
                Text(
                  'Reef Light AK001-ZJ2145',
                  style: TextStyle(fontSize: 10, color: Colors.cyanAccent),
                ),
              ],
            ),
          ],
        ),
        actions: [
          Switch(
            value: _isPowerOn,
            activeColor: const Color(0xFF00E5FF),
            onChanged: _togglePower,
          ),
        ],
      ),
      body: Stack(
        children: [
          _buildBackground(),
          SafeArea(child: pages[_selectedIndex]),
        ],
      ),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _selectedIndex,
        onTap: (i) => setState(() => _selectedIndex = i),
        type: BottomNavigationBarType.fixed,
        backgroundColor: const Color(0xFF081426),
        selectedItemColor: const Color(0xFF00E5FF),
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

  Widget _buildColorWheelTab() {
    final c = _currentColor;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Center(
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: const Color(0xFF0A1B33).withOpacity(0.65),
              border: Border.all(
                color: Colors.cyan.withOpacity(0.35),
                width: 1.5,
              ),
            ),
            child: ColorWheelPicker(
              size: 240,
              hue: _hue,
              saturation: _saturation,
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
        ),
        const SizedBox(height: 20),
        Card(
          color: const Color(0xFF0F1B2E).withOpacity(0.85),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('روشنایی لحظه‌ای'),
                    Text('${(_brightness * 100).round()}%'),
                  ],
                ),
                Slider(
                  value: _brightness,
                  activeColor: const Color(0xFF00E5FF),
                  onChanged: (v) {
                    setState(() {
                      _brightness = v;
                      _activeEffect = 'none';
                    });
                  },
                  onChangeEnd: (_) => _sendCurrentColor(),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _presetChip('آبی عمیق', 225, 1.0),
                    _presetChip('ریف اکتینیک', 200, 0.9),
                    _presetChip('سفید دریایی', 190, 0.25),
                    _presetChip('پاپ مرجان', 305, 0.85),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'RGB: (${c.red}, ${c.green}, ${c.blue})',
                  style: const TextStyle(fontSize: 12, color: Colors.white70),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _presetChip(String label, double hue, double sat) {
    return ActionChip(
      label: Text(label),
      onPressed: () async {
        setState(() {
          _hue = hue;
          _saturation = sat;
          _activeEffect = 'none';
        });
        await _sendCurrentColor();
      },
    );
  }

  Widget _buildScheduleTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          color: const Color(0xFF0F1B2E).withOpacity(0.88),
          child: SwitchListTile(
            title: const Text('فعال‌سازی چرخه ۲۴ ساعته'),
            subtitle: const Text('رمپ طلوع و غروب با حفظ تنظیمات در حافظه'),
            value: _scheduleEnabled,
            activeColor: const Color(0xFF00E5FF),
            onChanged: (v) async {
              setState(() => _scheduleEnabled = v);
              await _saveSettings();
              if (v && _isPowerOn) _applyScheduleForCurrentTime();
            },
          ),
        ),
        const SizedBox(height: 12),
        Card(
          color: const Color(0xFF0F1B2E).withOpacity(0.88),
          child: Column(
            children: [
              ListTile(
                title: const Text('شروع طلوع'),
                trailing: Text(_formatTime(_sunriseStart)),
                onTap: () => _pickTime(isSunrise: true),
              ),
              ListTile(
                title: const Text('پایان غروب'),
                trailing: Text(_formatTime(_sunsetEnd)),
                onTap: () => _pickTime(isSunrise: false),
              ),
              ListTile(
                title: const Text('مدت رمپ (ساعت)'),
                subtitle: Slider(
                  min: 1,
                  max: 5,
                  divisions: 4,
                  value: _rampHours.toDouble(),
                  label: '$_rampHours ساعت',
                  onChanged: (v) async {
                    setState(() => _rampHours = v.round());
                    await _saveSettings();
                  },
                ),
              ),
              ListTile(
                title: Text('شدت نور در اوج روز: ${(_peakIntensity * 100).round()}%'),
                subtitle: Slider(
                  min: 0.2,
                  max: 1.0,
                  value: _peakIntensity,
                  activeColor: const Color(0xFF00E5FF),
                  onChanged: (v) => setState(() => _peakIntensity = v),
                  onChangeEnd: (_) async {
                    await _saveSettings();
                    if (_scheduleEnabled && _isPowerOn) {
                      _applyScheduleForCurrentTime();
                    }
                  },
                ),
              ),
              ListTile(
                title: Text('نور شب (آبی): ${_moonlightIntensity.round()}'),
                subtitle: Slider(
                  min: 0,
                  max: 80,
                  value: _moonlightIntensity,
                  onChanged: (v) => setState(() => _moonlightIntensity = v),
                  onChangeEnd: (_) => _saveSettings(),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        ElevatedButton.icon(
          onPressed: _applyScheduleForCurrentTime,
          icon: const Icon(Icons.play_arrow),
          label: const Text('اعمال فوری زمان‌بندیِ همین لحظه'),
        ),
      ],
    );
  }

  Widget _buildWeatherTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _effectCard('moonlight', 'نور شب (Moonlight)', Icons.nightlight_round),
        _effectCard('cloudy', 'ابری متحرک', Icons.cloud),
        _effectCard('storm', 'طوفان دریایی', Icons.air),
        _effectCard('lightning', 'رعد و برق', Icons.flash_on),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _stopEffect,
          icon: const Icon(Icons.stop),
          label: const Text('توقف افکت و بازگشت به رنگ RGB'),
        ),
      ],
    );
  }

  Widget _effectCard(String id, String title, IconData icon) {
    final active = _activeEffect == id;
    return Card(
      color: active
          ? const Color(0xFF00E5FF).withOpacity(0.22)
          : const Color(0xFF0F1B2E).withOpacity(0.88),
      child: ListTile(
        leading: Icon(icon, color: const Color(0xFF00E5FF)),
        title: Text(title),
        trailing: active ? const Text('فعال') : null,
        onTap: () => _startEffect(id),
      ),
    );
  }

  Widget _buildWifiTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          color: const Color(0xFF0F1B2E).withOpacity(0.88),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _ipController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'آی‌پی کنترلر (پورت 5577)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: _isScanning ? null : _discoverControllers,
                        icon: const Icon(Icons.search),
                        label: Text(_isScanning ? 'در حال جستجو...' : 'جستجو'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: () async {
                        setState(() => _ipController.text = '192.168.4.1');
                        await _saveSettings();
                      },
                      child: const Text('192.168.4.1'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  value: _packetMode,
                  decoration: const InputDecoration(
                    labelText: 'حالت پکت v9',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(value: 1, child: Text('حالت 0x01 (پیش‌فرض)')),
                    DropdownMenuItem(value: 2, child: Text('حالت 0xF0')),
                    DropdownMenuItem(value: 3, child: Text('حالت 0x00')),
                  ],
                  onChanged: (v) async {
                    if (v == null) return;
                    setState(() => _packetMode = v);
                    await _saveSettings();
                  },
                ),
                const SizedBox(height: 12),
                Text(_statusMessage),
                const SizedBox(height: 4),
                Text(
                  'آخرین پکت: $_lastPacketHex',
                  style: const TextStyle(fontSize: 12, color: Colors.cyanAccent),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class ColorWheelPicker extends StatelessWidget {
  final double size;
  final double hue;
  final double saturation;
  final void Function(double hue, double saturation) onColorChanged;
  final VoidCallback onColorChangeEnd;

  const ColorWheelPicker({
    super.key,
    required this.size,
    required this.hue,
    required this.saturation,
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
        painter: _ColorWheelPainter(hue: hue, saturation: saturation),
      ),
    );
  }
}

class _ColorWheelPainter extends CustomPainter {
  final double hue;
  final double saturation;

  _ColorWheelPainter({required this.hue, required this.saturation});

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

    final angleRad = hue * pi / 180;
    final dist = saturation * radius;
    final indicatorCenter = Offset(
      center.dx + cos(angleRad) * dist,
      center.dy + sin(angleRad) * dist,
    );
    final selectedColor =
        HSVColor.fromAHSV(1.0, hue, saturation, 1.0).toColor();

    canvas.drawCircle(
      indicatorCenter,
      11,
      Paint()
        ..color = Colors.black.withOpacity(0.5)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    canvas.drawCircle(
      indicatorCenter,
      10,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
    canvas.drawCircle(
      indicatorCenter,
      8.5,
      Paint()
        ..color = selectedColor
        ..style = PaintingStyle.fill,
    );
  }

  @override
  bool shouldRepaint(covariant _ColorWheelPainter oldDelegate) {
    return oldDelegate.hue != hue || oldDelegate.saturation != saturation;
  }
}

class _CausticPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF00E5FF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;

    for (int i = 0; i < 8; i++) {
      final path = Path();
      final yBase = size.height * (0.1 + i * 0.11);
      path.moveTo(0, yBase);
      for (double x = 0; x <= size.width; x += 24) {
        final y = yBase + sin(x * 0.025 + i) * 14;
        path.lineTo(x, y);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
