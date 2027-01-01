import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  runApp(const ControlVehicularApp());
}

class FuelEntry {
  final String id;
  final DateTime timestamp;
  final double pricePerLiter;
  final double amountPaid;
  final double liters;

  FuelEntry({
    required this.id,
    required this.timestamp,
    required this.pricePerLiter,
    required this.amountPaid,
    required this.liters,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'timestamp': timestamp.toIso8601String(),
        'pricePerLiter': pricePerLiter,
        'amountPaid': amountPaid,
        'liters': liters,
      };

  factory FuelEntry.fromJson(Map<String, dynamic> json) => FuelEntry(
        id: json['id'] as String? ?? '',
        timestamp: DateTime.tryParse(json['timestamp'] as String? ?? '') ??
            DateTime.now(),
        pricePerLiter: (json['pricePerLiter'] as num?)?.toDouble() ?? 6.96,
        amountPaid: (json['amountPaid'] as num?)?.toDouble() ?? 0.0,
        liters: (json['liters'] as num?)?.toDouble() ?? 0.0,
      );
}

class NoteEntry {
  final String id;
  final DateTime timestamp;
  final String text;

  NoteEntry({
    required this.id,
    required this.timestamp,
    required this.text,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'timestamp': timestamp.toIso8601String(),
        'text': text,
      };

  factory NoteEntry.fromJson(Map<String, dynamic> json) => NoteEntry(
        id: json['id'] as String? ?? '',
        timestamp: DateTime.tryParse(json['timestamp'] as String? ?? '') ??
            DateTime.now(),
        text: json['text'] as String? ?? '',
      );
}

class TripEntry {
  final String id;
  final DateTime timestamp;
  final double startOdometer;
  final double distanceKm;

  TripEntry({
    required this.id,
    required this.timestamp,
    required this.startOdometer,
    required this.distanceKm,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'timestamp': timestamp.toIso8601String(),
        'startOdometer': startOdometer,
        'distanceKm': distanceKm,
      };

  factory TripEntry.fromJson(Map<String, dynamic> json) => TripEntry(
        id: json['id'] as String? ?? '',
        timestamp: DateTime.tryParse(json['timestamp'] as String? ?? '') ??
            DateTime.now(),
        startOdometer: (json['startOdometer'] as num?)?.toDouble() ?? 0.0,
        distanceKm: (json['distanceKm'] as num?)?.toDouble() ?? 0.0,
      );
}

class ControlVehicularApp extends StatelessWidget {
  const ControlVehicularApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Control Vehicular',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0B0B0B),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF00E676),
          surface: Color(0xFF141414),
        ),
      ),
      home: const DashboardScreen(),
    );
  }
}

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen>
    with WidgetsBindingObserver {
  static const String _kTotalKm = 'cv_total_km_v1';
  static const String _kPricePerLiter = 'cv_price_per_liter_v1';
  static const String _kFuelEntries = 'cv_fuel_entries_v1';
  static const String _kNoteEntries = 'cv_note_entries_v1';
  static const String _kTripEntries = 'cv_trip_entries_v1';
  static const String _kTripActive = 'cv_trip_active_v1';
  static const String _kTripStartOdo = 'cv_trip_start_odo_v1';
  static const String _kTripDistance = 'cv_trip_distance_v1';
  static const String _kLastLat = 'cv_last_lat_v1';
  static const String _kLastLng = 'cv_last_lng_v1';

  // Parametros anti-salto GPS (tuneles y calles estrechas)
  static const double _maxAccuracyMeters = 28.0;
  static const double _minStepMeters = 6.0;
  static const double _maxPlausibleSpeedKmh = 180.0;
  static const double _speedAlpha = 0.35;
  static const double _minSpeedThresholdKmh = 2.5;
  static const Duration _fixStaleTimeout = Duration(seconds: 8);

  final DateFormat _dateFmt = DateFormat('yyyy-MM-dd HH:mm');

  int _selectedTab = 0;

  // Estado de ciclo de vida / ahorro energetico MTK 8227L
  bool _isInBackground = false;
  bool _gpsStreamRunning = false;

  // GPS & persistencia
  SharedPreferences? _prefs;
  StreamSubscription<Position>? _positionSub;
  Timer? _fixWatchdogTimer;
  bool _gpsConnected = false;
  String _gpsStatusMessage = 'BUSCANDO SATÉLITES';
  double _speedKmh = 0.0;
  double _smoothedSpeedKmh = 0.0;
  double _totalKm = 0.0;
  double? _lastLat;
  double? _lastLng;
  DateTime? _lastFixTime;
  DateTime? _lastPersistTime;
  int _rejectedJumpStreak = 0;

  // Combustible
  final TextEditingController _priceController =
      TextEditingController(text: '6.96');
  final TextEditingController _amountController =
      TextEditingController(text: '0.00');
  double _pricePerLiter = 6.96;
  double _amountPaid = 0.0;
  List<FuelEntry> _fuelEntries = [];

  // Distancia / Viaje
  final TextEditingController _startOdoController =
      TextEditingController(text: '0.00');
  bool _tripActive = false;
  double _tripStartOdometer = 0.0;
  double _tripDistanceKm = 0.0;
  List<TripEntry> _tripEntries = [];

  // Notas
  final TextEditingController _noteController = TextEditingController();
  List<NoteEntry> _noteEntries = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _priceController.addListener(_onFuelInputChanged);
    _amountController.addListener(_onFuelInputChanged);
    _startFixWatchdog();
    _bootstrap();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _fixWatchdogTimer?.cancel();
    _positionSub?.cancel();
    _priceController.dispose();
    _amountController.dispose();
    _startOdoController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  void _startFixWatchdog() {
    _fixWatchdogTimer?.cancel();
    _fixWatchdogTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted || _isInBackground) return;
      final last = _lastFixTime;
      if (_gpsConnected &&
          last != null &&
          DateTime.now().difference(last) > _fixStaleTimeout) {
        _smoothedSpeedKmh *= 0.5;
        if (_smoothedSpeedKmh < _minSpeedThresholdKmh) {
          _smoothedSpeedKmh = 0.0;
        }
        setState(() {
          _gpsConnected = false;
          _gpsStatusMessage = 'SEÑAL DÉBIL / TÚNEL';
          _speedKmh = _smoothedSpeedKmh;
        });
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _isInBackground = true;
      _persistTelemetry(force: true);
    } else if (state == AppLifecycleState.resumed) {
      _isInBackground = false;
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      if (mounted) {
        setState(() {});
      }
      if (!_gpsStreamRunning) {
        _restartGpsStream();
      }
    }
  }

  void _onFuelInputChanged() {
    final price = double.tryParse(_priceController.text.replaceAll(',', '.'));
    final amount = double.tryParse(_amountController.text.replaceAll(',', '.'));
    setState(() {
      if (price != null && price > 0) {
        _pricePerLiter = price;
        _prefs?.setDouble(_kPricePerLiter, _pricePerLiter);
      }
      _amountPaid = (amount != null && amount >= 0) ? amount : 0.0;
    });
  }

  Future<void> _bootstrap() async {
    final prefs = await SharedPreferences.getInstance();
    _prefs = prefs;

    final totalKm = prefs.getDouble(_kTotalKm) ?? 0.0;
    final savedPrice = prefs.getDouble(_kPricePerLiter) ?? 6.96;
    final lastLat = prefs.getDouble(_kLastLat);
    final lastLng = prefs.getDouble(_kLastLng);
    final tripActive = prefs.getBool(_kTripActive) ?? false;
    final tripStartOdo = prefs.getDouble(_kTripStartOdo) ?? totalKm;
    final tripDistance = prefs.getDouble(_kTripDistance) ?? 0.0;

    final fuelRaw = prefs.getString(_kFuelEntries);
    final notesRaw = prefs.getString(_kNoteEntries);
    final tripsRaw = prefs.getString(_kTripEntries);

    List<FuelEntry> fuels = [];
    if (fuelRaw != null && fuelRaw.isNotEmpty) {
      final decoded = jsonDecode(fuelRaw) as List<dynamic>;
      fuels = decoded
          .map((e) => FuelEntry.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    }

    List<NoteEntry> notes = [];
    if (notesRaw != null && notesRaw.isNotEmpty) {
      final decoded = jsonDecode(notesRaw) as List<dynamic>;
      notes = decoded
          .map((e) => NoteEntry.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    }

    List<TripEntry> trips = [];
    if (tripsRaw != null && tripsRaw.isNotEmpty) {
      final decoded = jsonDecode(tripsRaw) as List<dynamic>;
      trips = decoded
          .map((e) => TripEntry.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    }

    setState(() {
      _totalKm = totalKm;
      _pricePerLiter = savedPrice;
      _priceController.text = savedPrice.toStringAsFixed(2);
      _lastLat = lastLat;
      _lastLng = lastLng;
      _tripActive = tripActive;
      _tripStartOdometer = tripStartOdo;
      _tripDistanceKm = tripDistance;
      _startOdoController.text = tripStartOdo.toStringAsFixed(2);
      _fuelEntries = fuels;
      _noteEntries = notes;
      _tripEntries = trips;
    });

    await _initGpsFastAndForeground();
  }

  Future<void> _initGpsFastAndForeground() async {
    try {
      final lastKnown = await Geolocator.getLastKnownPosition();
      if (lastKnown != null && mounted) {
        _lastLat = lastKnown.latitude;
        _lastLng = lastKnown.longitude;
        setState(() {
          _gpsStatusMessage = 'ÚLTIMA POSICIÓN · BUSCANDO FIX';
        });
      }
    } catch (_) {}

    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      if (mounted) {
        setState(() {
          _gpsConnected = false;
          _gpsStatusMessage = 'GPS APAGADO';
        });
      }
      return;
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      if (mounted) {
        setState(() {
          _gpsConnected = false;
          _gpsStatusMessage = 'SIN PERMISO GPS';
        });
      }
      return;
    }

    await _restartGpsStream();
  }

  Future<void> _restartGpsStream() async {
    final locationSettings = AndroidSettings(
      accuracy: LocationAccuracy.bestForNavigation,
      distanceFilter: _tripActive ? 3 : 5,
      forceLocationManager: true,
      intervalDuration:
          Duration(seconds: _isInBackground ? 3 : (_tripActive ? 1 : 2)),
      foregroundNotificationConfig: ForegroundNotificationConfig(
        notificationTitle: _tripActive
            ? 'Control Vehicular · Viaje en curso'
            : 'Control Vehicular activo',
        notificationText: _tripActive
            ? 'Registrando distancia en segundo plano...'
            : 'GPS listo en segundo plano',
        enableWakeLock: _tripActive,
        setOngoing: true,
      ),
    );

    await _positionSub?.cancel();
    _gpsStreamRunning = true;
    _positionSub = Geolocator.getPositionStream(
      locationSettings: locationSettings,
    ).listen(
      _onPositionUpdate,
      onError: (_) {
        _gpsStreamRunning = false;
        if (mounted && !_isInBackground) {
          setState(() {
            _gpsConnected = false;
            _gpsStatusMessage = 'BUSCANDO SATÉLITES';
          });
        }
      },
      onDone: () {
        _gpsStreamRunning = false;
      },
    );
  }

  void _onPositionUpdate(Position pos) {
    final now = DateTime.now();
    final accuracy = pos.accuracy.isFinite ? pos.accuracy : 999.0;

    if (accuracy > _maxAccuracyMeters) {
      _smoothedSpeedKmh *= 0.7;
      if (_smoothedSpeedKmh < _minSpeedThresholdKmh) {
        _smoothedSpeedKmh = 0.0;
      }
      _gpsConnected = false;
      _gpsStatusMessage = 'PRECISIÓN BAJA (${accuracy.toStringAsFixed(0)}m)';
      _speedKmh = _smoothedSpeedKmh;
      if (mounted && !_isInBackground) {
        setState(() {});
      }
      return;
    }

    double deltaKm = 0.0;
    double? derivedSpeedKmh;

    if (_lastLat != null && _lastLng != null && _lastFixTime != null) {
      final dtSeconds =
          math.max(0.25, now.difference(_lastFixTime!).inMilliseconds / 1000.0);
      final meters = Geolocator.distanceBetween(
        _lastLat!,
        _lastLng!,
        pos.latitude,
        pos.longitude,
      );

      final impliedSpeedKmh = (meters / dtSeconds) * 3.6;
      final dynamicCeiling =
          math.max(_maxAccuracyMeters * 1.5, accuracy * 1.35);

      if (impliedSpeedKmh > _maxPlausibleSpeedKmh && meters > dynamicCeiling) {
        _rejectedJumpStreak++;
        if (_rejectedJumpStreak >= 3) {
          _lastLat = pos.latitude;
          _lastLng = pos.longitude;
          _lastFixTime = now;
          _rejectedJumpStreak = 0;
        }
        _gpsConnected = false;
        _gpsStatusMessage = 'FILTRANDO SALTO GPS';
        if (mounted && !_isInBackground) {
          setState(() {});
        }
        return;
      }

      _rejectedJumpStreak = 0;
      derivedSpeedKmh = impliedSpeedKmh;

      if (meters >= _minStepMeters) {
        deltaKm = meters / 1000.0;
      }
    }

    _lastLat = pos.latitude;
    _lastLng = pos.longitude;
    _lastFixTime = now;

    double rawSpeedKmh = 0.0;
    if (pos.speed.isFinite && pos.speed >= 0) {
      rawSpeedKmh = pos.speed * 3.6;
    } else if (derivedSpeedKmh != null) {
      rawSpeedKmh = derivedSpeedKmh;
    }

    if (rawSpeedKmh > _maxPlausibleSpeedKmh) {
      rawSpeedKmh = _smoothedSpeedKmh;
    }

    _smoothedSpeedKmh =
        (_speedAlpha * rawSpeedKmh) + ((1.0 - _speedAlpha) * _smoothedSpeedKmh);

    if (_smoothedSpeedKmh < _minSpeedThresholdKmh && deltaKm == 0.0) {
      _smoothedSpeedKmh = 0.0;
    }

    _totalKm += deltaKm;
    if (_tripActive) {
      _tripDistanceKm += deltaKm;
    }

    _gpsConnected = true;
    _gpsStatusMessage = 'CONECTADO · ${accuracy.toStringAsFixed(0)}m';
    _speedKmh = _smoothedSpeedKmh;

    // Escritura optimizada en flash para no desgastar/trabar la radio
    _persistTelemetry(force: false);

    // En segundo plano no se redibuja UI (ahorra RAM y CPU en MTK 8227L)
    if (mounted && !_isInBackground) {
      setState(() {});
    }
  }

  Future<void> _persistTelemetry({bool force = false}) async {
    final prefs = _prefs;
    if (prefs == null) return;
    final now = DateTime.now();
    final minIntervalSec = _isInBackground ? 10 : 5;
    if (!force &&
        _lastPersistTime != null &&
        now.difference(_lastPersistTime!).inSeconds < minIntervalSec) {
      return;
    }
    _lastPersistTime = now;
    await prefs.setDouble(_kTotalKm, _totalKm);
    if (_lastLat != null) await prefs.setDouble(_kLastLat, _lastLat!);
    if (_lastLng != null) await prefs.setDouble(_kLastLng, _lastLng!);
    await prefs.setBool(_kTripActive, _tripActive);
    await prefs.setDouble(_kTripStartOdo, _tripStartOdometer);
    await prefs.setDouble(_kTripDistance, _tripDistanceKm);
  }

  Future<void> _saveFuelEntries() async {
    final prefs = _prefs;
    if (prefs == null) return;
    await prefs.setString(
      _kFuelEntries,
      jsonEncode(_fuelEntries.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> _saveNoteEntries() async {
    final prefs = _prefs;
    if (prefs == null) return;
    await prefs.setString(
      _kNoteEntries,
      jsonEncode(_noteEntries.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> _saveTripEntries() async {
    final prefs = _prefs;
    if (prefs == null) return;
    await prefs.setString(
      _kTripEntries,
      jsonEncode(_tripEntries.map((e) => e.toJson()).toList()),
    );
  }

  void _showOdometerDialog() {
    final calibrateController =
        TextEditingController(text: _totalKm.toStringAsFixed(2));
    String? errorText;

    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF141414),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: const BorderSide(color: Color(0xFF334155), width: 1.5),
              ),
              title: const Text(
                'ODÓMETRO Y REGISTROS',
                style: TextStyle(
                  color: Color(0xFF4FC3F7),
                  fontSize: 20,
                  fontWeight: FontWeight.w900,
                ),
              ),
              content: SizedBox(
                width: 440,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Calibrar kilómetros totales (km):',
                      style: TextStyle(color: Color(0xFFE0E0E0), fontSize: 14),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: calibrateController,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      style: const TextStyle(
                        color: Colors.black,
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                      ),
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: const Color(0xFFEAE6CA),
                        errorText: errorText,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF0D4F24),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 12),
                            ),
                            onPressed: () {
                              final parsed = double.tryParse(
                                calibrateController.text.replaceAll(',', '.'),
                              );
                              if (parsed == null || parsed < 0) {
                                setDialogState(() {
                                  errorText = 'Ingresa un valor válido >= 0';
                                });
                                return;
                              }
                              setState(() {
                                _totalKm = parsed;
                                if (!_tripActive) {
                                  _tripStartOdometer = parsed;
                                  _startOdoController.text =
                                      parsed.toStringAsFixed(2);
                                }
                              });
                              _persistTelemetry(force: true);
                              Navigator.of(dialogContext).pop();
                              _showSnack(
                                  'Odómetro calibrado a ${parsed.toStringAsFixed(2)} km');
                            },
                            child: const Text(
                              'GUARDAR CALIBRACIÓN',
                              style: TextStyle(fontWeight: FontWeight.w900),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF0D3B56),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                          ),
                          onPressed: () {
                            Navigator.of(dialogContext).pop();
                            _confirmResetOdometerOnly();
                          },
                          child: const Text(
                            'PONER A 0.00',
                            style: TextStyle(fontWeight: FontWeight.w900),
                          ),
                        ),
                      ],
                    ),
                    const Divider(color: Color(0xFF2A2A2A), height: 24),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF4A1515),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      onPressed: () {
                        Navigator.of(dialogContext).pop();
                        _confirmWipeAllHistory();
                      },
                      child: const Text(
                        'BORRAR TODO EL HISTORIAL (CARGAS, VIAJES, NOTAS)',
                        style: TextStyle(fontWeight: FontWeight.w900),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text(
                    'CANCELAR',
                    style: TextStyle(color: Color(0xFFBDBDBD)),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _confirmResetOdometerOnly() {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF141414),
        title: const Text(
          'REINICIAR ODÓMETRO A 0.00 km',
          style:
              TextStyle(color: Color(0xFFFFD54F), fontWeight: FontWeight.w900),
        ),
        content: const Text(
          'Se reiniciará el contador total de kilómetros. El historial de combustible y notas se conservará.',
          style: TextStyle(color: Colors.white),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('CANCELAR', style: TextStyle(color: Colors.grey)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF4A1515),
              foregroundColor: Colors.white,
            ),
            onPressed: () {
              setState(() {
                _totalKm = 0.0;
                _tripDistanceKm = 0.0;
                _tripActive = false;
                _tripStartOdometer = 0.0;
                _startOdoController.text = '0.00';
              });
              _persistTelemetry(force: true);
              _restartGpsStream();
              Navigator.of(dialogContext).pop();
              _showSnack('Odómetro reiniciado a 0.00 km');
            },
            child: const Text('CONFIRMAR REINICIO'),
          ),
        ],
      ),
    );
  }

  void _confirmWipeAllHistory() {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF141414),
        title: const Text(
          'CONFIRMAR BORRADO TOTAL',
          style:
              TextStyle(color: Color(0xFFFF5252), fontWeight: FontWeight.w900),
        ),
        content: const Text(
          'Esta acción eliminará permanentemente todas las cargas de combustible, viajes registrados, notas de mantenimiento y pondrá el odómetro en 0.00 km.',
          style: TextStyle(color: Colors.white),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('CANCELAR', style: TextStyle(color: Colors.grey)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF7F1D1D),
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              setState(() {
                _totalKm = 0.0;
                _tripActive = false;
                _tripStartOdometer = 0.0;
                _tripDistanceKm = 0.0;
                _startOdoController.text = '0.00';
                _fuelEntries.clear();
                _tripEntries.clear();
                _noteEntries.clear();
              });
              await _persistTelemetry(force: true);
              await _saveFuelEntries();
              await _saveTripEntries();
              await _saveNoteEntries();
              await _restartGpsStream();
              if (dialogContext.mounted) {
                Navigator.of(dialogContext).pop();
              }
              _showSnack('Historial completo eliminado');
            },
            child: const Text('BORRAR TODO'),
          ),
        ],
      ),
    );
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: const Color(0xFF1E293B),
        content: Text(
          message,
          style:
              const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }

  double get _liveLiters {
    if (_pricePerLiter <= 0 || _amountPaid <= 0) return 0.0;
    return _amountPaid / _pricePerLiter;
  }

  void _registerFuel() {
    if (_pricePerLiter <= 0 || _amountPaid <= 0) return;
    final liters = _amountPaid / _pricePerLiter;
    final entry = FuelEntry(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      timestamp: DateTime.now(),
      pricePerLiter: _pricePerLiter,
      amountPaid: _amountPaid,
      liters: liters,
    );
    setState(() {
      _fuelEntries.insert(0, entry);
      _amountController.text = '0.00';
      _amountPaid = 0.0;
    });
    _saveFuelEntries();
  }

  void _undoLastFuel() {
    if (_fuelEntries.isEmpty) return;
    setState(() {
      _fuelEntries.removeAt(0);
    });
    _saveFuelEntries();
  }

  void _startTrip() {
    final parsed =
        double.tryParse(_startOdoController.text.replaceAll(',', '.')) ??
            _totalKm;
    setState(() {
      _tripStartOdometer = parsed;
      _totalKm = parsed;
      _tripDistanceKm = 0.0;
      _tripActive = true;
    });
    _persistTelemetry(force: true);
    _restartGpsStream();
  }

  void _finishTrip() {
    if (!_tripActive) return;
    final trip = TripEntry(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      timestamp: DateTime.now(),
      startOdometer: _tripStartOdometer,
      distanceKm: _tripDistanceKm,
    );
    setState(() {
      _tripEntries.insert(0, trip);
      _tripActive = false;
      _startOdoController.text = _totalKm.toStringAsFixed(2);
    });
    _saveTripEntries();
    _persistTelemetry(force: true);
    _restartGpsStream();
  }

  void _saveNote() {
    final text = _noteController.text.trim();
    if (text.isEmpty) return;
    final note = NoteEntry(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      timestamp: DateTime.now(),
      text: text,
    );
    setState(() {
      _noteEntries.insert(0, note);
      _noteController.clear();
    });
    _saveNoteEntries();
  }

  void _deleteLastNote() {
    if (_noteEntries.isEmpty) return;
    setState(() {
      _noteEntries.removeAt(0);
    });
    _saveNoteEntries();
  }

  @override
  Widget build(BuildContext context) {
    final tabs = [
      'GPS',
      'COMBUSTIBLE',
      'DISTANCIA',
      'NOTAS',
      'REPORTE',
    ];

    return Scaffold(
      backgroundColor: const Color(0xFF0B0B0B),
      body: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: GaugeWatermarkPainter(),
            ),
          ),
          Column(
            children: [
              Container(
                height: 52,
                color: const Color(0xFF141414),
                child: Row(
                  children: List.generate(tabs.length, (index) {
                    final selected = _selectedTab == index;
                    return Expanded(
                      child: InkWell(
                        onTap: () => setState(() => _selectedTab = index),
                        child: Container(
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: selected
                                ? const Color(0xFF1F2937)
                                : Colors.transparent,
                            border: Border(
                              bottom: BorderSide(
                                color: selected
                                    ? const Color(0xFF00E676)
                                    : const Color(0xFF262626),
                                width: selected ? 3 : 1,
                              ),
                            ),
                          ),
                          child: Text(
                            tabs[index],
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.8,
                              color: selected
                                  ? const Color(0xFF00E676)
                                  : const Color(0xFFBDBDBD),
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 12,
                  ),
                  child: _buildCurrentTab(),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCurrentTab() {
    switch (_selectedTab) {
      case 0:
        return _buildGpsTab();
      case 1:
        return _buildFuelTab();
      case 2:
        return _buildDistanceTab();
      case 3:
        return _buildNotesTab();
      case 4:
      default:
        return _buildReportTab();
    }
  }

  Widget _buildGpsTab() {
    final statusColor =
        _gpsConnected ? const Color(0xFF00E676) : const Color(0xFFFF6D00);
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
          decoration: BoxDecoration(
            color: statusColor.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: statusColor, width: 1.5),
          ),
          child: Text(
            _gpsStatusMessage,
            style: TextStyle(
              color: statusColor,
              fontSize: 16,
              fontWeight: FontWeight.w900,
              letterSpacing: 1.2,
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              _speedKmh.toStringAsFixed(0),
              style: const TextStyle(
                color: Color(0xFF00E676),
                fontSize: 118,
                fontWeight: FontWeight.w900,
                height: 1.0,
              ),
            ),
            const SizedBox(width: 12),
            const Text(
              'km/h',
              style: TextStyle(
                color: Color(0xFF00E676),
                fontSize: 28,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 16,
          runSpacing: 8,
          children: [
            Text(
              'Kilómetros totales: ${_totalKm.toStringAsFixed(2)} km',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 26,
                fontWeight: FontWeight.w700,
              ),
            ),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFF4FC3F7),
                side: const BorderSide(color: Color(0xFF4FC3F7)),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              ),
              onPressed: _showOdometerDialog,
              icon: const Icon(Icons.tune, size: 18),
              label: const Text(
                'CALIBRAR / REINICIAR',
                style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildFuelTab() {
    final now = DateTime.now();
    double monthBs = 0, monthL = 0;
    double yearBs = 0, yearL = 0;
    double histBs = 0, histL = 0;

    for (final e in _fuelEntries) {
      histBs += e.amountPaid;
      histL += e.liters;
      if (e.timestamp.year == now.year) {
        yearBs += e.amountPaid;
        yearL += e.liters;
        if (e.timestamp.month == now.month) {
          monthBs += e.amountPaid;
          monthL += e.liters;
        }
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'CARGA DE COMBUSTIBLE',
          style: TextStyle(
            color: Color(0xFFFFD54F),
            fontSize: 22,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _CreamField(
                label: 'PRECIO POR LITRO (Bs):',
                controller: _priceController,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: _CreamField(
                label: 'MONTO PAGADO (Bs):',
                controller: _amountController,
              ),
            ),
            const SizedBox(width: 18),
            Expanded(
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFF121A14),
                  border:
                      Border.all(color: const Color(0xFF00E676), width: 1.5),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'LITROS: ${_liveLiters.toStringAsFixed(2)} L',
                  style: const TextStyle(
                    color: Color(0xFF00E676),
                    fontSize: 24,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              flex: 2,
              child: SizedBox(
                height: 54,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0D4F24),
                    foregroundColor: Colors.white,
                  ),
                  onPressed: _registerFuel,
                  child: const Text(
                    'REGISTRAR CARGA',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: SizedBox(
                height: 54,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF4A1515),
                    foregroundColor: Colors.white,
                  ),
                  onPressed: _undoLastFuel,
                  child: const Text(
                    'DESHACER',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
                  ),
                ),
              ),
            ),
          ],
        ),
        const Spacer(),
        Row(
          children: [
            Expanded(
              child: _SummaryBox(
                title: 'ESTE MES',
                line1: '${monthBs.toStringAsFixed(2)} Bs',
                line2: '${monthL.toStringAsFixed(2)} L',
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _SummaryBox(
                title: 'ESTE AÑO',
                line1: '${yearBs.toStringAsFixed(2)} Bs',
                line2: '${yearL.toStringAsFixed(2)} L',
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _SummaryBox(
                title: 'HISTÓRICO',
                line1: '${histBs.toStringAsFixed(2)} Bs',
                line2: '${histL.toStringAsFixed(2)} L',
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildDistanceTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'CONTROL DE DISTANCIA',
              style: TextStyle(
                color: Color(0xFF4FC3F7),
                fontSize: 22,
                fontWeight: FontWeight.w900,
              ),
            ),
            Text(
              _tripActive ? 'Viaje en curso' : 'Listo para iniciar',
              style: TextStyle(
                color: _tripActive
                    ? const Color(0xFF00E676)
                    : const Color(0xFFBDBDBD),
                fontSize: 18,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            SizedBox(
              width: 310,
              child: _CreamField(
                label: 'KILOMETRAJE INICIAL:',
                controller: _startOdoController,
              ),
            ),
            const SizedBox(width: 24),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const Text(
                    'Distancia recorrida',
                    style: TextStyle(color: Color(0xFFBDBDBD), fontSize: 15),
                  ),
                  Text(
                    '${_tripDistanceKm.toStringAsFixed(2)} km',
                    style: const TextStyle(
                      color: Color(0xFF00E676),
                      fontSize: 56,
                      fontWeight: FontWeight.w900,
                      height: 1.0,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const Spacer(),
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 58,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0D4F24),
                    foregroundColor: Colors.white,
                  ),
                  onPressed: _tripActive ? null : _startTrip,
                  child: const Text(
                    'INICIAR VIAJE',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: SizedBox(
                height: 58,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF4A1515),
                    foregroundColor: Colors.white,
                  ),
                  onPressed: _tripActive ? _finishTrip : null,
                  child: const Text(
                    'FINALIZAR',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildNotesTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'REGISTRO DE MANTENIMIENTO',
          style: TextStyle(
            color: Color(0xFFFFD54F),
            fontSize: 22,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _noteController,
                style: const TextStyle(color: Colors.white, fontSize: 17),
                decoration: InputDecoration(
                  hintText: 'Escribe aquí: cambio de aceite, revisión, gasto...',
                  hintStyle: const TextStyle(color: Color(0xFF757575)),
                  filled: true,
                  fillColor: const Color(0xFF161616),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: const BorderSide(color: Color(0xFF333333)),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              height: 54,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0D3B56),
                  foregroundColor: Colors.white,
                ),
                onPressed: _saveNote,
                child: const Text(
                  'GUARDAR NOTA',
                  style: TextStyle(fontWeight: FontWeight.w900),
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              height: 54,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF4A1515),
                  foregroundColor: Colors.white,
                ),
                onPressed: _deleteLastNote,
                child: const Text(
                  'BORRAR ÚLTIMA',
                  style: TextStyle(fontWeight: FontWeight.w900),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: ListView.separated(
            itemCount: _noteEntries.length,
            separatorBuilder: (_, __) =>
                const Divider(color: Color(0xFF222222)),
            itemBuilder: (context, index) {
              final n = _noteEntries[index];
              return ListTile(
                dense: true,
                title: Text(
                  n.text,
                  style: const TextStyle(color: Colors.white, fontSize: 16),
                ),
                trailing: Text(
                  _dateFmt.format(n.timestamp),
                  style: const TextStyle(color: Color(0xFF9E9E9E)),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildReportTab() {
    final now = DateTime.now();
    double monthLiters = 0;
    double monthBs = 0;
    double totalLiters = 0;

    for (final f in _fuelEntries) {
      totalLiters += f.liters;
      if (f.timestamp.year == now.year && f.timestamp.month == now.month) {
        monthLiters += f.liters;
        monthBs += f.amountPaid;
      }
    }

    double monthKm = _tripActive ? _tripDistanceKm : 0.0;
    for (final t in _tripEntries) {
      if (t.timestamp.year == now.year && t.timestamp.month == now.month) {
        monthKm += t.distanceKm;
      }
    }
    if (monthKm == 0 && _totalKm > 0) {
      monthKm = _totalKm;
    }

    final avgEfficiency = totalLiters > 0 ? (_totalKm / totalLiters) : 0.0;
    final costPerKm = monthKm > 0 ? (monthBs / monthKm) : 0.0;

    final combined = <_CombinedItem>[
      ..._fuelEntries.map(
        (f) => _CombinedItem(
          timestamp: f.timestamp,
          label:
              '[GASOLINA] ${_dateFmt.format(f.timestamp)} -> ${f.amountPaid.toStringAsFixed(1)} Bs (${f.liters.toStringAsFixed(2)} L)',
        ),
      ),
      ..._noteEntries.map(
        (n) => _CombinedItem(
          timestamp: n.timestamp,
          label: '[NOTA] ${_dateFmt.format(n.timestamp)} -> ${n.text}',
        ),
      ),
    ]..sort((a, b) => b.timestamp.compareTo(a.timestamp));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'REPORTE DE RENDIMIENTO',
              style: TextStyle(
                color: Color(0xFF4FC3F7),
                fontSize: 22,
                fontWeight: FontWeight.w900,
              ),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  avgEfficiency.toStringAsFixed(2),
                  style: const TextStyle(
                    color: Color(0xFF00E676),
                    fontSize: 42,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(width: 8),
                const Text(
                  'km/L  RENDIMIENTO PROMEDIO',
                  style: TextStyle(color: Color(0xFFBDBDBD), fontSize: 13),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _SummaryBox(
                title: 'COSTO POR KM',
                line1: '${costPerKm.toStringAsFixed(2)} Bs/km',
                line2: '',
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _SummaryBox(
                title: 'RECORRIDO MES',
                line1: '${monthKm.toStringAsFixed(2)} km',
                line2: '',
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _SummaryBox(
                title: 'LITROS MES',
                line1: '${monthLiters.toStringAsFixed(2)} L',
                line2: '',
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        const Text(
          'ÚLTIMAS CARGAS Y MANTENIMIENTOS',
          style: TextStyle(
            color: Color(0xFFFFD54F),
            fontSize: 14,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 4),
        Expanded(
          child: ListView.builder(
            itemCount: combined.length,
            itemBuilder: (context, index) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text(
                  combined[index].label,
                  style: const TextStyle(
                    color: Color(0xFFE0E0E0),
                    fontSize: 14,
                    fontFamily: 'monospace',
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _CombinedItem {
  final DateTime timestamp;
  final String label;
  _CombinedItem({required this.timestamp, required this.label});
}

class _CreamField extends StatelessWidget {
  final String label;
  final TextEditingController controller;

  const _CreamField({
    required this.label,
    required this.controller,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: Color(0xFFE0E0E0),
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        TextField(
          controller: controller,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: const TextStyle(
            color: Colors.black,
            fontSize: 22,
            fontWeight: FontWeight.w900,
          ),
          decoration: InputDecoration(
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            filled: true,
            fillColor: const Color(0xFFEAE6CA),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide.none,
            ),
          ),
        ),
      ],
    );
  }
}

class _SummaryBox extends StatelessWidget {
  final String title;
  final String line1;
  final String line2;

  const _SummaryBox({
    required this.title,
    required this.line1,
    required this.line2,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF141414),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFF282828)),
      ),
      child: Column(
        children: [
          Text(
            title,
            style: const TextStyle(
              color: Color(0xFF9E9E9E),
              fontSize: 12,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            line1,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 17,
              fontWeight: FontWeight.w800,
            ),
          ),
          if (line2.isNotEmpty)
            Text(
              line2,
              style: const TextStyle(
                color: Color(0xFF00E676),
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
        ],
      ),
    );
  }
}

class GaugeWatermarkPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height * 0.68);
    final radius = math.min(size.width, size.height) * 0.42;

    final arcPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.05)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10;

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      math.pi,
      math.pi,
      false,
      arcPaint,
    );

    final needlePaint = Paint()
      ..color = const Color(0xFFFF1744).withValues(alpha: 0.14)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;

    final needleAngle = math.pi * 1.35;
    final tip = Offset(
      center.dx + radius * 0.85 * math.cos(needleAngle),
      center.dy + radius * 0.85 * math.sin(needleAngle),
    );
    canvas.drawLine(center, tip, needlePaint);

    final textPainter = TextPainter(textDirection: TextDirection.ltr);
    for (final spec in [
      ('E', math.pi),
      ('1/2', math.pi * 1.5),
      ('F', math.pi * 2),
    ]) {
      textPainter.text = TextSpan(
        text: spec.$1,
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.08),
          fontSize: 18,
          fontWeight: FontWeight.w900,
        ),
      );
      textPainter.layout();
      final pos = Offset(
        center.dx + (radius + 22) * math.cos(spec.$2) - textPainter.width / 2,
        center.dy + (radius + 22) * math.sin(spec.$2) - textPainter.height / 2,
      );
      textPainter.paint(canvas, pos);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}