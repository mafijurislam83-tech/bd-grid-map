import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const BDGridMapApp());
}

class BDGridMapApp extends StatelessWidget {
  const BDGridMapApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'BD Grid Map',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF141414),
        cardColor: const Color(0xFF1E1E1E),
      ),
      home: const GridHomeScreen(),
    );
  }
}

class GridCoord {
  final String zoneLabel;
  final double easting;
  final double northing;
  const GridCoord(this.zoneLabel, this.easting, this.northing);
}

GridCoord latLonToUtm(double lat, double lon) {
  final int zone = ((lon + 180.0) / 6.0).floor() + 1;
  final String hemi = lat >= 0 ? 'N' : 'S';
  const double a = 6378137.0;
  const double f = 1.0 / 298.257223563;
  const double k0 = 0.9996;
  const double e2 = f * (2.0 - f);
  const double ep2 = e2 / (1.0 - e2);

  final double latRad = lat * math.pi / 180.0;
  final double lonOrigin = (zone - 1) * 6.0 - 180.0 + 3.0;
  final double lonRad = lon * math.pi / 180.0;
  final double lonOriginRad = lonOrigin * math.pi / 180.0;

  final double sinLat = math.sin(latRad);
  final double cosLat = math.cos(latRad);
  final double tanLat = math.tan(latRad);

  final double n = a / math.sqrt(1.0 - e2 * sinLat * sinLat);
  final double t = tanLat * tanLat;
  final double c = ep2 * cosLat * cosLat;
  final double aa = cosLat * (lonRad - lonOriginRad);

  final double m = a *
      ((1.0 - e2 / 4.0 - 3.0 * e2 * e2 / 64.0 - 5.0 * e2 * e2 * e2 / 256.0) *
              latRad -
          (3.0 * e2 / 8.0 + 3.0 * e2 * e2 / 32.0 + 45.0 * e2 * e2 * e2 / 1024.0) *
              math.sin(2.0 * latRad) +
          (15.0 * e2 * e2 / 256.0 + 45.0 * e2 * e2 * e2 / 1024.0) *
              math.sin(4.0 * latRad) -
          (35.0 * e2 * e2 * e2 / 3072.0) * math.sin(6.0 * latRad));

  final double easting = k0 *
          n *
          (aa +
              (1.0 - t + c) * math.pow(aa, 3) / 6.0 +
              (5.0 - 18.0 * t + t * t + 72.0 * c - 58.0 * ep2) *
                  math.pow(aa, 5) /
                  120.0) +
      500000.0;

  double northing = k0 *
      (m +
          n *
              tanLat *
              (aa * aa / 2.0 +
                  (5.0 - t + 9.0 * c + 4.0 * c * c) * math.pow(aa, 4) / 24.0 +
                  (61.0 - 58.0 * t + t * t + 600.0 * c - 330.0 * ep2) *
                      math.pow(aa, 6) /
                      720.0));

  if (lat < 0) {
    northing += 10000000.0;
  }
  return GridCoord('$zone$hemi', easting, northing);
}

class GridHomeScreen extends StatefulWidget {
  const GridHomeScreen({super.key});

  @override
  State<GridHomeScreen> createState() => _GridHomeScreenState();
}

class _GridHomeScreenState extends State<GridHomeScreen> {
  int _tabIndex = 0;
  bool _tracking = false;
  StreamSubscription<Position>? _posSub;
  Timer? _clockTimer;
  DateTime _now = DateTime.now();
  Position? _lastPos;
  String _statusText = 'No GPS Fix';
  String _gridZone = 'IIB';
  String _gridMode = 'Indian Grid (IIB)';
  bool _showGridOverlay = true;
  String _mapLayer = 'Road';
  LatLng? _selectedPin;
  List<dynamic> _bookmarks = const [];

  final MapController _mapController = MapController();
  final TextEditingController _convLatCtrl = TextEditingController(text: '23.064');
  final TextEditingController _convLonCtrl = TextEditingController(text: '91.856');

  @override
  void initState() {
    super.initState();
    _loadBookmarks();
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() => _now = DateTime.now());
      }
    });
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _posSub?.cancel();
    _convLatCtrl.dispose();
    _convLonCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadBookmarks() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final String? raw = prefs.getString('bd_grid_bookmarks');
      if (raw == null || raw.isEmpty) return;
      final dynamic decoded = jsonDecode(raw);
      if (decoded is List && mounted) {
        setState(() => _bookmarks = List<dynamic>.from(decoded));
      }
    } catch (_) {}
  }

  Future<void> _saveBookmark() async {
    final Position? pos = _lastPos;
    if (pos == null) return;
    final GridCoord utm = latLonToUtm(pos.latitude, pos.longitude);
    final Map<String, Object> entry = <String, Object>{
      'time': DateTime.now().toIso8601String(),
      'lat': pos.latitude,
      'lon': pos.longitude,
      'easting': utm.easting.round(),
      'northing': utm.northing.round(),
      'zone': _gridZone,
    };
    final List<dynamic> updated = <dynamic>[entry, ..._bookmarks];
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('bd_grid_bookmarks', jsonEncode(updated));
    if (!mounted) return;
    setState(() => _bookmarks = updated);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Point saved to Bookmarks')),
    );
  }

  Future<void> _toggleTracking() async {
    if (_tracking) {
      await _posSub?.cancel();
      _posSub = null;
      if (mounted) {
        setState(() {
          _tracking = false;
          _statusText = 'Stopped';
        });
      }
      return;
    }

    final bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      if (mounted) setState(() => _statusText = 'Location OFF');
      return;
    }

    LocationPermission perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied ||
        perm == LocationPermission.deniedForever) {
      if (mounted) setState(() => _statusText = 'Permission Denied');
      return;
    }

    if (mounted) {
      setState(() {
        _tracking = true;
        _statusText = 'Acquiring GPS...';
      });
    }

    try {
      final Position initial = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.bestForNavigation,
        ),
      );
      if (mounted) {
        setState(() {
          _lastPos = initial;
          _statusText = 'GPS Locked';
        });
      }
    } catch (_) {}

    await _posSub?.cancel();
    _posSub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: 1,
      ),
    ).listen((Position pos) {
      if (mounted) {
        setState(() {
          _lastPos = pos;
          _statusText = 'GPS Locked';
        });
      }
    });
  }

  String _tileUrl() {
    switch (_mapLayer) {
      case 'Sat':
      case 'Hyb':
        return 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}';
      case 'Trn':
        return 'https://a.tile.opentopomap.org/{z}/{x}/{y}.png';
      default:
        return 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
    }
  }

  @override
  Widget build(BuildContext context) {
    final Position? pos = _lastPos;
    final GridCoord utm = pos != null
        ? latLonToUtm(pos.latitude, pos.longitude)
        : GridCoord(_gridZone, 0, 0);

    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF1A1A1A),
        leadingWidth: 92,
        leading: TextButton.icon(
          onPressed: () => SystemNavigator.pop(),
          icon: const Icon(Icons.close, color: Colors.white70, size: 18),
          label: const Text('Exit', style: TextStyle(color: Colors.white70)),
        ),
        title: Text(
          _tabIndex == 1 ? 'BD Grid Map: Map' : 'BD Grid Map',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
        ),
        centerTitle: true,
        actions: [
          TextButton.icon(
            onPressed: _openSettingsSheet,
            icon: const Icon(Icons.settings, color: Colors.white70, size: 18),
            label: const Text('Settings', style: TextStyle(color: Colors.white70)),
          ),
        ],
      ),
      body: IndexedStack(
        index: _tabIndex,
        children: <Widget>[
          _buildGridTab(pos, utm),
          _buildMapTab(pos),
          _buildShareTab(pos, utm),
          _buildConverterTab(),
          _buildBookmarksTab(),
        ],
      ),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _tabIndex,
        type: BottomNavigationBarType.fixed,
        backgroundColor: const Color(0xFF1A1A1A),
        selectedItemColor: const Color(0xFFE53935),
        unselectedItemColor: Colors.white70,
        onTap: (int i) => setState(() => _tabIndex = i),
        items: const <BottomNavigationBarItem>[
          BottomNavigationBarItem(icon: Icon(Icons.grid_view), label: 'Grid'),
          BottomNavigationBarItem(icon: Icon(Icons.map), label: 'Map'),
          BottomNavigationBarItem(icon: Icon(Icons.share), label: 'Share'),
          BottomNavigationBarItem(icon: Icon(Icons.calculate), label: 'Conv'),
          BottomNavigationBarItem(icon: Icon(Icons.bookmark), label: 'Bookmarks'),
        ],
      ),
    );
  }

  Widget _buildGridTab(Position? pos, GridCoord utm) {
    final String eastRaw =
        pos == null ? '---' : utm.easting.round().toString().padLeft(7, '0');
    final String northRaw =
        pos == null ? '---' : utm.northing.round().toString().padLeft(7, '0');
    final String latStr = pos == null ? '0.00000' : pos.latitude.toStringAsFixed(5);
    final String lonStr =
        pos == null ? '0.00000' : pos.longitude.toStringAsFixed(5);
    final String speedStr =
        pos == null ? '0' : (pos.speed * 3.6).toStringAsFixed(0);
    final String hdgStr = (pos == null || pos.heading < 0)
        ? 'NA°'
        : '${pos.heading.toStringAsFixed(0)}°';
    final String altStr =
        pos == null ? '---' : '${pos.altitude.toStringAsFixed(0)}m';
    final String accStr =
        pos == null ? '---' : '${pos.accuracy.toStringAsFixed(0)}m';

    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
      child: Column(
        children: <Widget>[
          Text(
            _statusText,
            style: TextStyle(
              color: pos != null ? Colors.greenAccent : const Color(0xFFFFB300),
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: GridView.count(
              crossAxisCount: 2,
              childAspectRatio: 1.9,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
              children: <Widget>[
                _coordTile('EASTING', eastRaw),
                _coordTile('NORTHING', northRaw),
                _metricTile('GRID / ZONE', _gridZone,
                    size: 28, weight: FontWeight.w800),
                _metricTile('LAT / LONG', '$latStr\n$lonStr', size: 16),
                _metricTile('SPEED', speedStr, size: 28, weight: FontWeight.w700),
                _metricTile('TIME', _formatDateTime(_now), size: 14),
                _metricTile('GPS HDG', hdgStr, size: 26, weight: FontWeight.w700),
                _metricTile('COMPASS HDG', '---', size: 24),
                _metricTile('ALTITUDE', altStr, size: 26, weight: FontWeight.w700),
                _metricTile('ACCURACY', accStr,
                    size: 26, color: const Color(0xFFFF7043)),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: ElevatedButton(
                  
