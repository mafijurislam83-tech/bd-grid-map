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
        scaffoldBackgroundColor: const Color(0xFF121212),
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
  GridCoord(this.zoneLabel, this.easting, this.northing);
}

/// Approximate UTM / Grid projection for quick field reference
GridCoord latLonToUtm(double lat, double lon) {
  final zone = ((lon + 180) / 6).floor() + 1;
  final hemi = lat >= 0 ? 'N' : 'S';
  const a = 6378137.0;
  const f = 1 / 298.257223563;
  const k0 = 0.9996;
  final e2 = f * (2 - f);
  final ep2 = e2 / (1 - e2);

  final latRad = lat * math.pi / 180;
  final lonOrigin = (zone - 1) * 6 - 180 + 3;
  final lonRad = lon * math.pi / 180;
  final lonOriginRad = lonOrigin * math.pi / 180;

  final n = a / math.sqrt(1 - e2 * math.sin(latRad) * math.sin(latRad));
  final t = math.tan(latRad) * math.tan(latRad);
  final c = ep2 * math.cos(latRad) * math.cos(latRad);
  final aa = math.cos(latRad) * (lonRad - lonOriginRad);

  final m = a *
      ((1 - e2 / 4 - 3 * e2 * e2 / 64 - 5 * e2 * e2 * e2 / 256) * latRad -
          (3 * e2 / 8 + 3 * e2 * e2 / 32 + 45 * e2 * e2 * e2 / 1024) *
              math.sin(2 * latRad) +
          (15 * e2 * e2 / 256 + 45 * e2 * e2 * e2 / 1024) *
              math.sin(4 * latRad) -
          (35 * e2 * e2 * e2 / 3072) * math.sin(6 * latRad));

  final easting = k0 *
          n *
          (aa +
              (1 - t + c) * math.pow(aa, 3) / 6 +
              (5 - 18 * t + t * t + 72 * c - 58 * ep2) *
                  math.pow(aa, 5) /
                  120) +
      500000.0;

  var northing = k0 *
      (m +
          n *
              math.tan(latRad) *
              (aa * aa / 2 +
                  (5 - t + 9 * c + 4 * c * c) * math.pow(aa, 4) / 24 +
                  (61 - 58 * t + t * t + 600 * c - 330 * ep2) *
                      math.pow(aa, 6) /
                      720));

  if (lat < 0) northing += 10000000.0;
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
  Position? _lastPos;
  String _statusText = 'No GPS Fix';
  String _gridMode = 'Indian Grid (IIB)';
  bool _showGridOverlay = true;
  String _mapLayer = 'Road';
  LatLng? _selectedPin;
  List> _bookmarks = [];

  final MapController _mapController = MapController();

  @override
  void initState() {
    super.initState();
    _loadBookmarks();
  }

  @override
  void dispose() {
    _posSub?.cancel();
    super.dispose();
  }

  Future<void> _loadBookmarks() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('bd_grid_bookmarks');
    if (raw != null) {
      final decoded = jsonDecode(raw) as List<dynamic>;
      setState(() {
        _bookmarks = decoded
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      });
    }
  }

  Future<void> _saveBookmark() async {
    final pos = _lastPos;
    if (pos == null) return;
    final utm = latLonToUtm(pos.latitude, pos.longitude);
    final entry = {
      'time': DateTime.now().toIso8601String(),
      'lat': pos.latitude,
      'lon': pos.longitude,
      'easting': utm.easting.round(),
      'northing': utm.northing.round(),
      'zone': _gridMode,
    };
    _bookmarks.insert(0, entry);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('bd_grid_bookmarks', jsonEncode(_bookmarks));
    setState(() {});
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Point saved to Bookmarks')),
      );
    }
  }

  Future<void> _toggleTracking() async {
    if (_tracking) {
      await _posSub?.cancel();
      setState(() {
        _tracking = false;
        _statusText = 'Stopped';
      });
      return;
    }

    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      setState(() => _statusText = 'Location OFF');
      return;
    }

    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied ||
        perm == LocationPermission.deniedForever) {
      setState(() => _statusText = 'Permission Denied');
      return;
    }

    setState(() {
      _tracking = true;
      _statusText = 'Acquiring GPS...';
    });

    _posSub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: 1,
      ),
    ).listen((pos) {
      setState(() {
        _lastPos = pos;
        _statusText = 'GPS Locked';
      });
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
    final pos = _lastPos;
    final utm = pos != null
        ? latLonToUtm(pos.latitude, pos.longitude)
        : GridCoord('IIB', 0, 0);

    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF1A
