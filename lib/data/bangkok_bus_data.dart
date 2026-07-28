import 'dart:convert';

import 'package:flutter/services.dart';

import '../domain/bus_planner.dart';

abstract final class BangkokBusData {
  static Future<BusNetwork> load() async {
    final source = await rootBundle.loadString(
      'assets/bangkok_bus_network.json',
    );
    return BusNetwork.fromJson(jsonDecode(source) as Map<String, dynamic>);
  }
}
