import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../data/bangkok_network.dart';
import '../domain/route_planner.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final MapController _mapController = MapController();
  late final TransitNetwork _network;
  late final RoutePlanner _planner;
  late Station _origin;
  late Station _destination;
  RoutePlan? _route;

  @override
  void initState() {
    super.initState();
    _network = BangkokNetwork.create();
    _planner = RoutePlanner(_network);
    _origin = _network.stations['siam']!;
    _destination = _network.stations['asok-sukhumvit']!;
    _route = _planner.findFastestRoute(_origin.id, _destination.id);
  }

  Future<void> _selectStation({required bool isOrigin}) async {
    final station = await showModalBottomSheet<Station>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _StationPicker(network: _network),
    );
    if (station == null || !mounted) return;
    setState(() {
      if (isOrigin) {
        _origin = station;
      } else {
        _destination = station;
      }
      _route = null;
    });
  }

  void _swapStations() {
    setState(() {
      final oldOrigin = _origin;
      _origin = _destination;
      _destination = oldOrigin;
      _route = null;
    });
  }

  void _findRoute() {
    final route = _planner.findFastestRoute(_origin.id, _destination.id);
    setState(() => _route = route);
    if (route == null || route.stationPath.length < 2) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _mapController.fitCamera(
        CameraFit.coordinates(
          coordinates: route.stationPath
              .map((station) => LatLng(station.latitude, station.longitude))
              .toList(),
          padding: const EdgeInsets.fromLTRB(54, 260, 54, 330),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final route = _route;
    return Scaffold(
      body: Stack(
        children: [
          _RailMap(controller: _mapController, network: _network, route: route),
          const Positioned(right: 12, bottom: 286, child: _MapAttribution()),
          SafeArea(
            bottom: false,
            child: Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 580),
                  child: _PlannerCard(
                    origin: _origin,
                    destination: _destination,
                    onOriginTap: () => _selectStation(isOrigin: true),
                    onDestinationTap: () => _selectStation(isOrigin: false),
                    onSwap: _swapStations,
                    onSearch: _findRoute,
                  ),
                ),
              ),
            ),
          ),
          if (route != null)
            SafeArea(
              top: false,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 580),
                    child: _RouteCard(route: route),
                  ),
                ),
              ),
            )
          else
            SafeArea(
              top: false,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 580),
                    child: const _EmptyRouteCard(),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _RailMap extends StatelessWidget {
  const _RailMap({
    required this.controller,
    required this.network,
    required this.route,
  });

  final MapController controller;
  final TransitNetwork network;
  final RoutePlan? route;

  @override
  Widget build(BuildContext context) {
    return FlutterMap(
      mapController: controller,
      options: const MapOptions(
        initialCenter: LatLng(13.7563, 100.5450),
        initialZoom: 11.5,
        minZoom: 9,
        maxZoom: 18,
        interactionOptions: InteractionOptions(
          flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
        ),
      ),
      children: [
        TileLayer(
          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
          userAgentPackageName: 'com.rotduam.rot_duam',
          maxNativeZoom: 19,
        ),
        PolylineLayer(polylines: _networkPolylines()),
        if (route != null) PolylineLayer(polylines: _routePolylines(route!)),
        if (route != null)
          MarkerLayer(
            markers: [
              _marker(route!.origin, true),
              _marker(route!.destination, false),
            ],
          ),
      ],
    );
  }

  List<Polyline> _networkPolylines() {
    final polylines = <Polyline>[];
    for (final line in network.lines.values) {
      for (final path in line.paths) {
        final points = path
            .map((id) => network.stations[id])
            .whereType<Station>()
            .map((station) => LatLng(station.latitude, station.longitude))
            .toList();
        polylines.add(
          Polyline(
            points: points,
            color: Color(line.colorValue).withValues(alpha: 0.58),
            strokeWidth: 3.2,
          ),
        );
      }
    }
    return polylines;
  }

  List<Polyline> _routePolylines(RoutePlan route) {
    final polylines = <Polyline>[];
    for (final leg in route.legs) {
      final points = leg.stations
          .map((station) => LatLng(station.latitude, station.longitude))
          .toList();
      polylines.add(
        Polyline(points: points, color: Colors.white, strokeWidth: 10),
      );
      polylines.add(
        Polyline(
          points: points,
          color: Color(leg.line.colorValue),
          strokeWidth: 6,
        ),
      );
    }
    return polylines;
  }

  Marker _marker(Station station, bool origin) {
    return Marker(
      point: LatLng(station.latitude, station.longitude),
      width: 42,
      height: 42,
      child: Container(
        decoration: BoxDecoration(
          color: origin ? const Color(0xFF1D1D1F) : const Color(0xFF0071E3),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 4),
          boxShadow: const [
            BoxShadow(
              color: Color(0x33000000),
              blurRadius: 12,
              offset: Offset(0, 5),
            ),
          ],
        ),
        alignment: Alignment.center,
        child: Icon(
          origin ? Icons.trip_origin_rounded : Icons.flag_rounded,
          size: 19,
          color: Colors.white,
        ),
      ),
    );
  }
}

class _PlannerCard extends StatelessWidget {
  const _PlannerCard({
    required this.origin,
    required this.destination,
    required this.onOriginTap,
    required this.onDestinationTap,
    required this.onSwap,
    required this.onSearch,
  });

  final Station origin;
  final Station destination;
  final VoidCallback onOriginTap;
  final VoidCallback onDestinationTap;
  final VoidCallback onSwap;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(28),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: Container(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.9),
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: Colors.white.withValues(alpha: 0.7)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x26000000),
                blurRadius: 30,
                offset: Offset(0, 10),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: const BoxDecoration(
                      color: Color(0xFF1D1D1F),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.arrow_outward_rounded,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'รถด่วน',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const Text(
                          'BANGKOK RAIL, SIMPLIFIED',
                          style: TextStyle(
                            color: Color(0xFF86868B),
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.8,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF5F5F7),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: const Row(
                      children: [
                        Icon(Icons.circle, size: 7, color: Color(0xFF34C759)),
                        SizedBox(width: 5),
                        Text(
                          'ข้อมูลออฟไลน์',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                'ไปที่ไหนดี?',
                style: Theme.of(context).textTheme.displaySmall,
              ),
              const SizedBox(height: 4),
              const Text(
                'ค้นหาเส้นทางรถไฟที่เร็วที่สุด พร้อมค่าโดยสารประมาณการ',
                style: TextStyle(color: Color(0xFF6E6E73), fontSize: 13),
              ),
              const SizedBox(height: 15),
              Stack(
                alignment: Alignment.centerRight,
                children: [
                  Column(
                    children: [
                      _StationField(
                        label: 'จาก',
                        station: origin,
                        dotColor: const Color(0xFF1D1D1F),
                        onTap: onOriginTap,
                      ),
                      const SizedBox(height: 8),
                      _StationField(
                        label: 'ไป',
                        station: destination,
                        dotColor: const Color(0xFF0071E3),
                        onTap: onDestinationTap,
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: Material(
                      color: Colors.white,
                      elevation: 2,
                      shadowColor: const Color(0x22000000),
                      shape: const CircleBorder(),
                      child: IconButton(
                        tooltip: 'สลับต้นทางและปลายทาง',
                        onPressed: onSwap,
                        icon: const Icon(Icons.swap_vert_rounded, size: 22),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: onSearch,
                icon: const Icon(Icons.route_rounded, size: 20),
                label: const Text('ค้นหาเส้นทาง'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StationField extends StatelessWidget {
  const _StationField({
    required this.label,
    required this.station,
    required this.dotColor,
    required this.onTap,
  });

  final String label;
  final Station station;
  final Color dotColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFFF5F5F7),
      borderRadius: BorderRadius.circular(15),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(15),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(
            children: [
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: dotColor,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2),
                  boxShadow: const [
                    BoxShadow(color: Color(0x22000000), blurRadius: 4),
                  ],
                ),
              ),
              const SizedBox(width: 11),
              SizedBox(
                width: 32,
                child: Text(
                  label,
                  style: const TextStyle(
                    color: Color(0xFF86868B),
                    fontSize: 12,
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  station.nameThai,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 54),
            ],
          ),
        ),
      ),
    );
  }
}

class _RouteCard extends StatelessWidget {
  const _RouteCard({required this.route});

  final RoutePlan route;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxHeight: 264),
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.97),
        borderRadius: BorderRadius.circular(28),
        boxShadow: const [
          BoxShadow(
            color: Color(0x30000000),
            blurRadius: 34,
            offset: Offset(0, 12),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 38,
            height: 4,
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(
              color: const Color(0xFFD2D2D7),
              borderRadius: BorderRadius.circular(999),
            ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'เร็วที่สุด',
                      style: TextStyle(
                        color: Color(0xFF34C759),
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      '${route.totalMinutes} นาที',
                      style: const TextStyle(
                        color: Color(0xFF1D1D1F),
                        fontSize: 32,
                        fontWeight: FontWeight.w700,
                        height: 1.05,
                        letterSpacing: -0.7,
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    'ประมาณ ฿${route.totalFare}',
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    route.transferCount == 0
                        ? 'ไม่ต้องเปลี่ยนสาย'
                        : 'เปลี่ยน ${route.transferCount} ครั้ง',
                    style: const TextStyle(
                      color: Color(0xFF6E6E73),
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 13),
          Flexible(
            child: ListView.separated(
              padding: EdgeInsets.zero,
              shrinkWrap: true,
              itemCount: route.legs.length,
              separatorBuilder: (_, _) => const SizedBox(height: 9),
              itemBuilder: (context, index) => _LegRow(leg: route.legs[index]),
            ),
          ),
          const SizedBox(height: 10),
          const Row(
            children: [
              Icon(
                Icons.info_outline_rounded,
                size: 14,
                color: Color(0xFF86868B),
              ),
              SizedBox(width: 6),
              Expanded(
                child: Text(
                  'เวลาและค่าโดยสารเป็นค่าประมาณ โปรดตรวจสอบกับผู้ให้บริการก่อนเดินทาง',
                  style: TextStyle(color: Color(0xFF86868B), fontSize: 10.5),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LegRow extends StatelessWidget {
  const _LegRow({required this.leg});

  final RouteLeg leg;

  @override
  Widget build(BuildContext context) {
    final color = Color(leg.line.colorValue);
    return Row(
      children: [
        Container(
          width: 38,
          height: 30,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(9),
          ),
          alignment: Alignment.center,
          child: Text(
            leg.line.operator.name.toUpperCase(),
            style: TextStyle(
              color: leg.line.id == 'mrt-yellow' ? Colors.black : Colors.white,
              fontSize: 9,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                leg.line.shortName,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                '${leg.from.nameThai} → ${leg.to.nameThai}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Color(0xFF6E6E73),
                  fontSize: 11.5,
                ),
              ),
            ],
          ),
        ),
        Text(
          '${leg.stopCount} สถานี',
          style: const TextStyle(color: Color(0xFF6E6E73), fontSize: 11),
        ),
      ],
    );
  }
}

class _EmptyRouteCard extends StatelessWidget {
  const _EmptyRouteCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(26),
        boxShadow: const [BoxShadow(color: Color(0x22000000), blurRadius: 24)],
      ),
      child: const Row(
        children: [
          Icon(Icons.touch_app_rounded, color: Color(0xFF0071E3)),
          SizedBox(width: 12),
          Expanded(child: Text('เลือกต้นทางและปลายทาง แล้วแตะ “ค้นหาเส้นทาง”')),
        ],
      ),
    );
  }
}

class _MapAttribution extends StatelessWidget {
  const _MapAttribution();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(7),
      ),
      child: const Text(
        '© OpenStreetMap',
        style: TextStyle(color: Color(0xFF6E6E73), fontSize: 9),
      ),
    );
  }
}

class _StationPicker extends StatefulWidget {
  const _StationPicker({required this.network});

  final TransitNetwork network;

  @override
  State<_StationPicker> createState() => _StationPickerState();
}

class _StationPickerState extends State<_StationPicker> {
  final _controller = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final all = widget.network.stations.values.toList()
      ..sort((a, b) => a.nameThai.compareTo(b.nameThai));
    final stations = _query.trim().isEmpty
        ? all
        : widget.network.searchStations(_query);
    return FractionallySizedBox(
      heightFactor: 0.86,
      child: Container(
        decoration: const BoxDecoration(
          color: Color(0xFFF5F5F7),
          borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              Container(
                width: 38,
                height: 4,
                margin: const EdgeInsets.symmetric(vertical: 11),
                decoration: BoxDecoration(
                  color: const Color(0xFFD2D2D7),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 2, 20, 13),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'เลือกสถานี',
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('ปิด'),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextField(
                  controller: _controller,
                  autofocus: true,
                  onChanged: (value) => setState(() => _query = value),
                  decoration: InputDecoration(
                    hintText: 'ชื่อสถานี ไทย / English / รหัสสถานี',
                    prefixIcon: const Icon(Icons.search_rounded),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            onPressed: () {
                              _controller.clear();
                              setState(() => _query = '');
                            },
                            icon: const Icon(Icons.cancel_rounded),
                          ),
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(
                      borderSide: BorderSide.none,
                      borderRadius: BorderRadius.circular(15),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: stations.isEmpty
                    ? const Center(child: Text('ไม่พบสถานีที่ค้นหา'))
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                        itemCount: stations.length,
                        separatorBuilder: (_, _) =>
                            const Divider(height: 1, indent: 60),
                        itemBuilder: (context, index) {
                          final station = stations[index];
                          return ListTile(
                            onTap: () => Navigator.pop(context, station),
                            leading: _LineDots(
                              lineIds: station.lineIds,
                              network: widget.network,
                            ),
                            title: Text(
                              station.nameThai,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: Text(
                              '${station.nameEnglish} · ${station.code}',
                            ),
                            trailing: const Icon(Icons.chevron_right_rounded),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LineDots extends StatelessWidget {
  const _LineDots({required this.lineIds, required this.network});

  final Set<String> lineIds;
  final TransitNetwork network;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 38,
      child: Wrap(
        spacing: 3,
        runSpacing: 3,
        children: lineIds
            .map(
              (id) => Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  color: Color(network.lines[id]!.colorValue),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2),
                ),
              ),
            )
            .toList(),
      ),
    );
  }
}
