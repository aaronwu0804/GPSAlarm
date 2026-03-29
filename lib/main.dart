import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:battery_plus/battery_plus.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter/services.dart';
import 'package:flutter_ringtone_player/flutter_ringtone_player.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart' as latlng;
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vibration/vibration.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

const _themeModeKey = 'theme_mode';
const _appBuildVersion = String.fromEnvironment(
  'APP_BUILD_VERSION',
  defaultValue: '開發版本',
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final preferences = await SharedPreferences.getInstance();
  final storedMode = preferences.getString(_themeModeKey) ?? 'system';
  runApp(AaronToolApp(initialThemeMode: _themeModeFromString(storedMode)));
}

ThemeMode _themeModeFromString(String value) {
  switch (value) {
    case 'light':
      return ThemeMode.light;
    case 'dark':
      return ThemeMode.dark;
    default:
      return ThemeMode.system;
  }
}

String _themeModeToString(ThemeMode mode) {
  switch (mode) {
    case ThemeMode.light:
      return 'light';
    case ThemeMode.dark:
      return 'dark';
    case ThemeMode.system:
      return 'system';
  }
}

class AaronToolApp extends StatefulWidget {
  const AaronToolApp({super.key, required this.initialThemeMode});

  final ThemeMode initialThemeMode;

  @override
  State<AaronToolApp> createState() => _AaronToolAppState();
}

class _AaronToolAppState extends State<AaronToolApp> {
  late ThemeMode _themeMode;

  @override
  void initState() {
    super.initState();
    _themeMode = widget.initialThemeMode;
  }

  Future<void> _setThemeMode(ThemeMode mode) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_themeModeKey, _themeModeToString(mode));
    if (!mounted) {
      return;
    }
    setState(() {
      _themeMode = mode;
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'aarontool',
      debugShowCheckedModeBanner: false,
      themeMode: _themeMode,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF0B6E4F)),
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF9BD9C7),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: GPSAlarmPage(
        themeMode: _themeMode,
        onThemeModeChanged: _setThemeMode,
      ),
    );
  }
}

class GPSAlarmPage extends StatefulWidget {
  const GPSAlarmPage({
    super.key,
    required this.themeMode,
    required this.onThemeModeChanged,
  });

  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;

  @override
  State<GPSAlarmPage> createState() => _GPSAlarmPageState();
}

class _GPSAlarmPageState extends State<GPSAlarmPage>
    with WidgetsBindingObserver {
  static const _audioRouteChannel = MethodChannel('aarontool/audio_route');

  final _alarmStore = const _AlarmStore();
  final _mapController = MapController();
  final _battery = Battery();
  final _audioPlayer = AudioPlayer();
  final _pageScrollController = ScrollController();
  final _monitoringStatusKey = GlobalKey();

  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _latController = TextEditingController();
  final TextEditingController _lngController = TextEditingController();
  final TextEditingController _radiusController = TextEditingController(
    text: '200',
  );
  final TextEditingController _savedAlarmSearchController =
      TextEditingController();

  StreamSubscription<Position>? _positionSubscription;
  Timer? _batteryTimer;
  Timer? _vibrationTimer;

  Position? _currentPosition;
  latlng.LatLng? _selectedPoint;
  List<_SavedAlarm> _savedAlarms = const [];
  List<_AlarmHistoryEntry> _historyEntries = const [];
  List<_PlaceSearchResult> _searchResults = const [];

  String? _editingAlarmId;
  String? _activeAlarmId;
  _SavedAlarm? _activeAlarm;
  double? _distanceToTarget;
  int? _batteryLevel;
  String? _activeTriggerLabel;

  String _statusMessage = '尚未開始監看位置';
  String _audioRouteStatus = '尚未檢查耳機狀態';
  bool _isMonitoring = false;
  bool _isAlarmRinging = false;
  bool _isSearching = false;
  bool _isSaving = false;
  bool _isGettingCurrentLocation = false;
  bool _isLoading = true;
  bool _isHeadsetConnected = false;
  bool _isAlarmDialogVisible = false;
  bool _lowBatteryWarningShown = false;
  bool _hasEnteredTargetArea = false;
  _DrawerSection _selectedSection = _DrawerSection.alarmEditor;
  _SettingsSection _selectedSettingsSection = _SettingsSection.notifications;
  _SavedAlarmSortOption _savedAlarmSortOption =
      _SavedAlarmSortOption.updatedNewest;

  TriggerMode _selectedTriggerMode = TriggerMode.arrival;
  MonitoringMode _selectedMonitoringMode = MonitoringMode.background;
  LocationTrackingMode _selectedLocationTrackingMode =
      LocationTrackingMode.hybrid;
  BackgroundIntervalOption _selectedBackgroundInterval =
      BackgroundIntervalOption.tenSeconds;
  AlarmSoundMode _selectedSoundMode = AlarmSoundMode.systemAlarm;
  VibrationMode _selectedVibrationMode = VibrationMode.intermittent;
  PlacePreset _selectedPreset = PlacePreset.none;
  bool _wakeScreen = true;
  String? _selectedAudioPath;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initializePage());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _positionSubscription?.cancel();
    _batteryTimer?.cancel();
    _vibrationTimer?.cancel();
    _pageScrollController.dispose();
    _audioPlayer.dispose();
    FlutterRingtonePlayer().stop();
    Vibration.cancel();
    WakelockPlus.disable();
    _nameController.dispose();
    _searchController.dispose();
    _latController.dispose();
    _lngController.dispose();
    _radiusController.dispose();
    _savedAlarmSearchController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshAudioRoute());
      unawaited(_presentAlarmInterruption());
    }

    final activeAlarm = _activeAlarm;
    if (activeAlarm == null) {
      return;
    }
    if (!_isMonitoring) {
      return;
    }
    if (activeAlarm.monitoringMode != MonitoringMode.foregroundOnly) {
      return;
    }
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.inactive) {
      unawaited(_cancelMonitoring(statusMessage: '已離開前景，前台監看模式已停止'));
    }
  }

  Future<void> _initializePage() async {
    await Future.wait([
      _loadSavedAlarmsAndHistory(),
      _refreshBatteryLevel(),
      _refreshAudioRoute(),
    ]);
    _startBatteryMonitor();
    if (!mounted) {
      return;
    }
    setState(() {
      _isLoading = false;
    });
  }

  void _startBatteryMonitor() {
    _batteryTimer?.cancel();
    _batteryTimer = Timer.periodic(const Duration(minutes: 2), (_) {
      unawaited(_refreshBatteryLevel());
    });
  }

  Future<void> _refreshBatteryLevel() async {
    final batteryLevel = await _battery.batteryLevel;
    if (!mounted) {
      return;
    }
    setState(() {
      _batteryLevel = batteryLevel;
    });
    if (_isMonitoring &&
        _activeAlarm?.monitoringMode == MonitoringMode.background &&
        batteryLevel <= 20 &&
        !_lowBatteryWarningShown) {
      _lowBatteryWarningShown = true;
      _showMessage('電量偏低，建議關閉背景定位或改成前台監看');
    }
  }

  Future<void> _loadSavedAlarmsAndHistory() async {
    final alarms = await _alarmStore.loadAlarms();
    final histories = await _alarmStore.loadHistory();
    if (!mounted) {
      return;
    }
    setState(() {
      _savedAlarms = alarms;
      _historyEntries = histories;
    });
    unawaited(_backfillAlarmAddresses(alarms));
  }

  Future<void> _backfillAlarmAddresses(List<_SavedAlarm> alarms) async {
    var hasChanges = false;
    final updatedAlarms = <_SavedAlarm>[];

    for (final alarm in alarms) {
      if ((alarm.address ?? '').trim().isNotEmpty) {
        updatedAlarms.add(alarm);
        continue;
      }

      final resolvedAddress = await _reverseGeocodeAddress(
        latlng.LatLng(alarm.latitude, alarm.longitude),
      );
      updatedAlarms.add(alarm.copyWith(address: resolvedAddress));
      hasChanges = true;
    }

    if (!hasChanges) {
      return;
    }

    await _alarmStore.saveAlarms(updatedAlarms);
    if (!mounted) {
      return;
    }
    setState(() {
      _savedAlarms = updatedAlarms;
    });
  }

  Future<bool> _ensureLocationReady() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      if (mounted) {
        setState(() {
          _statusMessage = '請先開啟手機 GPS 定位服務';
        });
      }
      return false;
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied) {
      if (mounted) {
        setState(() {
          _statusMessage = '定位權限被拒絕，無法監看位置';
        });
      }
      return false;
    }
    if (permission == LocationPermission.deniedForever) {
      if (mounted) {
        setState(() {
          _statusMessage = '定位權限被永久拒絕，請到系統設定手動開啟';
        });
      }
      return false;
    }
    if (permission == LocationPermission.whileInUse && Platform.isAndroid) {
      if (mounted) {
        setState(() {
          _statusMessage = '目前只有前景定位權限。背景模式請到系統設定改成永遠允許';
        });
      }
    }
    return true;
  }

  LocationSettings _locationSettingsFor(_SavedAlarm alarm) {
    if (!Platform.isAndroid) {
      return LocationSettings(
        accuracy: alarm.locationTrackingMode.accuracy,
        distanceFilter: 25,
      );
    }

    if (alarm.monitoringMode == MonitoringMode.background) {
      return AndroidSettings(
        accuracy: alarm.locationTrackingMode.accuracy,
        distanceFilter: 25,
        intervalDuration: alarm.backgroundInterval.duration,
        foregroundNotificationConfig: ForegroundNotificationConfig(
          notificationTitle: 'aarontool GPS 鬧鐘執行中',
          notificationText:
              '正在背景監看 ${alarm.name} (${alarm.locationTrackingMode.shortLabel})',
          enableWakeLock: true,
        ),
      );
    }

    return AndroidSettings(
      accuracy: alarm.locationTrackingMode.accuracy,
      distanceFilter: 15,
      intervalDuration: Duration(seconds: 15),
    );
  }

  Future<void> _refreshAudioRoute() async {
    final connected = await _isHeadsetConnectedNow();
    if (!mounted) {
      return;
    }
    setState(() {
      _isHeadsetConnected = connected;
      _audioRouteStatus = connected
          ? '已連接耳機，提醒會優先走耳機，手機保留震動'
          : '未連接耳機，提醒音會由手機播放';
    });
  }

  Future<bool> _isHeadsetConnectedNow() async {
    if (!Platform.isAndroid) {
      return false;
    }
    try {
      return await _audioRouteChannel.invokeMethod<bool>(
            'isHeadsetConnected',
          ) ??
          false;
    } on PlatformException {
      return false;
    }
  }

  Future<void> _getCurrentLocation() async {
    if (_isGettingCurrentLocation) {
      return;
    }

    if (mounted) {
      setState(() {
        _isGettingCurrentLocation = true;
        _statusMessage = '正在定位中，請稍候';
      });
    }

    final ready = await _ensureLocationReady();
    if (!ready) {
      if (mounted) {
        setState(() {
          _isGettingCurrentLocation = false;
        });
      }
      return;
    }

    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: LocationSettings(
          accuracy: _selectedLocationTrackingMode.accuracy,
        ),
      );
      final point = latlng.LatLng(position.latitude, position.longitude);

      if (!mounted) {
        return;
      }
      setState(() {
        _currentPosition = position;
        _statusMessage = '已更新目前位置';
      });
      _moveMap(point, zoom: 16);
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _statusMessage = '取得目前位置失敗，請確認定位權限與訊號';
      });
      _showMessage('取得目前位置失敗');
    } finally {
      if (mounted) {
        setState(() {
          _isGettingCurrentLocation = false;
        });
      }
    }
  }

  String _coordinateFallbackName(latlng.LatLng point) {
    return '${point.latitude.toStringAsFixed(4)}, ${point.longitude.toStringAsFixed(4)}';
  }

  Future<String> _reverseGeocodeName(latlng.LatLng point) async {
    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/reverse', {
        'lat': point.latitude.toString(),
        'lon': point.longitude.toString(),
        'format': 'jsonv2',
        'zoom': '18',
        'addressdetails': '1',
      });
      final response = await http.get(
        uri,
        headers: const {
          'User-Agent': 'aarontool/1.0 (Flutter GPS Alarm)',
          'Accept-Language': 'zh-TW,zh;q=0.9,en;q=0.8',
        },
      );
      if (response.statusCode != 200) {
        throw Exception('反查地址失敗');
      }

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final displayName = (data['display_name'] as String? ?? '').trim();
      if (displayName.isEmpty) {
        return _coordinateFallbackName(point);
      }

      final parts = displayName
          .split(',')
          .map((part) => part.trim())
          .where((part) => part.isNotEmpty)
          .toList(growable: false);
      if (parts.isEmpty) {
        return _coordinateFallbackName(point);
      }
      if (parts.length == 1) {
        return parts.first;
      }
      return '${parts[0]} ${parts[1]}';
    } catch (_) {
      return _coordinateFallbackName(point);
    }
  }

  Future<String> _reverseGeocodeAddress(latlng.LatLng point) async {
    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/reverse', {
        'lat': point.latitude.toString(),
        'lon': point.longitude.toString(),
        'format': 'jsonv2',
        'zoom': '18',
        'addressdetails': '1',
      });
      final response = await http.get(
        uri,
        headers: const {
          'User-Agent': 'aarontool/1.0 (Flutter GPS Alarm)',
          'Accept-Language': 'zh-TW,zh;q=0.9,en;q=0.8',
        },
      );
      if (response.statusCode != 200) {
        throw Exception('反查地址失敗');
      }

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final displayName = (data['display_name'] as String? ?? '').trim();
      return displayName.isEmpty ? _coordinateFallbackName(point) : displayName;
    } catch (_) {
      return _coordinateFallbackName(point);
    }
  }

  Future<void> _fillTargetWithCurrentLocation() async {
    final position = _currentPosition;
    if (position == null) {
      _showMessage('請先取得目前位置');
      return;
    }
    final point = latlng.LatLng(position.latitude, position.longitude);
    final existingName = _nameController.text.trim();
    final defaultName = existingName.isEmpty
        ? await _reverseGeocodeName(point)
        : existingName;
    _applySelectedPoint(point, name: defaultName);
  }

  Future<void> _searchPlaces() async {
    final query = _searchController.text.trim();
    if (query.isEmpty) {
      _showMessage('請輸入要搜尋的位置');
      return;
    }
    setState(() {
      _isSearching = true;
      _searchResults = const [];
    });

    try {
      final queryVariants = _buildSearchQueryVariants(query);
      final results = <_PlaceSearchResult>[];

      for (final variant in queryVariants) {
        final nominatimResults = await _searchPlacesWithNominatim(variant);
        results.addAll(nominatimResults);
        if (results.isNotEmpty) {
          break;
        }
      }

      if (results.isEmpty) {
        for (final variant in queryVariants) {
          final arcGisResults = await _searchPlacesWithArcGis(variant);
          results.addAll(arcGisResults);
          if (results.isNotEmpty) {
            break;
          }
        }
      }

      final dedupedResults = _dedupeSearchResults(results);

      if (!mounted) {
        return;
      }
      setState(() {
        _searchResults = dedupedResults;
      });
      if (dedupedResults.isEmpty) {
        _showMessage('找不到符合的地點，建議改用路名、地址或直接點地圖');
      }
    } catch (_) {
      if (!mounted) {
        return;
      }
      _showMessage('搜尋位置失敗。已儲存目標仍可離線以 GPS 監看');
    } finally {
      if (mounted) {
        setState(() {
          _isSearching = false;
        });
      }
    }
  }

  List<String> _buildSearchQueryVariants(String query) {
    final normalized = query.trim().replaceAll(RegExp(r'\s+'), ' ');
    final variants = <String>[normalized];
    final lower = normalized.toLowerCase();
    final hasTaipei = lower.contains('taipei') || normalized.contains('台北');
    final hasTaiwan = lower.contains('taiwan') || normalized.contains('台灣');

    if (!hasTaipei && !hasTaiwan) {
      variants.add('$normalized 台北 台灣');
      variants.add('$normalized Taipei Taiwan');
    } else {
      if (!hasTaipei) {
        variants.add('$normalized 台北');
        variants.add('$normalized Taipei');
      }
      if (!hasTaiwan) {
        variants.add('$normalized 台灣');
        variants.add('$normalized Taiwan');
      }
    }

    if (lower.contains('office') || normalized.contains('公司')) {
      variants.add('$normalized 瑞光路');
      variants.add('$normalized Ruiguang Road');
    }

    return variants.toSet().toList(growable: false);
  }

  Future<List<_PlaceSearchResult>> _searchPlacesWithNominatim(
    String query,
  ) async {
    final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
      'q': query,
      'format': 'jsonv2',
      'limit': '8',
      'countrycodes': 'tw',
      'dedupe': '1',
    });
    final response = await http.get(
      uri,
      headers: const {
        'User-Agent': 'aarontool/1.0 (Flutter GPS Alarm)',
        'Accept-Language': 'zh-TW,zh;q=0.9,en;q=0.8',
      },
    );
    if (response.statusCode != 200) {
      throw Exception('Nominatim 搜尋失敗');
    }

    final List<dynamic> data = jsonDecode(response.body) as List<dynamic>;
    return data
        .map(
          (item) => _PlaceSearchResult.fromJson(item as Map<String, dynamic>),
        )
        .where(
          (result) =>
              result.latitude >= 21.5 &&
              result.latitude <= 26.5 &&
              result.longitude >= 119 &&
              result.longitude <= 123,
        )
        .toList(growable: false);
  }

  Future<List<_PlaceSearchResult>> _searchPlacesWithArcGis(String query) async {
    final uri = Uri.https(
      'geocode.arcgis.com',
      '/arcgis/rest/services/World/GeocodeServer/findAddressCandidates',
      {
        'f': 'pjson',
        'maxLocations': '8',
        'singleLine': query,
        'countryCode': 'TWN',
      },
    );
    final response = await http.get(uri);
    if (response.statusCode != 200) {
      throw Exception('ArcGIS 搜尋失敗');
    }

    final Map<String, dynamic> data = jsonDecode(response.body) as Map<String, dynamic>;
    final List<dynamic> candidates = data['candidates'] as List<dynamic>? ?? const [];
    return candidates
        .map(
          (item) => _PlaceSearchResult.fromArcGisJson(item as Map<String, dynamic>),
        )
        .where(
          (result) =>
              result.latitude >= 21.5 &&
              result.latitude <= 26.5 &&
              result.longitude >= 119 &&
              result.longitude <= 123,
        )
        .toList(growable: false);
  }

  List<_PlaceSearchResult> _dedupeSearchResults(List<_PlaceSearchResult> results) {
    final seen = <String>{};
    final deduped = <_PlaceSearchResult>[];
    for (final result in results) {
      final key =
          '${result.title}|${result.latitude.toStringAsFixed(5)}|${result.longitude.toStringAsFixed(5)}';
      if (seen.add(key)) {
        deduped.add(result);
      }
    }
    return deduped;
  }

  void _selectSearchResult(_PlaceSearchResult result) {
    final point = latlng.LatLng(result.latitude, result.longitude);
    _applySelectedPoint(point, name: result.title);
    _moveMap(point, zoom: 16);
    setState(() {
      _searchResults = const [];
    });
  }

  void _applySelectedPoint(latlng.LatLng point, {String? name}) {
    setState(() {
      _selectedPoint = point;
      _latController.text = point.latitude.toStringAsFixed(6);
      _lngController.text = point.longitude.toStringAsFixed(6);
      if ((name ?? '').trim().isNotEmpty) {
        _nameController.text = name!.trim();
      }
    });
  }

  void _moveMap(latlng.LatLng point, {double zoom = 15}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _mapController.move(point, zoom);
    });
  }

  double get _radiusForUi {
    final parsed = double.tryParse(_radiusController.text.trim()) ?? 200;
    return parsed.clamp(50, 1000).toDouble();
  }

  Future<void> _pickAudioFile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowMultiple: false,
      allowedExtensions: const ['mp3', 'wav', 'ogg', 'aac', 'm4a', 'flac'],
    );
    final path = result?.files.single.path;
    if (path == null) {
      return;
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _selectedAudioPath = path;
    });
  }

  Future<void> _shareTarget(_SavedAlarm? alarm) async {
    final target = alarm ?? _buildAlarmFromForm(showError: true);
    if (target == null) {
      return;
    }
    final mapsUrl =
        'https://www.google.com/maps/search/?api=1&query=${target.latitude},${target.longitude}';
    final message =
        'aarontool 位置分享\n${target.name}\n座標: ${target.latitude}, ${target.longitude}\n觸發範圍: ${target.radiusInMeters.toStringAsFixed(0)} 公尺\n地圖連結: $mapsUrl';
    await SharePlus.instance.share(
      ShareParams(title: target.name, subject: 'aarontool 位置分享', text: message),
    );
  }

  Future<void> _saveAlarm() async {
    final draftAlarm = _buildAlarmFromForm(showError: true);
    if (draftAlarm == null) {
      return;
    }
    final wasEditingExisting = _editingAlarmId != null;
    setState(() {
      _isSaving = true;
    });

    final existingAlarm = _savedAlarms.where((item) => item.id == draftAlarm.id).firstOrNull;
    final coordinatesChanged = existingAlarm == null ||
        existingAlarm.latitude != draftAlarm.latitude ||
        existingAlarm.longitude != draftAlarm.longitude;
    final resolvedAddress = coordinatesChanged || (existingAlarm?.address ?? '').trim().isEmpty
        ? await _reverseGeocodeAddress(
            latlng.LatLng(draftAlarm.latitude, draftAlarm.longitude),
          )
        : existingAlarm!.address!;
    final alarm = draftAlarm.copyWith(address: resolvedAddress);

    final nextList = [..._savedAlarms];
    final index = nextList.indexWhere((item) => item.id == alarm.id);
    if (index >= 0) {
      nextList[index] = alarm;
    } else {
      nextList.add(alarm);
    }
    await _alarmStore.saveAlarms(nextList);

    if (!mounted) {
      return;
    }
    setState(() {
      _savedAlarms = nextList;
      _isSaving = false;
    });
    _resetForm();
    _showMessage(wasEditingExisting ? '鬧鐘已更新，表單已切回新增模式' : '鬧鐘已儲存');
  }

  _SavedAlarm? _buildAlarmFromForm({required bool showError}) {
    final name = _nameController.text.trim();
    final latitude = double.tryParse(_latController.text.trim());
    final longitude = double.tryParse(_lngController.text.trim());
    final radius = double.tryParse(_radiusController.text.trim());

    void fail(String message) {
      if (showError) {
        _showMessage(message);
      }
    }

    if (name.isEmpty) {
      fail('請輸入鬧鐘名稱');
      return null;
    }
    if (latitude == null || longitude == null || radius == null) {
      fail('請輸入有效的經緯度與觸發範圍');
      return null;
    }
    if (latitude < -90 ||
        latitude > 90 ||
        longitude < -180 ||
        longitude > 180) {
      fail('經緯度格式不正確');
      return null;
    }
    if (radius < 50 || radius > 1000) {
      fail('觸發範圍需介於 50 到 1000 公尺');
      return null;
    }
    if (_selectedSoundMode != AlarmSoundMode.systemAlarm &&
        (_selectedAudioPath == null || _selectedAudioPath!.isEmpty)) {
      fail('自訂鈴聲或音樂檔請先選擇檔案');
      return null;
    }

    _SavedAlarm? existing;
    for (final item in _savedAlarms) {
      if (item.id == _editingAlarmId) {
        existing = item;
        break;
      }
    }

    return _SavedAlarm(
      id: _editingAlarmId ?? DateTime.now().microsecondsSinceEpoch.toString(),
      name: name,
      address: existing?.address,
      latitude: latitude,
      longitude: longitude,
      radiusInMeters: radius,
      isFavorite: existing?.isFavorite ?? false,
      preset: _selectedPreset,
      triggerMode: _selectedTriggerMode,
      monitoringMode: _selectedMonitoringMode,
      locationTrackingMode: _selectedLocationTrackingMode,
      backgroundInterval: _selectedBackgroundInterval,
      soundMode: _selectedSoundMode,
      soundPath: _selectedAudioPath,
      vibrationMode: _selectedVibrationMode,
      wakeScreen: _wakeScreen,
      updatedAt: DateTime.now(),
    );
  }

  void _loadAlarmIntoForm(_SavedAlarm alarm) {
    _applySelectedPoint(
      latlng.LatLng(alarm.latitude, alarm.longitude),
      name: alarm.name,
    );
    setState(() {
      _editingAlarmId = alarm.id;
      _radiusController.text = alarm.radiusInMeters.toStringAsFixed(0);
      _selectedTriggerMode = alarm.triggerMode;
      _selectedMonitoringMode = alarm.monitoringMode;
      _selectedLocationTrackingMode = alarm.locationTrackingMode;
      _selectedBackgroundInterval = alarm.backgroundInterval;
      _selectedSoundMode = alarm.soundMode;
      _selectedAudioPath = alarm.soundPath;
      _selectedVibrationMode = alarm.vibrationMode;
      _selectedPreset = alarm.preset;
      _wakeScreen = alarm.wakeScreen;
    });
    _moveMap(latlng.LatLng(alarm.latitude, alarm.longitude), zoom: 16);
  }

  Future<void> _toggleFavorite(_SavedAlarm alarm) async {
    final nextList = _savedAlarms
        .map(
          (item) => item.id == alarm.id
              ? item.copyWith(isFavorite: !item.isFavorite)
              : item,
        )
        .toList(growable: false);
    await _alarmStore.saveAlarms(nextList);

    if (!mounted) {
      return;
    }
    setState(() {
      _savedAlarms = nextList;
    });
  }

  Future<void> _deleteAlarm(_SavedAlarm alarm) async {
    final nextList = _savedAlarms
        .where((item) => item.id != alarm.id)
        .toList(growable: false);
    await _alarmStore.saveAlarms(nextList);
    if (!mounted) {
      return;
    }
    setState(() {
      _savedAlarms = nextList;
      if (_editingAlarmId == alarm.id) {
        _resetForm();
      }
    });
  }

  Future<void> _startMonitoring({_SavedAlarm? alarm}) async {
    final selectedAlarm = alarm ?? _buildAlarmFromForm(showError: true);
    if (selectedAlarm == null) {
      return;
    }
    final ready = await _ensureLocationReady();
    if (!ready) {
      return;
    }

    await _refreshBatteryLevel();
    if (_batteryLevel != null &&
        _batteryLevel! <= 20 &&
        selectedAlarm.monitoringMode == MonitoringMode.background) {
      _showMessage('電量偏低，背景定位可能加速耗電');
      _lowBatteryWarningShown = true;
    }

    await _positionSubscription?.cancel();
    await _stopAlarm(resetStatus: false);

    final currentPosition = await Geolocator.getCurrentPosition(
      locationSettings: _locationSettingsFor(selectedAlarm),
    );
    final distance = _distanceBetween(currentPosition, selectedAlarm);
    final isInside = distance <= selectedAlarm.radiusInMeters;

    if (!mounted) {
      return;
    }
    setState(() {
      _activeAlarm = selectedAlarm;
      _activeAlarmId = selectedAlarm.id;
      _activeTriggerLabel = null;
      _editingAlarmId = selectedAlarm.id;
      _currentPosition = currentPosition;
      _selectedPoint = latlng.LatLng(
        selectedAlarm.latitude,
        selectedAlarm.longitude,
      );
      _isMonitoring = true;
      _distanceToTarget = distance;
      _hasEnteredTargetArea = isInside;
      _statusMessage = _buildMonitoringStatus(selectedAlarm, isInside);
    });
    _focusMapOnMonitoringArea();

    await _evaluateTrigger(
      currentPosition,
      selectedAlarm,
      isInitialCheck: true,
    );
    if (!_isMonitoring) {
      return;
    }

    _positionSubscription =
        Geolocator.getPositionStream(
          locationSettings: _locationSettingsFor(selectedAlarm),
        ).listen(
          (position) async {
            if (!mounted) {
              return;
            }
            final nextDistance = _distanceBetween(position, selectedAlarm);
            setState(() {
              _currentPosition = position;
              _distanceToTarget = nextDistance;
            });
            await _refreshBatteryLevel();
            if (_isMonitoring) {
              _focusMapOnMonitoringArea();
            }
            await _evaluateTrigger(position, selectedAlarm);
          },
          onError: (_) {
            if (!mounted) {
              return;
            }
            setState(() {
              _isMonitoring = false;
              _statusMessage = '監看位置時發生錯誤，請重新啟動 GPS 鬧鐘';
            });
          },
        );
  }

  String _buildMonitoringStatus(_SavedAlarm alarm, bool isInside) {
    if (alarm.triggerMode == TriggerMode.arrival) {
      return isInside
          ? '你已在 ${alarm.name} 觸發範圍內，將立即提醒'
          : '正在監看 ${alarm.name}，進入範圍時提醒';
    }
    return isInside
        ? '你已在 ${alarm.name} 範圍內，離開時提醒'
        : '離開模式已啟動。你需要先進入 ${alarm.name} 範圍，之後離開才會提醒';
  }

  Future<void> _evaluateTrigger(
    Position position,
    _SavedAlarm alarm, {
    bool isInitialCheck = false,
  }) async {
    if (!_isMonitoring) {
      return;
    }

    final distance = _distanceBetween(position, alarm);
    final isInside = distance <= alarm.radiusInMeters;

    if (alarm.triggerMode == TriggerMode.arrival) {
      if (isInside) {
        await _triggerAlarm(
          alarm,
          position,
          triggerLabel: '到達目標位置',
          distance: distance,
        );
      }
      return;
    }

    if (isInside && !_hasEnteredTargetArea) {
      if (!mounted) {
        return;
      }
      setState(() {
        _hasEnteredTargetArea = true;
        _statusMessage = '已進入 ${alarm.name} 範圍，離開時將觸發提醒';
      });
      return;
    }

    if (!isInside && _hasEnteredTargetArea) {
      await _triggerAlarm(
        alarm,
        position,
        triggerLabel: '離開目標位置',
        distance: distance,
      );
      return;
    }

    if (isInitialCheck && !isInside) {
      if (!mounted) {
        return;
      }
      setState(() {
        _statusMessage = '離開模式等待中，請先進入 ${alarm.name} 範圍';
      });
    }
  }

  Future<void> _triggerAlarm(
    _SavedAlarm alarm,
    Position position, {
    required String triggerLabel,
    required double distance,
  }) async {
    await _positionSubscription?.cancel();
    _positionSubscription = null;

    if (alarm.wakeScreen) {
      await WakelockPlus.enable();
    }
    await _playAlarm(alarm);
    await _startVibration(alarm.vibrationMode);

    final entry = _AlarmHistoryEntry(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      alarmId: alarm.id,
      alarmName: alarm.name,
      latitude: position.latitude,
      longitude: position.longitude,
      distanceInMeters: distance,
      triggerLabel: triggerLabel,
      triggeredAt: DateTime.now(),
    );
    final nextHistory = [
      entry,
      ..._historyEntries,
    ].take(100).toList(growable: false);
    await _alarmStore.saveHistory(nextHistory);

    if (!mounted) {
      return;
    }
    setState(() {
      _historyEntries = nextHistory;
      _isMonitoring = false;
      _isAlarmRinging = true;
      _distanceToTarget = distance;
      _activeTriggerLabel = triggerLabel;
      _statusMessage = '$triggerLabel：${alarm.name}';
    });
    _focusMapOnMonitoringArea();
    unawaited(_presentAlarmInterruption());
    _showMessage('$triggerLabel，鬧鐘已觸發');
  }

  Future<void> _playAlarm(_SavedAlarm alarm) async {
    await _audioPlayer.stop();
    await FlutterRingtonePlayer().stop();
    if (Platform.isAndroid) {
      try {
        await _audioRouteChannel.invokeMethod<void>('stopHeadsetAlarm');
      } on PlatformException {
        // Ignore native stop failures and continue with Dart playback.
      }
    }

    final headsetConnected = await _isHeadsetConnectedNow();
    if (mounted) {
      setState(() {
        _isHeadsetConnected = headsetConnected;
        _audioRouteStatus = headsetConnected
            ? '已連接耳機，提醒會優先走耳機，手機保留震動'
            : '未連接耳機，提醒音會由手機播放';
      });
    }

    if (alarm.soundMode == AlarmSoundMode.systemAlarm) {
      if (headsetConnected && Platform.isAndroid) {
        try {
          await _audioRouteChannel.invokeMethod<void>('startHeadsetAlarm');
          return;
        } on PlatformException {
          _showMessage('耳機提醒啟動失敗，改用手機鈴聲');
        }
      }
      await FlutterRingtonePlayer().playAlarm(
        looping: true,
        asAlarm: true,
        volume: 1,
      );
      return;
    }

    final path = alarm.soundPath;
    if (path == null || !File(path).existsSync()) {
      await FlutterRingtonePlayer().playAlarm(
        looping: true,
        asAlarm: true,
        volume: 1,
      );
      return;
    }

    await _audioPlayer.setReleaseMode(ReleaseMode.loop);
    await _audioPlayer.play(DeviceFileSource(path), volume: 1);
  }

  Future<void> _startVibration(VibrationMode mode) async {
    _vibrationTimer?.cancel();
    await Vibration.cancel();
    if (mode == VibrationMode.none) {
      return;
    }
    final hasVibrator = await Vibration.hasVibrator();
    if (hasVibrator != true) {
      return;
    }
    Future<void> vibrateOnce() async {
      if (mode == VibrationMode.continuous) {
        await Vibration.vibrate(duration: 1500);
      } else {
        await Vibration.vibrate(pattern: [0, 400, 300, 400]);
      }
    }

    await vibrateOnce();
    _vibrationTimer = Timer.periodic(
      mode == VibrationMode.continuous
          ? const Duration(seconds: 2)
          : const Duration(seconds: 3),
      (_) {
        unawaited(vibrateOnce());
      },
    );
  }

  Future<void> _cancelMonitoring({String? statusMessage}) async {
    await _positionSubscription?.cancel();
    _positionSubscription = null;
    if (!mounted) {
      return;
    }
    setState(() {
      _isMonitoring = false;
      _activeAlarm = null;
      _activeAlarmId = null;
      _activeTriggerLabel = null;
      _distanceToTarget = null;
      _hasEnteredTargetArea = false;
      _statusMessage = statusMessage ?? '已取消 GPS 鬧鐘';
    });
  }

  Future<void> _stopAlarm({bool resetStatus = true}) async {
    await _audioPlayer.stop();
    await FlutterRingtonePlayer().stop();
    if (Platform.isAndroid) {
      try {
        await _audioRouteChannel.invokeMethod<void>('stopHeadsetAlarm');
      } on PlatformException {
        // Ignore native stop failures and continue cleanup.
      }
    }
    _vibrationTimer?.cancel();
    await Vibration.cancel();
    await WakelockPlus.disable();

    if (!mounted) {
      return;
    }
    setState(() {
      _isAlarmRinging = false;
      _activeTriggerLabel = null;
      if (resetStatus) {
        _statusMessage = '鬧鐘已停止';
      }
    });
  }

  Future<void> _presentAlarmInterruption() async {
    if (!mounted || !_isAlarmRinging || _isAlarmDialogVisible) {
      return;
    }

    final activeAlarm = _activeAlarm;
    if (activeAlarm == null) {
      return;
    }

    _isAlarmDialogVisible = true;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(_activeTriggerLabel ?? 'GPS 鬧鐘已觸發'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('鬧鐘名稱：${activeAlarm.name}'),
              const SizedBox(height: 8),
              Text('距離目標：${_formatDistance()}'),
              const SizedBox(height: 8),
              Text(_audioRouteStatus),
            ],
          ),
          actions: [
            FilledButton(
              onPressed: () async {
                Navigator.of(dialogContext).pop();
                await _stopAlarm();
              },
              child: const Text('停止鬧鐘'),
            ),
          ],
        );
      },
    );
    _isAlarmDialogVisible = false;
  }

  void _focusMapOnMonitoringArea() {
    final currentPosition = _currentPosition;
    final selectedPoint = _selectedPoint;
    if (currentPosition == null || selectedPoint == null) {
      return;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final currentPoint = latlng.LatLng(
        currentPosition.latitude,
        currentPosition.longitude,
      );
      final bounds = LatLngBounds.fromPoints([currentPoint, selectedPoint]);
      _mapController.fitCamera(
        CameraFit.bounds(bounds: bounds, padding: const EdgeInsets.all(48)),
      );
    });
  }

  double _distanceBetween(Position position, _SavedAlarm alarm) {
    return Geolocator.distanceBetween(
      position.latitude,
      position.longitude,
      alarm.latitude,
      alarm.longitude,
    );
  }

  void _resetForm() {
    setState(() {
      _editingAlarmId = null;
      _selectedPoint = null;
      _nameController.clear();
      _searchController.clear();
      _latController.clear();
      _lngController.clear();
      _radiusController.text = '200';
      _selectedTriggerMode = TriggerMode.arrival;
      _selectedMonitoringMode = MonitoringMode.background;
      _selectedLocationTrackingMode = LocationTrackingMode.hybrid;
      _selectedBackgroundInterval = BackgroundIntervalOption.tenSeconds;
      _selectedSoundMode = AlarmSoundMode.systemAlarm;
      _selectedVibrationMode = VibrationMode.intermittent;
      _selectedPreset = PlacePreset.none;
      _wakeScreen = true;
      _selectedAudioPath = null;
      _searchResults = const [];
    });
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  String _formatPosition(Position? position) {
    if (position == null) {
      return '尚未取得位置';
    }
    return '緯度 ${position.latitude.toStringAsFixed(6)}\n經度 ${position.longitude.toStringAsFixed(6)}';
  }

  String _formatDistance() {
    final distance = _distanceToTarget;
    if (distance == null) {
      return '尚未開始計算';
    }
    return '${distance.toStringAsFixed(1)} 公尺';
  }

  List<_SavedAlarm> get _favoriteAlarms =>
      _savedAlarms.where((item) => item.isFavorite).toList(growable: false);

  List<_SavedAlarm> get _presetAlarms => _savedAlarms
      .where((item) => item.preset != PlacePreset.none)
      .toList(growable: false);

  List<_SavedAlarm> get _filteredSavedAlarms {
    final query = _savedAlarmSearchController.text.trim().toLowerCase();
    final filtered = _savedAlarms
        .where((alarm) {
          if (query.isEmpty) {
            return true;
          }
          final searchable = [
            alarm.name,
            alarm.preset.label,
            alarm.triggerMode.label,
            alarm.monitoringMode.label,
            alarm.locationTrackingMode.label,
          ].join(' ').toLowerCase();
          return searchable.contains(query);
        })
        .toList(growable: false);

    final sorted = [...filtered];
    switch (_savedAlarmSortOption) {
      case _SavedAlarmSortOption.updatedNewest:
        sorted.sort((left, right) => right.updatedAt.compareTo(left.updatedAt));
      case _SavedAlarmSortOption.nameAsc:
        sorted.sort((left, right) => left.name.compareTo(right.name));
      case _SavedAlarmSortOption.radiusAsc:
        sorted.sort(
          (left, right) => left.radiusInMeters.compareTo(right.radiusInMeters),
        );
      case _SavedAlarmSortOption.triggerMode:
        sorted.sort(
          (left, right) =>
              left.triggerMode.label.compareTo(right.triggerMode.label),
        );
    }
    return sorted;
  }

  String get _drawerStatusLabel {
    if (_isAlarmRinging) {
      return '響鈴中';
    }
    if (_isMonitoring) {
      return '監看中';
    }
    return '待命';
  }

  Color _drawerStatusColor(ColorScheme colorScheme) {
    if (_isAlarmRinging) {
      return colorScheme.error;
    }
    if (_isMonitoring) {
      return colorScheme.primary;
    }
    return colorScheme.secondary;
  }

  Future<void> _activateSavedAlarm(_SavedAlarm alarm) async {
    _loadAlarmIntoForm(alarm);
    await _startMonitoring(alarm: alarm);
    if (!mounted) {
      return;
    }
    if (_activeAlarmId != alarm.id) {
      return;
    }
    setState(() {
      _selectedSection = _DrawerSection.alarmEditor;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_scrollToMonitoringStatusCard());
    });
  }

  Future<void> _scrollToMonitoringStatusCard() async {
    final context = _monitoringStatusKey.currentContext;
    if (context != null) {
      await Scrollable.ensureVisible(
        context,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
        alignment: 0,
      );
      return;
    }

    if (!_pageScrollController.hasClients) {
      return;
    }

    await _pageScrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _exitApp() async {
    Navigator.of(context).pop();
    await _cancelMonitoring(statusMessage: '已停止監看並準備離開程式');
    await _stopAlarm(resetStatus: false);
    _batteryTimer?.cancel();
    _batteryTimer = null;
    await SystemNavigator.pop();
  }

  void _openSection(_DrawerSection section) {
    Navigator.of(context).pop();
    if (_selectedSection == section) {
      return;
    }
    setState(() {
      _selectedSection = section;
    });
  }

  Widget _buildDrawer() {
    final theme = Theme.of(context);
    final activeName = _activeAlarm?.name ?? '目前沒有進行中的鬧鐘';
    final badgeColor = _drawerStatusColor(theme.colorScheme);

    return Drawer(
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.alarm_on, size: 40),
                  const SizedBox(height: 12),
                  Text('aarontool', style: theme.textTheme.titleLarge),
                  const SizedBox(height: 4),
                  Text('GPS 定位鬧鐘與通勤監看', style: theme.textTheme.bodyMedium),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: badgeColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.circle, size: 10, color: badgeColor),
                        const SizedBox(width: 8),
                        Text(
                          _drawerStatusLabel,
                          style: TextStyle(
                            color: badgeColor,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    activeName,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium,
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  for (final section in _DrawerSection.values)
                    ListTile(
                      leading: Icon(section.icon),
                      title: Text(section.label),
                      selected: _selectedSection == section,
                      onTap: () => _openSection(section),
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: FilledButton.icon(
                onPressed: _exitApp,
                icon: const Icon(Icons.exit_to_app),
                label: const Text('離開程式'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMonitoringStatusCard(
    ThemeData theme,
    latlng.LatLng? currentMapPoint,
  ) {
    return Card(
      key: _monitoringStatusKey,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('監看狀態', style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            Text('狀態：$_statusMessage'),
            const SizedBox(height: 8),
            Text('目前位置：${_formatPosition(_currentPosition)}'),
            const SizedBox(height: 8),
            Text('距離目標：${_formatDistance()}'),
            const SizedBox(height: 8),
            Text(
              '定位來源：${(_activeAlarm?.locationTrackingMode ?? _selectedLocationTrackingMode).label}',
            ),
            const SizedBox(height: 8),
            Text(
              '觸發模式：${(_activeAlarm?.triggerMode ?? _selectedTriggerMode).label}',
            ),
            const SizedBox(height: 8),
            Text('音訊輸出：$_audioRouteStatus'),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton(
                  onPressed: _isMonitoring
                      ? _cancelMonitoring
                      : () => _startMonitoring(),
                  child: Text(_isMonitoring ? '取消 GPS 鬧鐘' : '啟動目前表單鬧鐘'),
                ),
                OutlinedButton(
                  onPressed: _isAlarmRinging ? _stopAlarm : null,
                  child: const Text('停止響鈴'),
                ),
                OutlinedButton(
                  onPressed: (currentMapPoint != null && _selectedPoint != null)
                      ? _focusMapOnMonitoringArea
                      : null,
                  child: const Text('聚焦我與目標'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAlarmEditorSection(
    ThemeData theme,
    latlng.LatLng? currentMapPoint,
    double targetRadiusOnMap,
    latlng.LatLng mapCenter,
  ) {
    return Column(
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('位置搜尋', style: theme.textTheme.titleMedium),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _searchController,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => _searchPlaces(),
                        decoration: const InputDecoration(
                          labelText: '搜尋位置',
                          hintText: '例如 台北 101 或 台中車站',
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    FilledButton(
                      onPressed: _isSearching ? null : _searchPlaces,
                      child: Text(_isSearching ? '搜尋中' : '搜尋'),
                    ),
                  ],
                ),
                if (_searchResults.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  ..._searchResults.map(
                    (result) => ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(result.title),
                      subtitle: Text(result.subtitle),
                      trailing: const Icon(Icons.north_east),
                      onTap: () => _selectSearchResult(result),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                      onPressed: _isGettingCurrentLocation
                          ? null
                          : _getCurrentLocation,
                      child: Text(
                        _isGettingCurrentLocation ? '正在定位中' : '取得目前位置',
                      ),
                    ),
                    OutlinedButton(
                      onPressed: _fillTargetWithCurrentLocation,
                      child: const Text('用目前位置填入'),
                    ),
                  ],
                ),
                if (_isGettingCurrentLocation) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2.2),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '正在定位中，請稍候...',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            height: 320,
            child: FlutterMap(
              mapController: _mapController,
              options: MapOptions(
                initialCenter: mapCenter,
                initialZoom: 15,
                onTap: (_, point) => _applySelectedPoint(point),
              ),
              children: [
                TileLayer(
                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName: 'com.example.aarontool',
                ),
                CircleLayer(
                  circles: [
                    if (_selectedPoint != null)
                      CircleMarker(
                        point: _selectedPoint!,
                        radius: targetRadiusOnMap,
                        useRadiusInMeter: true,
                        color: Colors.red.withValues(alpha: 0.18),
                        borderColor: Colors.red,
                        borderStrokeWidth: 2,
                      ),
                    if (currentMapPoint != null)
                      CircleMarker(
                        point: currentMapPoint,
                        radius: (_currentPosition!.accuracy < 10)
                            ? 10
                            : _currentPosition!.accuracy,
                        useRadiusInMeter: true,
                        color: Colors.blue.withValues(alpha: 0.12),
                        borderColor: Colors.blue,
                        borderStrokeWidth: 1.5,
                      ),
                  ],
                ),
                if (currentMapPoint != null && _selectedPoint != null)
                  PolylineLayer(
                    polylines: [
                      Polyline(
                        points: [currentMapPoint, _selectedPoint!],
                        color: theme.colorScheme.primary,
                        strokeWidth: 4,
                      ),
                    ],
                  ),
                MarkerLayer(
                  markers: [
                    if (currentMapPoint != null)
                      Marker(
                        point: currentMapPoint,
                        width: 60,
                        height: 60,
                        child: const Icon(
                          Icons.my_location,
                          color: Colors.blue,
                          size: 34,
                        ),
                      ),
                    if (_selectedPoint != null)
                      Marker(
                        point: _selectedPoint!,
                        width: 70,
                        height: 70,
                        child: const Icon(
                          Icons.location_on,
                          color: Colors.red,
                          size: 42,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        const Text('提示：可直接點地圖選取目標位置；監看中會顯示目標範圍、當前定位點與兩者連線。'),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('鬧鐘設定', style: theme.textTheme.titleMedium),
                const SizedBox(height: 12),
                TextField(
                  controller: _nameController,
                  decoration: const InputDecoration(
                    labelText: '鬧鐘名稱',
                    hintText: '例如 公司、家裡、客戶現場',
                  ),
                ),
                const SizedBox(height: 12),
                SegmentedButton<PlacePreset>(
                  segments: PlacePreset.values
                      .map(
                        (preset) => ButtonSegment<PlacePreset>(
                          value: preset,
                          label: Text(preset.label),
                        ),
                      )
                      .toList(growable: false),
                  selected: {_selectedPreset},
                  onSelectionChanged: (value) {
                    setState(() {
                      _selectedPreset = value.first;
                    });
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _latController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: '目標緯度',
                    hintText: '例如 25.033964',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _lngController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: '目標經度',
                    hintText: '例如 121.564468',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _radiusController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: '觸發範圍（50-1000 公尺）',
                  ),
                ),
                Slider(
                  value: _radiusForUi,
                  min: 50,
                  max: 1000,
                  divisions: 19,
                  label: _radiusForUi.toStringAsFixed(0),
                  onChanged: (value) {
                    setState(() {
                      _radiusController.text = value.toStringAsFixed(0);
                    });
                  },
                ),
                const SizedBox(height: 12),
                Text('觸發模式', style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                SegmentedButton<TriggerMode>(
                  segments: TriggerMode.values
                      .map(
                        (mode) => ButtonSegment<TriggerMode>(
                          value: mode,
                          label: Text(mode.label),
                        ),
                      )
                      .toList(growable: false),
                  selected: {_selectedTriggerMode},
                  onSelectionChanged: (value) {
                    setState(() {
                      _selectedTriggerMode = value.first;
                    });
                  },
                ),
                const SizedBox(height: 12),
                Text('監看模式', style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                SegmentedButton<MonitoringMode>(
                  segments: MonitoringMode.values
                      .map(
                        (mode) => ButtonSegment<MonitoringMode>(
                          value: mode,
                          label: Text(mode.label),
                        ),
                      )
                      .toList(growable: false),
                  selected: {_selectedMonitoringMode},
                  onSelectionChanged: (value) {
                    setState(() {
                      _selectedMonitoringMode = value.first;
                    });
                  },
                ),
                const SizedBox(height: 12),
                Text('定位來源', style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                DropdownButtonFormField<LocationTrackingMode>(
                  value: _selectedLocationTrackingMode,
                  items: LocationTrackingMode.values
                      .map(
                        (mode) => DropdownMenuItem(
                          value: mode,
                          child: Text(mode.label),
                        ),
                      )
                      .toList(growable: false),
                  onChanged: (value) {
                    if (value == null) {
                      return;
                    }
                    setState(() {
                      _selectedLocationTrackingMode = value;
                    });
                  },
                ),
                const SizedBox(height: 8),
                Text(
                  _selectedLocationTrackingMode.description,
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                Text('背景定位間隔', style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                DropdownButtonFormField<BackgroundIntervalOption>(
                  value: _selectedBackgroundInterval,
                  items: BackgroundIntervalOption.values
                      .map(
                        (option) => DropdownMenuItem(
                          value: option,
                          child: Text(option.label),
                        ),
                      )
                      .toList(growable: false),
                  onChanged: (value) {
                    if (value == null) {
                      return;
                    }
                    setState(() {
                      _selectedBackgroundInterval = value;
                    });
                  },
                ),
                const SizedBox(height: 12),
                Text('提醒方式', style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                DropdownButtonFormField<AlarmSoundMode>(
                  value: _selectedSoundMode,
                  items: AlarmSoundMode.values
                      .map(
                        (mode) => DropdownMenuItem(
                          value: mode,
                          child: Text(mode.label),
                        ),
                      )
                      .toList(growable: false),
                  onChanged: (value) {
                    if (value == null) {
                      return;
                    }
                    setState(() {
                      _selectedSoundMode = value;
                    });
                  },
                ),
                if (_selectedSoundMode != AlarmSoundMode.systemAlarm) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _selectedAudioPath == null
                              ? '尚未選擇音訊檔'
                              : _selectedAudioPath!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: _pickAudioFile,
                        child: const Text('選擇檔案'),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                DropdownButtonFormField<VibrationMode>(
                  value: _selectedVibrationMode,
                  items: VibrationMode.values
                      .map(
                        (mode) => DropdownMenuItem(
                          value: mode,
                          child: Text(mode.label),
                        ),
                      )
                      .toList(growable: false),
                  onChanged: (value) {
                    if (value == null) {
                      return;
                    }
                    setState(() {
                      _selectedVibrationMode = value;
                    });
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('觸發時強制亮屏提醒'),
                  value: _wakeScreen,
                  onChanged: (value) {
                    setState(() {
                      _wakeScreen = value;
                    });
                  },
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: _isSaving ? null : _saveAlarm,
                      child: Text(_isSaving ? '儲存中' : '儲存鬧鐘'),
                    ),
                    OutlinedButton(
                      onPressed: _resetForm,
                      child: const Text('清空表單'),
                    ),
                    OutlinedButton(
                      onPressed: () => _shareTarget(null),
                      child: const Text('分享目標位置'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPresetPlacesSection(ThemeData theme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('常用位置', style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            if (_presetAlarms.isEmpty)
              const Text('尚未設定家、公司或學校等常用位置')
            else
              ..._presetAlarms.map(
                (alarm) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(alarm.preset.icon),
                  title: Text('${alarm.preset.label} - ${alarm.name}'),
                  subtitle: Text(
                    '${alarm.triggerMode.label} / ${alarm.monitoringMode.label}\n${alarm.latitude.toStringAsFixed(6)}, ${alarm.longitude.toStringAsFixed(6)}',
                  ),
                  trailing: FilledButton(
                    onPressed: () => _activateSavedAlarm(alarm),
                    child: const Text('一鍵設定'),
                  ),
                  onTap: () => _loadAlarmIntoForm(alarm),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildFavoriteDestinationsSection(ThemeData theme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('最愛目的地', style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            if (_favoriteAlarms.isEmpty)
              const Text('目前沒有最愛目的地')
            else
              ..._favoriteAlarms.map(
                (alarm) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(alarm.name),
                  subtitle: Text(
                    '${alarm.triggerMode.label} / ${alarm.monitoringMode.label} / ${alarm.locationTrackingMode.shortLabel}\n半徑 ${alarm.radiusInMeters.toStringAsFixed(0)} 公尺',
                  ),
                  leading: const Icon(Icons.star, color: Colors.amber),
                  trailing: FilledButton(
                    onPressed: () => _activateSavedAlarm(alarm),
                    child: const Text('啟動'),
                  ),
                  onTap: () => _loadAlarmIntoForm(alarm),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSavedAlarmsSection(ThemeData theme) {
    final visibleAlarms = _filteredSavedAlarms;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('已儲存鬧鐘', style: theme.textTheme.titleMedium),
                ),
                PopupMenuButton<_SavedAlarmSortOption>(
                  initialValue: _savedAlarmSortOption,
                  tooltip: '排序',
                  onSelected: (value) {
                    setState(() {
                      _savedAlarmSortOption = value;
                    });
                  },
                  itemBuilder: (context) => _SavedAlarmSortOption.values
                      .map(
                        (option) => PopupMenuItem<_SavedAlarmSortOption>(
                          value: option,
                          child: Text(option.label),
                        ),
                      )
                      .toList(growable: false),
                  child: Chip(
                    avatar: const Icon(Icons.sort, size: 18),
                    label: Text(_savedAlarmSortOption.label),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _savedAlarmSearchController,
              onChanged: (_) {
                setState(() {});
              },
              decoration: InputDecoration(
                labelText: '搜尋鬧鐘',
                hintText: '可搜尋名稱、定位來源、觸發模式',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _savedAlarmSearchController.text.isEmpty
                    ? null
                    : IconButton(
                        onPressed: () {
                          _savedAlarmSearchController.clear();
                          setState(() {});
                        },
                        icon: const Icon(Icons.close),
                      ),
              ),
            ),
            const SizedBox(height: 12),
            if (_savedAlarms.isEmpty)
              const Text('尚未儲存任何鬧鐘')
            else if (visibleAlarms.isEmpty)
              const Text('找不到符合條件的鬧鐘')
            else
              ...visibleAlarms.map(
                (alarm) => Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                alarm.name,
                                style: theme.textTheme.titleSmall,
                              ),
                            ),
                            IconButton(
                              onPressed: () => _toggleFavorite(alarm),
                              icon: Icon(
                                alarm.isFavorite
                                    ? Icons.star
                                    : Icons.star_border,
                                color: alarm.isFavorite ? Colors.amber : null,
                              ),
                            ),
                          ],
                        ),
                        Text(
                          '座標 ${alarm.latitude.toStringAsFixed(6)}, ${alarm.longitude.toStringAsFixed(6)}',
                        ),
                        Text(
                          '地址 ${((alarm.address ?? '').trim().isEmpty) ? '尚未取得地址' : alarm.address!}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          '模式 ${alarm.triggerMode.label} / ${alarm.monitoringMode.label} / ${alarm.locationTrackingMode.shortLabel} / ${alarm.backgroundInterval.label}',
                        ),
                        Text(
                          '提醒 ${alarm.soundMode.label} / ${alarm.vibrationMode.label} / 範圍 ${alarm.radiusInMeters.toStringAsFixed(0)} 公尺',
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton(
                              onPressed: () => _activateSavedAlarm(alarm),
                              child: Text(
                                _activeAlarmId == alarm.id && _isMonitoring
                                    ? '監看中'
                                    : '啟動',
                              ),
                            ),
                            OutlinedButton(
                              onPressed: () => _loadAlarmIntoForm(alarm),
                              child: const Text('載入編輯'),
                            ),
                            OutlinedButton(
                              onPressed: () => _shareTarget(alarm),
                              child: const Text('分享'),
                            ),
                            OutlinedButton(
                              onPressed: () => _deleteAlarm(alarm),
                              child: const Text('刪除'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildHistorySection(ThemeData theme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('歷史鬧鐘記錄', style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            if (_historyEntries.isEmpty)
              const Text('尚未有觸發記錄')
            else
              ..._historyEntries
                  .take(20)
                  .map(
                    (entry) => ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.history),
                      title: Text('${entry.triggerLabel} - ${entry.alarmName}'),
                      subtitle: Text(
                        '${entry.triggeredAtText}\n${entry.latitude.toStringAsFixed(6)}, ${entry.longitude.toStringAsFixed(6)} / ${entry.distanceInMeters.toStringAsFixed(1)} 公尺',
                      ),
                    ),
                  ),
          ],
        ),
      ),
    );
  }

  Widget _buildSettingsSection(ThemeData theme) {
    final selectedColor = theme.colorScheme;

    return Column(
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('設定', style: theme.textTheme.titleMedium),
                const SizedBox(height: 12),
                SegmentedButton<_SettingsSection>(
                  segments: _SettingsSection.values
                      .map(
                        (section) => ButtonSegment<_SettingsSection>(
                          value: section,
                          label: Text(section.label),
                          icon: Icon(section.icon),
                        ),
                      )
                      .toList(growable: false),
                  selected: {_selectedSettingsSection},
                  onSelectionChanged: (value) {
                    setState(() {
                      _selectedSettingsSection = value.first;
                    });
                  },
                ),
                const SizedBox(height: 12),
                Text(
                  _selectedSettingsSection.description,
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        switch (_selectedSettingsSection) {
          _SettingsSection.notifications => Card(
            color: selectedColor.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('通知', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Text('音訊輸出：$_audioRouteStatus'),
                  const SizedBox(height: 8),
                  Text('目前提醒音：${_selectedSoundMode.label}'),
                  const SizedBox(height: 8),
                  Text('震動模式：${_selectedVibrationMode.label}'),
                  const SizedBox(height: 8),
                  Text(_wakeScreen ? '觸發時會強制亮屏提醒' : '目前未啟用亮屏提醒'),
                  const SizedBox(height: 12),
                  const Text('說明：有耳機時優先走耳機輸出；無耳機時由手機播放並搭配震動。'),
                ],
              ),
            ),
          ),
          _SettingsSection.location => Card(
            color: selectedColor.secondaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('定位', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Text('目前預設定位來源：${_selectedLocationTrackingMode.label}'),
                  const SizedBox(height: 8),
                  Text('目前預設監看模式：${_selectedMonitoringMode.label}'),
                  const SizedBox(height: 8),
                  Text('背景定位間隔：${_selectedBackgroundInterval.label}'),
                  const SizedBox(height: 8),
                  const Text('說明：支援 GPS 優先、混合定位、基地台省電模式；地圖選點與地址搜尋都可直接建立目標。'),
                  const SizedBox(height: 12),
                  OutlinedButton(
                    onPressed: Geolocator.openAppSettings,
                    child: const Text('開啟 App 權限設定'),
                  ),
                ],
              ),
            ),
          ),
          _SettingsSection.appearance => Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('介面', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 12),
                  SegmentedButton<ThemeMode>(
                    segments: const [
                      ButtonSegment<ThemeMode>(
                        value: ThemeMode.light,
                        label: Text('淺色'),
                        icon: Icon(Icons.light_mode),
                      ),
                      ButtonSegment<ThemeMode>(
                        value: ThemeMode.dark,
                        label: Text('夜間'),
                        icon: Icon(Icons.dark_mode),
                      ),
                      ButtonSegment<ThemeMode>(
                        value: ThemeMode.system,
                        label: Text('跟隨系統'),
                        icon: Icon(Icons.settings_suggest),
                      ),
                    ],
                    selected: {widget.themeMode},
                    onSelectionChanged: (value) {
                      widget.onThemeModeChanged(value.first);
                    },
                  ),
                  const SizedBox(height: 12),
                  Text('目前電量：${_batteryLevel?.toString() ?? '--'}%'),
                  if ((_batteryLevel ?? 100) <= 20)
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text('低電量建議改成前台監看或暫停背景定位'),
                    ),
                  const SizedBox(height: 12),
                  Text('版本：$_appBuildVersion'),
                  const SizedBox(height: 12),
                  const Text('說明：抽屜可快速切換鬧鐘設定、最愛與歷史，主畫面上方固定顯示監看狀態。'),
                ],
              ),
            ),
          ),
        },
      ],
    );
  }

  Widget _buildSelectedSection(
    ThemeData theme,
    latlng.LatLng? currentMapPoint,
    double targetRadiusOnMap,
    latlng.LatLng mapCenter,
  ) {
    switch (_selectedSection) {
      case _DrawerSection.alarmEditor:
        return _buildAlarmEditorSection(
          theme,
          currentMapPoint,
          targetRadiusOnMap,
          mapCenter,
        );
      case _DrawerSection.presetPlaces:
        return _buildPresetPlacesSection(theme);
      case _DrawerSection.favoriteDestinations:
        return _buildFavoriteDestinationsSection(theme);
      case _DrawerSection.savedAlarms:
        return _buildSavedAlarmsSection(theme);
      case _DrawerSection.history:
        return _buildHistorySection(theme);
      case _DrawerSection.settings:
        return _buildSettingsSection(theme);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final currentMapPoint = _currentPosition != null
        ? latlng.LatLng(_currentPosition!.latitude, _currentPosition!.longitude)
        : null;
    final targetRadiusOnMap = _activeAlarm?.radiusInMeters ?? _radiusForUi;
    final mapCenter =
        _selectedPoint ??
        (currentMapPoint ?? const latlng.LatLng(25.033964, 121.564468));

    return Scaffold(
      drawer: _buildDrawer(),
      appBar: AppBar(
        title: const Text('aarontool GPS 定位鬧鐘'),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              child: ListView(
                controller: _pageScrollController,
                padding: const EdgeInsets.all(16),
                children: [
                  if (_isAlarmRinging) ...[
                    Card(
                      color: theme.colorScheme.errorContainer,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _activeTriggerLabel ?? 'GPS 鬧鐘已觸發',
                              style: theme.textTheme.titleMedium,
                            ),
                            const SizedBox(height: 8),
                            Text(_activeAlarm?.name ?? '未命名鬧鐘'),
                            const SizedBox(height: 8),
                            Text(_audioRouteStatus),
                            const SizedBox(height: 12),
                            FilledButton(
                              onPressed: _stopAlarm,
                              child: const Text('立即停止鬧鐘'),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  const SizedBox(height: 16),
                  _buildMonitoringStatusCard(theme, currentMapPoint),
                  const SizedBox(height: 16),
                  _buildSelectedSection(
                    theme,
                    currentMapPoint,
                    targetRadiusOnMap,
                    mapCenter,
                  ),
                ],
              ),
            ),
    );
  }
}

enum _DrawerSection {
  alarmEditor('鬧鐘設定', Icons.edit_location_alt_outlined),
  presetPlaces('常用位置', Icons.home_work_outlined),
  favoriteDestinations('最愛目的地', Icons.star_outline),
  savedAlarms('已儲存鬧鐘', Icons.list_alt_outlined),
  history('歷史記錄', Icons.history_outlined),
  settings('設定', Icons.settings_outlined);

  const _DrawerSection(this.label, this.icon);

  final String label;
  final IconData icon;
}

enum _SettingsSection {
  notifications('通知', Icons.notifications_active_outlined, '調整提醒、震動與耳機輸出狀態'),
  location('定位', Icons.my_location_outlined, '檢視定位來源、背景監看與範圍設定'),
  appearance('介面', Icons.palette_outlined, '管理主題、電量顯示與操作版面說明');

  const _SettingsSection(this.label, this.icon, this.description);

  final String label;
  final IconData icon;
  final String description;
}

enum _SavedAlarmSortOption {
  updatedNewest('最近更新'),
  nameAsc('名稱 A-Z'),
  radiusAsc('範圍由小到大'),
  triggerMode('依觸發模式');

  const _SavedAlarmSortOption(this.label);

  final String label;
}

enum TriggerMode {
  arrival('到達目標位置'),
  departure('離開目標位置');

  const TriggerMode(this.label);
  final String label;

  static TriggerMode fromName(String? value) {
    return TriggerMode.values.firstWhere(
      (item) => item.name == value,
      orElse: () => TriggerMode.arrival,
    );
  }
}

enum MonitoringMode {
  foregroundOnly('僅前台'),
  background('背景持續');

  const MonitoringMode(this.label);
  final String label;

  static MonitoringMode fromName(String? value) {
    return MonitoringMode.values.firstWhere(
      (item) => item.name == value,
      orElse: () => MonitoringMode.background,
    );
  }
}

enum LocationTrackingMode {
  gps('GPS 優先', 'GPS', '戶外最準確，適合空曠環境', LocationAccuracy.high),
  hybrid(
    '混合定位（GPS / Wi-Fi / 基地台）',
    '混合定位',
    '適合室內、地鐵或捷運，Android 會優先使用可取得的定位來源',
    LocationAccuracy.medium,
  ),
  networkOnly('基地台 / 網路省電', '基地台', 'GPS 弱訊號時較省電，但精度會下降', LocationAccuracy.low);

  const LocationTrackingMode(
    this.label,
    this.shortLabel,
    this.description,
    this.accuracy,
  );

  final String label;
  final String shortLabel;
  final String description;
  final LocationAccuracy accuracy;

  static LocationTrackingMode fromName(String? value) {
    return LocationTrackingMode.values.firstWhere(
      (item) => item.name == value,
      orElse: () => LocationTrackingMode.hybrid,
    );
  }
}

enum BackgroundIntervalOption {
  tenSeconds('10 秒', Duration(seconds: 10));

  const BackgroundIntervalOption(this.label, this.duration);
  final String label;
  final Duration duration;

  static BackgroundIntervalOption fromName(String? value) {
    return BackgroundIntervalOption.values.firstWhere(
      (item) => item.name == value,
      orElse: () => BackgroundIntervalOption.tenSeconds,
    );
  }
}

enum AlarmSoundMode {
  systemAlarm('系統鬧鐘鈴聲'),
  customRingtone('自定義鈴聲'),
  musicFile('音樂檔案');

  const AlarmSoundMode(this.label);
  final String label;

  static AlarmSoundMode fromName(String? value) {
    return AlarmSoundMode.values.firstWhere(
      (item) => item.name == value,
      orElse: () => AlarmSoundMode.systemAlarm,
    );
  }
}

enum VibrationMode {
  none('不震動'),
  continuous('持續'),
  intermittent('間歇');

  const VibrationMode(this.label);
  final String label;

  static VibrationMode fromName(String? value) {
    return VibrationMode.values.firstWhere(
      (item) => item.name == value,
      orElse: () => VibrationMode.intermittent,
    );
  }
}

enum PlacePreset {
  none('一般', Icons.place_outlined),
  home('家', Icons.home_outlined),
  office('公司', Icons.business_outlined),
  school('學校', Icons.school_outlined);

  const PlacePreset(this.label, this.icon);
  final String label;
  final IconData icon;

  static PlacePreset fromName(String? value) {
    return PlacePreset.values.firstWhere(
      (item) => item.name == value,
      orElse: () => PlacePreset.none,
    );
  }
}

class _SavedAlarm {
  const _SavedAlarm({
    required this.id,
    required this.name,
    required this.address,
    required this.latitude,
    required this.longitude,
    required this.radiusInMeters,
    required this.isFavorite,
    required this.preset,
    required this.triggerMode,
    required this.monitoringMode,
    required this.locationTrackingMode,
    required this.backgroundInterval,
    required this.soundMode,
    required this.soundPath,
    required this.vibrationMode,
    required this.wakeScreen,
    required this.updatedAt,
  });

  factory _SavedAlarm.fromJson(Map<String, dynamic> json) {
    return _SavedAlarm(
      id: json['id'] as String,
      name: json['name'] as String,
      address: json['address'] as String?,
      latitude: (json['latitude'] as num).toDouble(),
      longitude: (json['longitude'] as num).toDouble(),
      radiusInMeters: ((json['radiusInMeters'] as num?) ?? 200).toDouble(),
      isFavorite: json['isFavorite'] as bool? ?? false,
      preset: PlacePreset.fromName(json['preset'] as String?),
      triggerMode: TriggerMode.fromName(json['triggerMode'] as String?),
      monitoringMode: MonitoringMode.fromName(
        json['monitoringMode'] as String?,
      ),
      locationTrackingMode: LocationTrackingMode.fromName(
        json['locationTrackingMode'] as String?,
      ),
      backgroundInterval: BackgroundIntervalOption.fromName(
        json['backgroundInterval'] as String?,
      ),
      soundMode: AlarmSoundMode.fromName(json['soundMode'] as String?),
      soundPath: json['soundPath'] as String?,
      vibrationMode: VibrationMode.fromName(json['vibrationMode'] as String?),
      wakeScreen: json['wakeScreen'] as bool? ?? true,
      updatedAt:
          DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }

  final String id;
  final String name;
  final String? address;
  final double latitude;
  final double longitude;
  final double radiusInMeters;
  final bool isFavorite;
  final PlacePreset preset;
  final TriggerMode triggerMode;
  final MonitoringMode monitoringMode;
  final LocationTrackingMode locationTrackingMode;
  final BackgroundIntervalOption backgroundInterval;
  final AlarmSoundMode soundMode;
  final String? soundPath;
  final VibrationMode vibrationMode;
  final bool wakeScreen;
  final DateTime updatedAt;

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'address': address,
      'latitude': latitude,
      'longitude': longitude,
      'radiusInMeters': radiusInMeters,
      'isFavorite': isFavorite,
      'preset': preset.name,
      'triggerMode': triggerMode.name,
      'monitoringMode': monitoringMode.name,
      'locationTrackingMode': locationTrackingMode.name,
      'backgroundInterval': backgroundInterval.name,
      'soundMode': soundMode.name,
      'soundPath': soundPath,
      'vibrationMode': vibrationMode.name,
      'wakeScreen': wakeScreen,
      'updatedAt': updatedAt.toIso8601String(),
    };
  }

  _SavedAlarm copyWith({
    String? id,
    String? name,
    String? address,
    double? latitude,
    double? longitude,
    double? radiusInMeters,
    bool? isFavorite,
    PlacePreset? preset,
    TriggerMode? triggerMode,
    MonitoringMode? monitoringMode,
    LocationTrackingMode? locationTrackingMode,
    BackgroundIntervalOption? backgroundInterval,
    AlarmSoundMode? soundMode,
    String? soundPath,
    VibrationMode? vibrationMode,
    bool? wakeScreen,
    DateTime? updatedAt,
  }) {
    return _SavedAlarm(
      id: id ?? this.id,
      name: name ?? this.name,
      address: address ?? this.address,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      radiusInMeters: radiusInMeters ?? this.radiusInMeters,
      isFavorite: isFavorite ?? this.isFavorite,
      preset: preset ?? this.preset,
      triggerMode: triggerMode ?? this.triggerMode,
      monitoringMode: monitoringMode ?? this.monitoringMode,
      locationTrackingMode: locationTrackingMode ?? this.locationTrackingMode,
      backgroundInterval: backgroundInterval ?? this.backgroundInterval,
      soundMode: soundMode ?? this.soundMode,
      soundPath: soundPath ?? this.soundPath,
      vibrationMode: vibrationMode ?? this.vibrationMode,
      wakeScreen: wakeScreen ?? this.wakeScreen,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

class _AlarmHistoryEntry {
  const _AlarmHistoryEntry({
    required this.id,
    required this.alarmId,
    required this.alarmName,
    required this.latitude,
    required this.longitude,
    required this.distanceInMeters,
    required this.triggerLabel,
    required this.triggeredAt,
  });

  factory _AlarmHistoryEntry.fromJson(Map<String, dynamic> json) {
    return _AlarmHistoryEntry(
      id: json['id'] as String,
      alarmId: json['alarmId'] as String,
      alarmName: json['alarmName'] as String,
      latitude: (json['latitude'] as num).toDouble(),
      longitude: (json['longitude'] as num).toDouble(),
      distanceInMeters: (json['distanceInMeters'] as num).toDouble(),
      triggerLabel: json['triggerLabel'] as String,
      triggeredAt: DateTime.parse(json['triggeredAt'] as String),
    );
  }

  final String id;
  final String alarmId;
  final String alarmName;
  final double latitude;
  final double longitude;
  final double distanceInMeters;
  final String triggerLabel;
  final DateTime triggeredAt;

  String get triggeredAtText {
    final month = triggeredAt.month.toString().padLeft(2, '0');
    final day = triggeredAt.day.toString().padLeft(2, '0');
    final hour = triggeredAt.hour.toString().padLeft(2, '0');
    final minute = triggeredAt.minute.toString().padLeft(2, '0');
    return '${triggeredAt.year}/$month/$day $hour:$minute';
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'alarmId': alarmId,
      'alarmName': alarmName,
      'latitude': latitude,
      'longitude': longitude,
      'distanceInMeters': distanceInMeters,
      'triggerLabel': triggerLabel,
      'triggeredAt': triggeredAt.toIso8601String(),
    };
  }
}

class _PlaceSearchResult {
  const _PlaceSearchResult({
    required this.title,
    required this.subtitle,
    required this.latitude,
    required this.longitude,
  });

  factory _PlaceSearchResult.fromJson(Map<String, dynamic> json) {
    final displayName = (json['display_name'] as String? ?? '').trim();
    final parts = displayName.split(',');
    final title = parts.isEmpty ? '未知地點' : parts.first.trim();
    final subtitle = parts.length > 1
        ? parts.skip(1).join(',').trim()
        : '無其他地址資訊';
    return _PlaceSearchResult(
      title: title,
      subtitle: subtitle,
      latitude: double.parse(json['lat'] as String),
      longitude: double.parse(json['lon'] as String),
    );
  }

  factory _PlaceSearchResult.fromArcGisJson(Map<String, dynamic> json) {
    final address = (json['address'] as String? ?? '').trim();
    final location = json['location'] as Map<String, dynamic>? ?? const {};
    final title = address.isEmpty ? '未知地點' : address;
    return _PlaceSearchResult(
      title: title,
      subtitle: 'ArcGIS 備援搜尋結果',
      latitude: (location['y'] as num).toDouble(),
      longitude: (location['x'] as num).toDouble(),
    );
  }

  final String title;
  final String subtitle;
  final double latitude;
  final double longitude;
}

class _AlarmStore {
  const _AlarmStore();

  static const _alarmsKey = 'saved_gps_alarms_v2';
  static const _historyKey = 'alarm_history_v1';

  Future<List<_SavedAlarm>> loadAlarms() async {
    final preferences = await SharedPreferences.getInstance();
    final raw =
        preferences.getString(_alarmsKey) ??
        preferences.getString('saved_gps_alarms');
    if (raw == null || raw.isEmpty) {
      return const [];
    }
    final List<dynamic> decoded = jsonDecode(raw) as List<dynamic>;
    return decoded
        .map((item) => _SavedAlarm.fromJson(item as Map<String, dynamic>))
        .toList(growable: false);
  }

  Future<void> saveAlarms(List<_SavedAlarm> alarms) async {
    final preferences = await SharedPreferences.getInstance();
    final encoded = jsonEncode(
      alarms.map((alarm) => alarm.toJson()).toList(growable: false),
    );
    await preferences.setString(_alarmsKey, encoded);
  }

  Future<List<_AlarmHistoryEntry>> loadHistory() async {
    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getString(_historyKey);
    if (raw == null || raw.isEmpty) {
      return const [];
    }
    final List<dynamic> decoded = jsonDecode(raw) as List<dynamic>;
    return decoded
        .map(
          (item) => _AlarmHistoryEntry.fromJson(item as Map<String, dynamic>),
        )
        .toList(growable: false);
  }

  Future<void> saveHistory(List<_AlarmHistoryEntry> entries) async {
    final preferences = await SharedPreferences.getInstance();
    final encoded = jsonEncode(
      entries.map((entry) => entry.toJson()).toList(growable: false),
    );
    await preferences.setString(_historyKey, encoded);
  }
}
