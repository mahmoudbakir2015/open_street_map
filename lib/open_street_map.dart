import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:location/location.dart';
import 'package:open_street_map/const.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// أنواع وسائط النقل المتاحة للخريطة
enum Profile { driving, cycling, walking }

class OpenStreetMap extends StatefulWidget {
  const OpenStreetMap({super.key});

  @override
  State<OpenStreetMap> createState() => _OpenStreetMapState();
}

class _OpenStreetMapState extends State<OpenStreetMap> {
  final MapController _mapController = MapController();

  /// مفتاح API الخاص بخدمة OpenRouteService
  final String orsApiKey = ApiKey; // to get key go to openrouteservice.org

  LocationData? _currentLocation; // موقع المستخدم الحالي
  List<LatLng> _routePoints = []; // نقاط مسار الرحلة
  List<Marker> _markers = []; // جميع العلامات على الخريطة
  LatLng? _lastDestination; // آخر وجهة تم تحديدها

  Profile _selectedProfile = Profile.driving; // نوع وسيلة النقل الحالية
  bool _isTracking = true; // هل يتم تتبع موقع المستخدم تلقائيًا؟
  bool _showSatellite = false; // عرض الخريطة بصور الأقمار الصناعية؟

  @override
  void initState() {
    super.initState();
    _initializeMap();
  }

  /// تهيئة الخريطة عند بدء تشغيل الشاشة
  Future<void> _initializeMap() async {
    await _loadSavedDestination();
    await _loadSavedRoute();
    _getCurrentLocation();
  }

  /// تحميل الوجهة المخزنة في الجهاز إن وجدت
  Future<void> _loadSavedDestination() async {
    final prefs = await SharedPreferences.getInstance();
    final lat = prefs.getDouble('destination_lat');
    final lng = prefs.getDouble('destination_lng');

    if (lat != null && lng != null) {
      final savedPoint = LatLng(lat, lng);
      setState(() => _lastDestination = savedPoint);
      _onMapTap(savedPoint); // بمجرد تحميل الوجهة نعرض المسار عليها
    }
  }

  /// حفظ الوجهة المحددة في التخزين المحلي
  Future<void> _saveDestination(LatLng point) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('destination_lat', point.latitude);
    await prefs.setDouble('destination_lng', point.longitude);
  }

  /// تحميل المسار المخزن مسبقًا إن وجد
  Future<void> _loadSavedRoute() async {
    final prefs = await SharedPreferences.getInstance();
    final routeData = prefs.getString('saved_route');

    if (routeData != null) {
      final List<dynamic> decoded = jsonDecode(routeData);
      setState(() {
        _routePoints = decoded.map((p) => LatLng(p['lat'], p['lng'])).toList();
      });
    }
  }

  /// حفظ المسار الحالي في التخزين المحلي
  Future<void> _saveRoute() async {
    final prefs = await SharedPreferences.getInstance();
    final encodedRoute = jsonEncode(
      _routePoints.map((e) => {'lat': e.latitude, 'lng': e.longitude}).toList(),
    );
    await prefs.setString('saved_route', encodedRoute);
  }

  /// الحصول على الموقع الحالي للمستخدم وتحديثه تلقائيًا
  Future<void> _getCurrentLocation() async {
    final location = Location();

    // التأكد من تفعيل خدمة الموقع
    if (!await location.serviceEnabled()) {
      if (!await location.requestService()) return;
    }

    // التأكد من وجود صلاحية للوصول للموقع
    var permissionStatus = await location.hasPermission();
    if (permissionStatus == PermissionStatus.denied) {
      permissionStatus = await location.requestPermission();
      if (permissionStatus != PermissionStatus.granted) return;
    }

    try {
      // تحديد الموقع الحالي
      final currentLocation = await location.getLocation();
      setState(() {
        _currentLocation = currentLocation;
        _updateCurrentLocationMarker(currentLocation);
      });

      // الاستماع لتغير الموقع تلقائيًا
      location.onLocationChanged.listen((newLocation) {
        setState(() {
          _currentLocation = newLocation;
          _updateCurrentLocationMarker(newLocation);
        });

        // تحريك الخريطة تلقائيًا إذا كان التتبع مفعل
        if (_isTracking) {
          _mapController.move(
            LatLng(newLocation.latitude!, newLocation.longitude!),
            _mapController.camera.zoom,
          );
        }
      });
    } catch (e) {
      debugPrint('Error getting location: $e');
    }
  }

  /// تحديث علامة الموقع الحالي على الخريطة
  void _updateCurrentLocationMarker(LocationData locationData) {
    final index = _markers.indexWhere(
      (m) => m.key == const ValueKey('current_location'),
    );
    final marker = Marker(
      key: const ValueKey('current_location'),
      width: 80,
      height: 80,
      point: LatLng(locationData.latitude!, locationData.longitude!),
      child: const Icon(Icons.my_location, color: Colors.red, size: 40),
    );

    if (index != -1) {
      _markers[index] = marker;
    } else {
      _markers.add(marker);
    }
  }

  /// جلب المسار بين الموقع الحالي والوجهة باستخدام OpenRouteService
  Future<void> _getRoute(LatLng destination) async {
    if (_currentLocation == null) return;

    final profileStr = _profileToString(_selectedProfile);
    final url =
        'https://api.openrouteservice.org/v2/directions/$profileStr?api_key=$orsApiKey&start=${_currentLocation!.longitude},${_currentLocation!.latitude}&end=${destination.longitude},${destination.latitude}';

    try {
      final response = await http.get(Uri.parse(url));
      if (response.statusCode != 200) {
        debugPrint('Failed to fetch route: ${response.statusCode}');
        return;
      }

      final data = jsonDecode(response.body);
      final coords = data['features'][0]['geometry']['coordinates'];
      final summary = data['features'][0]['properties']['summary'];

      final distance = (summary['distance'] / 1000).toStringAsFixed(2);
      final duration = (summary['duration'] / 60).toStringAsFixed(0);

      setState(() {
        _routePoints = coords.map<LatLng>((p) => LatLng(p[1], p[0])).toList();
      });

      // تعديل الكاميرا لتحتوي كامل المسار
      if (_routePoints.isNotEmpty) {
        _mapController.fitCamera(
          CameraFit.bounds(
            bounds: LatLngBounds.fromPoints(_routePoints),
            padding: const EdgeInsets.all(50),
          ),
        );
      }

      _saveRoute();

      if (context.mounted) {
        showDialog(
          context: context,
          builder: (_) => AlertDialog(
            title: const Text('تفاصيل الرحلة'),
            content: Text(
              'المسافة: $distance كم\nالزمن المتوقع: $duration دقيقة',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('حسناً'),
              ),
            ],
          ),
        );
      }
    } catch (e) {
      debugPrint('Error fetching route: $e');
    }
  }

  /// عند الضغط على الخريطة تحديد وجهة جديدة
  void _onMapTap(LatLng position) {
    setState(() {
      _markers.removeWhere((m) => m.key == const ValueKey('destination'));
      _markers.add(
        Marker(
          key: const ValueKey('destination'),
          width: 80,
          height: 80,
          point: position,
          child: const Icon(Icons.location_on, color: Colors.blue, size: 40),
        ),
      );
      _routePoints.clear();
    });
    _saveDestination(position);
    _getRoute(position);
  }

  /// تحويل نوع الوسيلة إلى النص المطلوب لواجهة برمجة OpenRouteService
  String _profileToString(Profile profile) {
    switch (profile) {
      case Profile.cycling:
        return 'cycling-regular';
      case Profile.walking:
        return 'foot-walking';
      default:
        return 'driving-car';
    }
  }

  /// تحديد لون المسار حسب نوع وسيلة النقل
  Color _getRouteColor() {
    switch (_selectedProfile) {
      case Profile.cycling:
        return Colors.green;
      case Profile.walking:
        return Colors.orange;
      default:
        return Colors.blue;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(centerTitle: true, title: const Text('OpenStreetMap')),
      body: _currentLocation == null
          ? const Center(child: CircularProgressIndicator())
          : Stack(
              children: [
                _buildMap(), // بناء واجهة الخريطة
                _buildControls(), // بناء أزرار التحكم الجانبية
              ],
            ),
      floatingActionButton: FloatingActionButton(
        onPressed: _goToCurrentLocation,
        child: const Icon(Icons.my_location),
      ),
    );
  }

  /// بناء خريطة flutter_map
  Widget _buildMap() {
    return FlutterMap(
      mapController: _mapController,
      options: MapOptions(
        initialCenter: LatLng(
          _currentLocation!.latitude!,
          _currentLocation!.longitude!,
        ),
        initialZoom: 15,
        onTap: (tapPosition, point) => _onMapTap(point),
      ),
      children: [
        // TileLayer(
        //   urlTemplate: _showSatellite
        //       ? 'https://services.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}'
        //       : 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
        //   userAgentPackageName: 'com.example.app',
        // ),
        TileLayer(
  urlTemplate: _showSatellite
      ? 'https://api.maptiler.com/maps/hybrid/{z}/{x}/{y}.jpg?key=$MapTilerApiKey'
      : 'https://api.maptiler.com/maps/streets/{z}/{x}/{y}.png?key=$MapTilerApiKey',
  userAgentPackageName: 'com.example.app',
  tileProvider: NetworkTileProvider(), // مهم لتفادي مشاكل الكاش
),

        if (_routePoints.isNotEmpty)
          PolylineLayer(
            polylines: [
              Polyline(
                points: _routePoints,
                strokeWidth: 4,
                color: _getRouteColor(),
              ),
            ],
          ),
        MarkerLayer(markers: _markers),
      ],
    );
  }

  /// بناء أزرار التحكم الجانبية (مسح - وسيلة النقل - تتبع - قمر صناعي)
  Widget _buildControls() {
    return Positioned(
      top: 10,
      right: 10,
      child: Column(
        children: [
          _buildActionButton(Icons.clear, _clearRoute),
          const SizedBox(height: 10),
          _buildTransportButton(Icons.directions_car, Profile.driving),
          const SizedBox(height: 10),
          _buildTransportButton(Icons.directions_bike, Profile.cycling),
          const SizedBox(height: 10),
          _buildTransportButton(Icons.directions_walk, Profile.walking),
          const SizedBox(height: 10),
          _buildActionButton(
            Icons.gps_fixed,
            () => setState(() => _isTracking = !_isTracking),
            color: _isTracking ? Colors.blue : Colors.white,
          ),
          const SizedBox(height: 10),
          _buildActionButton(
            Icons.satellite,
            () => setState(() => _showSatellite = !_showSatellite),
            color: _showSatellite ? Colors.blue : Colors.white,
          ),
        ],
      ),
    );
  }

  /// زر اختيار وسيلة النقل
  Widget _buildTransportButton(IconData icon, Profile profile) {
    final isSelected = _selectedProfile == profile;
    return FloatingActionButton(
      heroTag: profile.toString(),
      mini: true,
      backgroundColor: isSelected
          ? Theme.of(context).primaryColor
          : Colors.white,
      onPressed: () {
        setState(() => _selectedProfile = profile);
        if (_lastDestination != null) _getRoute(_lastDestination!);
      },
      child: Icon(icon, color: Colors.black),
    );
  }

  /// زر تحكم عام (مسح، تتبع، قمر صناعي)
  Widget _buildActionButton(
    IconData icon,
    VoidCallback onPressed, {
    Color color = Colors.white,
  }) {
    return FloatingActionButton(
      heroTag: icon.toString(),
      mini: true,
      backgroundColor: color,
      onPressed: onPressed,
      child: Icon(icon, color: Colors.black),
    );
  }

  /// تحريك الكاميرا للموقع الحالي
  void _goToCurrentLocation() {
    if (_currentLocation != null) {
      _mapController.move(
        LatLng(_currentLocation!.latitude!, _currentLocation!.longitude!),
        15,
      );
    }
  }

  /// مسح المسار والوجهة من الخريطة
  void _clearRoute() {
    setState(() {
      _routePoints.clear();
      _markers.removeWhere((m) => m.key == const ValueKey('destination'));
    });
  }
}
