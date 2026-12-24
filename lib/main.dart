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
  bool _locating = false;
  StreamSubscription<Position>? _posSub;
  Timer? _clockTimer;
  DateTime _now = DateTime.now();
  Position? _lastPos;
  String _statusText = 'No GPS Fix';
  String _gridZone = 'IIB';
  String _gridMode = 'Indian Grid (IIB)';
  bool _showGridOverlay = true;
  bool _fullScreenMap = false;
  String _mapLayer = 'Road';
  LatLng _mapCenter = const LatLng(23.064, 91.856);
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

  Future<bool> _ensureLocationPermission() async {
    final bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      if (mounted) setState(() => _statusText = 'Location OFF');
      return false;
    }

    LocationPermission perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied ||
        perm == LocationPermission.deniedForever) {
      if (mounted) setState(() => _statusText = 'Permission Denied');
      return false;
    }
    return true;
  }

  Future<void> _locateMe({bool moveMap = true}) async {
    if (_locating) return;
    setState(() => _locating = true);
    try {
      final bool ok = await _ensureLocationPermission();
      if (!ok) return;

      Position? pos = await Geolocator.getLastKnownPosition();
      if (pos != null && mounted) {
        setState(() {
          _lastPos = pos;
          _statusText = 'GPS Locked';
        });
        if (moveMap) {
          final LatLng target = LatLng(pos.latitude, pos.longitude);
          _mapCenter = target;
          _mapController.move(target, 15.0);
        }
      }

      pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 12),
        ),
      );
      if (mounted) {
        setState(() {
          _lastPos = pos;
          _statusText = 'GPS Locked';
        });
        if (moveMap) {
          final LatLng target = LatLng(pos.latitude, pos.longitude);
          _mapCenter = target;
          _mapController.move(target, 15.5);
        }
      }
    } catch (_) {
      if (mounted && _lastPos == null) {
        setState(() => _statusText = 'GPS Timeout - Try Outdoors');
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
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

    final bool ok = await _ensureLocationPermission();
    if (!ok) return;

    if (mounted) {
      setState(() {
        _tracking = true;
        _statusText = 'Acquiring GPS...';
      });
    }

    await _locateMe(moveMap: false);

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
        return 'https://tile.opentopomap.org/{z}/{x}/{y}.png';
      default:
        return 'https://basemaps.cartocdn.com/dark_all/{z}/{x}/{y}.png';
    }
  }

  @override
  Widget build(BuildContext context) {
    final Position? pos = _lastPos;
    final GridCoord utm = pos != null
        ? latLonToUtm(pos.latitude, pos.longitude)
        : GridCoord(_gridZone, 0, 0);

    final bool hideChrome = _tabIndex == 1 && _fullScreenMap;

    return Scaffold(
      appBar: hideChrome
          ? null
          : AppBar(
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
      bottomNavigationBar: hideChrome
          ? null
          : BottomNavigationBar(
              currentIndex: _tabIndex,
              type: BottomNavigationBarType.fixed,
              backgroundColor: const Color(0xFF1A1A1A),
              selectedItemColor: const Color(0xFFE53935),
              unselectedItemColor: Colors.white70,
              onTap: (int i) {
                setState(() => _tabIndex = i);
                if (i == 1 && _lastPos == null) {
                  _locateMe(moveMap: true);
                }
              },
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
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _tracking
                        ? const Color(0xFFD32F2F)
                        : const Color(0xFF2E7D32),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: _toggleTracking,
                  child: Text(
                    _tracking ? 'Stop' : 'Start',
                    style: const TextStyle(fontSize: 18, color: Colors.white),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2A2A2A),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: pos == null ? null : _saveBookmark,
                  child: const Text(
                    'Save',
                    style: TextStyle(fontSize: 18, color: Colors.white),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _coordTile(String label, String raw) {
    Widget valueWidget;
    if (raw == '---' || raw.length < 7) {
      valueWidget = const Text(
        '---',
        style: TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.bold,
          color: Color(0xFFFFB300),
        ),
      );
    } else {
      final String prefix = raw.substring(0, 2);
      final String core = raw.substring(2, 5);
      final String suffix = raw.substring(5);
      valueWidget = RichText(
        text: TextSpan(
          style: const TextStyle(
              color: Color(0xFFFFB300), fontWeight: FontWeight.bold),
          children: <TextSpan>[
            TextSpan(text: prefix, style: const TextStyle(fontSize: 15)),
            TextSpan(text: core, style: const TextStyle(fontSize: 30)),
            TextSpan(text: suffix, style: const TextStyle(fontSize: 15)),
          ],
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E1E),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white12),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Text(
            label,
            style: const TextStyle(
                fontSize: 12, color: Color(0xFFFFB300), letterSpacing: 0.6),
          ),
          const SizedBox(height: 4),
          valueWidget,
        ],
      ),
    );
  }

  Widget _metricTile(
    String label,
    String value, {
    double size = 18,
    FontWeight weight = FontWeight.w600,
    Color color = const Color(0xFFFFB300),
  }) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E1E),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white12),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Text(
            label,
            style: const TextStyle(
                fontSize: 12, color: Color(0xFFFFB300), letterSpacing: 0.5),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: size, fontWeight: weight, color: color),
          ),
        ],
      ),
    );
  }

  Widget _buildMapTab(Position? pos) {
    final LatLng initial =
        pos != null ? LatLng(pos.latitude, pos.longitude) : _mapCenter;

    return Column(
      children: <Widget>[
        Expanded(
          child: Stack(
            children: <Widget>[
              FlutterMap(
                mapController: _mapController,
                options: MapOptions(
                  initialCenter: initial,
                  initialZoom: 14,
                  onPositionChanged: (MapCamera cam, bool hasGesture) {
                    if (hasGesture) {
                      _mapCenter = cam.center;
                    }
                  },
                  onTap: (_, LatLng latlng) =>
                      setState(() => _selectedPin = latlng),
                ),
                children: <Widget>[
                  TileLayer(
                    urlTemplate: _tileUrl(),
                    userAgentPackageName: 'com.mafijur.bdgridmap',
                  ),
                  if (_showGridOverlay) _buildGridLinesLayer(_mapCenter),
                  if (_showGridOverlay) _buildGridLabelsLayer(_mapCenter),
                  MarkerLayer(
                    markers: <Marker>[
                      if (pos != null)
                        Marker(
                          point: LatLng(pos.latitude, pos.longitude),
                          width: 40,
                          height: 40,
                          child: const Icon(Icons.location_pin,
                              color: Colors.redAccent, size: 40),
                        ),
                      if (_selectedPin != null)
                        Marker(
                          point: _selectedPin!,
                          width: 38,
                          height: 38,
                          child: const Icon(Icons.location_pin,
                              color: Colors.lightBlueAccent, size: 38),
                        ),
                    ],
                  ),
                ],
              ),
              if (_showGridOverlay)
                Positioned(
                  top: 10,
                  left: 10,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      'Grid: India $_gridZone\n1 SQ = 1km',
                      style: const TextStyle(
                        color: Color(0xFFFFB300),
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              if (_selectedPin != null)
                Positioned(
                  top: 10,
                  right: 10,
                  child: _buildPinInfoBadge(_selectedPin!),
                ),
              if (_fullScreenMap)
                Positioned(
                  bottom: 14,
                  right: 14,
                  child: FloatingActionButton.small(
                    backgroundColor: const Color(0xFFD32F2F),
                    onPressed: () => setState(() => _fullScreenMap = false),
                    child: const Icon(Icons.fullscreen_exit, color: Colors.white),
                  ),
                ),
            ],
          ),
        ),
        if (!_fullScreenMap) _buildMapControls(pos),
      ],
    );
  }

  Widget _buildPinInfoBadge(LatLng p) {
    final GridCoord utm = latLonToUtm(p.latitude, p.longitude);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        'E: ${utm.easting.round()}\nN: ${utm.northing.round()}\n${p.latitude.toStringAsFixed(4)}N, ${p.longitude.toStringAsFixed(4)}E',
        textAlign: TextAlign.right,
        style: const TextStyle(
          color: Color(0xFF4FC3F7),
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildGridLinesLayer(LatLng center) {
    final List<Polyline> polylines = <Polyline>[];
    const double step = 0.009; // ~1km approximate step
    for (int i = -6; i <= 6; i++) {
      final double lat = (center.latitude / step).floor() * step + i * step;
      polylines.add(Polyline(
        points: <LatLng>[
          LatLng(lat, center.longitude - 0.15),
          LatLng(lat, center.longitude + 0.15),
        ],
        color: Colors.red.withValues(alpha: 0.75),
        strokeWidth: 1.3,
      ));
      final double lon = (center.longitude / step).floor() * step + i * step;
      polylines.add(Polyline(
        points: <LatLng>[
          LatLng(center.latitude - 0.15, lon),
          LatLng(center.latitude + 0.15, lon),
        ],
        color: Colors.red.withValues(alpha: 0.75),
        strokeWidth: 1.3,
      ));
    }
    return PolylineLayer(polylines: polylines);
  }

  Widget _buildGridLabelsLayer(LatLng center) {
    final List<Marker> markers = <Marker>[];
    const double step = 0.009;
    final double baseLat = (center.latitude / step).floor() * step;
    final double baseLon = (center.longitude / step).floor() * step;

    for (int i = -3; i <= 3; i++) {
      final double lat = baseLat + i * step;
      final GridCoord utmLat = latLonToUtm(lat, center.longitude);
      final String nCode = (utmLat.northing ~/ 1000 % 100).toString().padLeft(2, '0');
      markers.add(Marker(
        point: LatLng(lat, center.longitude - step * 1.4),
        width: 34,
        height: 20,
        child: Center(
          child: Text(
            nCode,
            style: const TextStyle(
              color: Color(0xFF4FC3F7),
              fontSize: 12,
              fontWeight: FontWeight.bold,
              shadows: [Shadow(color: Colors.black, blurRadius: 3)],
            ),
          ),
        ),
      ));

      final double lon = baseLon + i * step;
      final GridCoord utmLon = latLonToUtm(center.latitude, lon);
      final String eCode = (utmLon.easting ~/ 1000 % 100).toString().padLeft(2, '0');
      markers.add(Marker(
        point: LatLng(center.latitude - step * 1.2, lon),
        width: 34,
        height: 20,
        child: Center(
          child: Text(
            eCode,
            style: const TextStyle(
              color: Colors.redAccent,
              fontSize: 12,
              fontWeight: FontWeight.bold,
              shadows: [Shadow(color: Colors.black, blurRadius: 3)],
            ),
          ),
        ),
      ));
    }
    return MarkerLayer(markers: markers);
  }

  Widget _buildMapControls(Position? pos) {
    return Container(
      color: const Color(0xFF1A1A1A),
      padding: const EdgeInsets.all(6),
      child: Column(
        children: <Widget>[
          Row(
            children: <Widget>[
              _mapBtn('Full Screen', _fullScreenMap, () {
                setState(() => _fullScreenMap = true);
              }),
              _mapBtn(_locating ? 'Locating...' : 'Locate Me', _locating, () {
                _locateMe(moveMap: true);
              }),
              _mapBtn('Home', false, () {
                const LatLng home = LatLng(23.064, 91.856);
                _mapCenter = home;
                _mapController.move(home, 14.0);
              }),
              _mapBtn('Grid', _showGridOverlay, () {
                setState(() => _showGridOverlay = !_showGridOverlay);
              }),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: <String>['Hyb', 'Trn', 'Sat', 'Road'].map((String layer) {
              return _mapBtn(layer, _mapLayer == layer, () {
                setState(() => _mapLayer = layer);
              });
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _mapBtn(String label, bool active, VoidCallback onTap) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor:
                active ? const Color(0xFFD32F2F) : const Color(0xFF2E2E2E),
            padding: const EdgeInsets.symmetric(vertical: 10),
          ),
          onPressed: onTap,
          child: Text(label,
              style: const TextStyle(fontSize: 11, color: Colors.white)),
        ),
      ),
    );
  }

  Widget _buildShareTab(Position? pos, GridCoord utm) {
    final String text = pos == null
        ? 'No GPS fix yet.'
        : 'BD Grid Map\n$_gridMode\nEasting: ${utm.easting.round()}\nNorthing: ${utm.northing.round()}\nLat/Lon: ${pos.latitude.toStringAsFixed(5)}, ${pos.longitude.toStringAsFixed(5)}';
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(14),
            color: const Color(0xFF1E1E1E),
            child: SelectableText(text),
          ),
          const SizedBox(height: 12),
          ElevatedButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: text));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Coordinates copied')),
              );
            },
            icon: const Icon(Icons.copy),
            label: const Text('Copy Coordinates'),
          ),
        ],
      ),
    );
  }

  Widget _buildConverterTab() {
    final double lat = double.tryParse(_convLatCtrl.text) ?? 0;
    final double lon = double.tryParse(_convLonCtrl.text) ?? 0;
    final GridCoord utm = latLonToUtm(lat, lon);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: <Widget>[
          TextField(
            controller: _convLatCtrl,
            decoration: const InputDecoration(labelText: 'Latitude'),
            keyboardType: TextInputType.number,
            onChanged: (_) => setState(() {}),
          ),
          TextField(
            controller: _convLonCtrl,
            decoration: const InputDecoration(labelText: 'Longitude'),
            keyboardType: TextInputType.number,
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 20),
          Text('Zone: ${utm.zoneLabel}'),
          Text('Easting: ${utm.easting.toStringAsFixed(1)}'),
          Text('Northing: ${utm.northing.toStringAsFixed(1)}'),
        ],
      ),
    );
  }

  Widget _buildBookmarksTab() {
    if (_bookmarks.isEmpty) {
      return const Center(child: Text('No saved bookmarks yet.'));
    }
    return ListView.builder(
      itemCount: _bookmarks.length,
      itemBuilder: (BuildContext context, int i) {
        final dynamic rawItem = _bookmarks[i];
        final Map item = rawItem is Map ? rawItem : const <dynamic, dynamic>{};
        final double lat = (item['lat'] as num?)?.toDouble() ?? 23.064;
        final double lon = (item['lon'] as num?)?.toDouble() ?? 91.856;
        return ListTile(
          title: Text(
              'E: ${item['easting'] ?? '-'}  N: ${item['northing'] ?? '-'}'),
          subtitle: Text('${item['zone'] ?? ''} • ${item['time'] ?? ''}'),
          onTap: () {
            final LatLng target = LatLng(lat, lon);
            setState(() {
              _selectedPin = target;
              _mapCenter = target;
              _tabIndex = 1;
            });
            _mapController.move(target, 15.0);
          },
        );
      },
    );
  }

  void _openSettingsSheet() {
    final List<List<String>> options = <List<String>>[
      <String>['IIB', 'Indian Grid (IIB)'],
      <String>['46N', 'UTM Zone 46N'],
      <String>['45N', 'UTM Zone 45N'],
    ];
    showModalBottomSheet<void>(
      context: context,
      builder: (BuildContext ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: options.map((List<String> opt) {
          return RadioListTile<String>(
            title: Text(opt[1]),
            value: opt[0],
            groupValue: _gridZone,
            onChanged: (String? v) {
              if (v != null) {
                setState(() {
                  _gridZone = v;
                  _gridMode = opt[1];
                });
              }
              Navigator.pop(ctx);
            },
          );
        }).toList(),
      ),
    );
  }

  String _formatDateTime(DateTime dt) {
    const List<String> days = <String>[
      'Mon',
      'Tue',
      'Wed',
      'Thu',
      'Fri',
      'Sat',
      'Sun'
    ];
    const List<String> months = <String>[
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec'
    ];
    final String d = days[dt.weekday - 1];
    final String m = months[dt.month - 1];
    final String h = dt.hour.toString().padLeft(2, '0');
    final String min = dt.minute.toString().padLeft(2, '0');
    final String s = dt.second.toString().padLeft(2, '0');
    return '$d $m ${dt.day} ${dt.year}\n$h:$min:$s';
  }
}
