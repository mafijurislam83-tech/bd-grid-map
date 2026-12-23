import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const BdGridMapApp());
}

class BdGridMapApp extends StatelessWidget {
  const BdGridMapApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'BD Grid Map',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF121212),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFFD32F2F),
          secondary: Color(0xFFFFB300),
        ),
      ),
      home: const HomeShell(),
    );
  }
}

class UtmResult {
  final int zone;
  final String band;
  final double easting;
  final double northing;
  UtmResult(this.zone, this.band, this.easting, this.northing);
}

UtmResult latLonToUtm(double lat, double lon) {
  const a = 6378137.0;
  const f = 1 / 298.257223563;
  final e2 = 2 * f - f * f;
  final ep2 = e2 / (1 - e2);
  const k0 = 0.9996;

  final zone = ((lon + 180) / 6).floor() + 1;
  final lonOrigin = (zone - 1) * 6 - 180 + 3;
  final latRad = lat * math.pi / 180;
  final lonRad = lon * math.pi / 180;
  final lonOriginRad = lonOrigin * math.pi / 180;

  final n = a / math.sqrt(1 - e2 * math.sin(latRad) * math.sin(latRad));
  final t = math.tan(latRad) * math.tan(latRad);
  final c = ep2 * math.cos(latRad) * math.cos(latRad);
  final A = math.cos(latRad) * (lonRad - lonOriginRad);

  final m = a *
      ((1 - e2 / 4 - 3 * e2 * e2 / 64 - 5 * e2 * e2 * e2 / 256) * latRad -
          (3 * e2 / 8 + 3 * e2 * e2 / 32 + 45 * e2 * e2 * e2 / 1024) *
              math.sin(2 * latRad) +
          (15 * e2 * e2 / 256 + 45 * e2 * e2 * e2 / 1024) *
              math.sin(4 * latRad) -
          (35 * e2 * e2 * e2 / 3072) * math.sin(6 * latRad));

  final easting = k0 *
          n *
          (A +
              (1 - t + c) * math.pow(A, 3) / 6 +
              (5 - 18 * t + t * t + 72 * c - 58 * ep2) * math.pow(A, 5) / 120) +
      500000.0;

  var northing = k0 *
      (m +
          n *
              math.tan(latRad) *
              (A * A / 2 +
                  (5 - t + 9 * c + 4 * c * c) * math.pow(A, 4) / 24 +
                  (61 - 58 * t + t * t + 600 * c - 330 * ep2) *
                      math.pow(A, 6) /
                      720));

  if (lat < 0) northing += 10000000.0;

  const bands = 'CDEFGHJKLMNPQRSTUVWX';
  final bandIdx = ((lat + 80) / 8).floor().clamp(0, bands.length - 1);
  return UtmResult(zone, bands[bandIdx], easting, northing);
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;
  bool _tracking = true;
  Position? _pos;
  double? _compassDeg;
  StreamSubscription<Position>? _posSub;
  StreamSubscription<CompassEvent>? _cmpSub;
  List> _bookmarks = [];

  @override
  void initState() {
    super.initState();
    _loadBookmarks();
    _startTracking();
  }

  Future<void> _loadBookmarks() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('bookmarks');
    if (raw != null) {
      setState(() => _bookmarks = List>.from(jsonDecode(raw)));
    }
  }

  Future<void> _saveCurrentBookmark() async {
    if (_pos == null) return;
    final utm = latLonToUtm(_pos!.latitude, _pos!.longitude);
    final item = {
      'time': DateTime.now().toIso8601String(),
      'lat': _pos!.latitude,
      'lon': _pos!.longitude,
      'easting': utm.easting.round(),
      'northing': utm.northing.round(),
      'zone': '${utm.zone}${utm.band}',
    };
    _bookmarks.insert(0, item);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('bookmarks', jsonEncode(_bookmarks));
    setState(() {});
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('পয়েন্ট Bookmarks-এ সেভ হয়েছে')),
      );
    }
  }

  Future<void> _startTracking() async {
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
      return;
    }

    _posSub?.cancel();
    _posSub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: 1,
      ),
    ).listen((p) => setState(() => _pos = p));

    _cmpSub?.cancel();
    _cmpSub = FlutterCompass.events?.listen((e) {
      if (e.heading != null) {
        setState(() => _compassDeg = (e.heading! + 360) % 360);
      }
    });
    setState(() => _tracking = true);
  }

  void _toggleTracking() {
    if (_tracking) {
      _posSub?.cancel();
      _cmpSub?.cancel();
      setState(() => _tracking = false);
    } else {
      _startTracking();
    }
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _cmpSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      _buildDashboard(),
      _buildMap(),
      _buildBookmarks(),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('BD Grid Map'),
        backgroundColor: const Color(0xFF1C1C1C),
        actions: [
          IconButton(
            icon: const Icon(Icons.copy),
            tooltip: 'Copy Grid',
            onPressed: () {
              if (_pos == null) return;
              final utm = latLonToUtm(_pos!.latitude, _pos!.longitude);
              final txt =
                  'Zone ${utm.zone}${utm.band} | E:${utm.easting.round()} N:${utm.northing.round()} | ${_pos!.latitude.toStringAsFixed(5)}, ${_pos!.longitude.toStringAsFixed(5)}';
              Clipboard.setData(ClipboardData(text: txt));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('কোঅর্ডিনেট কপি হয়েছে')),
              );
            },
          )
        ],
      ),
      body: pages[_tab],
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _tab,
        onTap: (i) => setState(() => _tab = i),
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.grid_on), label: 'Grid'),
          BottomNavigationBarItem(icon: Icon(Icons.map), label: 'Map'),
          BottomNavigationBarItem(icon: Icon(Icons.bookmark), label: 'Saved'),
        ],
      ),
    );
  }

  Widget _buildDashboard() {
    final lat = _pos?.latitude ?? 0;
    final lon = _pos?.longitude ?? 0;
    final utm = latLonToUtm(lat, lon);
    final speedKmh = ((_pos?.speed ?? 0) * 3.6).toStringAsFixed(1);
    final alt = (_pos?.altitude ?? 0).toStringAsFixed(0);
    final acc = (_pos?.accuracy ?? 0).toStringAsFixed(0);
    final hdg = _compassDeg == null ? 'NA°' : '${_compassDeg!.round()}°';

    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        children: [
          Expanded(
            child: GridView.count(
              crossAxisCount: 2,
              childAspectRatio: 1.55,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
              children: [
                _tile('EASTING', '${utm.easting.round()}m', const Color(0xFFFFB300)),
                _tile('NORTHING', '${utm.northing.round()}m', const Color(0xFFFFB300)),
                _tile('UTM ZONE', '${utm.zone}${utm.band}', Colors.white),
                _tile('LAT / LONG', '${lat.toStringAsFixed(5)}\n${lon.toStringAsFixed(5)}', Colors.white),
                _tile('SPEED', '$speedKmh km/h', const Color(0xFFFFB300)),
                _tile('COMPASS HDG', hdg, const Color(0xFFFFB300)),
                _tile('ALTITUDE', '${alt}m', const Color(0xFFFFB300)),
                _tile('ACCURACY', '${acc}m', (_pos?.accuracy ?? 999) > 50 ? Colors.redAccent : Colors.greenAccent),
              ],
            ),
          ),
          Row(
            children: [
              Expanded(
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _tracking ? const Color(0xFFD32F2F) : Colors.green,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: _toggleTracking,
                  child: Text(_tracking ? 'Stop' : 'Start'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF333333),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: _saveCurrentBookmark,
                  child: const Text('Save'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _tile(String label, String value, Color color) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF1F1F1F),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white12),
      ),
      padding: const EdgeInsets.all(10),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(label, style: const TextStyle(fontSize: 12, color: Colors.white70)),
          const SizedBox(height: 6),
          Text(
            value,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: color),
          ),
        ],
      ),
    );
  }

  Widget _buildMap() {
    final center = _pos != null
        ? LatLng(_pos!.latitude, _pos!.longitude)
        : const LatLng(23.188, 91.878);

    return FlutterMap(
      options: MapOptions(initialCenter: center, initialZoom: 12),
      children: [
        TileLayer(
          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
          userAgentPackageName: 'com.example.bd_grid_map',
        ),
        PolylineLayer(polylines: _buildApproxGridLines(center)),
        MarkerLayer(
          markers: [
            Marker(
              point: center,
              width: 40,
              height: 40,
              child: const Icon(Icons.my_location, color: Colors.redAccent, size: 32),
            ),
          ],
        ),
      ],
    );
  }

  List<Polyline> _buildApproxGridLines(LatLng center) {
    const step = 0.09;
    final lines = <Polyline>[];
    final baseLat = (center.latitude / step).floor() * step;
    final baseLon = (center.longitude / step).floor() * step;

    for (var i = -5; i <= 5; i++) {
      final lat = baseLat + i * step;
      lines.add(Polyline(
        points: [LatLng(lat, baseLon - 0.6), LatLng(lat, baseLon + 0.6)],
        color: Colors.red.withValues(alpha: 0.55),
        strokeWidth: 1.5,
      ));
      final lon = baseLon + i * step;
      lines.add(Polyline(
        points: [LatLng(baseLat - 0.6, lon), LatLng(baseLat + 0.6, lon)],
        color: Colors.red.withValues(alpha: 0.55),
        strokeWidth: 1.5,
      ));
    }
    return lines;
  }

  Widget _buildBookmarks() {
    if (_bookmarks.isEmpty) {
      return const Center(child: Text('কোনো পয়েন্ট সেভ করা নেই'));
    }
    return ListView.builder(
      itemCount: _bookmarks.length,
      itemBuilder: (_, i) {
        final b = _bookmarks[i];
        return ListTile(
          leading: const Icon(Icons.location_on, color: Colors.amber),
          title: Text('Zone ${b['zone']} | E:${b['easting']} N:${b['northing']}'),
          subtitle: Text('${(b['lat'] as double).toStringAsFixed(5)}, ${(b['lon'] as double).toStringAsFixed(5)}'),
        );
      },
    );
  }
}
