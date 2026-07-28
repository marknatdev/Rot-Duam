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
import '../services/journey_request_coordinator.dart';
import '../services/nominatim_service.dart';
import '../services/osrm_service.dart';
import '../services/ride_hailing_links.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    this.geocoder,
    this.roadRouter,
    this.busNetworkLoader,
    this.externalServicesAccepted = false,
    this.initialOrigin,
    this.initialDestination,
    this.providerLauncher,
    this.clipboardWriter,
  });

  final NominatimService? geocoder;
  final OsrmService? roadRouter;
  final Future<BusNetwork> Function()? busNetworkLoader;
  final bool externalServicesAccepted;
  final GeoPlace? initialOrigin;
  final GeoPlace? initialDestination;
  final Future<bool> Function(Uri uri)? providerLauncher;
  final Future<void> Function(String text)? clipboardWriter;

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

  late GeoPlace _origin;
  late GeoPlace _destination;
  List<JourneyPlan> _plans = const [];
  int _selectedIndex = 0;
  bool _loadingBus = true;
  bool _planning = false;
  late bool _externalServicesAccepted;
  String? _error;
  String? _busError;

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
    _origin =
        widget.initialOrigin ??
        const GeoPlace(
          id: 'victory-monument',
          name: 'อนุสาวรีย์ชัยสมรภูมิ',
          subtitle: 'ราชเทวี กรุงเทพมหานคร',
          latitude: 13.7649,
          longitude: 100.5383,
        );
    _destination =
        widget.initialDestination ??
        const GeoPlace(
          id: 'siam-paragon',
          name: 'สยามพารากอน',
          subtitle: 'ปทุมวัน กรุงเทพมหานคร',
          latitude: 13.7463,
          longitude: 100.5347,
        );
    _externalServicesAccepted = widget.externalServicesAccepted;
    _geocoder = widget.geocoder ?? NominatimService();
    _roadRouter = widget.roadRouter ?? OsrmService();
    _railNetwork = BangkokNetwork.create();
    _planner = MultimodalPlanner(_railNetwork);
    _plans = _planner.plan(_origin, _destination);
    _loadBusNetwork();
    if (!_externalServicesAccepted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _confirmExternalServices();
      });
    }
  }

  Future<void> _loadBusNetwork() async {
    try {
      final network = await (widget.busNetworkLoader ?? BangkokBusData.load)();
      if (!mounted) return;
      _planner = MultimodalPlanner(
        _railNetwork,
        busPlanner: BusPlanner(network),
      );
      final plans = _planWithRoad(
        _requestCoordinator.roadFor(_origin, _destination),
      );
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
        _busError = 'โหลดข้อมูลรถเมล์ไม่สำเร็จ — ยังใช้รถไฟ เดิน และ Taxi ได้';
      });
    }
  }

  Future<void> _choosePlace({required bool origin}) async {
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
      if (origin) {
        _origin = place;
      } else {
        _destination = place;
      }
      _replanLocal();
    });
  }

  Future<void> _pinPoint(LatLng point) async {
    final choice = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => _PinChoiceSheet(point: point),
    );
    if (choice == null || !mounted) return;
    final place = GeoPlace(
      id: 'pin-${point.latitude}-${point.longitude}',
      name: 'จุดบนแผนที่',
      subtitle:
          '${point.latitude.toStringAsFixed(5)}, ${point.longitude.toStringAsFixed(5)}',
      latitude: point.latitude,
      longitude: point.longitude,
    );
    setState(() {
      if (choice) {
        _origin = place;
      } else {
        _destination = place;
      }
      _replanLocal();
    });
  }

  void _swap() {
    setState(() {
      final oldOrigin = _origin;
      _origin = _destination;
      _destination = oldOrigin;
      _replanLocal();
    });
  }

  void _replanLocal() {
    _requestCoordinator.invalidate();
    _plans = _planner.plan(_origin, _destination);
    _selectedIndex = 0;
    _planning = false;
    _error = null;
    WidgetsBinding.instance.addPostFrameCallback((_) => _fitSelectedPlan());
  }

  Future<void> _calculateRoute() async {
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
          'เมื่อยอมรับ แผนที่จะดาวน์โหลดภาพบริเวณที่เปิดดูจาก OpenStreetMap ซึ่งเปิดเผย IP และพื้นที่แผนที่แก่ผู้ให้บริการ คำค้นหาจะถูกส่งไป Nominatim เมื่อกดค้นหา และพิกัดต้นทาง–ปลายทางอย่างแม่นยำจะถูกส่งไป OSRM เมื่อกดค้นหาเส้นทาง ผู้ให้บริการอาจบันทึก IP และคำขอ กรุณาอย่าใส่ข้อมูลลับหรือที่อยู่ที่ไม่ต้องการส่งออกจากเครื่อง\n\nปุ่ม Grab, Bolt และ LINE MAN จะคัดลอกพิกัดเฉพาะช่วง Taxi ไปยังคลิปบอร์ดและเปิดหน้าทางการของผู้ให้บริการ',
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

  Future<void> _openProvider(RideProvider provider, JourneyLeg taxiLeg) async {
    var copied = false;
    try {
      final tripText = RideHailingLinks.tripText(taxiLeg.from, taxiLeg.to);
      if (widget.clipboardWriter != null) {
        await widget.clipboardWriter!(tripText);
      } else {
        await Clipboard.setData(ClipboardData(text: tripText));
      }
      copied = true;
    } catch (_) {
      copied = false;
    }
    var launched = false;
    try {
      launched = widget.providerLauncher != null
          ? await widget.providerLauncher!(provider.url)
          : await launchUrl(provider.url, mode: LaunchMode.externalApplication);
    } catch (_) {
      launched = false;
    }
    if (!mounted) return;

    final message = switch ((copied, launched)) {
      (true, true) => 'คัดลอกช่วงรถแล้ว กำลังเปิด ${provider.name}',
      (true, false) => 'เปิด ${provider.name} ไม่สำเร็จ แต่คัดลอกช่วงรถแล้ว',
      (false, true) => 'กำลังเปิด ${provider.name} — กรุณากรอกจุดรับ–ส่ง',
      (false, false) => 'เปิด ${provider.name} ไม่สำเร็จ กรุณาลองอีกครั้ง',
    };
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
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
    final viewportHeight = MediaQuery.sizeOf(context).height;
    final routeSheetHeight = (viewportHeight * 0.40)
        .clamp(240.0, 336.0)
        .toDouble();
    final showMapControl = viewportHeight >= 700;
    return Scaffold(
      body: Stack(
        children: [
          _JourneyMap(
            controller: _mapController,
            showBaseMap: _externalServicesAccepted,
            railNetwork: _railNetwork,
            plan: _selectedPlan,
            origin: _origin,
            destination: _destination,
            onLongPress: _pinPoint,
          ),
          if (_externalServicesAccepted)
            Positioned(
              right: 10,
              bottom: routeSheetHeight + 2,
              child: const _MapAttribution(),
            ),
          if (showMapControl)
            Positioned(
              right: 12,
              bottom: routeSheetHeight + 40,
              child: SafeArea(
                top: false,
                child: Material(
                  color: Colors.white,
                  elevation: 3,
                  shadowColor: const Color(0x40000000),
                  shape: const CircleBorder(),
                  child: IconButton(
                    tooltip: 'จัดกึ่งกลางเส้นทาง',
                    onPressed: _fitSelectedPlan,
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
                  child: _SearchCard(
                    origin: _origin,
                    destination: _destination,
                    planning: _planning,
                    onOriginTap: () => _choosePlace(origin: true),
                    onDestinationTap: () => _choosePlace(origin: false),
                    onSwap: _swap,
                    onSearch: _calculateRoute,
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: EdgeInsets.zero,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 600),
                  child: _JourneyCard(
                    maxHeight: routeSheetHeight,
                    plans: _plans,
                    selectedIndex: _selectedIndex,
                    loadingBus: _loadingBus,
                    error: _visibleError,
                    onSelected: _selectPlan,
                    onProviderTap: _openProvider,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _JourneyMap extends StatelessWidget {
  const _JourneyMap({
    required this.controller,
    required this.showBaseMap,
    required this.railNetwork,
    required this.plan,
    required this.origin,
    required this.destination,
    required this.onLongPress,
  });

  final MapController controller;
  final bool showBaseMap;
  final TransitNetwork railNetwork;
  final JourneyPlan? plan;
  final GeoPlace origin;
  final GeoPlace destination;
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
            _placeMarker(destination, false),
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

class _SearchCard extends StatelessWidget {
  const _SearchCard({
    required this.origin,
    required this.destination,
    required this.planning,
    required this.onOriginTap,
    required this.onDestinationTap,
    required this.onSwap,
    required this.onSearch,
  });

  final GeoPlace origin;
  final GeoPlace destination;
  final bool planning;
  final VoidCallback onOriginTap;
  final VoidCallback onDestinationTap;
  final VoidCallback onSwap;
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
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 13),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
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
                      Icons.directions_rounded,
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
                        'วางแผนเส้นทาง',
                        style: TextStyle(
                          color: Color(0xFF202124),
                          fontSize: 19,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        'รถด่วน',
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
            const SizedBox(height: 12),
            Stack(
              alignment: Alignment.centerRight,
              children: [
                Column(
                  children: [
                    _PlaceField(
                      label: 'จาก',
                      place: origin,
                      color: const Color(0xFF1A73E8),
                      onTap: onOriginTap,
                    ),
                    const SizedBox(height: 7),
                    _PlaceField(
                      label: 'ไป',
                      place: destination,
                      color: const Color(0xFFEA4335),
                      onTap: onDestinationTap,
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Material(
                    color: Colors.white,
                    elevation: 1,
                    shape: const CircleBorder(),
                    child: IconButton(
                      tooltip: 'สลับต้นทางและปลายทาง',
                      onPressed: onSwap,
                      icon: const Icon(Icons.swap_vert_rounded),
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
                    onPressed: planning ? null : onSearch,
                    icon: planning
                        ? const SizedBox(
                            width: 17,
                            height: 17,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.alt_route_rounded, size: 19),
                    label: Text(planning ? 'กำลังคำนวณ…' : 'ค้นหาเส้นทาง'),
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
                    'แตะแผนที่ค้างไว้เพื่อเลือกต้นทางหรือปลายทาง',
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
  });

  final String label;
  final GeoPlace place;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFFF1F3F4),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(13, 9, 56, 9),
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
            ],
          ),
        ),
      ),
    );
  }
}

class _JourneyCard extends StatelessWidget {
  const _JourneyCard({
    required this.maxHeight,
    required this.plans,
    required this.selectedIndex,
    required this.loadingBus,
    required this.error,
    required this.onSelected,
    required this.onProviderTap,
  });

  final double maxHeight;
  final List<JourneyPlan> plans;
  final int selectedIndex;
  final bool loadingBus;
  final String? error;
  final ValueChanged<int> onSelected;
  final void Function(RideProvider provider, JourneyLeg taxiLeg) onProviderTap;

  @override
  Widget build(BuildContext context) {
    final plan = plans.isEmpty
        ? null
        : plans[selectedIndex.clamp(0, plans.length - 1)];
    return Container(
      key: const Key('route-bottom-sheet'),
      width: double.infinity,
      constraints: BoxConstraints(maxHeight: maxHeight),
      padding: const EdgeInsets.fromLTRB(16, 9, 16, 14),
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
          : Column(
              mainAxisSize: MainAxisSize.min,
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
                Flexible(
                  child: ListView.separated(
                    padding: EdgeInsets.zero,
                    shrinkWrap: true,
                    itemCount: plan.legs.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 7),
                    itemBuilder: (_, index) => _JourneyLegRow(
                      leg: plan.legs[index],
                      onProviderTap: onProviderTap,
                    ),
                  ),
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
                if (loadingBus || error != null) ...[
                  const SizedBox(height: 7),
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
  const _JourneyLegRow({required this.leg, required this.onProviderTap});

  final JourneyLeg leg;
  final void Function(RideProvider provider, JourneyLeg taxiLeg) onProviderTap;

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
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.only(left: 43),
            child: Row(
              children: [
                ...RideHailingLinks.providers.map(
                  (provider) => Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(right: 5),
                      child: _ProviderButton(
                        provider: provider,
                        onTap: () => onProviderTap(provider, leg),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.only(left: 43, top: 4),
            child: Text(
              'Taxi ฿35 รถเล็ก / ฿40 รถใหญ่โดยประมาณ • ไม่รวมรถติด ทางด่วน สนามบิน และ surge',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: Color(0xFF86868B), fontSize: 8.5),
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
    JourneyMode.taxi => 'Taxi / เรียกรถ',
    JourneyMode.rideHailing => 'เรียกรถผ่านแอป',
  };

  static IconData _modeIcon(JourneyMode mode) => switch (mode) {
    JourneyMode.walk => Icons.directions_walk_rounded,
    JourneyMode.bus => Icons.directions_bus_rounded,
    JourneyMode.bts ||
    JourneyMode.mrt ||
    JourneyMode.srt => Icons.train_rounded,
    JourneyMode.taxi || JourneyMode.rideHailing => Icons.local_taxi_rounded,
  };
}

class _ProviderButton extends StatelessWidget {
  const _ProviderButton({required this.provider, required this.onTap});

  final RideProvider provider;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 30,
      child: FilledButton(
        onPressed: onTap,
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 5),
          backgroundColor: Color(provider.colorValue),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        ),
        child: Text(
          provider.name,
          maxLines: 1,
          style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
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

class _PinChoiceSheet extends StatelessWidget {
  const _PinChoiceSheet({required this.point});

  final LatLng point;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 24),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 38,
              height: 4,
              margin: const EdgeInsets.only(bottom: 14),
              decoration: BoxDecoration(
                color: const Color(0xFFD2D2D7),
                borderRadius: BorderRadius.circular(99),
              ),
            ),
            const Text(
              'ใช้จุดนี้เป็น…',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(
              '${point.latitude.toStringAsFixed(5)}, ${point.longitude.toStringAsFixed(5)}',
              style: const TextStyle(color: Color(0xFF86868B)),
            ),
            const SizedBox(height: 15),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: () => Navigator.pop(context, true),
                    icon: const Icon(Icons.my_location_rounded),
                    label: const Text('ต้นทาง'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => Navigator.pop(context, false),
                    icon: const Icon(Icons.flag_rounded),
                    label: const Text('ปลายทาง'),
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
