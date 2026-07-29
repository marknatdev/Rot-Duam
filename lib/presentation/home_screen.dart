import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/bangkok_bus_data.dart';
import '../data/bangkok_network.dart';
import '../domain/bus_planner.dart';
import '../domain/journey.dart';
import '../domain/models.dart';
import '../domain/multimodal_planner.dart';
import '../services/device_location_service.dart';
import '../services/firebase_telemetry_client.dart';
import '../services/journey_request_coordinator.dart';
import '../services/nominatim_service.dart';
import '../services/osrm_service.dart';
import '../services/privacy_controller.dart';
import '../services/user_data_store.dart';

typedef CurrentLocationLoader = Future<GeoPlace> Function();

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    this.geocoder,
    this.roadRouter,
    this.busNetworkLoader,
    this.externalServicesAccepted = false,
    this.initialOrigin,
    this.initialDestination,
    this.privacyController,
    this.currentLocationLoader,
  });

  final NominatimService? geocoder;
  final OsrmService? roadRouter;
  final Future<BusNetwork> Function()? busNetworkLoader;
  final bool externalServicesAccepted;
  final GeoPlace? initialOrigin;
  final GeoPlace? initialDestination;
  final PrivacyController? privacyController;
  final CurrentLocationLoader? currentLocationLoader;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final MapController _mapController = MapController();
  final JourneyRequestCoordinator _requestCoordinator =
      JourneyRequestCoordinator();
  late final NominatimService _geocoder;
  late final OsrmService _roadRouter;
  late final TransitNetwork _railNetwork;
  late MultimodalPlanner _planner;
  late final PrivacyController _privacyController;
  late final Future<void> _privacyReady;
  late final CurrentLocationLoader _currentLocationLoader;

  late GeoPlace _origin;
  late GeoPlace _destination;
  late bool _destinationSelected;
  List<JourneyPlan> _plans = const [];
  int _selectedIndex = 0;
  bool _loadingBus = true;
  bool _planning = false;
  bool _sheetMinimized = false;
  bool _sheetViewportInitialized = false;
  int _tabIndex = 0;
  late bool _externalServicesAccepted;
  String? _error;
  String? _busError;
  bool _privacyLoading = true;
  String? _privacyError;
  bool _locatingOrigin = false;
  String? _locationError;
  int _locationRequestId = 0;

  static const _fallbackOrigin = GeoPlace(
    id: 'victory-monument-fallback',
    name: 'อนุสาวรีย์ชัยสมรภูมิ',
    subtitle: 'จุดเริ่มต้นสำรอง • ราชเทวี กรุงเทพมหานคร',
    latitude: 13.7649,
    longitude: 100.5383,
  );

  JourneyPlan? get _selectedPlan => _plans.isEmpty
      ? null
      : _plans[_selectedIndex.clamp(0, _plans.length - 1)];

  String? get _visibleError {
    final messages = [_busError, _error].whereType<String>().toList();
    return messages.isEmpty ? null : messages.join(' • ');
  }

  @override
  void initState() {
    super.initState();
    _origin = widget.initialOrigin ?? _fallbackOrigin;
    _locatingOrigin = widget.initialOrigin == null;
    _destination =
        widget.initialDestination ??
        const GeoPlace(
          id: 'siam-paragon',
          name: 'สยามพารากอน',
          subtitle: 'ปทุมวัน กรุงเทพมหานคร',
          latitude: 13.7463,
          longitude: 100.5347,
        );
    _destinationSelected = widget.initialDestination != null;
    _externalServicesAccepted = widget.externalServicesAccepted;
    _geocoder = widget.geocoder ?? NominatimService();
    _roadRouter = widget.roadRouter ?? OsrmService();
    _railNetwork = BangkokNetwork.create();
    _planner = MultimodalPlanner(_railNetwork);
    _privacyController =
        widget.privacyController ??
        PrivacyController(
          store: SharedPreferencesUserDataStore(),
          telemetry: FirebaseTelemetryClient(),
        );
    _currentLocationLoader =
        widget.currentLocationLoader ??
        const DeviceLocationService().currentPlace;
    if (!_locatingOrigin && _destinationSelected) {
      _plans = _planner.plan(_origin, _destination);
    }
    _privacyReady = _loadPrivacy();
    _loadBusNetwork();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!_externalServicesAccepted) await _confirmExternalServices();
      if (mounted && _locatingOrigin) await _loadCurrentOrigin();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_sheetViewportInitialized) return;
    final viewport = MediaQuery.sizeOf(context);
    _sheetMinimized =
        viewport.height < 500 ||
        (viewport.height < 700 && viewport.width < 500);
    _sheetViewportInitialized = true;
  }

  Future<void> _loadCurrentOrigin() async {
    final requestId = ++_locationRequestId;
    setState(() {
      _clearRoute();
      _locatingOrigin = true;
      _locationError = null;
    });
    try {
      final place = await _currentLocationLoader();
      if (!mounted || requestId != _locationRequestId) return;
      setState(() {
        _origin = place;
        _locatingOrigin = false;
        _locationError = null;
        if (_destinationSelected) _replanLocal();
      });
      if (!_destinationSelected) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _centerOrigin());
      }
    } catch (error) {
      if (!mounted || requestId != _locationRequestId) return;
      setState(() {
        _origin = _fallbackOrigin;
        _locatingOrigin = false;
        _locationError = _locationFailureMessage(error);
        if (_destinationSelected) _replanLocal();
      });
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(_locationError!),
            action: SnackBarAction(
              label: 'ลองอีกครั้ง',
              onPressed: _loadCurrentOrigin,
            ),
          ),
        );
    }
  }

  String _locationFailureMessage(Object error) {
    final failure = error is DeviceLocationException
        ? error.failure
        : DeviceLocationFailure.unavailable;
    return switch (failure) {
      DeviceLocationFailure.serviceDisabled =>
        'บริการตำแหน่งปิดอยู่ จึงใช้จุดเริ่มต้นสำรอง • เปิดบริการตำแหน่งแล้วแตะลองอีกครั้ง',
      DeviceLocationFailure.permissionDenied =>
        'ไม่ได้รับสิทธิ์ตำแหน่ง จึงใช้จุดเริ่มต้นสำรอง • แตะลองอีกครั้งเพื่ออนุญาต',
      DeviceLocationFailure.permissionDeniedForever =>
        'สิทธิ์ตำแหน่งถูกปิดในการตั้งค่าระบบ จึงใช้จุดเริ่มต้นสำรอง • เปิดสิทธิ์แล้วแตะลองอีกครั้ง',
      DeviceLocationFailure.timedOut =>
        'ค้นหาตำแหน่งไม่ทันเวลา จึงใช้จุดเริ่มต้นสำรอง • แตะเพื่อลองอีกครั้ง',
      DeviceLocationFailure.unavailable =>
        'ใช้งานตำแหน่งปัจจุบันไม่ได้ จึงใช้จุดเริ่มต้นสำรอง • แตะเพื่อลองอีกครั้ง',
    };
  }

  Future<void> _loadPrivacy() async {
    try {
      await _privacyController.initialize();
      if (!mounted) return;
      setState(() {
        _privacyLoading = false;
        _privacyError = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _privacyLoading = false;
        _privacyError =
            'โหลดการตั้งค่าความเป็นส่วนตัวไม่สำเร็จ การเก็บข้อมูลเสริมถูกปิดไว้';
      });
    }
  }

  Future<bool> _confirmPurpose({
    required String title,
    required String details,
  }) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: Text(details)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('ไม่อนุญาต'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('อนุญาตเฉพาะวัตถุประสงค์นี้'),
          ),
        ],
      ),
    );
    return accepted == true;
  }

  Future<void> _updateAnalyticsConsent(bool enabled) async {
    await _privacyReady;
    if (enabled &&
        !await _confirmPurpose(
          title: 'อนุญาตสถิติการใช้งาน',
          details:
              'วัตถุประสงค์: ช่วยนักพัฒนาวัดว่าฟีเจอร์ประเภทใดถูกใช้งานและปรับปรุงความเสถียร\n\n'
              'ผู้รับข้อมูล: Google Firebase Analytics ในนามของผู้ดูแล Rot Duam ข้อมูลอาจรวม event การใช้งาน รุ่นแอป ประเภทอุปกรณ์ ประเทศโดยประมาณ และ IP ระหว่างส่งข้อมูล Google อาจใช้ app-instance identifier\n\n'
              'Rot Duam ไม่ส่งชื่อสถานที่ ข้อความค้นหา พิกัดต้นทาง–ปลายทาง ประวัติเส้นทาง ชื่อ อีเมล หมายเลขโทรศัพท์ หรือ user ID ใน custom analytics events และปิดข้อมูลโฆษณา/การปรับโฆษณาเฉพาะบุคคล\n\n'
              'ระยะเวลา: ตั้งค่า Firebase/GA4 สำหรับข้อมูลระดับผู้ใช้และ event ไว้ที่ค่าเริ่มต้น 2 เดือน รายงานสถิติรวมอาจคงอยู่นานกว่า คุณถอนความยินยอมได้ทุกเมื่อจากหน้านี้ การถอนจะหยุดการเก็บครั้งถัดไปและรีเซ็ต analytics identifier บนอุปกรณ์',
        )) {
      return;
    }
    await _runPrivacyChange(
      () => _privacyController.updateAnalyticsConsent(enabled),
    );
  }

  Future<void> _updateHistoryConsent(bool enabled) async {
    await _privacyReady;
    if (enabled &&
        !await _confirmPurpose(
          title: 'อนุญาตประวัติการเดินทาง',
          details:
              'วัตถุประสงค์: แสดงเส้นทางที่คำนวณล่าสุดให้คุณกลับมาดูได้\n\nข้อมูล: ชื่อและพิกัดต้นทาง–ปลายทาง เวลาเดินทาง ค่าโดยสาร และวันที่บันทึก เก็บเฉพาะบนอุปกรณ์นี้ ไม่ส่งให้นักพัฒนาหรือ Firebase\n\nระยะเวลา: 90 วัน สูงสุด 100 รายการ คุณถอนความยินยอมเพื่อหยุดบันทึกรายการใหม่ และลบข้อมูลเดิมได้แยกจากปุ่มลบข้อมูลทั้งหมด',
        )) {
      return;
    }
    await _runPrivacyChange(
      () => _privacyController.updateHistoryConsent(enabled),
    );
  }

  Future<void> _updateFavoritesConsent(bool enabled) async {
    await _privacyReady;
    if (enabled &&
        !await _confirmPurpose(
          title: 'อนุญาตเส้นทางที่บันทึก',
          details:
              'วัตถุประสงค์: เก็บเส้นทางที่คุณกดบันทึกเพื่อเปิดดูภายหลัง\n\nข้อมูล: ชื่อและพิกัดต้นทาง–ปลายทาง เวลาเดินทาง ค่าโดยสาร และวันที่บันทึก เก็บเฉพาะบนอุปกรณ์นี้ ไม่ส่งให้นักพัฒนาหรือ Firebase\n\nระยะเวลา: จนกว่าคุณจะลบ สูงสุด 50 รายการ คุณถอนความยินยอมเพื่อหยุดบันทึกเพิ่ม และลบข้อมูลเดิมได้จากหน้านี้',
        )) {
      return;
    }
    await _runPrivacyChange(
      () => _privacyController.updateFavoritesConsent(enabled),
    );
  }

  Future<void> _runPrivacyChange(Future<void> Function() change) async {
    if (mounted) setState(() => _privacyLoading = true);
    try {
      await change();
      if (!mounted) return;
      setState(() {
        _privacyLoading = false;
        _privacyError = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _privacyLoading = false;
        _privacyError = 'บันทึกการตั้งค่าความเป็นส่วนตัวไม่สำเร็จ';
      });
    }
  }

  Future<void> _exportLocalData() async {
    await _privacyReady;
    await Clipboard.setData(
      ClipboardData(text: _privacyController.exportJson()),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('คัดลอกข้อมูลในเครื่องเป็น JSON แล้ว')),
    );
  }

  Future<void> _deleteAllLocalData() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('ลบข้อมูลในเครื่องทั้งหมด?'),
        content: const Text(
          'ประวัติและเส้นทางที่บันทึกจะถูกลบถาวร การตั้งค่าความยินยอมจะยังอยู่และเปลี่ยนได้จากสวิตช์',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('ยกเลิก'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('ลบข้อมูล'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _runPrivacyChange(_privacyController.deleteAllLocalData);
  }

  Future<void> _saveSelectedFavorite() async {
    await _privacyReady;
    if (!_privacyController.settings.favoritesEnabled) {
      await _updateFavoritesConsent(true);
    }
    final plan = _selectedPlan;
    if (plan == null || !_privacyController.settings.favoritesEnabled) return;
    final saved = await _privacyController.saveFavorite(plan);
    if (!mounted || !saved) return;
    setState(() {});
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('บันทึกเส้นทางบนอุปกรณ์แล้ว')));
  }

  void _openStoredRoute(StoredRoute route) {
    setState(() {
      _destination = route.destination;
      _destinationSelected = true;
      _tabIndex = 0;
      _replanLocal();
    });
  }

  Future<void> _deleteStoredRoute(
    StoredRoute route, {
    required bool favorite,
  }) async {
    await _privacyController.deleteRoute(route.id, favorite: favorite);
    if (mounted) setState(() {});
  }

  Future<void> _loadBusNetwork() async {
    try {
      final network = await (widget.busNetworkLoader ?? BangkokBusData.load)();
      if (!mounted) return;
      _planner = MultimodalPlanner(
        _railNetwork,
        busPlanner: BusPlanner(network),
      );
      final plans = _locatingOrigin || !_destinationSelected
          ? _plans
          : _planWithRoad(_requestCoordinator.roadFor(_origin, _destination));
      setState(() {
        _plans = plans;
        _selectedIndex = 0;
        _loadingBus = false;
        _busError = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingBus = false;
        _busError =
            'โหลดข้อมูลรถเมล์ไม่สำเร็จ — ยังใช้รถไฟ เดิน และแท็กซี่มิเตอร์ได้';
      });
    }
  }

  Future<void> _chooseDestination() async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (!await _ensureExternalServicesAccepted()) return;
    if (!mounted) return;
    final place = await showModalBottomSheet<GeoPlace>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _PlaceSearchSheet(geocoder: _geocoder),
    );
    if (place == null || !mounted) return;
    setState(() {
      _destination = place;
      _destinationSelected = true;
      _replanLocal();
    });
  }

  void _pinDestination(LatLng point) {
    final previousDestination = _destination;
    final hadPreviousDestination = _destinationSelected;
    final place = GeoPlace(
      id: 'pin-${point.latitude}-${point.longitude}',
      name: 'จุดหมายที่ปัก',
      subtitle:
          '${point.latitude.toStringAsFixed(5)}, ${point.longitude.toStringAsFixed(5)}',
      latitude: point.latitude,
      longitude: point.longitude,
    );
    setState(() {
      _destination = place;
      _destinationSelected = true;
      _replanLocal();
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('ปักปลายทางใหม่แล้ว'),
          duration: const Duration(seconds: 3),
          action: SnackBarAction(
            label: 'ย้อนกลับ',
            onPressed: () {
              if (!mounted) return;
              setState(() {
                _destination = previousDestination;
                _destinationSelected = hadPreviousDestination;
                if (_destinationSelected) {
                  _replanLocal();
                } else {
                  _clearRoute();
                }
              });
            },
          ),
        ),
      );
  }

  void _replanLocal() {
    _requestCoordinator.invalidate();
    _plans = _planner.plan(_origin, _destination);
    _selectedIndex = 0;
    _planning = false;
    _error = null;
    WidgetsBinding.instance.addPostFrameCallback((_) => _fitSelectedPlan());
  }

  void _clearRoute() {
    _requestCoordinator.invalidate();
    _plans = const [];
    _selectedIndex = 0;
    _planning = false;
    _error = null;
  }

  void _clearDestinationSelection() {
    setState(() {
      _destinationSelected = false;
      _sheetMinimized = false;
      _clearRoute();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _centerOrigin());
  }

  Future<void> _calculateRoute() async {
    if (!_destinationSelected) return;
    if (!await _ensureExternalServicesAccepted()) return;
    final request = _requestCoordinator.begin(_origin, _destination);
    setState(() {
      _planning = true;
      _error = null;
    });
    RoadRoute? road;
    String? error;
    try {
      road = await _roadRouter.drivingRoute(
        request.origin,
        request.destination,
      );
      if (road == null) {
        error = 'OSRM ไม่พบเส้นทางถนน จึงใช้ระยะทางเส้นตรงประมาณการ';
      }
    } catch (_) {
      error = 'เชื่อมต่อข้อมูลถนนไม่ได้ จึงใช้ระยะทางประมาณการ';
    }
    if (!mounted || !_requestCoordinator.accept(request, road)) return;
    final plans = _planWithRoad(road);
    setState(() {
      _plans = plans;
      _selectedIndex = 0;
      _planning = false;
      _error = error;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _fitSelectedPlan());
    if (plans.isNotEmpty) {
      await _privacyReady;
      try {
        await _privacyController.recordPlannedJourney(
          plans.first,
          alternativeCount: plans.length,
        );
        if (mounted) setState(() {});
      } catch (_) {
        if (mounted) {
          setState(() => _privacyError = 'บันทึกข้อมูลการเดินทางไม่สำเร็จ');
        }
      }
    }
  }

  List<JourneyPlan> _planWithRoad(RoadRoute? road) => _planner.plan(
    _origin,
    _destination,
    drivingDistanceMeters: road?.distanceMeters,
    drivingMinutes: road?.minutes,
    drivingPoints: road?.points,
  );

  Future<bool> _ensureExternalServicesAccepted() async {
    if (_externalServicesAccepted) return true;
    return _confirmExternalServices();
  }

  Future<bool> _confirmExternalServices() async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('ข้อมูลและบริการแผนที่ภายนอก'),
        content: const Text(
          'เมื่อยอมรับ แผนที่จะดาวน์โหลดภาพบริเวณที่เปิดดูจาก OpenStreetMap ซึ่งเปิดเผย IP และพื้นที่แผนที่แก่ผู้ให้บริการ คำค้นหาจะถูกส่งไป Nominatim เมื่อกดค้นหา และพิกัดต้นทาง–ปลายทางอย่างแม่นยำจะถูกส่งไป OSRM เมื่อกดค้นหาเส้นทาง ผู้ให้บริการอาจบันทึก IP และคำขอ กรุณาอย่าใส่ข้อมูลลับหรือที่อยู่ที่ไม่ต้องการส่งออกจากเครื่อง',
        ),
        actions: [
          TextButton(
            onPressed: () => _openExternalInfo(
              Uri.parse('https://www.openstreetmap.org/copyright'),
            ),
            child: const Text('นโยบาย OSM'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('ใช้โหมดออฟไลน์'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('ยอมรับและเปิดแผนที่'),
          ),
        ],
      ),
    );
    if (!mounted || accepted != true) return false;
    setState(() => _externalServicesAccepted = true);
    return true;
  }

  static Future<void> _openExternalInfo(Uri uri) async {
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      // Attribution/privacy links are best-effort; the visible URL owner remains.
    }
  }

  void _selectPlan(int index) {
    setState(() => _selectedIndex = index);
    WidgetsBinding.instance.addPostFrameCallback((_) => _fitSelectedPlan());
  }

  void _fitSelectedPlan() {
    final plan = _selectedPlan;
    if (!mounted || plan == null) return;
    final points = plan.legs
        .expand((leg) => leg.points)
        .map((point) => LatLng(point.latitude, point.longitude))
        .toList();
    if (points.length < 2) return;
    _mapController.fitCamera(
      CameraFit.coordinates(
        coordinates: points,
        padding: const EdgeInsets.fromLTRB(54, 245, 54, 350),
      ),
    );
  }

  void _centerOrigin() {
    if (!mounted) return;
    _mapController.move(LatLng(_origin.latitude, _origin.longitude), 15);
  }

  @override
  void dispose() {
    _requestCoordinator.invalidate();
    if (widget.geocoder == null) _geocoder.close();
    if (widget.roadRouter == null) _roadRouter.close();
    _mapController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final viewport = MediaQuery.sizeOf(context);
    final viewportHeight = viewport.height;
    final compactViewport =
        viewportHeight < 500 || (viewportHeight < 700 && viewport.width < 500);
    final routeSheetHeight = (viewportHeight * 0.40)
        .clamp(240.0, 336.0)
        .toDouble();
    final reservedSheetHeight = _destinationSelected
        ? (compactViewport ? 84.0 : routeSheetHeight)
        : 0.0;
    final estimatedBodyHeight = (viewportHeight - 80).clamp(
      1.0,
      double.infinity,
    );
    final initialSheetSize = (reservedSheetHeight / estimatedBodyHeight)
        .clamp(0.14, 0.52)
        .toDouble();
    final showMapControl = !compactViewport;
    final routeView = Stack(
      children: [
        _JourneyMap(
          controller: _mapController,
          showBaseMap: _externalServicesAccepted,
          railNetwork: _railNetwork,
          plan: _selectedPlan,
          origin: _origin,
          destination: _destinationSelected ? _destination : null,
          onTap: _pinDestination,
          onLongPress: _pinDestination,
        ),
        if (_externalServicesAccepted)
          Positioned(
            right: 10,
            bottom: reservedSheetHeight + 2,
            child: const _MapAttribution(),
          ),
        if (showMapControl)
          Positioned(
            right: 12,
            bottom: reservedSheetHeight + 40,
            child: SafeArea(
              top: false,
              child: Material(
                color: Colors.white,
                elevation: 3,
                shadowColor: const Color(0x40000000),
                shape: const CircleBorder(),
                child: IconButton(
                  tooltip: _destinationSelected
                      ? 'จัดกึ่งกลางเส้นทาง'
                      : 'กลับไปตำแหน่งปัจจุบัน',
                  onPressed: _destinationSelected
                      ? _fitSelectedPlan
                      : _centerOrigin,
                  icon: const Icon(Icons.my_location_rounded),
                  color: const Color(0xFF3C4043),
                ),
              ),
            ),
          ),
        SafeArea(
          bottom: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: _destinationSelected
                    ? _SearchCard(
                        origin: _origin,
                        destination: _destination,
                        planning: _planning,
                        compact: compactViewport,
                        locatingOrigin: _locatingOrigin,
                        locationError: _locationError,
                        onOriginTap: _loadCurrentOrigin,
                        onDestinationTap: _chooseDestination,
                        onClearDestination: _clearDestinationSelection,
                        onSearch: _calculateRoute,
                      )
                    : _DestinationSearchBar(
                        locatingOrigin: _locatingOrigin,
                        locationError: _locationError,
                        onTap: _chooseDestination,
                        onLocationRetry: _loadCurrentOrigin,
                      ),
              ),
            ),
          ),
        ),
        if (_destinationSelected)
          NotificationListener<DraggableScrollableNotification>(
            onNotification: (notification) {
              final minimized = notification.extent <= 0.20;
              if (minimized != _sheetMinimized) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && minimized != _sheetMinimized) {
                    setState(() => _sheetMinimized = minimized);
                  }
                });
              }
              return false;
            },
            child: DraggableScrollableSheet(
              initialChildSize: initialSheetSize,
              minChildSize: 0.12,
              maxChildSize: 0.72,
              snap: true,
              snapSizes: [0.12, initialSheetSize, 0.72],
              builder: (context, scrollController) => Align(
                alignment: Alignment.bottomCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 600),
                  child: _JourneyCard(
                    scrollController: scrollController,
                    minimized: _sheetMinimized,
                    plans: _plans,
                    selectedIndex: _selectedIndex,
                    loadingBus: _loadingBus,
                    error: _visibleError,
                    onSelected: _selectPlan,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
    return Scaffold(
      body: IndexedStack(
        index: _tabIndex,
        children: [
          routeView,
          _StoredRoutesPage(
            title: 'เส้นทางที่บันทึก',
            description: 'เก็บในอุปกรณ์จนกว่าคุณจะลบ สูงสุด 50 รายการ',
            icon: Icons.bookmark_outline_rounded,
            routes: _privacyController.favorites,
            loading: _privacyLoading,
            actionLabel: 'บันทึกเส้นทางปัจจุบัน',
            onAction: _saveSelectedFavorite,
            onOpen: _openStoredRoute,
            onDelete: (route) => _deleteStoredRoute(route, favorite: true),
          ),
          _StoredRoutesPage(
            title: 'ประวัติการเดินทาง',
            description: 'เก็บในอุปกรณ์ 90 วัน สูงสุด 100 รายการ',
            icon: Icons.history_rounded,
            routes: _privacyController.history,
            loading: _privacyLoading,
            onOpen: _openStoredRoute,
            onDelete: (route) => _deleteStoredRoute(route, favorite: false),
          ),
          _PrivacyPage(
            settings: _privacyController.settings,
            loading: _privacyLoading,
            error: _privacyError,
            onAnalyticsChanged: _updateAnalyticsConsent,
            onHistoryChanged: _updateHistoryConsent,
            onFavoritesChanged: _updateFavoritesConsent,
            onExport: _exportLocalData,
            onDeleteAll: _deleteAllLocalData,
            onOpenLink: _openExternalInfo,
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        onDestinationSelected: (index) => setState(() => _tabIndex = index),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.search_rounded),
            selectedIcon: Icon(Icons.location_searching_rounded),
            label: 'ค้นหา',
          ),
          NavigationDestination(
            icon: Icon(Icons.bookmark_outline_rounded),
            selectedIcon: Icon(Icons.bookmark_rounded),
            label: 'บันทึก',
          ),
          NavigationDestination(
            icon: Icon(Icons.history_rounded),
            label: 'ประวัติ',
          ),
          NavigationDestination(
            icon: Icon(Icons.privacy_tip_outlined),
            selectedIcon: Icon(Icons.privacy_tip_rounded),
            label: 'ข้อมูล',
          ),
        ],
      ),
    );
  }
}

class _StoredRoutesPage extends StatelessWidget {
  const _StoredRoutesPage({
    required this.icon,
    required this.title,
    required this.description,
    required this.routes,
    required this.loading,
    required this.onOpen,
    required this.onDelete,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String description;
  final List<StoredRoute> routes;
  final bool loading;
  final String? actionLabel;
  final Future<void> Function()? onAction;
  final ValueChanged<StoredRoute> onOpen;
  final Future<void> Function(StoredRoute) onDelete;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, size: 30, color: const Color(0xFF1A73E8)),
                  const SizedBox(height: 12),
                  Text(title, style: Theme.of(context).textTheme.headlineSmall),
                  const SizedBox(height: 4),
                  Text(
                    description,
                    style: const TextStyle(color: Color(0xFF5F6368)),
                  ),
                  if (actionLabel != null && onAction != null) ...[
                    const SizedBox(height: 14),
                    FilledButton.icon(
                      onPressed: loading ? null : onAction,
                      icon: const Icon(Icons.add_rounded),
                      label: Text(actionLabel!),
                    ),
                  ],
                  if (loading) ...[
                    const SizedBox(height: 14),
                    const LinearProgressIndicator(value: 0.35),
                  ],
                ],
              ),
            ),
          ),
          if (!loading && routes.isEmpty)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: Text(
                    'ยังไม่มีรายการ\nเปิดการจัดเก็บจากแท็บข้อมูลเมื่อคุณพร้อม',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Color(0xFF5F6368)),
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
              sliver: SliverList.separated(
                itemCount: routes.length,
                separatorBuilder: (_, _) => const SizedBox(height: 6),
                itemBuilder: (context, index) {
                  final route = routes[index];
                  return Card(
                    elevation: 0,
                    color: const Color(0xFFF8F9FA),
                    child: ListTile(
                      onTap: () => onOpen(route),
                      leading: const CircleAvatar(
                        backgroundColor: Color(0xFFE8F0FE),
                        child: Icon(
                          Icons.route_rounded,
                          color: Color(0xFF1A73E8),
                        ),
                      ),
                      title: Text(
                        '${route.origin.name} → ${route.destination.name}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${route.totalMinutes} นาที • ${route.totalFare == 0 ? 'ฟรี' : 'ประมาณ ฿${route.totalFare}'} • ${_dateLabel(route.createdAt)}',
                      ),
                      trailing: IconButton(
                        tooltip: 'ลบรายการ',
                        onPressed: () => onDelete(route),
                        icon: const Icon(Icons.delete_outline_rounded),
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  static String _dateLabel(DateTime value) =>
      '${value.day.toString().padLeft(2, '0')}/${value.month.toString().padLeft(2, '0')}/${value.year}';
}

class _PrivacyPage extends StatelessWidget {
  const _PrivacyPage({
    required this.settings,
    required this.loading,
    required this.error,
    required this.onAnalyticsChanged,
    required this.onHistoryChanged,
    required this.onFavoritesChanged,
    required this.onExport,
    required this.onDeleteAll,
    required this.onOpenLink,
  });

  final PrivacySettings settings;
  final bool loading;
  final String? error;
  final Future<void> Function(bool) onAnalyticsChanged;
  final Future<void> Function(bool) onHistoryChanged;
  final Future<void> Function(bool) onFavoritesChanged;
  final Future<void> Function() onExport;
  final Future<void> Function() onDeleteAll;
  final Future<void> Function(Uri) onOpenLink;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
        children: [
          const Icon(
            Icons.privacy_tip_outlined,
            size: 30,
            color: Color(0xFF1A73E8),
          ),
          const SizedBox(height: 10),
          Text(
            'ศูนย์ความเป็นส่วนตัว',
            style: Theme.of(context).textTheme.headlineSmall,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          const Text(
            'การเก็บข้อมูลเสริมปิดเป็นค่าเริ่มต้น เลือกอนุญาตแยกแต่ละวัตถุประสงค์ได้ การปฏิเสธไม่กระทบการวางแผนเส้นทาง',
            textAlign: TextAlign.center,
            style: TextStyle(color: Color(0xFF5F6368)),
          ),
          if (loading) ...[
            const SizedBox(height: 14),
            const LinearProgressIndicator(value: 0.35),
          ],
          if (error != null) ...[
            const SizedBox(height: 12),
            _PrivacyMessage(text: error!),
          ],
          const SizedBox(height: 16),
          _PrivacySection(
            title: 'ส่งให้นักพัฒนา',
            children: [
              SwitchListTile(
                key: const Key('analytics-consent-switch'),
                value: settings.analyticsEnabled,
                onChanged: loading ? null : onAnalyticsChanged,
                title: const Text('สถิติการใช้งานแบบไม่ผูกบัญชี'),
                subtitle: const Text(
                  'Firebase Analytics: event การใช้ฟีเจอร์และข้อมูลอุปกรณ์ ไม่ส่งชื่อสถานที่ ข้อความค้นหา หรือพิกัดการเดินทาง',
                ),
                secondary: const Icon(Icons.insights_outlined),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Text(
                  'หมายเหตุ: ไม่ใช่ข้อมูลนิรนามโดยสมบูรณ์ เพราะ Google อาจประมวลผล IP และ app-instance identifier ระหว่างให้บริการ',
                  style: TextStyle(fontSize: 12, color: Color(0xFF5F6368)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _PrivacySection(
            title: 'เก็บเฉพาะในอุปกรณ์',
            children: [
              SwitchListTile(
                key: const Key('history-consent-switch'),
                value: settings.historyEnabled,
                onChanged: loading ? null : onHistoryChanged,
                title: const Text('ประวัติการเดินทาง'),
                subtitle: const Text(
                  'พิกัดและสรุปเส้นทาง • 90 วัน • สูงสุด 100 รายการ',
                ),
                secondary: const Icon(Icons.history_rounded),
              ),
              SwitchListTile(
                key: const Key('favorites-consent-switch'),
                value: settings.favoritesEnabled,
                onChanged: loading ? null : onFavoritesChanged,
                title: const Text('เส้นทางที่บันทึก'),
                subtitle: const Text('เก็บจนกว่าคุณจะลบ • สูงสุด 50 รายการ'),
                secondary: const Icon(Icons.bookmark_outline_rounded),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _PrivacySection(
            title: 'สิทธิและการควบคุม',
            children: [
              ListTile(
                leading: const Icon(Icons.data_object_rounded),
                title: const Text('ส่งออกข้อมูลในเครื่อง'),
                subtitle: const Text(
                  'คัดลอก consent, ประวัติ และรายการบันทึกเป็น JSON',
                ),
                onTap: loading ? null : onExport,
              ),
              ListTile(
                leading: const Icon(
                  Icons.delete_forever_outlined,
                  color: Color(0xFFB3261E),
                ),
                title: const Text('ลบข้อมูลในเครื่องทั้งหมด'),
                subtitle: const Text('ลบประวัติและเส้นทางที่บันทึกทันที'),
                onTap: loading ? null : onDeleteAll,
              ),
            ],
          ),
          const SizedBox(height: 12),
          _PrivacySection(
            title: 'รายละเอียดการประมวลผล',
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text(
                  'ฐานการประมวลผลของข้อมูลเสริม: ความยินยอมที่ให้แยกตามวัตถุประสงค์ ถอนง่ายจากสวิตช์นี้ บริการ OSM/Nominatim/OSRM ใช้ disclosure แยกต่างหาก ข้อมูลไม่ถูกขาย และไม่มีโฆษณาเฉพาะบุคคล\n\nผู้ควบคุมโครงการ: Rot Duam / marknatdev ติดต่อหรือยื่นคำขอเกี่ยวกับข้อมูลผ่าน GitHub Issues ก่อนใช้งานจริงควรให้ผู้เชี่ยวชาญตรวจประกาศนี้ตามเขตอำนาจและนโยบายร้านแอป',
                  style: TextStyle(fontSize: 13, height: 1.45),
                ),
              ),
              Wrap(
                spacing: 4,
                children: [
                  TextButton(
                    onPressed: () =>
                        onOpenLink(Uri.parse('https://www.pdpc.or.th/')),
                    child: const Text('PDPA ไทย'),
                  ),
                  TextButton(
                    onPressed: () => onOpenLink(
                      Uri.parse(
                        'https://commission.europa.eu/law/law-topic/data-protection/data-protection-eu_en',
                      ),
                    ),
                    child: const Text('GDPR'),
                  ),
                  TextButton(
                    onPressed: () => onOpenLink(
                      Uri.parse('https://firebase.google.com/support/privacy'),
                    ),
                    child: const Text('Firebase privacy'),
                  ),
                  TextButton(
                    onPressed: () => onOpenLink(
                      Uri.parse(
                        'https://github.com/marknatdev/Rot-Duam/issues',
                      ),
                    ),
                    child: const Text('ติดต่อผู้ดูแล'),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Text(
                  'เวอร์ชันประกาศ: ${settings.noticeVersion}',
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xFF5F6368),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PrivacySection extends StatelessWidget {
  const _PrivacySection({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: const Color(0xFFE0E3E7)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 2),
          child: Text(
            title,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        ...children,
      ],
    ),
  );
}

class _PrivacyMessage extends StatelessWidget {
  const _PrivacyMessage({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: const Color(0xFFFFF4E5),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Text(text),
  );
}

class _JourneyMap extends StatelessWidget {
  const _JourneyMap({
    required this.controller,
    required this.showBaseMap,
    required this.railNetwork,
    required this.plan,
    required this.origin,
    required this.destination,
    required this.onTap,
    required this.onLongPress,
  });

  final MapController controller;
  final bool showBaseMap;
  final TransitNetwork railNetwork;
  final JourneyPlan? plan;
  final GeoPlace origin;
  final GeoPlace? destination;
  final ValueChanged<LatLng> onTap;
  final ValueChanged<LatLng> onLongPress;

  @override
  Widget build(BuildContext context) {
    return FlutterMap(
      mapController: controller,
      options: MapOptions(
        initialCenter: const LatLng(13.7563, 100.5450),
        initialZoom: 12,
        minZoom: 9,
        maxZoom: 18,
        onTap: (_, point) => onTap(point),
        onLongPress: (_, point) => onLongPress(point),
        interactionOptions: const InteractionOptions(
          flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
        ),
      ),
      children: [
        if (showBaseMap)
          TileLayer(
            urlTemplate: const String.fromEnvironment(
              'ROT_DUAM_TILE_URL',
              defaultValue: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
            ),
            userAgentPackageName: 'com.rotduam.rot_duam',
            maxNativeZoom: 19,
          ),
        PolylineLayer(polylines: _railPolylines()),
        if (plan != null) PolylineLayer(polylines: _journeyPolylines(plan!)),
        MarkerLayer(
          markers: [
            _placeMarker(origin, true),
            if (destination != null) _placeMarker(destination!, false),
          ],
        ),
      ],
    );
  }

  List<Polyline> _railPolylines() {
    final result = <Polyline>[];
    for (final line in railNetwork.lines.values) {
      for (final path in line.paths) {
        result.add(
          Polyline(
            points: path
                .map((id) => railNetwork.stations[id])
                .whereType<Station>()
                .map((station) => LatLng(station.latitude, station.longitude))
                .toList(),
            color: Color(line.colorValue).withValues(alpha: 0.36),
            strokeWidth: 2.5,
          ),
        );
      }
    }
    return result;
  }

  List<Polyline> _journeyPolylines(JourneyPlan plan) {
    final result = <Polyline>[];
    for (final leg in plan.legs) {
      final points = leg.points
          .map((point) => LatLng(point.latitude, point.longitude))
          .toList();
      if (points.length < 2) continue;
      result.add(Polyline(points: points, color: Colors.white, strokeWidth: 9));
      result.add(
        Polyline(
          points: points,
          color: Color(leg.colorValue),
          strokeWidth: leg.mode == JourneyMode.walk ? 4 : 6,
          pattern: leg.mode == JourneyMode.walk
              ? const StrokePattern.dotted()
              : const StrokePattern.solid(),
        ),
      );
    }
    return result;
  }

  Marker _placeMarker(GeoPlace place, bool origin) => Marker(
    point: LatLng(place.latitude, place.longitude),
    width: 46,
    height: 46,
    child: Container(
      decoration: BoxDecoration(
        color: origin ? const Color(0xFF1A73E8) : const Color(0xFFEA4335),
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 4),
        boxShadow: const [
          BoxShadow(
            color: Color(0x35000000),
            blurRadius: 14,
            offset: Offset(0, 5),
          ),
        ],
      ),
      child: Icon(
        origin ? Icons.my_location_rounded : Icons.flag_rounded,
        color: Colors.white,
        size: 20,
      ),
    ),
  );
}

class _DestinationSearchBar extends StatelessWidget {
  const _DestinationSearchBar({
    required this.locatingOrigin,
    required this.locationError,
    required this.onTap,
    required this.onLocationRetry,
  });

  final bool locatingOrigin;
  final String? locationError;
  final VoidCallback onTap;
  final VoidCallback onLocationRetry;

  @override
  Widget build(BuildContext context) {
    final locationStatus = locatingOrigin
        ? const SizedBox(
            key: Key('current-location-progress'),
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : locationError == null
        ? const Tooltip(
            message: 'ใช้ตำแหน่งปัจจุบันเป็นต้นทาง',
            child: Icon(
              Icons.my_location_rounded,
              color: Color(0xFF1A73E8),
              size: 20,
            ),
          )
        : IconButton(
            key: const Key('current-location-retry'),
            tooltip: '$locationError • แตะเพื่อลองใช้ตำแหน่งอีกครั้ง',
            onPressed: onLocationRetry,
            icon: const Icon(Icons.location_off_outlined),
            color: const Color(0xFFB06000),
          );
    return SearchBar(
      key: const Key('destination-search-bar'),
      onTap: onTap,
      hintText: 'ค้นหาปลายทาง',
      leading: const Icon(Icons.search_rounded, color: Color(0xFF1A73E8)),
      trailing: [locationStatus],
      elevation: const WidgetStatePropertyAll(3),
      backgroundColor: const WidgetStatePropertyAll(Colors.white),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 16),
      ),
    );
  }
}

class _SearchCard extends StatelessWidget {
  const _SearchCard({
    required this.origin,
    required this.destination,
    required this.planning,
    required this.compact,
    required this.locatingOrigin,
    required this.locationError,
    required this.onOriginTap,
    required this.onDestinationTap,
    required this.onClearDestination,
    required this.onSearch,
  });

  final GeoPlace origin;
  final GeoPlace destination;
  final bool planning;
  final bool compact;
  final bool locatingOrigin;
  final String? locationError;
  final VoidCallback onOriginTap;
  final VoidCallback onDestinationTap;
  final VoidCallback onClearDestination;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) {
    return Material(
      key: const Key('directions-panel'),
      color: Colors.white,
      elevation: 3,
      shadowColor: const Color(0x30000000),
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: compact
            ? const EdgeInsets.fromLTRB(14, 6, 14, 6)
            : const EdgeInsets.fromLTRB(14, 12, 14, 13),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!compact)
              const Row(
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: Color(0xFFE8F0FE),
                      shape: BoxShape.circle,
                    ),
                    child: SizedBox(
                      width: 40,
                      height: 40,
                      child: Icon(
                        Icons.search_rounded,
                        color: Color(0xFF1A73E8),
                        size: 22,
                      ),
                    ),
                  ),
                  SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'ค้นหาปลายทาง',
                          style: TextStyle(
                            color: Color(0xFF202124),
                            fontSize: 19,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          'เริ่มจากตำแหน่งปัจจุบันของคุณ',
                          style: TextStyle(
                            color: Color(0xFF5F6368),
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            if (!compact) const SizedBox(height: 12),
            Column(
              children: [
                _PlaceField(
                  label: 'จาก',
                  place: origin,
                  color: const Color(0xFF1A73E8),
                  onTap: onOriginTap,
                  trailing: locatingOrigin
                      ? const SizedBox(
                          key: Key('current-location-progress'),
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(
                          Icons.refresh_rounded,
                          size: 19,
                          color: Color(0xFF5F6368),
                        ),
                ),
                if (locationError != null && !compact)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 5, 8, 0),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.location_off_outlined,
                          size: 14,
                          color: Color(0xFFB06000),
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            locationError!,
                            key: const Key('current-location-error'),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Color(0xFF8A4B00),
                              fontSize: 10.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 7),
                _PlaceField(
                  label: 'ไป',
                  place: destination,
                  color: const Color(0xFFEA4335),
                  onTap: onDestinationTap,
                  trailing: IconButton(
                    key: const Key('destination-clear'),
                    tooltip: 'ล้างปลายทาง',
                    onPressed: onClearDestination,
                    style: IconButton.styleFrom(
                      minimumSize: const Size(32, 24),
                      maximumSize: const Size(32, 24),
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: const Icon(
                      Icons.close_rounded,
                      size: 19,
                      color: Color(0xFF5F6368),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    onPressed: planning || locatingOrigin ? null : onSearch,
                    icon: planning || locatingOrigin
                        ? const SizedBox(
                            width: 17,
                            height: 17,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.alt_route_rounded, size: 19),
                    label: Text(
                      locatingOrigin
                          ? 'กำลังหาตำแหน่ง…'
                          : planning
                          ? 'กำลังคำนวณ…'
                          : 'ค้นหาเส้นทาง',
                    ),
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  flex: 2,
                  child: Container(
                    height: 48,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F3F4),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.location_on_outlined,
                          size: 17,
                          color: Color(0xFF5F6368),
                        ),
                        SizedBox(width: 4),
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'ปักจุดบนแผนที่',
                              maxLines: 1,
                              style: TextStyle(
                                color: Color(0xFF3C4043),
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 7),
            const Row(
              children: [
                Icon(
                  Icons.touch_app_rounded,
                  size: 13,
                  color: Color(0xFF86868B),
                ),
                SizedBox(width: 5),
                Expanded(
                  child: Text(
                    'แตะแผนที่เพื่อปักปลายทาง • แตะค้างเพื่อปักอย่างแม่นยำ',
                    style: TextStyle(color: Color(0xFF86868B), fontSize: 10.5),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PlaceField extends StatelessWidget {
  const _PlaceField({
    required this.label,
    required this.place,
    required this.color,
    required this.onTap,
    this.trailing,
  });

  final String label;
  final GeoPlace place;
  final Color color;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFFF1F3F4),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
          child: Row(
            children: [
              Container(
                width: 11,
                height: 11,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 30,
                child: Text(
                  label,
                  style: const TextStyle(
                    color: Color(0xFF5F6368),
                    fontSize: 11,
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      place.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFF202124),
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (place.subtitle != null)
                      Text(
                        place.subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFF5F6368),
                          fontSize: 9.5,
                        ),
                      ),
                  ],
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 8), trailing!],
            ],
          ),
        ),
      ),
    );
  }
}

class _JourneyCard extends StatelessWidget {
  const _JourneyCard({
    required this.scrollController,
    required this.minimized,
    required this.plans,
    required this.selectedIndex,
    required this.loadingBus,
    required this.error,
    required this.onSelected,
  });

  final ScrollController scrollController;
  final bool minimized;
  final List<JourneyPlan> plans;
  final int selectedIndex;
  final bool loadingBus;
  final String? error;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final plan = plans.isEmpty
        ? null
        : plans[selectedIndex.clamp(0, plans.length - 1)];
    return Container(
      key: const Key('route-bottom-sheet'),
      width: double.infinity,
      height: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x26000000),
            blurRadius: 18,
            offset: Offset(0, -3),
          ),
        ],
      ),
      child: plan == null
          ? const Center(child: Text('ยังไม่พบเส้นทางที่เหมาะสม'))
          : ListView(
              controller: scrollController,
              padding: const EdgeInsets.fromLTRB(16, 9, 16, 14),
              children: [
                Container(
                  width: 38,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 9),
                  decoration: BoxDecoration(
                    color: const Color(0xFFDADCE0),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
                if (minimized) ...[
                  Row(
                    children: [
                      const Icon(
                        Icons.keyboard_arrow_up_rounded,
                        color: Color(0xFF1A73E8),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${plan.totalMinutes} นาที • ${plan.totalFare == 0 ? 'ฟรี' : 'ประมาณ ฿${plan.totalFare}'}',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const Text(
                    'ปัดขึ้นเพื่อดูรายละเอียด',
                    style: TextStyle(color: Color(0xFF5F6368), fontSize: 11),
                  ),
                ] else ...[
                  SizedBox(
                    height: 34,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: plans.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 7),
                      itemBuilder: (context, index) {
                        final selected = index == selectedIndex;
                        return ChoiceChip(
                          selected: selected,
                          onSelected: (_) => onSelected(index),
                          label: Text(plans[index].title),
                          labelStyle: TextStyle(
                            color: selected
                                ? const Color(0xFF1967D2)
                                : const Color(0xFF3C4043),
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                          selectedColor: const Color(0xFFE8F0FE),
                          backgroundColor: Colors.white,
                          side: BorderSide(
                            color: selected
                                ? const Color(0xFFAECBFA)
                                : const Color(0xFFDADCE0),
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(999),
                          ),
                          visualDensity: VisualDensity.compact,
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              selectedIndex == 0 ? 'เร็วที่สุด' : plan.title,
                              style: const TextStyle(
                                color: Color(0xFF188038),
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              '${plan.totalMinutes} นาที',
                              style: const TextStyle(
                                color: Color(0xFF202124),
                                fontSize: 29,
                                fontWeight: FontWeight.w700,
                                height: 1.02,
                                letterSpacing: -0.6,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            plan.totalFare == 0
                                ? 'ฟรี'
                                : 'ประมาณ ฿${plan.totalFare}',
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            plan.transferCount == 0
                                ? _distanceLabel(plan.totalDistanceMeters)
                                : 'เปลี่ยน ${plan.transferCount} ครั้ง',
                            style: const TextStyle(
                              color: Color(0xFF6E6E73),
                              fontSize: 10.5,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (loadingBus || error != null) ...[
                    Row(
                      children: [
                        if (loadingBus)
                          const SizedBox(
                            width: 11,
                            height: 11,
                            child: CircularProgressIndicator(strokeWidth: 1.6),
                          )
                        else
                          const Icon(
                            Icons.info_outline_rounded,
                            size: 12,
                            color: Color(0xFF86868B),
                          ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            loadingBus ? 'กำลังโหลดโครงข่ายรถเมล์…' : error!,
                            style: const TextStyle(
                              color: Color(0xFF86868B),
                              fontSize: 9.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 7),
                  ],
                  Column(
                    children: [
                      for (
                        var index = 0;
                        index < plan.legs.length;
                        index++
                      ) ...[
                        if (index > 0) const SizedBox(height: 7),
                        _JourneyLegRow(leg: plan.legs[index]),
                      ],
                    ],
                  ),
                  if (plan.note != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      plan.note!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFF6E6E73),
                        fontSize: 9,
                      ),
                    ),
                  ],
                ],
              ],
            ),
    );
  }

  static String _distanceLabel(double meters) => meters < 1000
      ? '${meters.round()} ม.'
      : '${(meters / 1000).toStringAsFixed(1)} กม.';
}

class _JourneyLegRow extends StatelessWidget {
  const _JourneyLegRow({required this.leg});

  final JourneyLeg leg;

  @override
  Widget build(BuildContext context) {
    final color = Color(leg.colorValue);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 34,
              height: 29,
              decoration: BoxDecoration(
                color: color.withValues(
                  alpha: leg.mode == JourneyMode.walk ? 0.13 : 1,
                ),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(
                _modeIcon(leg.mode),
                color: leg.mode == JourneyMode.walk ? color : Colors.white,
                size: 17,
              ),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _legTitle(leg),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    '${leg.from.name} → ${leg.to.name}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFF6E6E73),
                      fontSize: 10,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Text(
              '${leg.minutes} นาที',
              style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        if (leg.mode == JourneyMode.taxi) ...[
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(left: 43),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 240),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              child: Container(
                key: ValueKey(
                  '${leg.fare}-${leg.distanceMeters.round()}-${leg.minutes}',
                ),
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFE8F0FE),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFAECBFA)),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.payments_outlined,
                      size: 18,
                      color: Color(0xFF1967D2),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'ค่าแท็กซี่ช่วงนี้ประมาณ ฿${leg.fare}',
                            style: const TextStyle(
                              color: Color(0xFF174EA6),
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            '${_distanceLabel(leg.distanceMeters)} • ${leg.minutes} นาที',
                            style: const TextStyle(
                              color: Color(0xFF3C4043),
                              fontSize: 10,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.only(left: 43, top: 5),
            child: Text(
              'ราคามิเตอร์โดยประมาณ • ไม่รวมเวลารถติด ทางด่วน สนามบิน และค่าบริการเพิ่ม',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: Color(0xFF6E6E73), fontSize: 9),
            ),
          ),
        ],
      ],
    );
  }

  static String _legTitle(JourneyLeg leg) => switch (leg.mode) {
    JourneyMode.walk => leg.instruction ?? 'เดิน',
    JourneyMode.bus => 'รถเมล์สาย ${leg.serviceName}',
    JourneyMode.bts => 'BTS · ${leg.serviceName}',
    JourneyMode.mrt => 'MRT · ${leg.serviceName}',
    JourneyMode.srt => 'SRT · ${leg.serviceName}',
    JourneyMode.taxi || JourneyMode.rideHailing => 'แท็กซี่มิเตอร์',
  };

  static IconData _modeIcon(JourneyMode mode) => switch (mode) {
    JourneyMode.walk => Icons.directions_walk_rounded,
    JourneyMode.bus => Icons.directions_bus_rounded,
    JourneyMode.bts ||
    JourneyMode.mrt ||
    JourneyMode.srt => Icons.train_rounded,
    JourneyMode.taxi || JourneyMode.rideHailing => Icons.local_taxi_rounded,
  };

  static String _distanceLabel(double meters) => meters < 1000
      ? '${meters.round()} ม.'
      : '${(meters / 1000).toStringAsFixed(1)} กม.';
}

class _PlaceSearchSheet extends StatefulWidget {
  const _PlaceSearchSheet({required this.geocoder});

  final NominatimService geocoder;

  @override
  State<_PlaceSearchSheet> createState() => _PlaceSearchSheetState();
}

class _PlaceSearchSheetState extends State<_PlaceSearchSheet> {
  final TextEditingController _controller = TextEditingController();
  bool _loading = false;
  int _searchGeneration = 0;
  String? _error;
  List<GeoPlace> _results = _popularPlaces;

  static const _popularPlaces = [
    GeoPlace(
      id: 'victory',
      name: 'อนุสาวรีย์ชัยสมรภูมิ',
      subtitle: 'ราชเทวี กรุงเทพมหานคร',
      latitude: 13.7649,
      longitude: 100.5383,
    ),
    GeoPlace(
      id: 'siam-paragon',
      name: 'สยามพารากอน',
      subtitle: 'ปทุมวัน กรุงเทพมหานคร',
      latitude: 13.7463,
      longitude: 100.5347,
    ),
    GeoPlace(
      id: 'iconsiam',
      name: 'ไอคอนสยาม',
      subtitle: 'คลองสาน กรุงเทพมหานคร',
      latitude: 13.7265,
      longitude: 100.5101,
    ),
    GeoPlace(
      id: 'don-mueang-airport',
      name: 'ท่าอากาศยานดอนเมือง',
      subtitle: 'ดอนเมือง กรุงเทพมหานคร',
      latitude: 13.9126,
      longitude: 100.6068,
    ),
    GeoPlace(
      id: 'wat-arun',
      name: 'วัดอรุณราชวราราม',
      subtitle: 'บางกอกใหญ่ กรุงเทพมหานคร',
      latitude: 13.7437,
      longitude: 100.4889,
    ),
  ];

  Future<void> _search() async {
    final query = _controller.text.trim();
    if (query.length < 2) return;
    final generation = ++_searchGeneration;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await widget.geocoder.search(query);
      if (mounted && generation == _searchGeneration) {
        setState(() => _results = results);
      }
    } catch (_) {
      if (mounted && generation == _searchGeneration) {
        setState(() => _error = 'ค้นหาสถานที่ไม่สำเร็จ ลองใหม่อีกครั้ง');
      }
    } finally {
      if (mounted && generation == _searchGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  void dispose() {
    _searchGeneration++;
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.sizeOf(context).height * 0.82,
      padding: EdgeInsets.fromLTRB(
        18,
        10,
        18,
        MediaQuery.viewInsetsOf(context).bottom + 16,
      ),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
      ),
      child: Column(
        children: [
          Container(
            width: 38,
            height: 4,
            margin: const EdgeInsets.only(bottom: 16),
            decoration: BoxDecoration(
              color: const Color(0xFFD2D2D7),
              borderRadius: BorderRadius.circular(99),
            ),
          ),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'ค้นหาสถานที่ในกรุงเทพฯ',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _controller,
            autofocus: true,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _search(),
            decoration: InputDecoration(
              hintText: 'ชื่อสถานที่ ถนน หรือย่าน',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: IconButton(
                onPressed: _search,
                icon: const Icon(Icons.arrow_forward_rounded),
              ),
              filled: true,
              fillColor: const Color(0xFFF2F2F7),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(15),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          if (_loading) const LinearProgressIndicator(minHeight: 2),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(_error!, style: const TextStyle(color: Colors.red)),
            ),
          const SizedBox(height: 9),
          Expanded(
            child: ListView.separated(
              itemCount: _results.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (_, index) {
                final place = _results[index];
                return ListTile(
                  onTap: () => Navigator.pop(context, place),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 3,
                    vertical: 3,
                  ),
                  leading: const CircleAvatar(
                    backgroundColor: Color(0xFFF2F2F7),
                    child: Icon(Icons.place_rounded, color: Color(0xFF0071E3)),
                  ),
                  title: Text(
                    place.name,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    place.subtitle ?? '',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                );
              },
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Flexible(
                child: Text(
                  'ข้อความค้นหาจะถูกส่งไปยัง Nominatim สาธารณะเมื่อกดค้นหา',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Color(0xFF86868B), fontSize: 9.5),
                ),
              ),
              TextButton(
                onPressed: () => _HomeScreenState._openExternalInfo(
                  Uri.parse(
                    'https://operations.osmfoundation.org/policies/nominatim/',
                  ),
                ),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  minimumSize: const Size(0, 26),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('นโยบาย', style: TextStyle(fontSize: 9.5)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MapAttribution extends StatelessWidget {
  const _MapAttribution();

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(
      color: const Color(0xFF4B4B50),
      fontSize: 8.5,
      decoration: TextDecoration.underline,
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: () => _HomeScreenState._openExternalInfo(
              Uri.parse('https://www.openstreetmap.org/copyright'),
            ),
            child: Text('© OpenStreetMap contributors', style: style),
          ),
          const Text(' • ', style: TextStyle(fontSize: 8.5)),
          InkWell(
            onTap: () => _HomeScreenState._openExternalInfo(
              Uri.parse('https://project-osrm.org/'),
            ),
            child: Text('OSRM', style: style),
          ),
        ],
      ),
    );
  }
}
