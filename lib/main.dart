import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  runApp(const YasReefApp());
}

class YasReefApp extends StatelessWidget {
  const YasReefApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Yas Reef',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF060C18),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF00E5FF),
          secondary: Color(0xFF1E88E5),
          surface: Color(0xFF0D192C),
        ),
      ),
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
  bool _isFa = true; // true: فارسی | false: English

  // اتصال کنترلر AK001-ZJ2145
  final TextEditingController _ipController =
      TextEditingController(text: '192.168.1.100');
  final int _port = 5577;
  bool _isConnected = false;
  bool _isScanning = false;
  String _lastPacketHex = '--';
  int _packetMode = 1; // 1: 0x01 | 2: 0xF0 | 3: 0x00

  // رنگ و توان
  double _hue = 220.0;
  double _saturation = 1.0;
  double _brightness = 0.85;
  bool _isPowerOn = true;
  double _ratedWatts = 36.0;

  // داشبورد PAR و عمق
  bool _parMaxMode = false;
  double _parFactor = 1.0;
  String _coralStock = 'LPS / SPS';

  // زمان‌بندی ۲۴ ساعته و رمپ تدریجی
  bool _scheduleEnabled = true;
  TimeOfDay _sunriseStart = const TimeOfDay(hour: 10, minute: 0);
  TimeOfDay _sunsetEnd = const TimeOfDay(hour: 22, minute: 30);
  int _rampHours = 2;
  double _peakIntensity = 0.85;
  double _moonlightIntensity = 18;
  Timer? _scheduleTimer;

  // افکت‌های آب‌وهوا
  String _activeEffect = 'none';
  Timer? _effectTimer;
  final Random _random = Random();

  String _t(String fa, String en) => _isFa ? fa : en;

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
    if (!mounted) return;
    setState(() {
      _isFa = prefs.getBool('lang_fa') ?? true;
      _ipController.text = prefs.getString('controller_ip') ?? '192.168.1.100';
      _scheduleEnabled = prefs.getBool('schedule_enabled') ?? true;
      _isPowerOn = prefs.getBool('power_on') ?? true;
      _rampHours = prefs.getInt('ramp_hours') ?? 2;
      _peakIntensity = prefs.getDouble('peak_intensity') ?? 0.85;
      _moonlightIntensity = prefs.getDouble('moonlight_intensity') ?? 18;
      _packetMode = prefs.getInt('packet_mode') ?? 1;
      _hue = prefs.getDouble('hue') ?? 220.0;
      _saturation = prefs.getDouble('saturation') ?? 1.0;
      _brightness = prefs.getDouble('brightness') ?? 0.85;
      _ratedWatts = prefs.getDouble('rated_watts') ?? 36.0;
      _parFactor = prefs.getDouble('par_factor') ?? 1.0;
      _coralStock = prefs.getString('coral_stock') ?? 'LPS / SPS';
      _sunriseStart = TimeOfDay(
        hour: prefs.getInt('sunrise_hour') ?? 10,
        minute: prefs.getInt('sunrise_minute') ?? 0,
      );
      _sunsetEnd = TimeOfDay(
        hour: prefs.getInt('sunset_hour') ?? 22,
        minute: prefs.getInt('sunset_minute') ?? 30,
      );
    });
  }

  Future<void> _saveSettings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('lang_fa', _isFa);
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
    await prefs.setDouble('rated_watts', _ratedWatts);
    await prefs.setDouble('par_factor', _parFactor);
    await prefs.setString('coral_stock', _coralStock);
    await prefs.setInt('sunrise_hour', _sunriseStart.hour);
    await prefs.setInt('sunrise_minute', _sunriseStart.minute);
    await prefs.setInt('sunset_hour', _sunsetEnd.hour);
    await prefs.setInt('sunset_minute', _sunsetEnd.minute);
  }

  List<int> _addChecksum(List<int> bytes) {
    final sum = bytes.fold<int>(0, (acc, b) => acc + b);
    return [...bytes, sum & 0xFF];
  }

  String _toHex(List<int> bytes) => bytes
      .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
      .join(' ');

  Future<void> _sendRawPacket(List<int> packetWithChecksum) async {
    final ip = _ipController.text.trim();
    if (mounted) setState(() => _lastPacketHex = _toHex(packetWithChecksum));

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
        setState(() => _isConnected = true);
      }
    } catch (_) {
      if (mounted) setState(() => _isConnected = false);
    } finally {
      socket?.destroy();
    }
  }

  Future<void> _sendRGB(int r, int g, int b) async {
    final byte6 = _packetMode == 1 ? 0x01 : (_packetMode == 2 ? 0xF0 : 0x00);
    await _sendRawPacket(_addChecksum([
      0x31,
      r.clamp(0, 255),
      g.clamp(0, 255),
      b.clamp(0, 255),
      0x00,
      byte6,
      0x0F,
    ]));
  }

  Future<void> _sendCurrentColor() async {
    final c = _currentColor;
    await _sendRGB(c.red, c.green, c.blue);
    await _saveSettings();
  }

  Future<void> _togglePower(bool on) async {
    setState(() => _isPowerOn = on);
    await _saveSettings();
    await _sendRawPacket(
        _addChecksum(on ? [0x71, 0x23, 0x0F] : [0x71, 0x24, 0x0F]));
  }

  Future<void> _discoverControllers() async {
    setState(() => _isScanning = true);
    try {
      final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.broadcastEnabled = true;
      socket.send(
        utf8.encode('HF-A11ASSISTHREAD'),
        InternetAddress('255.255.255.255'),
        48899,
      );
      socket.listen((event) {
        if (event == RawSocketEvent.read) {
          final dg = socket.receive();
          if (dg != null) {
            final resp = utf8.decode(dg.data, allowMalformed: true);
            if (resp.contains(',')) {
              final ip = resp.split(',')[0].trim();
              if (mounted) {
                setState(() {
                  _ipController.text = ip;
                  _isConnected = true;
                });
                _saveSettings();
              }
            }
          }
        }
      });
      await Future.delayed(const Duration(seconds: 3));
      socket.close();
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

  double _scheduleFactorNow() {
    final now = TimeOfDay.now();
    final nowMin = now.hour * 60 + now.minute;
    final startMin = _sunriseStart.hour * 60 + _sunriseStart.minute;
    final endMin = _sunsetEnd.hour * 60 + _sunsetEnd.minute;
    final rampMin = max(1, _rampHours * 60);

    if (nowMin >= startMin && nowMin < startMin + rampMin) {
      return ((nowMin - startMin) / rampMin) * _peakIntensity;
    } else if (nowMin >= startMin + rampMin && nowMin < endMin - rampMin) {
      return _peakIntensity;
    } else if (nowMin >= endMin - rampMin && nowMin <= endMin) {
      return ((endMin - nowMin) / rampMin) * _peakIntensity;
    }
    return 0.0;
  }

  String _schedulePhaseLabel() {
    final now = TimeOfDay.now();
    final nowMin = now.hour * 60 + now.minute;
    final startMin = _sunriseStart.hour * 60 + _sunriseStart.minute;
    final endMin = _sunsetEnd.hour * 60 + _sunsetEnd.minute;
    final rampMin = max(1, _rampHours * 60);

    if (nowMin >= startMin && nowMin < startMin + rampMin) {
      return _t('طلوع تدریجی', 'Sunrise Ramp');
    } else if (nowMin >= startMin + rampMin && nowMin < endMin - rampMin) {
      return _t('اوج روز', 'Peak Daylight');
    } else if (nowMin >= endMin - rampMin && nowMin <= endMin) {
      return _t('غروب تدریجی', 'Sunset Ramp');
    }
    return _t('حالت شب', 'Night / Moon');
  }

  void _applyScheduleForCurrentTime() {
    final factor = _scheduleFactorNow();
    if (factor <= 0) {
      _sendRGB(0, 0, _moonlightIntensity.round());
      return;
    }
    final c = _currentColor;
    _sendRGB(
      (c.red * factor).round(),
      (c.green * factor).round(),
      max((c.blue * factor).round(), _moonlightIntensity.round()),
    );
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
      _effectTimer = Timer.periodic(const Duration(milliseconds: 1200), (_) {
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

  String _formatTime(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Future<void> _pickTime({required bool isSunrise}) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: isSunrise ? _sunriseStart : _sunsetEnd,
    );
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

  Future<void> _editCalibration() async {
    final ctrl = TextEditingController(text: _parFactor.toStringAsFixed(2));
    final wCtrl = TextEditingController(text: _ratedWatts.toStringAsFixed(0));
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_t('کالیبراسیون PAR و توان', 'PAR & Power Calibration')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: ctrl,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: _t('ضریب تخمین PAR', 'PAR Multiplier'),
              ),
            ),
            TextField(
              controller: wCtrl,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: _t('توان اسمی (W)', 'Rated Power (W)'),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(_t('لغو', 'Cancel')),
          ),
          ElevatedButton(
            onPressed: () async {
              setState(() {
                _parFactor =
                    (double.tryParse(ctrl.text) ?? _parFactor).clamp(0.2, 3.0);
                _ratedWatts = (double.tryParse(wCtrl.text) ?? _ratedWatts)
                    .clamp(5.0, 400.0);
              });
              await _saveSettings();
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: Text(_t('ذخیره', 'Save')),
          ),
        ],
      ),
    );
  }

  double _estParAtDepth(double depthCm) {
    final eff = _parMaxMode ? 1.0 : (_isPowerOn ? _brightness : 0.0);
    final decay = exp(-0.026 * depthCm);
    return _ratedWatts * 6.9 * eff * decay * _parFactor;
  }

  Widget _buildBackground() {
    return Stack(
      children: [
        Positioned.fill(
          child: Image.asset(
            'assets/bg.jpg',
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) =>
                Container(color: const Color(0xFF060C18)),
          ),
        ),
        Positioned.fill(
          child: Container(color: const Color(0xFF050B16).withOpacity(0.76)),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      _buildDashboardTab(),
      _buildColorTab(),
      _buildScheduleTab(),
      _buildWifiTab(),
    ];

    return Directionality(
      textDirection: _isFa ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: const Color(0xFF091324),
          title: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.asset(
                  'assets/logo.png',
                  width: 34,
                  height: 34,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const Icon(Icons.waves),
                ),
              ),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Yas Reef',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  Text(
                    _t('کنترلر AK001-ZJ2145', 'AK001-ZJ2145 Controller'),
                    style:
                        const TextStyle(fontSize: 10, color: Colors.cyanAccent),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () async {
                setState(() => _isFa = !_isFa);
                await _saveSettings();
              },
              child: Text(
                _isFa ? 'EN' : 'FA',
                style: const TextStyle(
                    color: Colors.cyanAccent, fontWeight: FontWeight.bold),
              ),
            ),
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
            SafeArea(
              child: Stack(
                children: [
                  pages[_selectedIndex],
                  Positioned(
                    left: 12,
                    right: 12,
                    bottom: 10,
                    child: _buildConnectionBanner(),
                  ),
                ],
              ),
            ),
          ],
        ),
        bottomNavigationBar: BottomNavigationBar(
          currentIndex: _selectedIndex,
          onTap: (i) => setState(() => _selectedIndex = i),
          type: BottomNavigationBarType.fixed,
          backgroundColor: const Color(0xFF081222),
          selectedItemColor: const Color(0xFF00E5FF),
          unselectedItemColor: Colors.white54,
          items: [
            BottomNavigationBarItem(
              icon: const Icon(Icons.insights),
              label: _t('داشبورد', 'Dashboard'),
            ),
            BottomNavigationBarItem(
              icon: const Icon(Icons.color_lens),
              label: _t('طیف و RGB', 'RGB'),
            ),
            BottomNavigationBarItem(
              icon: const Icon(Icons.schedule),
              label: _t('برنامه', 'Schedule'),
            ),
            BottomNavigationBarItem(
              icon: const Icon(Icons.wifi),
              label: _t('اتصال', 'Wi-Fi'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _glassCard({required Widget child}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF0A1426).withOpacity(0.78),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withOpacity(0.10)),
      ),
      child: child,
    );
  }

  Widget _buildConnectionBanner() {
    final ok = _isConnected;
    return GestureDetector(
      onTap: () => setState(() => _selectedIndex = 3),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: ok ? const Color(0xFF0A2E36) : const Color(0xFF4A1219),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: ok
                ? Colors.cyanAccent.withOpacity(0.5)
                : Colors.redAccent.withOpacity(0.6),
          ),
        ),
        child: Row(
          children: [
            Icon(
              ok ? Icons.wifi : Icons.wifi_off,
              size: 18,
              color: ok ? Colors.cyanAccent : Colors.redAccent,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                ok
                    ? _t('متصل به TCP:5577', 'TCP 5577 CONNECTED')
                    : _t('قطع اتصال TCP:5577 (تنظیم IP)',
                        'TCP 5577 DISCONNECTED'),
                style:
                    const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
            Text(
              _ipController.text,
              style: const TextStyle(fontSize: 11, color: Colors.white70),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDashboardTab() {
    final livePower = _isPowerOn ? (_ratedWatts * _brightness).round() : 0;
    final now = TimeOfDay.now();
    final nowRatio = ((now.hour * 60 + now.minute) / 1440.0).clamp(0.0, 1.0);
    final startRatio =
        ((_sunriseStart.hour * 60 + _sunriseStart.minute) / 1440.0)
            .clamp(0.0, 1.0);
    final endRatio =
        ((_sunsetEnd.hour * 60 + _sunsetEnd.minute) / 1440.0).clamp(0.0, 1.0);
    final rampRatio = (_rampHours / 24.0).clamp(0.02, 0.25);

    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 72),
      children: [
        _glassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _t('طیف زنده (تخمینی)', 'Live Spectrum'),
                style:
                    const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 2),
              Text(
                _t(
                  'توزیع تقریبی ۳۷۰ تا ۷۲۰ نانومتر از روی RGB',
                  'Estimated distribution 370nm - 720nm',
                ),
                style: const TextStyle(fontSize: 11, color: Colors.white60),
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 155,
                width: double.infinity,
                child: CustomPaint(
                  painter: _SpectrumPainter(
                    color: _currentColor,
                    intensity: _isPowerOn ? _brightness : 0.05,
                  ),
                ),
              ),
            ],
          ),
        ),
        _glassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    _t('PAR تخمینی (μmol m⁻² s⁻¹)', 'PAR μmol m⁻² s⁻¹'),
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.bold),
                  ),
                  const Spacer(),
                  ChoiceChip(
                    label: Text(_t('فعلی', 'CURRENT')),
                    selected: !_parMaxMode,
                    onSelected: (_) => setState(() => _parMaxMode = false),
                  ),
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: const Text('MAX'),
                    selected: _parMaxMode,
                    onSelected: (_) => setState(() => _parMaxMode = true),
                  ),
                  IconButton(
                    icon: const Icon(Icons.edit, size: 18),
                    onPressed: _editCalibration,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [5.0, 15.0, 30.0, 45.0].map((d) {
                  return Column(
                    children: [
                      Text('${d.toInt()} cm',
                          style: const TextStyle(
                              fontSize: 11, color: Colors.white60)),
                      const SizedBox(height: 4),
                      Text(
                        _estParAtDepth(d).round().toString(),
                        style: const TextStyle(
                            fontSize: 20, fontWeight: FontWeight.bold),
                      ),
                    ],
                  );
                }).toList(),
              ),
            ],
          ),
        ),
        _glassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    _t('چرخه نور ۲۴ ساعته', 'Light course'),
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.bold),
                  ),
                  Text(
                    '${_schedulePhaseLabel()} · ${_formatTime(now)}',
                    style: const TextStyle(fontSize: 12, color: Colors.amber),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 24,
                child: CustomPaint(
                  size: const Size(double.infinity, 24),
                  painter: _TimelineBarPainter(
                    nowRatio: nowRatio,
                    startRatio: startRatio,
                    endRatio: endRatio,
                    rampRatio: rampRatio,
                  ),
                ),
              ),
              const Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('00:00',
                      style: TextStyle(fontSize: 10, color: Colors.white54)),
                  Text('06:00',
                      style: TextStyle(fontSize: 10, color: Colors.white54)),
                  Text('12:00',
                      style: TextStyle(fontSize: 10, color: Colors.white54)),
                  Text('18:00',
                      style: TextStyle(fontSize: 10, color: Colors.white54)),
                  Text('24:00',
                      style: TextStyle(fontSize: 10, color: Colors.white54)),
                ],
              ),
              const Divider(height: 18),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_t('روز (رمپ $_rampHours ساعته)',
                            'Daylight (${_rampHours}h ramp)'),
                            style: const TextStyle(
                                color: Colors.amber, fontSize: 12)),
                        Text(
                            '${_formatTime(_sunriseStart)} - ${_formatTime(_sunsetEnd)}'),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_t('مهتاب', 'Moonlight'),
                            style: const TextStyle(
                                color: Colors.cyanAccent, fontSize: 12)),
                        Text(_scheduleEnabled
                            ? '${_moonlightIntensity.round()}'
                            : _t('غیرفعال', 'disabled')),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.edit, size: 18),
                    onPressed: () => setState(() => _selectedIndex = 2),
                  ),
                ],
              ),
            ],
          ),
        ),
        _glassCard(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _kpiTile(_t('مرجان', 'Coral stock'), _coralStock),
              _kpiTile(_t('توان', 'Power'), '$livePower W'),
              _kpiTile(_t('دما', 'Temperature'), '-- °C'),
            ],
          ),
        ),
        Row(
          children: [
            Expanded(
              child: _quickActionCard(
                icon: Icons.schedule,
                title: _t('زمان‌بندی', 'Schedule'),
                subtitle: _t('ویرایش برنامه', 'Edit daily schedule'),
                onTap: () => setState(() => _selectedIndex = 2),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _quickActionCard(
                icon: Icons.tune,
                title: _t('کنترل دستی', 'Demo'),
                subtitle: _t('تنظیم مستقیم RGB', 'Control light directly'),
                onTap: () => setState(() => _selectedIndex = 1),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _quickActionCard(
          icon: Icons.nightlight_round,
          title: _t('شبیه‌سازی مهتاب و افکت', 'Moon Simulation'),
          subtitle: _activeEffect == 'none'
              ? _t('نور شب و آب‌وهوا', 'Moonlight & weather effects')
              : _activeEffect,
          onTap: () => _startEffect(
              _activeEffect == 'moonlight' ? 'none' : 'moonlight'),
        ),
      ],
    );
  }

  Widget _kpiTile(String label, String value) {
    return Column(
      children: [
        Text(label,
            style: const TextStyle(fontSize: 11, color: Colors.white60)),
        const SizedBox(height: 4),
        Text(value,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
      ],
    );
  }

  Widget _quickActionCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0xFF0A1426).withOpacity(0.78),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white.withOpacity(0.10)),
        ),
        child: Row(
          children: [
            Icon(icon, color: Colors.cyanAccent),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 13)),
                  Text(subtitle,
                      style:
                          const TextStyle(fontSize: 11, color: Colors.white60)),
                ],
              ),
            ),
          ],
        ),
      ),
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

  Widget _buildColorTab() {
    final c = _currentColor;
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 72),
      children: [
        _glassCard(
          child: Column(
            children: [
              ColorWheelPicker(
                size: 230,
                hue: _hue,
                saturation: _saturation,
                onColorChanged: (h, s) => setState(() {
                  _hue = h;
                  _saturation = s;
                  _activeEffect = 'none';
                }),
                onColorChangeEnd: _sendCurrentColor,
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(_t('روشنایی', 'Brightness')),
                  Text('${(_brightness * 100).round()}%'),
                ],
              ),
              Slider(
                value: _brightness,
                onChanged: (v) => setState(() => _brightness = v),
                onChangeEnd: (_) => _sendCurrentColor(),
              ),
              Text('RGB: (${c.red}, ${c.green}, ${c.blue})',
                  style: const TextStyle(fontSize: 12)),
            ],
          ),
        ),
        _glassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _t('حالت‌های نوری آماده', 'Light Presets'),
                style:
                    const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _presetChip(_t('آبی عمیق', 'Deep Blue'), 225, 1.0),
                  _presetChip(_t('ریف اکتینیک', 'Reef Actinic'), 200, 0.9),
                  _presetChip(_t('سفید دریایی', 'Marine White'), 190, 0.25),
                  _presetChip(_t('پاپ مرجان', 'Coral Pop'), 305, 0.85),
                ],
              ),
            ],
          ),
        ),
        _glassCard(
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _effectChip('moonlight', _t('مهتاب', 'Moonlight')),
              _effectChip('cloudy', _t('ابری', 'Cloudy')),
              _effectChip('storm', _t('طوفان', 'Storm')),
              _effectChip('lightning', _t('رعد و برق', 'Lightning')),
              ActionChip(
                label: Text(_t('توقف افکت', 'Stop')),
                onPressed: _stopEffect,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _effectChip(String id, String label) {
    final active = _activeEffect == id;
    return ChoiceChip(
      label: Text(label),
      selected: active,
      onSelected: (_) => _startEffect(id),
    );
  }

  Widget _buildScheduleTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 72),
      children: [
        _glassCard(
          child: SwitchListTile(
            title: Text(_t(
                'فعال‌سازی زمان‌بندی ۲۴ ساعته', 'Enable 24h Schedule')),
            subtitle: Text(_t(
                'طلوع و غروب تدریجی با ذخیره در حافظه',
                'Gradual sunrise/sunset ramp with persistence')),
            value: _scheduleEnabled,
            onChanged: (v) async {
              setState(() => _scheduleEnabled = v);
              await _saveSettings();
              if (v && _isPowerOn) _applyScheduleForCurrentTime();
            },
          ),
        ),
        _glassCard(
          child: Column(
            children: [
              ListTile(
                title: Text(_t('شروع طلوع', 'Sunrise start')),
                trailing: Text(_formatTime(_sunriseStart)),
                onTap: () => _pickTime(isSunrise: true),
              ),
              ListTile(
                title: Text(_t('پایان غروب', 'Sunset end')),
                trailing: Text(_formatTime(_sunsetEnd)),
                onTap: () => _pickTime(isSunrise: false),
              ),
              ListTile(
                title: Text(_t('مدت رمپ تدریجی: $_rampHours ساعت',
                    'Gradual ramp duration: $_rampHours h')),
                subtitle: Slider(
                  min: 1,
                  max: 5,
                  divisions: 4,
                  value: _rampHours.toDouble(),
                  label: '$_rampHours h',
                  onChanged: (v) => setState(() => _rampHours = v.round()),
                  onChangeEnd: (_) async {
                    await _saveSettings();
                    if (_scheduleEnabled && _isPowerOn) {
                      _applyScheduleForCurrentTime();
                    }
                  },
                ),
              ),
              ListTile(
                title: Text(_t(
                    'شدت اوج روز: ${(_peakIntensity * 100).round()}%',
                    'Peak intensity: ${(_peakIntensity * 100).round()}%')),
                subtitle: Slider(
                  min: 0.2,
                  max: 1.0,
                  value: _peakIntensity,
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
                title: Text(_t(
                    'نور شب: ${_moonlightIntensity.round()}',
                    'Moonlight: ${_moonlightIntensity.round()}')),
                subtitle: Slider(
                  min: 0,
                  max: 80,
                  value: _moonlightIntensity,
                  onChanged: (v) => setState(() => _moonlightIntensity = v),
                  onChangeEnd: (_) => _saveSettings(),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: _applyScheduleForCurrentTime,
                  icon: const Icon(Icons.play_arrow),
                  label: Text(_t('اعمال فوری زمان‌بندیِ همین لحظه',
                      'Apply schedule now')),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildWifiTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 72),
      children: [
        _glassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _ipController,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText:
                      _t('آی‌پی کنترلر (پورت 5577)', 'Controller IP (Port 5577)'),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: _isScanning ? null : _discoverControllers,
                      icon: const Icon(Icons.search),
                      label: Text(_t('جستجو', 'Scan')),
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
              const SizedBox(height: 10),
              DropdownButtonFormField<int>(
                value: _packetMode,
                decoration: InputDecoration(
                  labelText: _t('حالت پکت v9', 'v9 Packet Mode'),
                  border: const OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(value: 1, child: Text('0x01')),
                  DropdownMenuItem(value: 2, child: Text('0xF0')),
                  DropdownMenuItem(value: 3, child: Text('0x00')),
                ],
                onChanged: (v) async {
                  if (v == null) return;
                  setState(() => _packetMode = v);
                  await _saveSettings();
                },
              ),
              const SizedBox(height: 10),
              Text('Last Packet: $_lastPacketHex',
                  style:
                      const TextStyle(color: Colors.cyanAccent, fontSize: 12)),
            ],
          ),
        ),
      ],
    );
  }
}

class _SpectrumPainter extends CustomPainter {
  final Color color;
  final double intensity;

  _SpectrumPainter({required this.color, required this.intensity});

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = Colors.white12
      ..strokeWidth = 1;
    for (int i = 0; i <= 5; i++) {
      final x = size.width * i / 5;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    for (int j = 0; j <= 4; j++) {
      final y = size.height * j / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }

    final blueWeight = (color.blue / 255.0) * intensity;
    final greenWeight = (color.green / 255.0) * intensity;
    final redWeight = (color.red / 255.0) * intensity;

    final path = Path();
    path.moveTo(0, size.height);
    for (double x = 0; x <= size.width; x += 4) {
      final t = x / size.width;
      final peakBlue =
          exp(-pow((t - 0.24) / 0.11, 2)) * (0.45 + blueWeight * 0.65);
      final peakGreen =
          exp(-pow((t - 0.52) / 0.14, 2)) * greenWeight * 0.55;
      final peakRed = exp(-pow((t - 0.80) / 0.13, 2)) * redWeight * 0.55;
      final yNorm = (peakBlue + peakGreen + peakRed).clamp(0.0, 1.0);
      final y = size.height - (yNorm * (size.height - 14));
      path.lineTo(x, y);
    }
    path.lineTo(size.width, size.height);
    path.close();

    final fill = Paint()
      ..shader = const LinearGradient(
        colors: [
          Color(0xFF4A148C),
          Color(0xFF00E5FF),
          Color(0xFF00E676),
          Color(0xFFFFD600),
          Color(0xFFFF1744),
        ],
      ).createShader(Offset.zero & size);
    canvas.drawPath(path, fill);
  }

  @override
  bool shouldRepaint(covariant _SpectrumPainter old) =>
      old.color != color || old.intensity != intensity;
}

class _TimelineBarPainter extends CustomPainter {
  final double nowRatio;
  final double startRatio;
  final double endRatio;
  final double rampRatio;

  _TimelineBarPainter({
    required this.nowRatio,
    required this.startRatio,
    required this.endRatio,
    required this.rampRatio,
  });

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(6)),
      Paint()..color = Colors.white12,
    );

    final left = (startRatio * size.width).clamp(0.0, size.width);
    final right = (endRatio * size.width).clamp(left, size.width);
    final rampW = (rampRatio * size.width).clamp(4.0, (right - left) / 2);

    if (right > left) {
      // رمپ طلوع
      canvas.drawRect(
        Rect.fromLTWH(left, 6, rampW, size.height - 12),
        Paint()..color = Colors.orangeAccent.withOpacity(0.75),
      );
      // اوج روز
      if (right - left > rampW * 2) {
        canvas.drawRect(
          Rect.fromLTWH(
              left + rampW, 6, right - left - rampW * 2, size.height - 12),
          Paint()..color = Colors.amber,
        );
      }
      // رمپ غروب
      canvas.drawRect(
        Rect.fromLTWH(right - rampW, 6, rampW, size.height - 12),
        Paint()..color = Colors.deepOrangeAccent.withOpacity(0.75),
      );
    }

    final xNow = size.width * nowRatio;
    canvas.drawLine(
      Offset(xNow, 0),
      Offset(xNow, size.height),
      Paint()
        ..color = Colors.white
        ..strokeWidth = 2.5,
    );
  }

  @override
  bool shouldRepaint(covariant _TimelineBarPainter old) =>
      old.nowRatio != nowRatio ||
      old.startRatio != startRatio ||
      old.endRatio != endRatio ||
      old.rampRatio != rampRatio;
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
    final sat = (dist / (size / 2)).clamp(0.0, 1.0);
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

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = const SweepGradient(
          colors: [
            Color(0xFFFF0000),
            Color(0xFFFFFF00),
            Color(0xFF00FF00),
            Color(0xFF00FFFF),
            Color(0xFF0000FF),
            Color(0xFFFF00FF),
            Color(0xFFFF0000),
          ],
        ).createShader(Offset.zero & size),
    );

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = RadialGradient(
          colors: [Colors.white, Colors.white.withOpacity(0.0)],
        ).createShader(Offset.zero & size),
    );

    final rad = hue * pi / 180;
    final pos = Offset(
      center.dx + cos(rad) * saturation * radius,
      center.dy + sin(rad) * saturation * radius,
    );
    canvas.drawCircle(
      pos,
      10,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
  }

  @override
  bool shouldRepaint(covariant _ColorWheelPainter old) =>
      old.hue != hue || old.saturation != saturation;
}
