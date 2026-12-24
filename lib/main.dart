import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef BookmarkItem = Map<String, dynamic>;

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
  List<BookmarkItem> _bookmarks = [];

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
    if (raw == null || raw.isEmpty) return;
    final dynamic decoded = jsonDecode(raw);
    if (decoded is List) {
      final loaded = <BookmarkItem>[];
      for (final item in decoded) {
        if (item is Map) {
          loaded.add(item.map((k, v) => MapEntry(k.toString(), v)));
        }
      }
      if (mounted) {
        setState(() => _bookmarks = loaded);
      }
    }
  }

  Future<void> _saveBookmark() async {
    final pos = _lastPos;
    if (pos == null) return;
    final utm = latLonToUtm(pos.latitude, pos.longitude);
    final BookmarkItem entry = {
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
        children: [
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
        onTap: (i) => setState(() => _tabIndex = i),
        items: const [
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
    final eastStr = pos == null ? '---' : utm.easting.toStringAsFixed(0);
    final northStr = pos == null ? '---' : utm.northing.toStringAsFixed(0);
    final latStr = pos == null ? '0.00000' : pos.latitude.toStringAsFixed(5);
    final lonStr = pos == null ? '0.00000' : pos.longitude.toStringAsFixed(5);
    final speedStr = pos == null ? '0' : (pos.speed * 3.6).toStringAsFixed(1);
    final hdgStr = pos == null || pos.heading < 0
        ? 'NA°'
        : '${pos.heading.toStringAsFixed(0)}°';
    final altStr = pos == null ? '---' : '${pos.altitude.toStringAsFixed(0)}m';
    final accStr = pos == null ? '---' : '${pos.accuracy.toStringAsFixed(0)}m';

    return Padding(
      padding: const EdgeInsets.all(10),
      child: Column(
        children: [
          Text(
            _statusText,
            style: TextStyle(
              color: pos != null ? Colors.greenAccent : Colors.amber,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: GridView.count(
              crossAxisCount: 2,
              childAspectRatio: 1.85,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
              children: [
                _metricTile('EASTING', eastStr, const Color(0xFFFFB300)),
                _metricTile('NORTHING', northStr, const Color(0xFFFFB300)),
                _metricTile('GRID / ZONE', _gridMode, const Color(0xFFFFB300)),
                _metricTile('LAT / LONG', '$latStr\n$lonStr', const Color(0xFFFFB300)),
                _metricTile('SPEED (km/h)', speedStr, const Color(0xFFFFB300)),
                _metricTile('TIME', _formatClock(DateTime.now()), const Color(0xFFFFB300)),
                _metricTile('GPS HDG', hdgStr, const Color(0xFFFFB300)),
                _metricTile('COMPASS HDG', '---', const Color(0xFFFFB300)),
                _metricTile('ALTITUDE', altStr, const Color(0xFFFFB300)),
                _metricTile('ACCURACY', accStr, const Color(0xFFFFB300)),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _tracking
                        ? const Color(0xFFD32F2F)
                        : const Color(0xFF2E7D32),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: _toggleTracking,
                  child: Text(
                    _tracking ? 'Stop' : 'Start',
                    style: const TextStyle(fontSize: 17, color: Colors.white),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2C2C2C),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: pos == null ? null : _saveBookmark,
                  child: const Text(
                    'Save',
                    style: TextStyle(fontSize: 17, color: Colors.white),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _metricTile(String label, String value, Color valueColor) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF1C1C1C),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white12),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(label, style: const TextStyle(fontSize: 11, color: Colors.white60)),
          const SizedBox(height: 4),
          Text(
            value,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.bold,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMapTab(Position? pos) {
    final center = _selectedPin ??
        (pos != null
            ? LatLng(pos.latitude, pos.longitude)
            : const LatLng(23.064, 91.856));

    return Column(
      children: [
        Expanded(
          child: Stack(
            children: [
              FlutterMap(
                mapController: _mapController,
                options: MapOptions(
                  initialCenter: center,
                  initialZoom: 14,
                  onTap: (_, latlng) => setState(() => _selectedPin = latlng),
                ),
                children: [
                  TileLayer(urlTemplate: _tileUrl()),
                  if (_showGridOverlay) _buildGridLinesLayer(center),
                  MarkerLayer(
                    markers: [
                      if (pos != null)
                        Marker(
                          point: LatLng(pos.latitude, pos.longitude),
                          width: 36,
                          height: 36,
                          child: const Icon(Icons.location_pin,
                              color: Colors.red, size: 36),
                        ),
                      if (_selectedPin != null)
                        Marker(
                          point: _selectedPin!,
                          width: 36,
                          height: 36,
                          child: const Icon(Icons.location_pin,
                              color: Colors.blueAccent, size: 36),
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
                    padding: const EdgeInsets.all(6),
                    color: Colors.black54,
                    child: Text(
                      'Grid: $_gridMode\n1 SQ = 1km',
                      style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                    ),
                  ),
                ),
              if (_selectedPin != null)
                Positioned(
                  top: 60,
                  left: 12,
                  right: 12,
                  child: _buildPinCallout(_selectedPin!),
                ),
            ],
          ),
        ),
        _buildMapControls(pos),
      ],
    );
  }

  Widget _buildPinCallout(LatLng p) {
    final utm = latLonToUtm(p.latitude, p.longitude);
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        'Pin: Easting:${utm.easting.round()} Northing:${utm.northing.round()}',
        style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w600),
      ),
    );
  }

  Widget _buildGridLinesLayer(LatLng center) {
    final polylines = <Polyline>[];
    const step = 0.009;
    for (var i = -6; i <= 6; i++) {
      final lat = center.latitude + i * step;
      polylines.add(Polyline(
        points: [
          LatLng(lat, center.longitude - 0.1),
          LatLng(lat, center.longitude + 0.1),
        ],
        color: Colors.red.withValues(alpha: 0.65),
        strokeWidth: 1.2,
      ));
      final lon = center.longitude + i * step;
      polylines.add(Polyline(
        points: [
          LatLng(center.latitude - 0.1, lon),
          LatLng(center.latitude + 0.1, lon),
        ],
        color: Colors.red.withValues(alpha: 0.65),
        strokeWidth: 1.2,
      ));
    }
    return PolylineLayer(polylines: polylines);
  }

  Widget _buildMapControls(Position? pos) {
    return Container(
      color: const Color(0xFF1A1A1A),
      padding: const EdgeInsets.all(6),
      child: Column(
        children: [
          Row(
            children: [
              _mapBtn('Locate Me', false, () {
                if (pos != null) {
                  _mapController.move(LatLng(pos.latitude, pos.longitude), 15);
                }
              }),
              _mapBtn('Home', false, () {
                _mapController.move(const LatLng(23.064, 91.856), 13);
              }),
              _mapBtn('Grid', _showGridOverlay, () {
                setState(() => _showGridOverlay = !_showGridOverlay);
              }),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: ['Hyb', 'Trn', 'Sat', 'Road'].map((layer) {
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
              style: const TextStyle(fontSize: 12, color: Colors.white)),
        ),
      ),
    );
  }

  Widget _buildShareTab(Position? pos, GridCoord utm) {
    final text = pos == null
        ? 'No GPS fix yet.'
        : 'BD Grid Map\n$_gridMode\nEasting: ${utm.easting.round()}\nNorthing: ${utm.northing.round()}\nLat/Lon: ${pos.latitude.toStringAsFixed(5)}, ${pos.longitude.toStringAsFixed(5)}';
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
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
    final latCtrl = TextEditingController(text: '23.064');
    final lonCtrl = TextEditingController(text: '91.856');
    return StatefulBuilder(
      builder: (context, setLocal) {
        final lat = double.tryParse(latCtrl.text) ?? 0;
        final lon = double.tryParse(lonCtrl.text) ?? 0;
        final utm = latLonToUtm(lat, lon);
        return Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              TextField(
                controller: latCtrl,
                decoration: const InputDecoration(labelText: 'Latitude'),
                keyboardType: TextInputType.number,
                onChanged: (_) => setLocal(() {}),
              ),
              TextField(
                controller: lonCtrl,
                decoration: const InputDecoration(labelText: 'Longitude'),
                keyboardType: TextInputType.number,
                onChanged: (_) => setLocal(() {}),
              ),
              const SizedBox(height: 20),
              Text('Zone: ${utm.zoneLabel}'),
              Text('Easting: ${utm.easting.toStringAsFixed(1)}'),
              Text('Northing: ${utm.northing.toStringAsFixed(1)}'),
            ],
          ),
        );
      },
    );
  }

  Widget _buildBookmarksTab() {
    if (_bookmarks.isEmpty) {
      return const Center(child: Text('No saved bookmarks yet.'));
    }
    return ListView.builder(
      itemCount: _bookmarks.length,
      itemBuilder: (_, i) {
        final b = _bookmarks[i];
        return ListTile(
          title: Text('E: ${b['easting']}  N: ${b['northing']}'),
          subtitle: Text('${b['zone']} • ${b['time']}'),
          onTap: () {
            setState(() {
              _selectedPin = LatLng(b['lat'], b['lon']);
              _tabIndex = 1;
            });
          },
        );
      },
    );
  }

  void _openSettingsSheet() {
    showModalBottomSheet(
      context: context,
      builder: (_) => Column(
        mainAxisSize: MainAxisSize.min,
        children: ['Indian Grid (IIB)', 'UTM Zone 46N', 'UTM Zone 45N'].map((m) {
          return RadioListTile<String>(
            title: Text(m),
            value: m,
            groupValue: _gridMode,
            onChanged: (v) {
              if (v != null) setState(() => _gridMode = v);
              Navigator.pop(context);
            },
          );
        }).toList(),
      ),
    );
  }

  String _formatClock(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    final s = dt.second.toString().padLeft(2, '0');
    return '$h:$m:$s';
  }
}
