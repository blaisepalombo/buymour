import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:google_places_sdk_plus/google_places_sdk_plus.dart' as places;
import 'package:geolocator/geolocator.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import 'firebase_options.dart';

const buymourPlacesApiKey = String.fromEnvironment('BUYMOUR_PLACES_API_KEY');

class PilotMeasurement {
  PilotMeasurement._();

  static final instance = PilotMeasurement._();

  bool get isSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  Future<void> record(String eventName) async {
    if (!isSupported) return;
    try {
      await FirebaseAnalytics.instance.logEvent(name: eventName);
    } catch (error) {
      debugPrint('Could not record pilot event $eventName: $error');
    }
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Hive.initFlutter();
  final draftBox = await Hive.openBox<dynamic>('saleDrafts');
  final appStore = HiveSaleDraftStore(draftBox);
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  if (FirebaseAuth.instance.currentUser == null) {
    await FirebaseAuth.instance.signInAnonymously();
  }
  await DirectionsPreferences.instance.initialize(
    appStore,
    FirebaseAuth.instance.currentUser!.uid,
  );
  await DisplayPreferences.instance.initialize(appStore);
  unawaited(PilotMeasurement.instance.record('pilot_app_open'));
  runApp(BuymourApp(draftStore: appStore));
}

class BuymourApp extends StatelessWidget {
  const BuymourApp({super.key, required this.draftStore});

  final SaleDraftStore draftStore;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: DisplayPreferences.instance,
      builder: (context, _) => MaterialApp(
        title: 'BuyMour',
        debugShowCheckedModeBanner: false,
        theme: buymourTheme(Brightness.light),
        darkTheme: buymourTheme(Brightness.dark),
        themeMode: DisplayPreferences.instance.themeMode,
        home: HomeScreen(draftStore: draftStore),
      ),
    );
  }
}

ThemeData buymourTheme(Brightness brightness) {
  const seed = Color(0xFF6C4CF1);
  final colors = ColorScheme.fromSeed(seedColor: seed, brightness: brightness);
  return ThemeData(
    colorScheme: colors,
    scaffoldBackgroundColor: brightness == Brightness.light
        ? const Color(0xFFF7F6FB)
        : const Color(0xFF121016),
    cardTheme: CardThemeData(color: colors.surface, elevation: 0),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: colors.surfaceContainer,
      indicatorColor: colors.secondaryContainer,
    ),
    useMaterial3: true,
  );
}

Color mutedTextColor(BuildContext context) =>
    Theme.of(context).colorScheme.onSurfaceVariant;

class SaleDayHours {
  const SaleDayHours({required this.startsAt, required this.endsAt});

  final DateTime startsAt;
  final DateTime endsAt;

  factory SaleDayHours.fromMap(Map<String, dynamic> data) {
    return SaleDayHours(
      startsAt: (data['startsAt'] as Timestamp).toDate(),
      endsAt: (data['endsAt'] as Timestamp).toDate(),
    );
  }

  Map<String, dynamic> toFirestore() => {
    'startsAt': Timestamp.fromDate(startsAt),
    'endsAt': Timestamp.fromDate(endsAt),
  };
}

typedef EditableSaleDayHours = ({TimeOfDay opens, TimeOfDay closes});

Map<DateTime, EditableSaleDayHours> updateOneSaleDayHours(
  Map<DateTime, EditableSaleDayHours> current,
  DateTime date,
  EditableSaleDayHours updated,
) => {...current, date: updated};

DateTime dateOnly(DateTime value) =>
    DateTime(value.year, value.month, value.day);

const _monthNames = [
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
  'Dec',
];

const _weekdayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _fullWeekdayNames = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

String formatSaleDate(DateTime value, {bool includeYear = true}) {
  final date = dateOnly(value);
  final year = includeYear ? ', ${date.year}' : '';
  return '${_weekdayNames[date.weekday - 1]}, '
      '${_monthNames[date.month - 1]} ${date.day}$year';
}

String formatSaleTime(DateTime value) {
  final hour = value.hour % 12 == 0 ? 12 : value.hour % 12;
  final minute = value.minute.toString().padLeft(2, '0');
  final period = value.hour < 12 ? 'AM' : 'PM';
  return '$hour:$minute $period';
}

String formatSaleDayHours(SaleDayHours day, {bool includeYear = true}) {
  return '${formatSaleDate(day.startsAt, includeYear: includeYear)} · '
      '${formatSaleTime(day.startsAt)}–${formatSaleTime(day.endsAt)}';
}

bool saleScheduleUsesSameHours(List<SaleDayHours> schedule) {
  if (schedule.isEmpty) return false;
  final first = schedule.first;
  return schedule.every((day) => saleDaysUseSameHours(first, day));
}

bool saleDaysUseSameHours(SaleDayHours first, SaleDayHours second) {
  return second.startsAt.hour == first.startsAt.hour &&
      second.startsAt.minute == first.startsAt.minute &&
      second.endsAt.hour == first.endsAt.hour &&
      second.endsAt.minute == first.endsAt.minute;
}

bool saleDaysAreConsecutive(SaleDayHours first, SaleDayHours second) {
  return dateOnly(
        second.startsAt,
      ).difference(dateOnly(first.startsAt)).inDays ==
      1;
}

String formatSameHoursSchedule(List<SaleDayHours> schedule) {
  final first = schedule.first;
  final last = schedule.last;
  final dayLabel = schedule.length == 1
      ? _fullWeekdayNames[first.startsAt.weekday - 1]
      : '${_fullWeekdayNames[first.startsAt.weekday - 1]}–'
            '${_fullWeekdayNames[last.startsAt.weekday - 1]}';
  return '$dayLabel · ${formatSaleTime(first.startsAt)}–'
      '${formatSaleTime(first.endsAt)}';
}

List<String> formatSaleScheduleLines(List<SaleDayHours> schedule) {
  if (schedule.isEmpty) return const [];
  final ordered = [...schedule]
    ..sort((first, second) => first.startsAt.compareTo(second.startsAt));
  final groups = <List<SaleDayHours>>[];
  var currentGroup = <SaleDayHours>[ordered.first];
  for (final day in ordered.skip(1)) {
    final previous = currentGroup.last;
    if (saleDaysAreConsecutive(previous, day) &&
        saleDaysUseSameHours(previous, day)) {
      currentGroup.add(day);
    } else {
      groups.add(currentGroup);
      currentGroup = [day];
    }
  }
  groups.add(currentGroup);

  return groups
      .map(
        (group) => group.length > 1
            ? formatSameHoursSchedule(group)
            : formatSaleDayHours(
                group.single,
                includeYear: ordered.length == 1,
              ),
      )
      .toList(growable: false);
}

String formatSaleScheduleSummary(List<SaleDayHours> schedule) {
  if (schedule.isEmpty) return '';
  if (schedule.length == 1) return formatSaleDayHours(schedule.first);
  if (saleScheduleUsesSameHours(schedule)) {
    return formatSameHoursSchedule(schedule);
  }
  final first = schedule.first.startsAt;
  final last = schedule.last.startsAt;
  return '${_monthNames[first.month - 1]} ${first.day}–'
      '${_monthNames[last.month - 1]} ${last.day}, ${last.year} · Daily hours';
}

class Sale {
  const Sale({
    this.id,
    required this.title,
    required this.address,
    this.unit = '',
    required this.time,
    required this.description,
    required this.categories,
    required this.color,
    required this.pinAlignment,
    this.latitude,
    this.longitude,
    this.type = 'Garage sale',
    this.status = 'active',
    this.startsAt,
    this.endsAt,
    this.ownerId,
    this.photoUrls = const [],
    this.schedule = const [],
  });

  final String? id;
  final String title;
  final String address;
  final String unit;
  final String time;
  final String description;
  final List<String> categories;
  final Color color;
  final Alignment pinAlignment;
  final String type;
  final String status;
  final DateTime? startsAt;
  final DateTime? endsAt;
  final String? ownerId;
  final double? latitude;
  final double? longitude;
  final List<String> photoUrls;
  final List<SaleDayHours> schedule;

  List<SaleDayHours> get effectiveSchedule {
    if (schedule.isNotEmpty) return schedule;
    if (startsAt == null || endsAt == null) return const [];
    return [SaleDayHours(startsAt: startsAt!, endsAt: endsAt!)];
  }

  bool get hasLocation => latitude != null && longitude != null;

  String get displayAddress {
    final detail = unit.trim();
    if (detail.isEmpty) return address;
    final alreadyLabeled = RegExp(
      r'^(apt|apartment|unit|suite|ste|#)',
      caseSensitive: false,
    ).hasMatch(detail);
    return '$address, ${alreadyLabeled ? detail : 'Unit $detail'}';
  }

  bool isVisibleAt(DateTime now) {
    return hasLocation &&
        status != 'ended' &&
        (endsAt == null || endsAt!.isAfter(now));
  }

  LatLng get location => LatLng(latitude!, longitude!);

  factory Sale.fromFirestore(DocumentSnapshot<Map<String, dynamic>> document) {
    return Sale.fromMap(document.data()!, id: document.id);
  }

  factory Sale.fromMap(Map<String, dynamic> data, {String? id}) {
    final pinX = (data['pinX'] as num?)?.toDouble() ?? 0;
    final pinY = (data['pinY'] as num?)?.toDouble() ?? 0;
    final startsAt = (data['startsAt'] as Timestamp).toDate();
    final endsAt = (data['endsAt'] as Timestamp).toDate();
    final rawSchedule = data['schedule'];
    final schedule = <SaleDayHours>[];
    if (rawSchedule is List) {
      for (final rawEntry in rawSchedule.whereType<Map>()) {
        final entry = Map<String, dynamic>.from(rawEntry);
        final entryStart = entry['startsAt'];
        final entryEnd = entry['endsAt'];
        if (entryStart is! Timestamp || entryEnd is! Timestamp) continue;
        final day = SaleDayHours.fromMap(entry);
        if (day.endsAt.isAfter(day.startsAt)) schedule.add(day);
      }
      schedule.sort((left, right) => left.startsAt.compareTo(right.startsAt));
    }
    return Sale(
      id: id,
      title: data['title'] as String,
      address: data['address'] as String,
      unit: data['unit'] as String? ?? '',
      time: data['timeLabel'] as String,
      description: data['description'] as String,
      categories: List<String>.from(data['categories'] as List),
      color: const Color(0xFF6C4CF1),
      pinAlignment: Alignment(pinX, pinY),
      type: data['type'] as String? ?? 'Garage sale',
      status: data['status'] as String? ?? 'active',
      startsAt: startsAt,
      endsAt: endsAt,
      ownerId: data['ownerId'] as String?,
      latitude: (data['latitude'] as num?)?.toDouble(),
      longitude: (data['longitude'] as num?)?.toDouble(),
      photoUrls:
          (data['photoUrls'] as List?)?.whereType<String>().toList() ??
          const [],
      schedule: schedule,
    );
  }

  Map<String, dynamic> toFirestore(
    String uid, {
    List<String>? uploadedPhotoUrls,
    bool includeCreatedAt = true,
  }) {
    final data = <String, dynamic>{
      'title': title,
      'address': address,
      'unit': unit,
      'timeLabel': time,
      'description': description,
      'categories': categories,
      'type': type,
      'status': status,
      'startsAt': Timestamp.fromDate(startsAt!),
      'endsAt': Timestamp.fromDate(endsAt!),
      'ownerId': uid,
      'pinX': pinAlignment.x,
      'pinY': pinAlignment.y,
      'latitude': latitude,
      'longitude': longitude,
      'photoUrls': uploadedPhotoUrls ?? photoUrls,
      'schedule': effectiveSchedule
          .map((day) => day.toFirestore())
          .toList(growable: false),
    };
    if (includeCreatedAt) data['createdAt'] = FieldValue.serverTimestamp();
    return data;
  }
}

enum SaleDateFilter { any, today, tomorrow, thisWeekend }

class ShopperFilters {
  const ShopperFilters({
    this.saleTypes = const {},
    this.categories = const {},
    this.date = SaleDateFilter.any,
    this.maxDistanceMiles,
  });

  final Set<String> saleTypes;
  final Set<String> categories;
  final SaleDateFilter date;
  final double? maxDistanceMiles;

  bool get isEmpty => activeCount == 0;

  int get activeCount =>
      saleTypes.length +
      categories.length +
      (date == SaleDateFilter.any ? 0 : 1) +
      (maxDistanceMiles == null ? 0 : 1);

  ShopperFilters withoutDistance() =>
      ShopperFilters(saleTypes: saleTypes, categories: categories, date: date);
}

List<Sale> filterSales(
  List<Sale> sales,
  ShopperFilters filters, {
  required DateTime now,
  LatLng? shopperLocation,
}) {
  return sales
      .where((sale) {
        if (filters.saleTypes.isNotEmpty &&
            !filters.saleTypes.contains(sale.type)) {
          return false;
        }
        if (filters.categories.isNotEmpty &&
            !sale.categories.any(filters.categories.contains)) {
          return false;
        }
        if (!_saleMatchesDate(sale, filters.date, now)) return false;

        final maxDistance = filters.maxDistanceMiles;
        if (maxDistance != null) {
          if (shopperLocation == null || !sale.hasLocation) return false;
          if (_distanceMiles(shopperLocation, sale.location) > maxDistance) {
            return false;
          }
        }
        return true;
      })
      .toList(growable: false);
}

bool _saleMatchesDate(Sale sale, SaleDateFilter filter, DateTime now) {
  if (filter == SaleDateFilter.any) return true;
  final today = dateOnly(now);
  late final DateTime rangeStart;
  late final DateTime rangeEnd;
  switch (filter) {
    case SaleDateFilter.any:
      return true;
    case SaleDateFilter.today:
      rangeStart = today;
      rangeEnd = today;
    case SaleDateFilter.tomorrow:
      rangeStart = today.add(const Duration(days: 1));
      rangeEnd = rangeStart;
    case SaleDateFilter.thisWeekend:
      if (today.weekday == DateTime.sunday) {
        rangeStart = today.subtract(const Duration(days: 1));
      } else {
        rangeStart = today.add(
          Duration(days: (DateTime.saturday - today.weekday) % 7),
        );
      }
      rangeEnd = rangeStart.add(const Duration(days: 1));
  }

  return sale.effectiveSchedule.any((day) {
    final saleDay = dateOnly(day.startsAt);
    return !saleDay.isBefore(rangeStart) && !saleDay.isAfter(rangeEnd);
  });
}

double _distanceMiles(LatLng from, LatLng to) {
  const earthRadiusMiles = 3958.8;
  final latitudeDelta = _degreesToRadians(to.latitude - from.latitude);
  final longitudeDelta = _degreesToRadians(to.longitude - from.longitude);
  final fromLatitude = _degreesToRadians(from.latitude);
  final toLatitude = _degreesToRadians(to.latitude);
  final haversine =
      math.sin(latitudeDelta / 2) * math.sin(latitudeDelta / 2) +
      math.cos(fromLatitude) *
          math.cos(toLatitude) *
          math.sin(longitudeDelta / 2) *
          math.sin(longitudeDelta / 2);
  return earthRadiusMiles *
      2 *
      math.atan2(math.sqrt(haversine), math.sqrt(1 - haversine));
}

double _degreesToRadians(double degrees) => degrees * math.pi / 180;

class SelectedPhoto {
  const SelectedPhoto.local({required this.file, required this.bytes})
    : existingUrl = null;

  const SelectedPhoto.existing(this.existingUrl) : file = null, bytes = null;

  final XFile? file;
  final Uint8List? bytes;
  final String? existingUrl;

  bool get isExisting => existingUrl != null;
}

class SaleDraftPhoto {
  const SaleDraftPhoto({
    required this.name,
    required this.mimeType,
    required this.bytes,
  });

  final String name;
  final String? mimeType;
  final Uint8List bytes;

  factory SaleDraftPhoto.fromMap(Map<dynamic, dynamic> data) {
    final rawBytes = data['bytes'];
    return SaleDraftPhoto(
      name: data['name'] as String? ?? 'draft-photo.jpg',
      mimeType: data['mimeType'] as String?,
      bytes: rawBytes is Uint8List
          ? rawBytes
          : Uint8List.fromList(List<int>.from(rawBytes as List)),
    );
  }

  factory SaleDraftPhoto.fromSelectedPhoto(SelectedPhoto photo) {
    final file = photo.file!;
    return SaleDraftPhoto(
      name: file.name,
      mimeType: file.mimeType,
      bytes: photo.bytes!,
    );
  }

  Map<String, dynamic> toMap() => {
    'name': name,
    'mimeType': mimeType,
    'bytes': bytes,
  };

  SelectedPhoto toSelectedPhoto() {
    final file = XFile.fromData(bytes, name: name, mimeType: mimeType);
    return SelectedPhoto.local(file: file, bytes: bytes);
  }
}

class SaleDraft {
  const SaleDraft({
    required this.updatedAt,
    required this.currentStep,
    required this.title,
    required this.address,
    this.unit = '',
    required this.description,
    required this.saleType,
    required this.selectedCategories,
    required this.customCategories,
    required this.photos,
    required this.schedule,
    required this.hasCustomizedDailyHours,
    this.startDate,
    this.endDate,
    this.latitude,
    this.longitude,
  });

  final DateTime updatedAt;
  final int currentStep;
  final String title;
  final String address;
  final String unit;
  final String description;
  final String saleType;
  final List<String> selectedCategories;
  final List<String> customCategories;
  final List<SaleDraftPhoto> photos;
  final DateTime? startDate;
  final DateTime? endDate;
  final List<SaleDayHours> schedule;
  final bool hasCustomizedDailyHours;
  final double? latitude;
  final double? longitude;

  String get displayTitle =>
      title.trim().isEmpty ? 'Untitled sale' : title.trim();

  bool get hasLocation => latitude != null && longitude != null;

  bool get hasContent =>
      photos.isNotEmpty ||
      title.trim().isNotEmpty ||
      address.trim().isNotEmpty ||
      unit.trim().isNotEmpty ||
      description.trim().isNotEmpty ||
      selectedCategories.isNotEmpty ||
      customCategories.isNotEmpty ||
      startDate != null ||
      endDate != null ||
      hasLocation ||
      saleType.trim().isNotEmpty;

  factory SaleDraft.fromMap(Map<dynamic, dynamic> data) {
    DateTime? optionalDate(String key) {
      final value = data[key];
      return value is int ? DateTime.fromMillisecondsSinceEpoch(value) : null;
    }

    final rawSchedule = data['schedule'];
    final schedule = rawSchedule is List
        ? rawSchedule.whereType<Map>().map((entry) {
            final startsAt = entry['startsAt'] as int;
            final endsAt = entry['endsAt'] as int;
            return SaleDayHours(
              startsAt: DateTime.fromMillisecondsSinceEpoch(startsAt),
              endsAt: DateTime.fromMillisecondsSinceEpoch(endsAt),
            );
          }).toList()
        : <SaleDayHours>[];
    final rawPhotos = data['photos'];
    final photos = rawPhotos is List
        ? rawPhotos
              .whereType<Map>()
              .map(SaleDraftPhoto.fromMap)
              .toList(growable: false)
        : <SaleDraftPhoto>[];

    return SaleDraft(
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        data['updatedAt'] as int? ?? 0,
      ),
      currentStep: (data['currentStep'] as int? ?? 0).clamp(0, 4),
      title: data['title'] as String? ?? '',
      address: data['address'] as String? ?? '',
      unit: data['unit'] as String? ?? '',
      description: data['description'] as String? ?? '',
      saleType: data['saleType'] as String? ?? 'Garage sale',
      selectedCategories: List<String>.from(
        data['selectedCategories'] as List? ?? const [],
      ),
      customCategories: List<String>.from(
        data['customCategories'] as List? ?? const [],
      ),
      photos: photos,
      startDate: optionalDate('startDate'),
      endDate: optionalDate('endDate'),
      schedule: schedule,
      hasCustomizedDailyHours:
          data['hasCustomizedDailyHours'] as bool? ?? false,
      latitude: (data['latitude'] as num?)?.toDouble(),
      longitude: (data['longitude'] as num?)?.toDouble(),
    );
  }

  Map<String, dynamic> toMap() => {
    'updatedAt': updatedAt.millisecondsSinceEpoch,
    'currentStep': currentStep,
    'title': title,
    'address': address,
    'unit': unit,
    'description': description,
    'saleType': saleType,
    'selectedCategories': selectedCategories,
    'customCategories': customCategories,
    'photos': photos.map((photo) => photo.toMap()).toList(growable: false),
    'startDate': startDate?.millisecondsSinceEpoch,
    'endDate': endDate?.millisecondsSinceEpoch,
    'schedule': schedule
        .map(
          (day) => {
            'startsAt': day.startsAt.millisecondsSinceEpoch,
            'endsAt': day.endsAt.millisecondsSinceEpoch,
          },
        )
        .toList(growable: false),
    'hasCustomizedDailyHours': hasCustomizedDailyHours,
    'latitude': latitude,
    'longitude': longitude,
  };
}

abstract class SaleDraftStore {
  Future<SaleDraft?> load();
  Future<void> save(SaleDraft draft);
  Future<void> clear();
  Future<AppShellState> loadShellState() async => const AppShellState();
  Future<void> saveShellState(AppShellState state) async {}
  Future<DirectionsProvider?> loadDirectionsProvider(String accountId) async =>
      null;
  Future<void> saveDirectionsProvider(
    String accountId,
    DirectionsProvider provider,
  ) async {}
  Future<ThemeMode> loadThemeMode() async => ThemeMode.system;
  Future<void> saveThemeMode(ThemeMode themeMode) async {}
}

class AppShellState {
  const AppShellState({this.selectedIndex = 0, this.isPosting = false});

  final int selectedIndex;
  final bool isPosting;
}

class HiveSaleDraftStore implements SaleDraftStore {
  HiveSaleDraftStore(this.box);

  static const _draftKey = 'currentSale';
  static const _shellStateKey = 'appShellState';
  final Box<dynamic> box;

  @override
  Future<SaleDraft?> load() async {
    final value = box.get(_draftKey);
    if (value is! Map) return null;
    try {
      return SaleDraft.fromMap(value);
    } catch (error) {
      debugPrint('Could not restore saved sale draft: $error');
      await clear();
      return null;
    }
  }

  @override
  Future<void> save(SaleDraft draft) => box.put(_draftKey, draft.toMap());

  @override
  Future<void> clear() => box.delete(_draftKey);

  @override
  Future<AppShellState> loadShellState() async {
    final value = box.get(_shellStateKey);
    if (value is! Map) return const AppShellState();
    return AppShellState(
      selectedIndex: (value['selectedIndex'] as int? ?? 0).clamp(0, 2),
      isPosting: value['isPosting'] as bool? ?? false,
    );
  }

  @override
  Future<void> saveShellState(AppShellState state) => box.put(_shellStateKey, {
    'selectedIndex': state.selectedIndex,
    'isPosting': state.isPosting,
  });

  @override
  Future<DirectionsProvider?> loadDirectionsProvider(String accountId) async {
    final value = box.get('directionsProvider:$accountId');
    return DirectionsProvider.values
        .where((item) => item.name == value)
        .firstOrNull;
  }

  @override
  Future<void> saveDirectionsProvider(
    String accountId,
    DirectionsProvider provider,
  ) => box.put('directionsProvider:$accountId', provider.name);

  @override
  Future<ThemeMode> loadThemeMode() async {
    final value = box.get('themeMode');
    return ThemeMode.values.where((mode) => mode.name == value).firstOrNull ??
        ThemeMode.system;
  }

  @override
  Future<void> saveThemeMode(ThemeMode themeMode) =>
      box.put('themeMode', themeMode.name);
}

String themeModeLabel(ThemeMode mode) => switch (mode) {
  ThemeMode.system => 'Use device setting',
  ThemeMode.light => 'Light',
  ThemeMode.dark => 'Dark',
};

IconData themeModeIcon(ThemeMode mode) => switch (mode) {
  ThemeMode.system => Icons.brightness_auto_outlined,
  ThemeMode.light => Icons.light_mode_outlined,
  ThemeMode.dark => Icons.dark_mode_outlined,
};

class DisplayPreferences extends ChangeNotifier {
  DisplayPreferences();

  static final instance = DisplayPreferences();

  SaleDraftStore? _store;
  ThemeMode _themeMode = ThemeMode.system;

  ThemeMode get themeMode => _themeMode;

  Future<void> initialize(SaleDraftStore store) async {
    _store = store;
    _themeMode = await store.loadThemeMode();
    notifyListeners();
  }

  Future<void> setThemeMode(ThemeMode themeMode) async {
    if (_themeMode == themeMode) return;
    _themeMode = themeMode;
    notifyListeners();
    await _store?.saveThemeMode(themeMode);
  }
}

enum DirectionsProvider { appleMaps, googleMaps, waze }

String directionsProviderLabel(DirectionsProvider provider) =>
    switch (provider) {
      DirectionsProvider.appleMaps => 'Apple Maps',
      DirectionsProvider.googleMaps => 'Google Maps',
      DirectionsProvider.waze => 'Waze',
    };

IconData directionsProviderIcon(DirectionsProvider provider) =>
    switch (provider) {
      DirectionsProvider.appleMaps => Icons.map_outlined,
      DirectionsProvider.googleMaps => Icons.pin_drop_outlined,
      DirectionsProvider.waze => Icons.directions_car_outlined,
    };

class DirectionsPreferences extends ChangeNotifier {
  DirectionsPreferences();

  static final instance = DirectionsPreferences();

  SaleDraftStore? _store;
  String? _accountId;
  DirectionsProvider? _provider;

  DirectionsProvider? get provider => _provider;

  Future<void> initialize(SaleDraftStore store, String accountId) async {
    _store = store;
    _accountId = accountId;
    _provider = await store.loadDirectionsProvider(accountId);
    notifyListeners();
  }

  Future<void> setProvider(DirectionsProvider provider) async {
    _provider = provider;
    notifyListeners();
    final store = _store;
    final accountId = _accountId;
    if (store != null && accountId != null) {
      await store.saveDirectionsProvider(accountId, provider);
    }
  }
}

Widget selectedPhotoImage(SelectedPhoto photo, {BoxFit fit = BoxFit.cover}) {
  if (photo.isExisting) {
    return Image.network(
      photo.existingUrl!,
      fit: fit,
      webHtmlElementStrategy: WebHtmlElementStrategy.prefer,
      errorBuilder: (context, _, _) => ColoredBox(
        color: Theme.of(context).colorScheme.secondaryContainer,
        child: Icon(
          Icons.broken_image_outlined,
          color: Theme.of(context).colorScheme.primary,
          size: 38,
        ),
      ),
    );
  }
  return Image.memory(photo.bytes!, fit: fit);
}

String? postingValidationMessage({
  required int step,
  required int photoCount,
  required String title,
  required String description,
  required int categoryCount,
  required String address,
  required bool hasLocation,
  required DateTime? startsAt,
  required DateTime? endsAt,
  required DateTime now,
  List<SaleDayHours> schedule = const [],
}) {
  if (step == 0 && photoCount == 0) {
    return 'Add a featured photo before continuing.';
  }

  if (step == 1) {
    final trimmedTitle = title.trim();
    final trimmedDescription = description.trim();
    if (trimmedTitle.length < 3) return 'Enter a sale title.';
    if (trimmedTitle.length > 100) {
      return 'Keep the sale title under 100 characters.';
    }
    if (trimmedDescription.length < 10) {
      return 'Add a short description with at least 10 characters.';
    }
    if (trimmedDescription.length > 500) {
      return 'Keep the description under 500 characters.';
    }
    if (categoryCount == 0) return 'Choose at least one category.';
  }

  if (step == 2) {
    final trimmedAddress = address.trim();
    if (trimmedAddress.length < 6) return 'Enter the sale address.';
    if (trimmedAddress.length > 200) {
      return 'Keep the address under 200 characters.';
    }
    if (!hasLocation) return 'Set the exact map location.';
  }

  if (step == 3) {
    if (startsAt == null || endsAt == null) {
      return 'Choose the start and end date and time.';
    }
    for (final day in schedule) {
      if (!day.endsAt.isAfter(day.startsAt)) {
        return 'Closing time must be after opening time on '
            '${formatSaleDate(day.startsAt, includeYear: false)}.';
      }
    }
    if (!endsAt.isAfter(startsAt)) {
      return 'End time must be after the start time.';
    }
    if (!endsAt.isAfter(now)) return 'The sale must end in the future.';
  }

  return null;
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.draftStore});

  final SaleDraftStore draftStore;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int selectedIndex = 0;
  bool isPosting = false;
  ShopperFilters shopperFilters = const ShopperFilters();
  LatLng? shopperLocation;
  Future<LatLng?>? shopperLocationRequest;
  final postSaleKey = GlobalKey<_PostSalePlaceholderState>();
  SaleDraft? saleDraft;
  bool draftLoaded = false;
  late Stream<QuerySnapshot<Map<String, dynamic>>> salesStream;
  bool hasReceivedServerSales = false;

  @override
  void initState() {
    super.initState();
    salesStream = createSalesStream();
    loadSavedState();
  }

  Future<void> loadSavedState() async {
    final draft = await widget.draftStore.load();
    final shellState = await widget.draftStore.loadShellState();
    if (!mounted) return;
    setState(() {
      saleDraft = draft;
      selectedIndex = shellState.selectedIndex;
      isPosting = shellState.isPosting;
      draftLoaded = true;
    });
  }

  void saveShellState() {
    unawaited(
      widget.draftStore.saveShellState(
        AppShellState(selectedIndex: selectedIndex, isPosting: isPosting),
      ),
    );
  }

  Future<void> saveDraft(SaleDraft? draft) async {
    if (draft == null || !draft.hasContent) {
      await widget.draftStore.clear();
      if (mounted && saleDraft != null) setState(() => saleDraft = null);
      return;
    }
    await widget.draftStore.save(draft);
    if (mounted) setState(() => saleDraft = draft);
  }

  Future<void> discardDraft() async {
    await widget.draftStore.clear();
    postSaleKey.currentState?.clearDraftForm();
    if (mounted) setState(() => saleDraft = null);
  }

  void startPosting() {
    setState(() {
      selectedIndex = 2;
      isPosting = true;
    });
    saveShellState();
  }

  void saveDraftAndExit() {
    setState(() {
      selectedIndex = 2;
      isPosting = false;
    });
    saveShellState();
  }

  Future<void> discardDraftAndExit() async {
    await discardDraft();
    if (mounted) {
      setState(() {
        selectedIndex = 2;
        isPosting = false;
      });
      saveShellState();
    }
  }

  void selectDestination(int index) {
    if (isPosting) {
      final postState = postSaleKey.currentState;
      if (postState != null) unawaited(postState.saveDraftNow());
    }
    setState(() {
      selectedIndex = index;
      isPosting = false;
    });
    saveShellState();
    if (index == 1 && shopperLocation == null) {
      unawaited(loadShopperLocation());
    }
  }

  Future<LatLng?> loadShopperLocation() async {
    final knownLocation = shopperLocation;
    if (knownLocation != null) return knownLocation;
    final inFlightRequest = shopperLocationRequest;
    if (inFlightRequest != null) return inFlightRequest;

    final request = getShopperLocation();
    shopperLocationRequest = request;
    final location = await request;
    if (identical(shopperLocationRequest, request)) {
      shopperLocationRequest = null;
    }
    if (location != null && mounted) {
      setState(() => shopperLocation = location);
    }
    return location;
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> createSalesStream() {
    return FirebaseFirestore.instance
        .collection('sales')
        .snapshots(includeMetadataChanges: true);
  }

  void retrySales() {
    setState(() {
      hasReceivedServerSales = false;
      salesStream = createSalesStream();
    });
  }

  Future<void> openShopperFilters(List<Sale> availableSales) async {
    final saleTypes = availableSales.map((sale) => sale.type).toSet().toList()
      ..sort();
    final categories =
        availableSales.expand((sale) => sale.categories).toSet().toList()
          ..sort();
    final nextFilters = await showModalBottomSheet<ShopperFilters>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => ShopperFilterSheet(
        initialFilters: shopperFilters,
        saleTypes: saleTypes,
        categories: categories,
      ),
    );
    if (nextFilters == null || !mounted) return;

    var appliedFilters = nextFilters;
    if (nextFilters.maxDistanceMiles != null && shopperLocation == null) {
      final location = await loadShopperLocation();
      if (!mounted) return;
      if (location == null) {
        appliedFilters = nextFilters.withoutDistance();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Distance was not applied. Allow location access to filter nearby sales.',
            ),
          ),
        );
      }
    }

    setState(() => shopperFilters = appliedFilters);
  }

  Future<LatLng?> getShopperLocation() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return null;
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return null;
      }
      if (!kIsWeb) {
        final lastKnownPosition = await Geolocator.getLastKnownPosition();
        if (lastKnownPosition != null) {
          return LatLng(
            lastKnownPosition.latitude,
            lastKnownPosition.longitude,
          );
        }
      }
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.low,
          timeLimit: Duration(seconds: 8),
        ),
      );
      return LatLng(position.latitude, position.longitude);
    } catch (error) {
      debugPrint('Could not get shopper location: $error');
      return null;
    }
  }

  void clearShopperFilters() {
    setState(() => shopperFilters = const ShopperFilters());
  }

  Future<void> saveSale(Sale sale, List<SelectedPhoto> photos) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('No signed-in Firebase user.');
    if (sale.ownerId != null && sale.ownerId != user.uid) {
      throw StateError('This sale belongs to a different user.');
    }

    final isEditing = sale.id != null;
    final saleReference = isEditing
        ? FirebaseFirestore.instance.collection('sales').doc(sale.id)
        : FirebaseFirestore.instance.collection('sales').doc();
    final uploadedReferences = <Reference>[];
    final photoUrls = <String>[];

    try {
      for (var index = 0; index < photos.length; index++) {
        final photo = photos[index];
        if (photo.isExisting) {
          photoUrls.add(photo.existingUrl!);
          continue;
        }

        final file = photo.file!;
        final bytes = photo.bytes!;
        final rawExtension = file.name.contains('.')
            ? file.name.split('.').last.toLowerCase()
            : 'jpg';
        final extension = RegExp(r'^[a-z0-9]+$').hasMatch(rawExtension)
            ? rawExtension
            : 'jpg';
        final storageReference = FirebaseStorage.instance.ref().child(
          'salePhotos/${user.uid}/${saleReference.id}/'
          '${DateTime.now().microsecondsSinceEpoch}-$index.$extension',
        );

        await storageReference.putData(
          bytes,
          SettableMetadata(contentType: file.mimeType ?? 'image/jpeg'),
        );
        uploadedReferences.add(storageReference);
        photoUrls.add(await storageReference.getDownloadURL());
      }

      final saleData = sale.toFirestore(
        user.uid,
        uploadedPhotoUrls: photoUrls,
        includeCreatedAt: !isEditing,
      );
      if (isEditing) {
        await saleReference.update(saleData);
      } else {
        await saleReference.set(saleData);
        unawaited(PilotMeasurement.instance.record('listing_submission'));
      }
    } catch (error) {
      for (final reference in uploadedReferences) {
        try {
          await reference.delete();
        } catch (cleanupError) {
          debugPrint('Could not clean up failed upload: $cleanupError');
        }
      }
      rethrow;
    }

    if (isEditing) {
      final removedUrls = sale.photoUrls.where(
        (existingUrl) => !photoUrls.contains(existingUrl),
      );
      for (final url in removedUrls) {
        await deleteStoredPhoto(url);
      }
    }

    if (mounted) {
      setState(() {
        selectedIndex = 2;
        isPosting = false;
      });
      saveShellState();
    }
  }

  Future<void> deleteStoredPhoto(String url) async {
    try {
      await FirebaseStorage.instance.refFromURL(url).delete();
    } catch (error) {
      debugPrint('Could not delete sale photo $url: $error');
    }
  }

  Future<void> endSale(Sale sale) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || sale.id == null || sale.ownerId != user.uid) {
      throw StateError('You cannot end this sale.');
    }
    await FirebaseFirestore.instance.collection('sales').doc(sale.id).update({
      'status': 'ended',
    });
  }

  Future<void> deleteSale(Sale sale) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || sale.id == null || sale.ownerId != user.uid) {
      throw StateError('You cannot delete this sale.');
    }

    await FirebaseFirestore.instance.collection('sales').doc(sale.id).delete();
    for (final url in sale.photoUrls) {
      await deleteStoredPhoto(url);
    }
  }

  Future<void> editSale(Sale sale) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            PostSalePlaceholder(onSalePosted: saveSale, initialSale: sale),
      ),
    );
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sale updated successfully.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!draftLoaded) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: salesStream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          debugPrint('Could not load Firestore sales: ${snapshot.error}');
        }

        final now = DateTime.now();
        final allSales = <Sale>[];
        if (snapshot.hasData) {
          for (final document in snapshot.data!.docs) {
            try {
              final sale = Sale.fromFirestore(document);
              allSales.add(sale);
            } catch (error) {
              debugPrint('Skipping invalid sale ${document.id}: $error');
            }
          }
        }
        final visibleSales = allSales
            .where((sale) => sale.isVisibleAt(now))
            .toList();
        visibleSales.sort((a, b) {
          final aStart = a.startsAt ?? DateTime.fromMillisecondsSinceEpoch(0);
          final bStart = b.startsAt ?? DateTime.fromMillisecondsSinceEpoch(0);
          return aStart.compareTo(bStart);
        });
        final filteredSales = filterSales(
          visibleSales,
          shopperFilters,
          now: now,
          shopperLocation: shopperLocation,
        );

        final isLoading =
            snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData;
        final isFromCache =
            snapshot.hasData && snapshot.data!.metadata.isFromCache;
        if (snapshot.hasData && !isFromCache) {
          hasReceivedServerSales = true;
        }
        final isOffline = shouldShowOfflineSales(
          isFromCache: isFromCache,
          hasReceivedServerData: hasReceivedServerSales,
          hasPendingWrites:
              snapshot.hasData && snapshot.data!.metadata.hasPendingWrites,
        );
        final currentUserId = FirebaseAuth.instance.currentUser?.uid;
        final ownSales =
            allSales.where((sale) => sale.ownerId == currentUserId).toList()
              ..sort((a, b) {
                final aStart =
                    a.startsAt ?? DateTime.fromMillisecondsSinceEpoch(0);
                final bStart =
                    b.startsAt ?? DateTime.fromMillisecondsSinceEpoch(0);
                return bStart.compareTo(aStart);
              });

        final pages = [
          SalesListScreen(
            sales: filteredSales,
            hasUpcomingSales: visibleSales.isNotEmpty,
            filters: shopperFilters,
            onOpenFilters: () => openShopperFilters(visibleSales),
            onClearFilters: clearShopperFilters,
            onFiltersChanged: (filters) =>
                setState(() => shopperFilters = filters),
            isLoading: isLoading,
            isOffline: isOffline,
            error: snapshot.error,
            onRetry: retrySales,
          ),
          MapScreen(
            sales: filteredSales,
            shopperLocation: shopperLocation,
            onLocateMe: loadShopperLocation,
            hasUpcomingSales: visibleSales.isNotEmpty,
            filters: shopperFilters,
            onOpenFilters: () => openShopperFilters(visibleSales),
            onClearFilters: clearShopperFilters,
            isLoading: isLoading,
            isOffline: isOffline,
            error: snapshot.error,
            onRetry: retrySales,
          ),
          MyListingsScreen(
            sales: ownSales,
            isLoading: isLoading,
            isOffline: isOffline,
            error: snapshot.error,
            onRetry: retrySales,
            onEdit: editSale,
            onEnd: endSale,
            onDelete: deleteSale,
            onCreateSale: startPosting,
            draft: saleDraft,
            onOpenDraft: startPosting,
            onDiscardDraft: discardDraft,
          ),
          PostSalePlaceholder(
            key: postSaleKey,
            onSalePosted: saveSale,
            initialDraft: saleDraft,
            onDraftChanged: saveDraft,
            onSaveDraftAndExit: saveDraftAndExit,
            onDiscardDraftAndExit: discardDraftAndExit,
          ),
        ];

        return Scaffold(
          body: IndexedStack(
            index: isPosting ? 3 : selectedIndex,
            children: pages,
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: selectedIndex,
            onDestinationSelected: selectDestination,
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.view_list_outlined),
                selectedIcon: Icon(Icons.view_list),
                label: 'Sales',
              ),
              NavigationDestination(
                icon: Icon(Icons.map_outlined),
                selectedIcon: Icon(Icons.map),
                label: 'Map',
              ),
              NavigationDestination(
                icon: Icon(Icons.inventory_2_outlined),
                selectedIcon: Icon(Icons.inventory_2),
                label: 'My sales',
              ),
            ],
          ),
        );
      },
    );
  }
}

void openFeedbackAndPrivacy(BuildContext context) {
  Navigator.of(
    context,
  ).push(MaterialPageRoute(builder: (_) => const FeedbackPrivacyScreen()));
}

class BetaInfoButton extends StatelessWidget {
  const BetaInfoButton({super.key});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: 'Settings and privacy',
      onPressed: () => openFeedbackAndPrivacy(context),
      icon: const Icon(Icons.settings_outlined),
    );
  }
}

class FeedbackPrivacyScreen extends StatelessWidget {
  const FeedbackPrivacyScreen({super.key, this.onSendFeedback});

  final Future<bool> Function(Uri uri)? onSendFeedback;

  Future<void> chooseAppearance(BuildContext context) async {
    final selected = await showModalBottomSheet<ThemeMode>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(12, 4, 12, 8),
                child: Text(
                  'Appearance',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
                ),
              ),
              for (final mode in ThemeMode.values)
                ListTile(
                  leading: Icon(themeModeIcon(mode)),
                  title: Text(themeModeLabel(mode)),
                  trailing: DisplayPreferences.instance.themeMode == mode
                      ? Icon(
                          Icons.check_circle,
                          color: Theme.of(sheetContext).colorScheme.primary,
                        )
                      : null,
                  onTap: () => Navigator.pop(sheetContext, mode),
                ),
            ],
          ),
        ),
      ),
    );
    if (selected != null) {
      await DisplayPreferences.instance.setThemeMode(selected);
    }
  }

  Future<void> sendFeedback(BuildContext context) async {
    final uri = Uri(
      scheme: 'mailto',
      path: 'beta@buymour.com',
      queryParameters: const {'subject': 'BuyMour beta feedback'},
    );
    final launched = await (onSendFeedback?.call(uri) ?? launchUrl(uri));
    if (!launched && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Email beta@buymour.com to share feedback.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Settings & privacy')),
      body: AnimatedBuilder(
        animation: Listenable.merge([
          DirectionsPreferences.instance,
          DisplayPreferences.instance,
        ]),
        builder: (context, _) => ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          children: [
            const Text(
              'Preferences',
              style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 10),
            Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                leading: const Icon(Icons.directions_outlined),
                title: const Text(
                  'Directions app',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  DirectionsPreferences.instance.provider == null
                      ? 'Choose when you first get directions'
                      : directionsProviderLabel(
                          DirectionsPreferences.instance.provider!,
                        ),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  final provider = await showDirectionsProviderPicker(
                    context,
                    selected: DirectionsPreferences.instance.provider,
                  );
                  if (provider != null) {
                    await DirectionsPreferences.instance.setProvider(provider);
                  }
                },
              ),
            ),
            const SizedBox(height: 10),
            Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                leading: Icon(
                  themeModeIcon(DisplayPreferences.instance.themeMode),
                ),
                title: const Text(
                  'Appearance',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  themeModeLabel(DisplayPreferences.instance.themeMode),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => chooseAppearance(context),
              ),
            ),
            const SizedBox(height: 30),
            Icon(Icons.forum_outlined, size: 48, color: colorScheme.primary),
            const SizedBox(height: 14),
            const Text(
              'Help shape BuyMour',
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 8),
            const Text(
              'Found a bug or have an idea? Send it directly to the BuyMour beta team.',
              style: TextStyle(fontSize: 16, height: 1.45),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: () => sendFeedback(context),
              icon: const Icon(Icons.email_outlined),
              label: const Text('Send beta feedback'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
              ),
            ),
            const SizedBox(height: 30),
            const Text(
              'Your privacy during the beta',
              style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 14),
            const _PrivacyItem(
              icon: Icons.person_outline,
              title: 'Account',
              text:
                  'BuyMour creates an anonymous Firebase account for this app installation. You do not need to provide a name, email address, or password to browse or post.',
            ),
            const _PrivacyItem(
              icon: Icons.public_outlined,
              title: 'Public sale information',
              text:
                  'Anything you add to a sale listing—including its title, description, categories, schedule, address, map location, and photos—is visible to other BuyMour users.',
            ),
            const _PrivacyItem(
              icon: Icons.photo_library_outlined,
              title: 'Photos and listings',
              text:
                  'Listings are stored in Firebase. Uploaded photos are stored with the listing and are removed when you permanently delete that listing.',
            ),
            const _PrivacyItem(
              icon: Icons.near_me_outlined,
              title: 'Nearby sales',
              text:
                  'BuyMour asks for your device location when you open the Map or choose a distance filter. Your current location is used on your device to center the map and compare distances. It is not added to your listing or stored in Firebase.',
            ),
            const _PrivacyItem(
              icon: Icons.analytics_outlined,
              title: 'Beta measurement',
              text:
                  'BuyMour uses Firebase Analytics to record app opens, sale-detail opens, directions taps, and successful new listings. Firebase also supplies basic app, device, operating-system, session, and general-region information. Advertising identifiers and ad personalization are disabled. Analytics does not include listing titles, addresses, descriptions, photos, or confirmation that anyone attended a sale.',
            ),
            const _PrivacyItem(
              icon: Icons.email_outlined,
              title: 'Feedback email',
              text:
                  'The feedback button opens your email app. You choose what to send, and the email address you send from will be visible to beta@buymour.com.',
            ),
            const SizedBox(height: 6),
            Text(
              'Questions? Email beta@buymour.com',
              style: TextStyle(
                color: colorScheme.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PrivacyItem extends StatelessWidget {
  const _PrivacyItem({
    required this.icon,
    required this.title,
    required this.text,
  });

  final IconData icon;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 3),
                Text(
                  text,
                  style: TextStyle(color: mutedTextColor(context), height: 1.4),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class MapScreen extends StatefulWidget {
  const MapScreen({
    super.key,
    required this.sales,
    this.shopperLocation,
    this.onLocateMe,
    this.hasUpcomingSales = false,
    this.filters = const ShopperFilters(),
    this.onOpenFilters,
    this.onClearFilters,
    required this.isLoading,
    required this.isOffline,
    required this.error,
    required this.onRetry,
  });

  final List<Sale> sales;
  final LatLng? shopperLocation;
  final Future<LatLng?> Function()? onLocateMe;
  final bool hasUpcomingSales;
  final ShopperFilters filters;
  final VoidCallback? onOpenFilters;
  final VoidCallback? onClearFilters;
  final bool isLoading;
  final bool isOffline;
  final Object? error;
  final VoidCallback onRetry;

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  static const defaultCenter = LatLng(39.8283, -98.5795);
  GoogleMapController? mapController;
  Sale? selectedSale;
  bool showPinLegend = false;
  bool isLocating = false;
  Map<String, BitmapDescriptor> markerIcons = const {};
  Map<String, BitmapDescriptor> selectedMarkerIcons = const {};

  @override
  void initState() {
    super.initState();
    loadMarkerIcons();
  }

  @override
  void dispose() {
    final controller = mapController;
    mapController = null;
    controller?.dispose();
    super.dispose();
  }

  String get salesSignature => widget.sales
      .map((sale) => '${sale.latitude},${sale.longitude}')
      .join('|');

  @override
  void didUpdateWidget(covariant MapScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.shopperLocation != null &&
        widget.shopperLocation != oldWidget.shopperLocation) {
      scheduleCameraUpdate(() => moveCameraToLocation(widget.shopperLocation!));
    } else {
      final oldSignature = oldWidget.sales
          .map((sale) => '${sale.latitude},${sale.longitude}')
          .join('|');
      if (oldSignature != salesSignature) {
        scheduleCameraUpdate(moveCameraToSales);
      }
    }

    final currentSelection = selectedSale;
    if (currentSelection != null) {
      final selectionId = _saleMarkerId(currentSelection);
      final matchingSales = widget.sales.where(
        (sale) => _saleMarkerId(sale) == selectionId,
      );
      selectedSale = matchingSales.isEmpty ? null : matchingSales.first;
    }
  }

  String _saleMarkerId(Sale sale) =>
      sale.id ??
      '${sale.title}-${sale.address}-${sale.latitude}-${sale.longitude}';

  void selectSale(Sale sale) {
    setState(() => selectedSale = sale);
  }

  void dismissSalePreview() {
    if (selectedSale == null) return;
    setState(() => selectedSale = null);
  }

  Future<void> loadMarkerIcons() async {
    final normal = <String, BitmapDescriptor>{};
    final selected = <String, BitmapDescriptor>{};
    for (final type in _mapPinSaleTypes) {
      normal[type] = await createMapMarkerIcon(type);
      selected[type] = await createMapMarkerIcon(type, selected: true);
    }
    if (!mounted) return;
    setState(() {
      markerIcons = normal;
      selectedMarkerIcons = selected;
    });
  }

  void scheduleCameraUpdate(Future<void> Function() update) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || mapController == null) return;
      unawaited(runCameraUpdate(update));
    });
  }

  Future<void> runCameraUpdate(Future<void> Function() update) async {
    try {
      await update();
    } catch (error) {
      debugPrint('Could not update the map camera: $error');
    }
  }

  Future<void> moveCameraToSales() async {
    final controller = mapController;
    if (controller == null || widget.sales.isEmpty) return;

    if (widget.sales.length == 1) {
      await controller.animateCamera(
        CameraUpdate.newLatLngZoom(widget.sales.first.location, 14),
      );
      return;
    }

    var minLatitude = widget.sales.first.location.latitude;
    var maxLatitude = minLatitude;
    var minLongitude = widget.sales.first.location.longitude;
    var maxLongitude = minLongitude;

    for (final sale in widget.sales.skip(1)) {
      final location = sale.location;
      minLatitude = minLatitude < location.latitude
          ? minLatitude
          : location.latitude;
      maxLatitude = maxLatitude > location.latitude
          ? maxLatitude
          : location.latitude;
      minLongitude = minLongitude < location.longitude
          ? minLongitude
          : location.longitude;
      maxLongitude = maxLongitude > location.longitude
          ? maxLongitude
          : location.longitude;
    }

    if (minLatitude == maxLatitude && minLongitude == maxLongitude) {
      await controller.animateCamera(
        CameraUpdate.newLatLngZoom(widget.sales.first.location, 14),
      );
      return;
    }

    await controller.animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(
          southwest: LatLng(minLatitude, minLongitude),
          northeast: LatLng(maxLatitude, maxLongitude),
        ),
        64,
      ),
    );
  }

  Future<void> moveCameraToLocation(LatLng location) async {
    await mapController?.animateCamera(
      CameraUpdate.newLatLngZoom(location, 14),
    );
  }

  Future<void> centerOnShopper() async {
    final knownLocation = widget.shopperLocation;
    if (knownLocation != null) {
      await moveCameraToLocation(knownLocation);
      return;
    }
    if (isLocating) return;
    setState(() => isLocating = true);
    final location = await widget.onLocateMe?.call();
    if (!mounted) return;
    setState(() => isLocating = false);
    if (location == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Turn on location access to center the map on your position.',
          ),
        ),
      );
      return;
    }
    await moveCameraToLocation(location);
  }

  @override
  Widget build(BuildContext context) {
    final markers = widget.sales.map((sale) {
      final type = mapPinSaleType(sale.type);
      final isSelected =
          selectedSale != null &&
          _saleMarkerId(selectedSale!) == _saleMarkerId(sale);
      return Marker(
        markerId: MarkerId(_saleMarkerId(sale)),
        position: sale.location,
        icon:
            (isSelected ? selectedMarkerIcons[type] : markerIcons[type]) ??
            BitmapDescriptor.defaultMarkerWithHue(
              mapMarkerHueForSaleType(type),
            ),
        zIndexInt: isSelected ? 1 : 0,
        onTap: () => selectSale(sale),
      );
    }).toSet();

    return SafeArea(
      bottom: false,
      child: Stack(
        children: [
          Positioned.fill(
            child: GoogleMap(
              initialCameraPosition: CameraPosition(
                target: widget.shopperLocation ?? defaultCenter,
                zoom: widget.shopperLocation == null ? 3.5 : 14,
              ),
              style: Theme.of(context).brightness == Brightness.dark
                  ? shopperDarkMapStyle
                  : shopperMapStyle,
              markers: markers,
              mapToolbarEnabled: false,
              zoomControlsEnabled: false,
              compassEnabled: true,
              myLocationEnabled: widget.shopperLocation != null,
              myLocationButtonEnabled: false,
              onTap: (_) => dismissSalePreview(),
              onMapCreated: (controller) {
                mapController = controller;
                final location = widget.shopperLocation;
                if (location != null) {
                  scheduleCameraUpdate(() => moveCameraToLocation(location));
                } else {
                  scheduleCameraUpdate(moveCameraToSales);
                }
              },
            ),
          ),
          if (widget.isLoading)
            const _MapStatusCard(
              icon: Icons.cloud_download_outlined,
              title: 'Loading sales…',
              showProgress: true,
            )
          else if (widget.error != null && widget.sales.isEmpty)
            _MapStatusCard(
              icon: Icons.cloud_off_outlined,
              title: 'Could not load sales',
              message: 'Check your connection and try again.',
              actionLabel: 'Try again',
              onAction: widget.onRetry,
            )
          else if (widget.isOffline && widget.sales.isEmpty)
            _MapStatusCard(
              icon: Icons.wifi_off_outlined,
              title: 'You appear to be offline',
              message: 'Connect to the internet to find current sales.',
              actionLabel: 'Try again',
              onAction: widget.onRetry,
            )
          else if (widget.sales.isEmpty)
            _MapStatusCard(
              top: 72,
              icon: widget.filters.isEmpty || !widget.hasUpcomingSales
                  ? Icons.location_off_outlined
                  : Icons.filter_alt_off_outlined,
              title: widget.filters.isEmpty || !widget.hasUpcomingSales
                  ? 'No upcoming sales yet'
                  : 'No sales match these filters',
              message: widget.filters.isEmpty || !widget.hasUpcomingSales
                  ? 'Newly posted sales will appear here.'
                  : 'Try changing or clearing your filters.',
              actionLabel: widget.filters.isEmpty || !widget.hasUpcomingSales
                  ? null
                  : 'Clear filters',
              onAction: widget.filters.isEmpty || !widget.hasUpcomingSales
                  ? null
                  : widget.onClearFilters,
            )
          else ...[
            if (widget.isOffline || widget.error != null)
              _MapStatusCard(
                top: 116,
                icon: Icons.wifi_off_outlined,
                title: widget.error != null
                    ? 'Could not refresh sales'
                    : 'Showing saved results',
                message: widget.error != null
                    ? 'The displayed sales may be out of date.'
                    : 'These sales may be out of date while you are offline.',
                actionLabel: 'Retry',
                onAction: widget.onRetry,
              ),
            if (selectedSale == null)
              Positioned(
                left: 16,
                bottom: 20,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surface,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x22000000),
                        blurRadius: 16,
                        offset: Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Text(
                    '${widget.sales.length} upcoming '
                    '${widget.sales.length == 1 ? 'sale' : 'sales'}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              )
            else
              Positioned(
                left: 12,
                right: 12,
                bottom: 16,
                child: _MapSalePreviewCard(
                  sale: selectedSale!,
                  onClose: dismissSalePreview,
                  onOpen: () => openSale(context, selectedSale!),
                ),
              ),
          ],
          Positioned(
            top: 12,
            left: 12,
            child: _FilterButton(
              activeCount: widget.filters.activeCount,
              onPressed: widget.onOpenFilters,
              compact: true,
            ),
          ),
          if (widget.sales.isNotEmpty)
            Positioned(
              top: 64,
              left: 12,
              child: _MapPinLegend(
                sales: widget.sales,
                expanded: showPinLegend,
                hasSelection: selectedSale != null,
                onToggle: () => setState(() => showPinLegend = !showPinLegend),
              ),
            ),
          const Positioned(top: 12, right: 12, child: _MapInfoButton()),
          Positioned(
            top: 64,
            right: 12,
            child: _MapLocationButton(
              onPressed: centerOnShopper,
              isLoading: isLocating,
            ),
          ),
        ],
      ),
    );
  }
}

const _mapPinSaleTypes = [
  'Garage sale',
  'Yard sale',
  'Estate sale',
  'Community sale',
  'Moving sale',
  'Church sale',
  'Other',
];

const shopperMapStyle = '''
[
  {"featureType":"poi","elementType":"all","stylers":[{"visibility":"off"}]},
  {"featureType":"transit.station","elementType":"all","stylers":[{"visibility":"off"}]}
]
''';

const shopperDarkMapStyle = '''
[
  {"elementType":"geometry","stylers":[{"color":"#24212b"}]},
  {"elementType":"labels.text.fill","stylers":[{"color":"#d8d1e4"}]},
  {"elementType":"labels.text.stroke","stylers":[{"color":"#24212b"}]},
  {"featureType":"administrative.locality","elementType":"labels.text.fill","stylers":[{"color":"#efe8f7"}]},
  {"featureType":"poi","elementType":"all","stylers":[{"visibility":"off"}]},
  {"featureType":"road","elementType":"geometry","stylers":[{"color":"#3a3544"}]},
  {"featureType":"road","elementType":"geometry.stroke","stylers":[{"color":"#1d1a22"}]},
  {"featureType":"road","elementType":"labels.text.fill","stylers":[{"color":"#c9c2d3"}]},
  {"featureType":"transit.station","elementType":"all","stylers":[{"visibility":"off"}]},
  {"featureType":"water","elementType":"geometry","stylers":[{"color":"#11131a"}]},
  {"featureType":"water","elementType":"labels.text.fill","stylers":[{"color":"#8f8a98"}]}
]
''';

String mapPinSaleType(String saleType) {
  final normalized = saleType.trim().toLowerCase();
  return _mapPinSaleTypes.firstWhere(
    (type) => type.toLowerCase() == normalized,
    orElse: () => 'Other',
  );
}

String saleTypeDisplayLabel(String saleType) {
  final normalized = mapPinSaleType(saleType);
  if (!normalized.endsWith(' sale')) return normalized;
  return '${normalized.substring(0, normalized.length - 5)} Sale';
}

double mapMarkerHueForSaleType(String saleType) {
  return switch (mapPinSaleType(saleType)) {
    'Garage sale' => BitmapDescriptor.hueViolet,
    'Yard sale' => BitmapDescriptor.hueGreen,
    'Estate sale' => BitmapDescriptor.hueOrange,
    'Community sale' => BitmapDescriptor.hueAzure,
    'Moving sale' => BitmapDescriptor.hueRose,
    'Church sale' => BitmapDescriptor.hueCyan,
    _ => BitmapDescriptor.hueYellow,
  };
}

Color mapMarkerColorForSaleType(String saleType) {
  return switch (mapPinSaleType(saleType)) {
    'Garage sale' => const Color(0xFF7B45C7),
    'Yard sale' => const Color(0xFF32A852),
    'Estate sale' => const Color(0xFFF28C28),
    'Community sale' => const Color(0xFF2389DA),
    'Moving sale' => const Color(0xFFE64A8B),
    'Church sale' => const Color(0xFF19A7AE),
    _ => const Color(0xFFE0B51B),
  };
}

class SaleTypeSymbol extends StatelessWidget {
  const SaleTypeSymbol({
    super.key,
    required this.saleType,
    required this.color,
    this.size = 24,
  });

  final String saleType;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      key: Key('sale-type-symbol-${mapPinSaleType(saleType)}'),
      dimension: size,
      child: CustomPaint(
        painter: _SaleTypeSymbolPainter(saleType: saleType, color: color),
      ),
    );
  }
}

class _SaleTypeSymbolPainter extends CustomPainter {
  const _SaleTypeSymbolPainter({required this.saleType, required this.color});

  final String saleType;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    _paintSaleTypeSymbol(canvas, Offset.zero & size, saleType, color);
  }

  @override
  bool shouldRepaint(_SaleTypeSymbolPainter oldDelegate) =>
      saleType != oldDelegate.saleType || color != oldDelegate.color;
}

void _paintSaleTypeSymbol(
  Canvas canvas,
  Rect bounds,
  String saleType,
  Color color,
) {
  final scale = math.min(bounds.width, bounds.height) / 24;
  final origin = Offset(
    bounds.left + (bounds.width - 24 * scale) / 2,
    bounds.top + (bounds.height - 24 * scale) / 2,
  );
  canvas.save();
  canvas.translate(origin.dx, origin.dy);
  canvas.scale(scale);

  final stroke = Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.9
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..isAntiAlias = true;
  final fill = Paint()
    ..color = color
    ..style = PaintingStyle.fill
    ..isAntiAlias = true;

  switch (mapPinSaleType(saleType)) {
    case 'Garage sale':
      canvas.drawPath(
        Path()
          ..moveTo(3, 8)
          ..lineTo(12, 3)
          ..lineTo(21, 8),
        stroke,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTRB(5, 8, 19, 21),
          const Radius.circular(1.5),
        ),
        stroke,
      );
      canvas.drawRect(const Rect.fromLTRB(7.5, 11, 16.5, 21), stroke);
      canvas.drawLine(
        const Offset(7.5, 14.3),
        const Offset(16.5, 14.3),
        stroke,
      );
      canvas.drawLine(
        const Offset(7.5, 17.6),
        const Offset(16.5, 17.6),
        stroke,
      );
    case 'Yard sale':
      canvas.drawPath(
        Path()
          ..moveTo(12, 21)
          ..cubicTo(12, 16, 12, 11, 12, 5),
        stroke,
      );
      canvas.drawPath(
        Path()
          ..moveTo(12, 10)
          ..cubicTo(8, 10, 5, 8, 4, 5)
          ..cubicTo(8, 4, 11, 6, 12, 10)
          ..close(),
        stroke,
      );
      canvas.drawPath(
        Path()
          ..moveTo(12, 14)
          ..cubicTo(16, 14, 19, 11, 20, 8)
          ..cubicTo(16, 8, 13, 10, 12, 14)
          ..close(),
        stroke,
      );
      canvas.drawLine(const Offset(6, 21), const Offset(18, 21), stroke);
    case 'Estate sale':
      canvas.drawPath(
        Path()
          ..moveTo(3, 10)
          ..lineTo(12, 3)
          ..lineTo(21, 10),
        stroke,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTRB(5, 9, 19, 21),
          const Radius.circular(1),
        ),
        stroke,
      );
      canvas.drawRect(const Rect.fromLTRB(10, 15, 14, 21), stroke);
      canvas.drawRect(const Rect.fromLTRB(7, 12, 10, 15), stroke);
      canvas.drawRect(const Rect.fromLTRB(14, 12, 17, 15), stroke);
    case 'Community sale':
      canvas.drawCircle(const Offset(12, 7), 2.5, stroke);
      canvas.drawCircle(const Offset(5.5, 9.5), 2, stroke);
      canvas.drawCircle(const Offset(18.5, 9.5), 2, stroke);
      canvas.drawPath(
        Path()
          ..moveTo(7, 20)
          ..cubicTo(7.5, 15.5, 9.2, 13.5, 12, 13.5)
          ..cubicTo(14.8, 13.5, 16.5, 15.5, 17, 20),
        stroke,
      );
      canvas.drawPath(
        Path()
          ..moveTo(2.5, 19)
          ..cubicTo(2.8, 15.5, 4, 14, 6, 14),
        stroke,
      );
      canvas.drawPath(
        Path()
          ..moveTo(21.5, 19)
          ..cubicTo(21.2, 15.5, 20, 14, 18, 14),
        stroke,
      );
    case 'Moving sale':
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTRB(2.5, 7, 14, 17.5),
          const Radius.circular(1.2),
        ),
        stroke,
      );
      canvas.drawPath(
        Path()
          ..moveTo(14, 10)
          ..lineTo(18.5, 10)
          ..lineTo(21.5, 14)
          ..lineTo(21.5, 17.5)
          ..lineTo(14, 17.5)
          ..close(),
        stroke,
      );
      canvas.drawLine(const Offset(17, 10.5), const Offset(17, 14), stroke);
      canvas.drawLine(const Offset(17, 14), const Offset(21, 14), stroke);
      canvas.drawCircle(const Offset(7, 19), 2, fill);
      canvas.drawCircle(const Offset(18, 19), 2, fill);
    case 'Church sale':
      canvas.drawPath(
        Path()
          ..moveTo(5, 21)
          ..lineTo(5, 10)
          ..lineTo(12, 5)
          ..lineTo(19, 10)
          ..lineTo(19, 21)
          ..close(),
        stroke,
      );
      canvas.drawRect(const Rect.fromLTRB(10, 15, 14, 21), stroke);
      canvas.drawLine(const Offset(12, 1.5), const Offset(12, 7), stroke);
      canvas.drawLine(const Offset(9.5, 3.5), const Offset(14.5, 3.5), stroke);
    default:
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTRB(4, 8, 20, 21),
          const Radius.circular(2),
        ),
        stroke,
      );
      canvas.drawPath(
        Path()
          ..moveTo(8, 10)
          ..cubicTo(8, 5, 9.5, 3, 12, 3)
          ..cubicTo(14.5, 3, 16, 5, 16, 10),
        stroke,
      );
      canvas.drawCircle(const Offset(8, 10), 1, fill);
      canvas.drawCircle(const Offset(16, 10), 1, fill);
  }

  canvas.restore();
}

Future<BitmapDescriptor> createMapMarkerIcon(
  String saleType, {
  bool selected = false,
}) async {
  const width = 84.0;
  const height = 100.0;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final path = Path()
    ..moveTo(42, 96)
    ..cubicTo(38, 82, 12, 65, 12, 40)
    ..cubicTo(12, 18, 25, 6, 42, 6)
    ..cubicTo(59, 6, 72, 18, 72, 40)
    ..cubicTo(72, 65, 46, 82, 42, 96)
    ..close();

  canvas.drawShadow(path, const Color(0x55000000), 5, true);
  canvas.drawPath(
    path,
    Paint()
      ..color = mapMarkerColorForSaleType(saleType)
      ..style = PaintingStyle.fill,
  );
  if (selected) {
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xFF241F2B)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 9,
    );
  }
  canvas.drawPath(
    path,
    Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = selected ? 5 : 3,
  );

  _paintSaleTypeSymbol(
    canvas,
    const Rect.fromLTWH(25, 22, 34, 34),
    saleType,
    Colors.white,
  );

  final image = await recorder.endRecording().toImage(
    width.toInt(),
    height.toInt(),
  );
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return BitmapDescriptor.bytes(
    data!.buffer.asUint8List(),
    width: 42,
    height: 50,
  );
}

class _MapPinLegend extends StatelessWidget {
  const _MapPinLegend({
    required this.sales,
    required this.expanded,
    required this.hasSelection,
    required this.onToggle,
  });

  final List<Sale> sales;
  final bool expanded;
  final bool hasSelection;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final availableTypes = sales
        .map((sale) => mapPinSaleType(sale.type))
        .toSet();
    final visibleTypes = _mapPinSaleTypes
        .where(availableTypes.contains)
        .toList(growable: false);

    return Material(
      key: const Key('map-pin-legend'),
      color: Theme.of(context).colorScheme.surface,
      elevation: 3,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onToggle,
        child: Padding(
          padding: EdgeInsets.fromLTRB(12, 9, 10, expanded ? 11 : 9),
          child: SizedBox(
            width: expanded ? 204 : null,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.location_on_outlined, size: 19),
                    const SizedBox(width: 6),
                    const Text(
                      'Pin colors',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      expanded ? Icons.expand_less : Icons.expand_more,
                      size: 20,
                    ),
                  ],
                ),
                if (expanded) ...[
                  const SizedBox(height: 8),
                  const Divider(height: 1),
                  const SizedBox(height: 8),
                  for (final type in visibleTypes)
                    _MapPinLegendRow(
                      label: saleTypeDisplayLabel(type),
                      color: mapMarkerColorForSaleType(type),
                      saleType: type,
                    ),
                  if (hasSelection)
                    const _MapPinLegendRow(
                      label: 'Outline = selected',
                      color: Color(0xFF241F2B),
                      icon: Icons.radio_button_checked,
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MapPinLegendRow extends StatelessWidget {
  const _MapPinLegendRow({
    required this.label,
    required this.color,
    this.saleType,
    this.icon,
  }) : assert(saleType != null || icon != null);

  final String label;
  final Color color;
  final String? saleType;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Container(
            width: 20,
            height: 20,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            child: saleType == null
                ? Icon(icon, color: Colors.white, size: 13)
                : SaleTypeSymbol(
                    saleType: saleType!,
                    color: Colors.white,
                    size: 13,
                  ),
          ),
          const SizedBox(width: 7),
          Flexible(child: Text(label)),
        ],
      ),
    );
  }
}

class _MapSalePreviewCard extends StatelessWidget {
  const _MapSalePreviewCard({
    required this.sale,
    required this.onClose,
    required this.onOpen,
  });

  final Sale sale;
  final VoidCallback onClose;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: 'Open details for ${sale.title}',
      child: Card(
        key: const Key('map-sale-preview'),
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        elevation: 8,
        color: Theme.of(context).colorScheme.surface,
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: SizedBox(
                    width: 82,
                    height: 82,
                    child: sale.photoUrls.isEmpty
                        ? ColoredBox(
                            color: sale.color.withValues(alpha: .15),
                            child: Icon(
                              Icons.sell,
                              color: sale.color,
                              size: 34,
                            ),
                          )
                        : Image.network(
                            sale.photoUrls.first,
                            key: const Key('map-sale-featured-photo'),
                            fit: BoxFit.cover,
                            webHtmlElementStrategy:
                                WebHtmlElementStrategy.prefer,
                            errorBuilder: (_, _, _) => ColoredBox(
                              color: sale.color.withValues(alpha: .15),
                              child: Icon(
                                Icons.broken_image_outlined,
                                color: sale.color,
                                size: 32,
                              ),
                            ),
                          ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        sale.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(height: 3),
                      SaleTypeLabel(saleType: sale.type),
                      const SizedBox(height: 3),
                      DailyScheduleView(
                        schedule: sale.effectiveSchedule,
                        fallbackText: sale.time,
                        showIcon: false,
                        compact: true,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        sale.displayAddress,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: mutedTextColor(context)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      key: const Key('close-map-sale-preview'),
                      tooltip: 'Close sale preview',
                      onPressed: onClose,
                      icon: const Icon(Icons.close),
                    ),
                    Icon(Icons.chevron_right, color: colorScheme.primary),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MapInfoButton extends StatelessWidget {
  const _MapInfoButton();

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surface,
      elevation: 3,
      shape: const CircleBorder(),
      child: const BetaInfoButton(),
    );
  }
}

class _MapLocationButton extends StatelessWidget {
  const _MapLocationButton({required this.onPressed, this.isLoading = false});

  final VoidCallback onPressed;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surface,
      elevation: 3,
      shape: const CircleBorder(),
      child: IconButton(
        key: const Key('map-my-location-button'),
        tooltip: 'My location',
        onPressed: isLoading ? null : onPressed,
        icon: isLoading
            ? const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              )
            : const Icon(Icons.my_location),
      ),
    );
  }
}

class _MapStatusCard extends StatelessWidget {
  const _MapStatusCard({
    required this.icon,
    required this.title,
    this.message,
    this.actionLabel,
    this.onAction,
    this.showProgress = false,
    this.top = 72,
  });

  final IconData icon;
  final String title;
  final String? message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool showProgress;
  final double top;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 16,
      right: 16,
      top: top,
      child: Card(
        elevation: 4,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              if (showProgress)
                const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                )
              else
                Icon(icon, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    if (message != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        message!,
                        style: TextStyle(color: mutedTextColor(context)),
                      ),
                    ],
                  ],
                ),
              ),
              if (actionLabel != null)
                TextButton(onPressed: onAction, child: Text(actionLabel!)),
            ],
          ),
        ),
      ),
    );
  }
}

class _FilterButton extends StatelessWidget {
  const _FilterButton({
    required this.activeCount,
    required this.onPressed,
    this.compact = false,
  });

  final int activeCount;
  final VoidCallback? onPressed;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final button = compact
        ? Material(
            color: Theme.of(context).colorScheme.surface,
            elevation: 3,
            shape: const CircleBorder(),
            child: IconButton(
              key: const Key('map-filter-button'),
              tooltip: 'Filter sales',
              onPressed: onPressed,
              icon: const Icon(Icons.tune),
            ),
          )
        : TextButton.icon(
            key: const Key('sales-filter-button'),
            onPressed: onPressed,
            icon: const Icon(Icons.tune),
            label: const Text('Filters'),
          );
    return Badge.count(
      count: activeCount,
      isLabelVisible: activeCount > 0,
      child: button,
    );
  }
}

String saleDateFilterLabel(SaleDateFilter filter) => switch (filter) {
  SaleDateFilter.any => 'Any date',
  SaleDateFilter.today => 'Today',
  SaleDateFilter.tomorrow => 'Tomorrow',
  SaleDateFilter.thisWeekend => 'This weekend',
};

class _ActiveFilterChips extends StatelessWidget {
  const _ActiveFilterChips({
    required this.filters,
    required this.onChanged,
    required this.onClear,
  });

  final ShopperFilters filters;
  final ValueChanged<ShopperFilters> onChanged;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final chips = <Widget>[
      for (final type in filters.saleTypes)
        InputChip(
          label: Text(saleTypeDisplayLabel(type)),
          onDeleted: () => onChanged(
            ShopperFilters(
              saleTypes: {...filters.saleTypes}..remove(type),
              categories: filters.categories,
              date: filters.date,
              maxDistanceMiles: filters.maxDistanceMiles,
            ),
          ),
        ),
      for (final category in filters.categories)
        InputChip(
          label: Text(category),
          onDeleted: () => onChanged(
            ShopperFilters(
              saleTypes: filters.saleTypes,
              categories: {...filters.categories}..remove(category),
              date: filters.date,
              maxDistanceMiles: filters.maxDistanceMiles,
            ),
          ),
        ),
      if (filters.date != SaleDateFilter.any)
        InputChip(
          label: Text(saleDateFilterLabel(filters.date)),
          onDeleted: () => onChanged(
            ShopperFilters(
              saleTypes: filters.saleTypes,
              categories: filters.categories,
              maxDistanceMiles: filters.maxDistanceMiles,
            ),
          ),
        ),
      if (filters.maxDistanceMiles != null)
        InputChip(
          label: Text('${filters.maxDistanceMiles!.round()} miles'),
          onDeleted: () => onChanged(filters.withoutDistance()),
        ),
    ];

    return SizedBox(
      height: 52,
      child: ListView.separated(
        key: const Key('active-filter-chips'),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        scrollDirection: Axis.horizontal,
        itemCount: chips.length + 1,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) => index == chips.length
            ? TextButton(onPressed: onClear, child: const Text('Clear all'))
            : chips[index],
      ),
    );
  }
}

class ShopperFilterSheet extends StatefulWidget {
  const ShopperFilterSheet({
    super.key,
    required this.initialFilters,
    required this.saleTypes,
    required this.categories,
  });

  final ShopperFilters initialFilters;
  final List<String> saleTypes;
  final List<String> categories;

  @override
  State<ShopperFilterSheet> createState() => _ShopperFilterSheetState();
}

class _ShopperFilterSheetState extends State<ShopperFilterSheet> {
  late Set<String> saleTypes;
  late Set<String> categories;
  late SaleDateFilter date;
  double? maxDistanceMiles;

  @override
  void initState() {
    super.initState();
    saleTypes = {...widget.initialFilters.saleTypes};
    categories = {...widget.initialFilters.categories};
    date = widget.initialFilters.date;
    maxDistanceMiles = widget.initialFilters.maxDistanceMiles;
  }

  ShopperFilters get currentFilters => ShopperFilters(
    saleTypes: saleTypes,
    categories: categories,
    date: date,
    maxDistanceMiles: maxDistanceMiles,
  );

  void toggle(Set<String> values, String value, bool selected) {
    setState(() => selected ? values.add(value) : values.remove(value));
  }

  void reset() {
    setState(() {
      saleTypes.clear();
      categories.clear();
      date = SaleDateFilter.any;
      maxDistanceMiles = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Filter sales',
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900),
                ),
              ),
              TextButton(onPressed: reset, child: const Text('Reset')),
              IconButton(
                tooltip: 'Close filters',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const _FilterSectionTitle('When'),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final option in SaleDateFilter.values)
                        ChoiceChip(
                          label: Text(saleDateFilterLabel(option)),
                          selected: date == option,
                          onSelected: (_) => setState(() => date = option),
                        ),
                    ],
                  ),
                  if (widget.saleTypes.isNotEmpty) ...[
                    const _FilterSectionTitle('Sale type'),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final type in widget.saleTypes)
                          FilterChip(
                            label: Text(saleTypeDisplayLabel(type)),
                            selected: saleTypes.contains(type),
                            onSelected: (selected) =>
                                toggle(saleTypes, type, selected),
                          ),
                      ],
                    ),
                  ],
                  if (widget.categories.isNotEmpty) ...[
                    const _FilterSectionTitle('Items'),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final category in widget.categories)
                          FilterChip(
                            label: Text(category),
                            selected: categories.contains(category),
                            onSelected: (selected) =>
                                toggle(categories, category, selected),
                          ),
                      ],
                    ),
                  ],
                  const _FilterSectionTitle('Distance'),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final miles in <double?>[null, 5, 10, 25, 50])
                        ChoiceChip(
                          label: Text(
                            miles == null
                                ? 'Any distance'
                                : '${miles.round()} mi',
                          ),
                          selected: maxDistanceMiles == miles,
                          onSelected: (_) =>
                              setState(() => maxDistanceMiles = miles),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'BuyMour uses your location to center the Map and apply distance filters.',
                    style: TextStyle(color: mutedTextColor(context)),
                  ),
                  const SizedBox(height: 22),
                ],
              ),
            ),
          ),
          FilledButton(
            key: const Key('apply-sale-filters'),
            onPressed: () => Navigator.pop(context, currentFilters),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            child: const Text('Show results'),
          ),
        ],
      ),
    );
  }
}

class _FilterSectionTitle extends StatelessWidget {
  const _FilterSectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 10),
      child: Text(
        text,
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
      ),
    );
  }
}

class SalesListScreen extends StatelessWidget {
  const SalesListScreen({
    super.key,
    required this.sales,
    this.hasUpcomingSales = false,
    this.filters = const ShopperFilters(),
    this.onOpenFilters,
    this.onClearFilters,
    this.onFiltersChanged,
    required this.isLoading,
    required this.isOffline,
    required this.error,
    required this.onRetry,
  });

  final List<Sale> sales;
  final bool hasUpcomingSales;
  final ShopperFilters filters;
  final VoidCallback? onOpenFilters;
  final VoidCallback? onClearFilters;
  final ValueChanged<ShopperFilters>? onFiltersChanged;
  final bool isLoading;
  final bool isOffline;
  final Object? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    Widget body;
    if (isLoading) {
      body = const _SalesStateView(
        icon: Icons.cloud_download_outlined,
        title: 'Loading sales…',
        message: 'Checking for current and upcoming listings.',
        showProgress: true,
      );
    } else if (error != null && sales.isEmpty) {
      body = _SalesStateView(
        icon: Icons.cloud_off_outlined,
        title: 'Could not load sales',
        message: 'Check your connection and try again.',
        actionLabel: 'Try again',
        onAction: onRetry,
      );
    } else if (isOffline && sales.isEmpty) {
      body = _SalesStateView(
        icon: Icons.wifi_off_outlined,
        title: 'You appear to be offline',
        message: 'Connect to the internet to find current sales.',
        actionLabel: 'Try again',
        onAction: onRetry,
      );
    } else if (sales.isEmpty) {
      body = _SalesStateView(
        icon: filters.isEmpty || !hasUpcomingSales
            ? Icons.storefront_outlined
            : Icons.filter_alt_off_outlined,
        title: filters.isEmpty || !hasUpcomingSales
            ? 'No upcoming sales yet'
            : 'No sales match these filters',
        message: filters.isEmpty || !hasUpcomingSales
            ? 'Newly posted sales will appear here.'
            : 'Try changing or clearing your filters.',
        actionLabel: filters.isEmpty || !hasUpcomingSales
            ? null
            : 'Clear filters',
        onAction: filters.isEmpty || !hasUpcomingSales ? null : onClearFilters,
      );
    } else {
      body = Column(
        children: [
          if (isOffline || error != null)
            _ConnectionNotice(
              text: error != null
                  ? 'Could not refresh. Showing saved results.'
                  : 'Showing saved results. They may be out of date.',
              onRetry: onRetry,
            ),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              itemCount: sales.length,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (context, index) {
                final sale = sales[index];
                return SaleCard(
                  sale: sale,
                  onTap: () => openSale(context, sale),
                );
              },
            ),
          ),
        ],
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Upcoming sales',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: [
          _FilterButton(
            activeCount: filters.activeCount,
            onPressed: onOpenFilters,
          ),
          const BetaInfoButton(),
        ],
      ),
      body: Column(
        children: [
          if (!filters.isEmpty && onFiltersChanged != null)
            _ActiveFilterChips(
              filters: filters,
              onChanged: onFiltersChanged!,
              onClear: onClearFilters,
            ),
          Expanded(child: body),
        ],
      ),
    );
  }
}

class _SalesStateView extends StatelessWidget {
  const _SalesStateView({
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
    this.showProgress = false,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool showProgress;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (showProgress)
              const SizedBox(
                width: 44,
                height: 44,
                child: CircularProgressIndicator(strokeWidth: 3),
              )
            else
              Icon(
                icon,
                size: 52,
                color: Theme.of(context).colorScheme.primary,
              ),
            const SizedBox(height: 18),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(color: mutedTextColor(context), height: 1.4),
            ),
            if (actionLabel != null) ...[
              const SizedBox(height: 18),
              FilledButton.tonal(
                onPressed: onAction,
                child: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ConnectionNotice extends StatelessWidget {
  const _ConnectionNotice({required this.text, required this.onRetry});

  final String text;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          children: [
            const Icon(Icons.wifi_off_outlined, size: 20),
            const SizedBox(width: 10),
            Expanded(child: Text(text)),
            TextButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }
}

class MyListingsScreen extends StatefulWidget {
  const MyListingsScreen({
    super.key,
    required this.sales,
    required this.isLoading,
    required this.isOffline,
    required this.error,
    required this.onRetry,
    required this.onEdit,
    required this.onEnd,
    required this.onDelete,
    required this.onCreateSale,
    this.draft,
    this.onOpenDraft,
    this.onDiscardDraft,
  });

  final List<Sale> sales;
  final bool isLoading;
  final bool isOffline;
  final Object? error;
  final VoidCallback onRetry;
  final Future<void> Function(Sale) onEdit;
  final Future<void> Function(Sale) onEnd;
  final Future<void> Function(Sale) onDelete;
  final VoidCallback onCreateSale;
  final SaleDraft? draft;
  final VoidCallback? onOpenDraft;
  final Future<void> Function()? onDiscardDraft;

  @override
  State<MyListingsScreen> createState() => _MyListingsScreenState();
}

class _MyListingsScreenState extends State<MyListingsScreen> {
  String? busySaleId;
  bool discardingDraft = false;

  Future<bool> confirmAction({
    required String title,
    required String message,
    required String actionLabel,
    bool destructive = false,
  }) async {
    return await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(title),
            content: Text(message),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                style: destructive
                    ? FilledButton.styleFrom(
                        backgroundColor: Theme.of(context).colorScheme.error,
                      )
                    : null,
                child: Text(actionLabel),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> endSale(Sale sale) async {
    final confirmed = await confirmAction(
      title: 'End this sale?',
      message:
          'It will stop appearing to shoppers, but remain in My Sales as ended.',
      actionLabel: 'End sale',
    );
    if (!confirmed || !mounted) return;
    await runAction(
      sale,
      action: widget.onEnd,
      successMessage: 'Sale ended.',
      failureMessage: 'Could not end the sale. Please try again.',
    );
  }

  Future<void> deleteSale(Sale sale) async {
    final confirmed = await confirmAction(
      title: 'Delete this sale permanently?',
      message:
          'The listing and its uploaded photos will be removed. This cannot be undone.',
      actionLabel: 'Delete sale',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await runAction(
      sale,
      action: widget.onDelete,
      successMessage: 'Sale deleted.',
      failureMessage: 'Could not delete the sale. Please try again.',
    );
  }

  Future<void> discardDraft() async {
    final confirmed = await confirmAction(
      title: 'Discard this draft?',
      message: 'The unfinished sale and its saved photos will be removed.',
      actionLabel: 'Discard draft',
      destructive: true,
    );
    if (!confirmed || !mounted || widget.onDiscardDraft == null) return;
    setState(() => discardingDraft = true);
    try {
      await widget.onDiscardDraft!();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Draft discarded.')));
    } catch (error) {
      debugPrint('Could not discard sale draft: $error');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not discard the draft.')),
      );
    } finally {
      if (mounted) setState(() => discardingDraft = false);
    }
  }

  Future<void> runAction(
    Sale sale, {
    required Future<void> Function(Sale) action,
    required String successMessage,
    required String failureMessage,
  }) async {
    setState(() => busySaleId = sale.id);
    try {
      await action(sale);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(successMessage)));
    } catch (error) {
      debugPrint('Could not manage sale ${sale.id}: $error');
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(failureMessage)));
    } finally {
      if (mounted) setState(() => busySaleId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget body;
    if (widget.isLoading && widget.draft == null) {
      body = const _SalesStateView(
        icon: Icons.cloud_download_outlined,
        title: 'Loading your sales…',
        message: 'Checking the listings created on this installation.',
        showProgress: true,
      );
    } else if (widget.error != null &&
        widget.sales.isEmpty &&
        widget.draft == null) {
      body = _SalesStateView(
        icon: Icons.cloud_off_outlined,
        title: 'Could not load your sales',
        message: 'Check your connection and try again.',
        actionLabel: 'Try again',
        onAction: widget.onRetry,
      );
    } else if (widget.isOffline &&
        widget.sales.isEmpty &&
        widget.draft == null) {
      body = _SalesStateView(
        icon: Icons.wifi_off_outlined,
        title: 'You appear to be offline',
        message: 'Connect to the internet to manage your listings.',
        actionLabel: 'Try again',
        onAction: widget.onRetry,
      );
    } else if (widget.sales.isEmpty && widget.draft == null) {
      body = const _SalesStateView(
        icon: Icons.inventory_2_outlined,
        title: 'You have no listings yet',
        message: 'Post a sale and it will appear here for you to manage.',
      );
    } else {
      body = Column(
        children: [
          if (widget.isOffline || widget.error != null)
            _ConnectionNotice(
              text: widget.error != null
                  ? 'Could not refresh. Showing saved listings.'
                  : 'Showing saved listings. They may be out of date.',
              onRetry: widget.onRetry,
            ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: [
                if (widget.draft case final draft?) ...[
                  const _MySalesSectionTitle(title: 'Drafts'),
                  const SizedBox(height: 8),
                  SaleDraftCard(
                    draft: draft,
                    discarding: discardingDraft,
                    onContinue: widget.onOpenDraft ?? () {},
                    onDiscard: discardDraft,
                  ),
                  const SizedBox(height: 24),
                ],
                if (widget.sales.isNotEmpty) ...[
                  const _MySalesSectionTitle(title: 'Published sales'),
                  const SizedBox(height: 8),
                  for (var index = 0; index < widget.sales.length; index++) ...[
                    if (index > 0) const SizedBox(height: 12),
                    MyListingCard(
                      sale: widget.sales[index],
                      busy: busySaleId == widget.sales[index].id,
                      onEdit: () => widget.onEdit(widget.sales[index]),
                      onEnd: () => endSale(widget.sales[index]),
                      onDelete: () => deleteSale(widget.sales[index]),
                    ),
                  ],
                ] else if (widget.draft != null)
                  Text(
                    'No published sales yet.',
                    style: TextStyle(color: mutedTextColor(context)),
                  ),
              ],
            ),
          ),
        ],
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'My sales',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: const [BetaInfoButton()],
      ),
      body: body,
      floatingActionButton: FloatingActionButton(
        onPressed: widget.onCreateSale,
        tooltip: 'Post a sale',
        child: const Icon(Icons.add, size: 30),
      ),
    );
  }
}

class _MySalesSectionTitle extends StatelessWidget {
  const _MySalesSectionTitle({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
    );
  }
}

class SaleDraftCard extends StatelessWidget {
  const SaleDraftCard({
    super.key,
    required this.draft,
    required this.discarding,
    required this.onContinue,
    required this.onDiscard,
  });

  final SaleDraft draft;
  final bool discarding;
  final VoidCallback onContinue;
  final VoidCallback onDiscard;

  @override
  Widget build(BuildContext context) {
    final savedTime = TimeOfDay.fromDateTime(draft.updatedAt).format(context);
    final today = dateOnly(DateTime.now());
    final savedDay = dateOnly(draft.updatedAt);
    final savedLabel = savedDay == today
        ? 'Saved today at $savedTime'
        : 'Saved ${formatSaleDate(savedDay)} at $savedTime';
    return Card(
      margin: EdgeInsets.zero,
      color: Theme.of(context).colorScheme.surface,
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (draft.photos.isNotEmpty) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.memory(
                      draft.photos.first.bytes,
                      width: 58,
                      height: 58,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        draft.displayTitle,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        savedLabel,
                        style: TextStyle(color: mutedTextColor(context)),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: Theme.of(
                      context,
                    ).colorScheme.primary.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    'Draft',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.primary,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            if (draft.address.trim().isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                draft.address.trim(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: mutedTextColor(context)),
              ),
            ],
            const SizedBox(height: 14),
            if (discarding)
              const LinearProgressIndicator()
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: onContinue,
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('Continue draft'),
                  ),
                  TextButton.icon(
                    onPressed: onDiscard,
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: const Text('Discard'),
                    style: TextButton.styleFrom(
                      foregroundColor: Theme.of(context).colorScheme.error,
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

class MyListingCard extends StatelessWidget {
  const MyListingCard({
    super.key,
    required this.sale,
    required this.busy,
    required this.onEdit,
    required this.onEnd,
    required this.onDelete,
  });

  final Sale sale;
  final bool busy;
  final VoidCallback onEdit;
  final VoidCallback onEnd;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final ended =
        sale.status == 'ended' ||
        sale.endsAt == null ||
        !sale.endsAt!.isAfter(now);
    final active =
        !ended && sale.startsAt != null && !sale.startsAt!.isAfter(now);
    final statusText = ended
        ? 'Ended'
        : active
        ? 'Active'
        : 'Upcoming';
    final statusColor = ended
        ? mutedTextColor(context)
        : active
        ? const Color(0xFF287A50)
        : Theme.of(context).colorScheme.primary;

    return Card(
      margin: EdgeInsets.zero,
      color: Theme.of(context).colorScheme.surface,
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    sale.title,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    statusText,
                    style: TextStyle(
                      color: statusColor,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            DailyScheduleView(
              schedule: sale.effectiveSchedule,
              fallbackText: sale.time,
              showIcon: false,
              compact: true,
            ),
            const SizedBox(height: 5),
            Text(
              sale.displayAddress,
              style: TextStyle(color: mutedTextColor(context)),
            ),
            if (!sale.hasLocation) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.tertiaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.location_off_outlined, size: 19),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Add a map pin before shoppers can see this listing.',
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),
            if (busy)
              const LinearProgressIndicator()
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: onEdit,
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('Edit'),
                  ),
                  if (!ended)
                    OutlinedButton.icon(
                      onPressed: onEnd,
                      icon: const Icon(Icons.stop_circle_outlined, size: 18),
                      label: const Text('End'),
                    ),
                  TextButton.icon(
                    onPressed: onDelete,
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: const Text('Delete'),
                    style: TextButton.styleFrom(
                      foregroundColor: Theme.of(context).colorScheme.error,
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

class DailyScheduleView extends StatelessWidget {
  const DailyScheduleView({
    super.key,
    required this.schedule,
    this.fallbackText,
    this.showIcon = true,
    this.compact = false,
  });

  final List<SaleDayHours> schedule;
  final String? fallbackText;
  final bool showIcon;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final lines = schedule.isEmpty
        ? [?fallbackText]
        : formatSaleScheduleLines(schedule);
    final textStyle = TextStyle(
      color: Theme.of(context).colorScheme.primary,
      fontWeight: FontWeight.w700,
      fontSize: compact ? 13 : 16,
      height: 1.35,
    );
    final scheduleText = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: lines
          .map(
            (line) => SizedBox(
              width: double.infinity,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  line,
                  maxLines: 1,
                  softWrap: false,
                  style: textStyle,
                ),
              ),
            ),
          )
          .toList(),
    );

    if (!showIcon) return scheduleText;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          Icons.schedule,
          color: Theme.of(context).colorScheme.primary,
          size: 26,
        ),
        const SizedBox(width: 16),
        Expanded(child: scheduleText),
      ],
    );
  }
}

class SaleCard extends StatelessWidget {
  const SaleCard({super.key, required this.sale, required this.onTap});

  final Sale sale;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      elevation: 0,
      color: Theme.of(context).colorScheme.surface,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: SizedBox(
                  width: 84,
                  height: 84,
                  child: sale.photoUrls.isEmpty
                      ? ColoredBox(
                          color: sale.color.withValues(alpha: .15),
                          child: Center(
                            child: SaleTypeSymbol(
                              saleType: sale.type,
                              color: mapMarkerColorForSaleType(sale.type),
                              size: 38,
                            ),
                          ),
                        )
                      : Image.network(
                          sale.photoUrls.first,
                          fit: BoxFit.cover,
                          webHtmlElementStrategy: WebHtmlElementStrategy.prefer,
                          errorBuilder: (_, _, _) => ColoredBox(
                            color: sale.color.withValues(alpha: .15),
                            child: Icon(
                              Icons.broken_image_outlined,
                              color: sale.color,
                              size: 34,
                            ),
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      sale.title,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 3),
                    SaleTypeLabel(saleType: sale.type),
                    const SizedBox(height: 3),
                    DailyScheduleView(
                      schedule: sale.effectiveSchedule,
                      fallbackText: sale.time,
                      showIcon: false,
                      compact: true,
                    ),
                    const SizedBox(height: 5),
                    Text(
                      sale.displayAddress,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: mutedTextColor(context)),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right),
            ],
          ),
        ),
      ),
    );
  }
}

class SaleTypeLabel extends StatelessWidget {
  const SaleTypeLabel({super.key, required this.saleType, this.compact = true});

  final String saleType;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final color = mapMarkerColorForSaleType(saleType);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SaleTypeSymbol(
          saleType: saleType,
          color: color,
          size: compact ? 15 : 18,
        ),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            saleTypeDisplayLabel(saleType),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: color,
              fontSize: compact ? 12 : 14,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}

class SaleDetailScreen extends StatelessWidget {
  const SaleDetailScreen({
    super.key,
    required this.sale,
    this.directionsPreferences,
    this.directionsLauncher,
  });

  final Sale sale;
  final DirectionsPreferences? directionsPreferences;
  final Future<bool> Function(Uri uri)? directionsLauncher;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const SizedBox.shrink()),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          Text(
            sale.title,
            style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 18),
          DailyScheduleView(
            schedule: sale.effectiveSchedule,
            fallbackText: sale.time,
          ),
          const SizedBox(height: 12),
          DetailRow(
            icon: Icons.location_on_outlined,
            text: sale.displayAddress,
          ),
          const SizedBox(height: 12),
          DetailRow(
            leading: SaleTypeSymbol(
              saleType: sale.type,
              color: Theme.of(context).colorScheme.primary,
            ),
            text: saleTypeDisplayLabel(sale.type),
          ),
          const SizedBox(height: 20),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: sale.categories
                .map((category) => Chip(label: Text(category)))
                .toList(),
          ),
          if (sale.photoUrls.isNotEmpty) ...[
            const SizedBox(height: 26),
            const Text(
              'Photos',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 10),
            SalePhotoGallery(
              photoUrls: sale.photoUrls,
              fallbackColor: sale.color,
            ),
          ],
          const SizedBox(height: 26),
          const Text(
            'About this sale',
            style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          Text(
            sale.description,
            style: const TextStyle(fontSize: 16, height: 1.5),
          ),
          const SizedBox(height: 32),
          FilledButton.icon(
            onPressed: () => openDirections(
              context,
              sale,
              preferences:
                  directionsPreferences ?? DirectionsPreferences.instance,
              launcher: directionsLauncher,
            ),
            icon: const Icon(Icons.directions),
            label: const Text('Get directions'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
          ),
        ],
      ),
    );
  }
}

class SalePhotoGallery extends StatefulWidget {
  const SalePhotoGallery({
    super.key,
    required this.photoUrls,
    required this.fallbackColor,
  });

  final List<String> photoUrls;
  final Color fallbackColor;

  @override
  State<SalePhotoGallery> createState() => _SalePhotoGalleryState();
}

class _SalePhotoGalleryState extends State<SalePhotoGallery> {
  final PageController controller = PageController();
  int currentIndex = 0;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void showPhoto(int index) {
    if (index < 0 || index >= widget.photoUrls.length) return;
    controller.animateToPage(
      index,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  void openPhotoViewer(int index) {
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close photo viewer',
      barrierColor: Colors.black.withValues(alpha: .92),
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (context, _, _) => SalePhotoViewer(
        photoUrls: widget.photoUrls,
        initialIndex: index,
        fallbackColor: widget.fallbackColor,
      ),
      transitionBuilder: (context, animation, _, child) => FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasMultiple = widget.photoUrls.length > 1;

    return AspectRatio(
      aspectRatio: 16 / 10,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Stack(
          fit: StackFit.expand,
          children: [
            PageView.builder(
              controller: controller,
              itemCount: widget.photoUrls.length,
              onPageChanged: (index) => setState(() => currentIndex = index),
              itemBuilder: (context, index) => Material(
                color: widget.fallbackColor.withValues(alpha: .08),
                child: InkWell(
                  key: ValueKey('sale-photo-$index'),
                  onTap: () => openPhotoViewer(index),
                  child: Image.network(
                    widget.photoUrls[index],
                    fit: BoxFit.contain,
                    webHtmlElementStrategy: WebHtmlElementStrategy.prefer,
                    errorBuilder: (_, error, _) {
                      debugPrint('Could not display sale photo: $error');
                      return ColoredBox(
                        color: widget.fallbackColor.withValues(alpha: .18),
                        child: Icon(
                          Icons.broken_image_outlined,
                          size: 64,
                          color: widget.fallbackColor,
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
            if (hasMultiple) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: IconButton.filled(
                    onPressed: currentIndex == 0
                        ? null
                        : () => showPhoto(currentIndex - 1),
                    icon: const Icon(Icons.chevron_left),
                    style: IconButton.styleFrom(
                      backgroundColor: const Color(0xCC201D27),
                      disabledBackgroundColor: const Color(0x55201D27),
                      foregroundColor: Colors.white,
                    ),
                    tooltip: 'Previous photo',
                  ),
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: IconButton.filled(
                    onPressed: currentIndex == widget.photoUrls.length - 1
                        ? null
                        : () => showPhoto(currentIndex + 1),
                    icon: const Icon(Icons.chevron_right),
                    style: IconButton.styleFrom(
                      backgroundColor: const Color(0xCC201D27),
                      disabledBackgroundColor: const Color(0x55201D27),
                      foregroundColor: Colors.white,
                    ),
                    tooltip: 'Next photo',
                  ),
                ),
              ),
            ],
            Align(
              alignment: Alignment.bottomRight,
              child: Container(
                margin: const EdgeInsets.all(12),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xCC201D27),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  '${currentIndex + 1}/${widget.photoUrls.length}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

bool shouldShowOfflineSales({
  required bool isFromCache,
  required bool hasReceivedServerData,
  required bool hasPendingWrites,
}) {
  return isFromCache && hasReceivedServerData && !hasPendingWrites;
}

class SalePhotoViewer extends StatefulWidget {
  const SalePhotoViewer({
    super.key,
    required this.photoUrls,
    required this.initialIndex,
    required this.fallbackColor,
  });

  final List<String> photoUrls;
  final int initialIndex;
  final Color fallbackColor;

  @override
  State<SalePhotoViewer> createState() => _SalePhotoViewerState();
}

class _SalePhotoViewerState extends State<SalePhotoViewer> {
  late final PageController controller;
  late int currentIndex;

  @override
  void initState() {
    super.initState();
    currentIndex = widget.initialIndex;
    controller = PageController(initialPage: currentIndex);
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void close() => Navigator.of(context).pop();

  void showPreviousPhoto() {
    if (currentIndex <= 0) return;
    controller.previousPage(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  void showNextPhoto() {
    if (currentIndex >= widget.photoUrls.length - 1) return;
    controller.nextPage(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final showDesktopArrows = size.width >= 700 && widget.photoUrls.length > 1;
    final pageWidth = showDesktopArrows
        ? (size.width * .72).clamp(560.0, 960.0).toDouble()
        : size.width;

    return Material(
      color: Colors.transparent,
      child: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                key: const Key('photo-viewer-backdrop'),
                behavior: HitTestBehavior.opaque,
                onTap: close,
              ),
            ),
            Center(
              child: SizedBox(
                width: pageWidth,
                height: size.height * .76,
                child: PageView.builder(
                  key: const Key('full-screen-photo-pages'),
                  controller: controller,
                  physics: const PageScrollPhysics(),
                  pageSnapping: true,
                  itemCount: widget.photoUrls.length,
                  onPageChanged: (index) =>
                      setState(() => currentIndex = index),
                  itemBuilder: (context, index) => GestureDetector(
                    key: ValueKey('full-screen-photo-page-$index'),
                    behavior: HitTestBehavior.opaque,
                    onTap: close,
                    child: InteractiveViewer(
                      minScale: 1,
                      maxScale: 4,
                      child: Center(
                        child: GestureDetector(
                          behavior: HitTestBehavior.deferToChild,
                          onTap: () {},
                          child: Image.network(
                            widget.photoUrls[index],
                            key: ValueKey('full-screen-photo-$index'),
                            fit: BoxFit.contain,
                            webHtmlElementStrategy:
                                WebHtmlElementStrategy.prefer,
                            loadingBuilder: (context, child, progress) {
                              if (progress == null) return child;
                              return const SizedBox(
                                width: 48,
                                height: 48,
                                child: CircularProgressIndicator(
                                  color: Colors.white,
                                ),
                              );
                            },
                            errorBuilder: (_, error, _) {
                              debugPrint(
                                'Could not display full-screen sale photo: '
                                '$error',
                              );
                              return Icon(
                                Icons.broken_image_outlined,
                                size: 72,
                                color: widget.fallbackColor,
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (showDesktopArrows)
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(left: 20),
                  child: IconButton.filled(
                    key: const Key('previous-full-screen-photo'),
                    onPressed: currentIndex > 0 ? showPreviousPhoto : null,
                    icon: const Icon(Icons.chevron_left, size: 34),
                    tooltip: 'Previous photo',
                    style: IconButton.styleFrom(
                      backgroundColor: const Color(0xCC201D27),
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: const Color(0x66201D27),
                      disabledForegroundColor: Colors.white54,
                      minimumSize: const Size(52, 52),
                    ),
                  ),
                ),
              ),
            if (showDesktopArrows)
              Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.only(right: 20),
                  child: IconButton.filled(
                    key: const Key('next-full-screen-photo'),
                    onPressed: currentIndex < widget.photoUrls.length - 1
                        ? showNextPhoto
                        : null,
                    icon: const Icon(Icons.chevron_right, size: 34),
                    tooltip: 'Next photo',
                    style: IconButton.styleFrom(
                      backgroundColor: const Color(0xCC201D27),
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: const Color(0x66201D27),
                      disabledForegroundColor: Colors.white54,
                      minimumSize: const Size(52, 52),
                    ),
                  ),
                ),
              ),
            Positioned(
              top: 8,
              right: 8,
              child: IconButton.filled(
                key: const Key('close-photo-viewer'),
                onPressed: close,
                icon: const Icon(Icons.close),
                tooltip: 'Close photos',
                style: IconButton.styleFrom(
                  backgroundColor: const Color(0xCC201D27),
                  foregroundColor: Colors.white,
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 18,
              child: Center(
                child: Container(
                  key: const Key('full-screen-photo-counter'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xCC201D27),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Text(
                    '${currentIndex + 1}/${widget.photoUrls.length}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class DetailRow extends StatelessWidget {
  const DetailRow({super.key, this.icon, this.leading, required this.text})
    : assert(icon != null || leading != null);

  final IconData? icon;
  final Widget? leading;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        leading ?? Icon(icon, color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

class PostSalePlaceholder extends StatefulWidget {
  const PostSalePlaceholder({
    super.key,
    required this.onSalePosted,
    this.initialSale,
    this.initialDraft,
    this.onDraftChanged,
    this.onSaveDraftAndExit,
    this.onDiscardDraftAndExit,
  });

  final Future<void> Function(Sale, List<SelectedPhoto>) onSalePosted;
  final Sale? initialSale;
  final SaleDraft? initialDraft;
  final Future<void> Function(SaleDraft? draft)? onDraftChanged;
  final VoidCallback? onSaveDraftAndExit;
  final Future<void> Function()? onDiscardDraftAndExit;

  @override
  State<PostSalePlaceholder> createState() => _PostSalePlaceholderState();
}

class _PostSalePlaceholderState extends State<PostSalePlaceholder>
    with WidgetsBindingObserver {
  final formKey = GlobalKey<FormState>();
  final titleController = TextEditingController();
  final addressController = TextEditingController();
  final unitController = TextEditingController();
  late final places.FlutterGooglePlacesSdk? placesClient;
  final descriptionController = TextEditingController();
  final customCategoryController = TextEditingController();
  final imagePicker = ImagePicker();
  final selectedPhotos = <SelectedPhoto>[];

  String? saleType;
  bool posting = false;
  int currentStep = 0;
  final selectedCategories = <String>{};
  final customCategories = <String>{};
  DateTime? startDate;
  DateTime? endDate;
  final dayHours = <DateTime, EditableSaleDayHours>{};
  bool hasCustomizedDailyHours = false;
  LatLng? selectedLocation;
  String locatedAddress = '';
  Timer? draftSaveTimer;
  Timer? addressSearchTimer;
  List<places.AutocompletePrediction> addressSuggestions = const [];
  bool searchingAddresses = false;
  bool applyingSuggestedAddress = false;
  bool startNewPlacesSession = true;
  bool pinWasAutomatic = false;
  int addressSearchGeneration = 0;
  String addressLookupError = '';
  bool draftReady = false;
  String draftStatus = '';

  bool get isEditing => widget.initialSale != null;

  static const saleTypes = [
    'Garage sale',
    'Yard sale',
    'Estate sale',
    'Community sale',
    'Moving sale',
    'Church sale',
    'Other',
  ];

  static const categories = [
    'Tools',
    'Electronics',
    'Furniture',
    'Antiques',
    'Collectibles',
    'Clothing',
    'Baby/kids',
    'Automotive',
    'Sporting goods',
    'Household',
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    placesClient = buymourPlacesApiKey.isEmpty
        ? null
        : places.FlutterGooglePlacesSdk(buymourPlacesApiKey);
    final sale = widget.initialSale;
    if (sale != null) {
      restoreSale(sale);
    } else if (widget.initialDraft != null) {
      restoreDraft(widget.initialDraft!);
      draftStatus = 'Draft restored';
    }
    titleController.addListener(scheduleDraftSave);
    addressController.addListener(handleAddressChanged);
    unitController.addListener(scheduleDraftSave);
    descriptionController.addListener(scheduleDraftSave);
    draftReady = true;
  }

  void restoreSale(Sale sale) {
    titleController.text = sale.title;
    addressController.text = sale.address;
    unitController.text = sale.unit;
    descriptionController.text = sale.description;
    saleType = sale.type;
    selectedLocation = sale.hasLocation ? sale.location : null;
    locatedAddress = sale.hasLocation ? sale.address.trim() : '';
    restoreSchedule(sale.effectiveSchedule);
    for (final category in sale.categories) {
      if (categories.contains(category)) {
        selectedCategories.add(category);
      } else {
        customCategories.add(category);
      }
    }
    selectedPhotos.addAll(sale.photoUrls.map(SelectedPhoto.existing));
  }

  void restoreDraft(SaleDraft draft) {
    titleController.text = draft.title;
    addressController.text = draft.address;
    unitController.text = draft.unit;
    descriptionController.text = draft.description;
    saleType = saleTypes.contains(draft.saleType) ? draft.saleType : null;
    currentStep = draft.currentStep.clamp(0, 4);
    selectedCategories.addAll(
      draft.selectedCategories.where(categories.contains),
    );
    customCategories.addAll(draft.customCategories.take(3));
    startDate = draft.startDate == null ? null : dateOnly(draft.startDate!);
    endDate = draft.endDate == null ? null : dateOnly(draft.endDate!);
    restoreSchedule(draft.schedule);
    hasCustomizedDailyHours = draft.hasCustomizedDailyHours;
    if (draft.hasLocation) {
      selectedLocation = LatLng(draft.latitude!, draft.longitude!);
      locatedAddress = draft.address.trim();
    }
    selectedPhotos.addAll(draft.photos.map((photo) => photo.toSelectedPhoto()));
  }

  void restoreSchedule(List<SaleDayHours> schedule) {
    if (schedule.isEmpty) return;
    startDate ??= dateOnly(schedule.first.startsAt);
    endDate ??= dateOnly(schedule.last.startsAt);
    for (final day in schedule) {
      dayHours[dateOnly(day.startsAt)] = (
        opens: TimeOfDay.fromDateTime(day.startsAt),
        closes: TimeOfDay.fromDateTime(day.endsAt),
      );
    }
    final firstHours = schedule.first;
    hasCustomizedDailyHours = schedule
        .skip(1)
        .any(
          (day) =>
              day.startsAt.hour != firstHours.startsAt.hour ||
              day.startsAt.minute != firstHours.startsAt.minute ||
              day.endsAt.hour != firstHours.endsAt.hour ||
              day.endsAt.minute != firstHours.endsAt.minute,
        );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    draftSaveTimer?.cancel();
    addressSearchTimer?.cancel();
    if (!isEditing && draftReady) unawaited(saveDraftNow());
    titleController.dispose();
    addressController.dispose();
    unitController.dispose();
    descriptionController.dispose();
    customCategoryController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      unawaited(saveDraftNow());
    }
  }

  SaleDraft buildDraft() {
    return SaleDraft(
      updatedAt: DateTime.now(),
      currentStep: currentStep,
      title: titleController.text,
      address: addressController.text,
      unit: unitController.text,
      description: descriptionController.text,
      saleType: saleType ?? '',
      selectedCategories: selectedCategories.toList(growable: false),
      customCategories: customCategories.toList(growable: false),
      photos: selectedPhotos
          .where((photo) => !photo.isExisting)
          .map(SaleDraftPhoto.fromSelectedPhoto)
          .toList(growable: false),
      startDate: startDate,
      endDate: endDate,
      schedule: buildDailySchedule(),
      hasCustomizedDailyHours: hasCustomizedDailyHours,
      latitude: selectedLocation?.latitude,
      longitude: selectedLocation?.longitude,
    );
  }

  void scheduleDraftSave() {
    if (!draftReady || isEditing || widget.onDraftChanged == null) return;
    draftSaveTimer?.cancel();
    if (mounted && draftStatus != 'Saving draft...') {
      setState(() => draftStatus = 'Saving draft...');
    }
    draftSaveTimer = Timer(const Duration(milliseconds: 500), saveDraftNow);
  }

  void handleAddressChanged() {
    final address = addressController.text.trim();
    if (applyingSuggestedAddress) return;
    addressSearchTimer?.cancel();
    final searchGeneration = ++addressSearchGeneration;
    final addressChangedAfterPinning =
        selectedLocation != null && address != locatedAddress;
    if (mounted) {
      setState(() {
        if (addressChangedAfterPinning) {
          selectedLocation = null;
          locatedAddress = '';
        }
        addressLookupError = '';
        addressSuggestions = const [];
        searchingAddresses = address.length >= 3 && placesClient != null;
      });
    }
    if (address.length >= 3 && placesClient != null) {
      addressSearchTimer = Timer(
        const Duration(milliseconds: 350),
        () => searchForAddresses(address, searchGeneration),
      );
    }
    scheduleDraftSave();
  }

  bool isCompleteAddress(String address) =>
      address.length >= 10 &&
      RegExp(r'\d').hasMatch(address) &&
      RegExp(r'[A-Za-z]').hasMatch(address);

  String? unitFromTypedAddress(String address) {
    final match = RegExp(
      r'(?:,\s*)?((?:(?:apt(?:artment)?|unit|suite|ste)\.?\s*#?\s*|#\s*)[A-Za-z0-9-]+)\s*$',
      caseSensitive: false,
    ).firstMatch(address);
    return match?.group(1)?.trim();
  }

  Future<void> searchForAddresses(String query, int generation) async {
    final client = placesClient;
    if (client == null) return;
    try {
      final response = await client.findAutocompletePredictions(
        query,
        countries: const ['US'],
        newSessionToken: startNewPlacesSession,
        locationBias: const places.LatLngBounds(
          southwest: places.LatLng(lat: 42.0, lng: -114.5),
          northeast: places.LatLng(lat: 45.5, lng: -109.0),
        ),
      );
      if (!mounted || generation != addressSearchGeneration) return;
      startNewPlacesSession = false;
      setState(() {
        searchingAddresses = false;
        addressSuggestions = response.predictions.take(5).toList();
        if (addressSuggestions.isEmpty && query.length >= 6) {
          addressLookupError =
              'No matching address found. Check the spelling or place the pin manually.';
        }
      });
    } catch (error) {
      debugPrint('Could not suggest sale addresses: $error');
      if (!mounted || generation != addressSearchGeneration) return;
      setState(() {
        searchingAddresses = false;
        addressSuggestions = const [];
        addressLookupError =
            'Address suggestions are unavailable. You can place the pin manually.';
      });
    }
  }

  Future<void> selectSuggestedAddress(
    places.AutocompletePrediction prediction,
  ) async {
    final client = placesClient;
    final placeId = prediction.placeId;
    if (client == null || placeId == null) return;
    addressSearchTimer?.cancel();
    ++addressSearchGeneration;
    setState(() {
      searchingAddresses = true;
      addressSuggestions = const [];
      addressLookupError = '';
    });
    try {
      final typedUnit = unitFromTypedAddress(addressController.text);
      final response = await client.fetchPlace(
        placeId,
        fields: const [
          places.PlaceField.FormattedAddress,
          places.PlaceField.Location,
        ],
        regionCode: 'US',
      );
      final place = response.place;
      final location = place?.latLng;
      if (location == null) {
        throw StateError('The selected address did not include coordinates.');
      }
      final address = place?.address?.trim().isNotEmpty == true
          ? place!.address!.trim()
          : (prediction.fullText ?? prediction.primaryText ?? '').trim();
      applyingSuggestedAddress = true;
      if (unitController.text.trim().isEmpty && typedUnit != null) {
        unitController.text = typedUnit;
      }
      addressController.value = TextEditingValue(
        text: address,
        selection: TextSelection.collapsed(offset: address.length),
      );
      applyingSuggestedAddress = false;
      if (!mounted) return;
      setState(() {
        selectedLocation = LatLng(location.lat, location.lng);
        locatedAddress = address;
        pinWasAutomatic = true;
        searchingAddresses = false;
        addressLookupError = '';
        startNewPlacesSession = true;
      });
      scheduleDraftSave();
    } catch (error) {
      applyingSuggestedAddress = false;
      debugPrint('Could not locate selected sale address: $error');
      if (!mounted) return;
      setState(() {
        searchingAddresses = false;
        addressLookupError =
            'We couldn\'t place this address. You can place the pin manually.';
      });
    }
  }

  Future<void> saveDraftNow() async {
    if (!draftReady || isEditing || widget.onDraftChanged == null) return;
    draftSaveTimer?.cancel();
    final draft = buildDraft();
    await widget.onDraftChanged!(draft.hasContent ? draft : null);
    if (!mounted) return;
    setState(() => draftStatus = draft.hasContent ? 'Draft saved' : '');
  }

  Future<void> showExitChoices() async {
    if (!buildDraft().hasContent) {
      await widget.onDiscardDraftAndExit?.call();
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Leave this listing?',
                style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 6),
              Text(
                'You can save your progress or discard this unfinished listing.',
                style: TextStyle(color: mutedTextColor(sheetContext)),
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: () async {
                  await saveDraftNow();
                  if (!sheetContext.mounted) return;
                  Navigator.pop(sheetContext);
                  widget.onSaveDraftAndExit?.call();
                },
                icon: const Icon(Icons.drafts_outlined),
                label: const Text('Save draft and exit'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () async {
                  Navigator.pop(sheetContext);
                  await widget.onDiscardDraftAndExit?.call();
                },
                icon: const Icon(Icons.delete_outline),
                label: const Text('Discard listing'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.error,
                  minimumSize: const Size.fromHeight(52),
                ),
              ),
              const SizedBox(height: 4),
              TextButton(
                onPressed: () => Navigator.pop(sheetContext),
                child: const Text('Keep editing'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void clearDraftForm() {
    draftSaveTimer?.cancel();
    draftReady = false;
    setState(() {
      titleController.clear();
      addressController.clear();
      unitController.clear();
      descriptionController.clear();
      customCategoryController.clear();
      saleType = null;
      selectedCategories.clear();
      customCategories.clear();
      startDate = null;
      endDate = null;
      dayHours.clear();
      hasCustomizedDailyHours = false;
      selectedLocation = null;
      selectedPhotos.clear();
      posting = false;
      currentStep = 0;
      draftStatus = '';
    });
    draftReady = true;
  }

  Future<void> pickDate({required bool isStart}) async {
    final initialDate = isStart
        ? (startDate ?? DateTime.now())
        : (endDate ?? startDate ?? DateTime.now());
    final today = DateTime.now();
    var earliestDate =
        isEditing &&
            widget.initialSale!.startsAt != null &&
            widget.initialSale!.startsAt!.isBefore(today)
        ? DateTime(
            widget.initialSale!.startsAt!.year,
            widget.initialSale!.startsAt!.month,
            widget.initialSale!.startsAt!.day,
          )
        : today;
    if (!isStart && startDate != null && startDate!.isAfter(earliestDate)) {
      earliestDate = startDate!;
    }
    final latestAllowedDate = DateTime(9999, 12, 31);
    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: earliestDate,
      lastDate: latestAllowedDate,
    );
    if (picked == null) return;

    setState(() {
      if (isStart) {
        startDate = dateOnly(picked);
        if (endDate == null || endDate!.isBefore(picked)) {
          endDate = dateOnly(picked);
        }
      } else {
        endDate = dateOnly(picked);
      }
      syncDailyHours();
    });
    scheduleDraftSave();
  }

  void syncDailyHours() {
    if (startDate == null || endDate == null) return;
    const defaultHours = (
      opens: TimeOfDay(hour: 8, minute: 0),
      closes: TimeOfDay(hour: 14, minute: 0),
    );
    final sourceHours =
        dayHours[startDate!] ??
        (dayHours.isEmpty ? defaultHours : dayHours.values.first);
    final nextHours = <DateTime, ({TimeOfDay opens, TimeOfDay closes})>{};
    for (
      var date = startDate!;
      !date.isAfter(endDate!);
      date = date.add(const Duration(days: 1))
    ) {
      nextHours[date] = dayHours[date] ?? sourceHours;
    }
    dayHours
      ..clear()
      ..addAll(nextHours);
  }

  Future<void> pickDayTime(DateTime date, {required bool isOpening}) async {
    final hours = dayHours[date]!;
    final picked = await showTimePicker(
      context: context,
      initialTime: isOpening ? hours.opens : hours.closes,
    );
    if (picked == null) return;

    setState(() {
      final updated = isOpening
          ? (opens: picked, closes: hours.closes)
          : (opens: hours.opens, closes: picked);
      final nextHours = updateOneSaleDayHours(dayHours, date, updated);
      dayHours
        ..clear()
        ..addAll(nextHours);
      hasCustomizedDailyHours = true;
    });
    scheduleDraftSave();
  }

  String formatDate(DateTime? date) {
    if (date == null) return 'Choose date';
    const months = [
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
      'Dec',
    ];
    return '${months[date.month - 1]} ${date.day}, ${date.year}';
  }

  String formatTime(TimeOfDay time) => time.format(context);

  bool addCustomCategory() {
    final value = customCategoryController.text.trim();
    if (value.isEmpty) return false;

    if (customCategories.length >= 3) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('You can add up to 3 custom item tags.')),
      );
      return false;
    }

    final alreadyExists =
        categories.any(
          (category) => category.toLowerCase() == value.toLowerCase(),
        ) ||
        customCategories.any(
          (category) => category.toLowerCase() == value.toLowerCase(),
        );

    if (alreadyExists) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('That category or tag is already added.')),
      );
      return false;
    }

    setState(() {
      customCategories.add(value);
      customCategoryController.clear();
    });
    scheduleDraftSave();
    return true;
  }

  Future<void> showCustomCategoryDialog() async {
    if (customCategories.length >= 3) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('You can add up to 3 custom item tags.')),
      );
      return;
    }

    customCategoryController.clear();
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Add custom tag'),
        content: TextField(
          controller: customCategoryController,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          maxLength: 24,
          decoration: const InputDecoration(
            hintText: 'Example: Snowmobiles',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (_) {
            if (addCustomCategory()) Navigator.pop(dialogContext);
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (addCustomCategory()) Navigator.pop(dialogContext);
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );
  }

  Future<void> addSelectedFiles(List<XFile> files) async {
    if (files.isEmpty) return;

    final remaining = 5 - selectedPhotos.length;
    if (remaining <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('You can add up to 5 photos.')),
      );
      return;
    }

    final acceptedFiles = files.take(remaining).toList();
    final additions = <SelectedPhoto>[];
    var oversizedCount = 0;
    var unreadableCount = 0;

    for (final file in acceptedFiles) {
      try {
        final bytes = await file.readAsBytes();
        if (bytes.lengthInBytes > 10 * 1024 * 1024) {
          oversizedCount++;
          continue;
        }
        additions.add(SelectedPhoto.local(file: file, bytes: bytes));
      } catch (error) {
        unreadableCount++;
        debugPrint('Could not read selected photo: $error');
      }
    }

    if (!mounted) return;
    setState(() => selectedPhotos.addAll(additions));
    scheduleDraftSave();

    if (files.length > remaining || oversizedCount > 0 || unreadableCount > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Some photos were skipped. Use up to 5 photos under 10 MB each.',
          ),
        ),
      );
    }
  }

  Future<void> pickPhotosFromLibrary() async {
    try {
      final files = await imagePicker.pickMultiImage(
        maxWidth: 1600,
        imageQuality: 82,
      );
      await addSelectedFiles(files);
    } catch (error) {
      showPhotoPickerError(error);
    }
  }

  Future<void> takePhoto() async {
    try {
      final file = await imagePicker.pickImage(
        source: ImageSource.camera,
        maxWidth: 1600,
        imageQuality: 82,
      );
      if (file != null) await addSelectedFiles([file]);
    } catch (error) {
      showPhotoPickerError(error);
    }
  }

  void showPhotoPickerError(Object error) {
    debugPrint('Could not select photo: $error');
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Could not use that photo. Please try another one.'),
      ),
    );
  }

  Future<void> showPhotoPicker() async {
    if (selectedPhotos.length >= 5) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('You can add up to 5 photos.')),
      );
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose from library'),
              onTap: () {
                Navigator.pop(sheetContext);
                pickPhotosFromLibrary();
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take a photo'),
              onTap: () {
                Navigator.pop(sheetContext);
                takePhoto();
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> pickMapLocation() async {
    final location = await Navigator.of(context).push<LatLng>(
      MaterialPageRoute(
        builder: (_) => LocationPickerScreen(
          initialLocation: selectedLocation ?? const LatLng(43.8260, -111.7897),
        ),
      ),
    );
    if (location != null) {
      setState(() {
        selectedLocation = location;
        locatedAddress = addressController.text.trim();
        pinWasAutomatic = false;
        addressLookupError = '';
      });
      scheduleDraftSave();
    }
  }

  Future<void> setFeaturedPhoto(XFile? file) async {
    if (file == null) return;
    final bytes = await file.readAsBytes();
    if (bytes.lengthInBytes > 10 * 1024 * 1024) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Choose a photo under 10 MB.')),
      );
      return;
    }

    if (!mounted) return;
    final featured = SelectedPhoto.local(file: file, bytes: bytes);
    setState(() {
      if (selectedPhotos.isEmpty) {
        selectedPhotos.add(featured);
      } else {
        selectedPhotos[0] = featured;
      }
    });
    scheduleDraftSave();
  }

  Future<void> pickFeaturedFromLibrary() async {
    try {
      final file = await imagePicker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        imageQuality: 82,
      );
      await setFeaturedPhoto(file);
    } catch (error) {
      showPhotoPickerError(error);
    }
  }

  Future<void> takeFeaturedPhoto() async {
    try {
      final file = await imagePicker.pickImage(
        source: ImageSource.camera,
        maxWidth: 1600,
        imageQuality: 82,
      );
      await setFeaturedPhoto(file);
    } catch (error) {
      showPhotoPickerError(error);
    }
  }

  Future<void> showFeaturedPhotoPicker() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose from library'),
              onTap: () {
                Navigator.pop(sheetContext);
                pickFeaturedFromLibrary();
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take a photo'),
              onTap: () {
                Navigator.pop(sheetContext);
                takeFeaturedPhoto();
              },
            ),
          ],
        ),
      ),
    );
  }

  String? validationMessageForStep(int step) {
    if (step == 1 && saleType == null) return 'Choose a sale type.';
    final schedule = buildDailySchedule();
    return postingValidationMessage(
      step: step,
      photoCount: selectedPhotos.length,
      title: titleController.text,
      description: descriptionController.text,
      categoryCount: selectedCategories.length + customCategories.length,
      address: addressController.text,
      hasLocation: selectedLocation != null,
      startsAt: schedule.isEmpty ? null : schedule.first.startsAt,
      endsAt: schedule.isEmpty ? null : schedule.last.endsAt,
      now: DateTime.now(),
      schedule: schedule,
    );
  }

  DateTime combineDateAndTime(DateTime date, TimeOfDay time) =>
      DateTime(date.year, date.month, date.day, time.hour, time.minute);

  List<SaleDayHours> buildDailySchedule() {
    if (startDate == null || endDate == null || dayHours.isEmpty) {
      return const [];
    }
    final schedule = <SaleDayHours>[];
    for (
      var date = startDate!;
      !date.isAfter(endDate!);
      date = date.add(const Duration(days: 1))
    ) {
      final hours = dayHours[date];
      if (hours == null) return const [];
      schedule.add(
        SaleDayHours(
          startsAt: combineDateAndTime(date, hours.opens),
          endsAt: combineDateAndTime(date, hours.closes),
        ),
      );
    }
    return schedule;
  }

  void continueToNextStep() {
    final message = validationMessageForStep(currentStep);
    if (message != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
      return;
    }
    setState(() => currentStep++);
    scheduleDraftSave();
  }

  void returnToPreviousStep() {
    if (currentStep > 0) {
      setState(() => currentStep--);
      scheduleDraftSave();
    }
  }

  Future<void> submitSale() async {
    for (var step = 0; step < 4; step++) {
      final message = validationMessageForStep(step);
      if (message != null) {
        setState(() => currentStep = step);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
        return;
      }
    }
    if (posting) return;

    setState(() => posting = true);
    final title = titleController.text.trim();
    final titleLength = title.length;
    final schedule = buildDailySchedule();
    final newSale = Sale(
      id: widget.initialSale?.id,
      title: title,
      address: addressController.text.trim(),
      unit: unitController.text.trim(),
      time: formatSaleScheduleSummary(schedule),
      description: descriptionController.text.trim(),
      categories: [...selectedCategories, ...customCategories],
      color: const Color(0xFF6C4CF1),
      pinAlignment: Alignment(
        ((titleLength % 7) - 3) / 4,
        ((titleLength % 5) - 2) / 3,
      ),
      type: saleType!,
      status: widget.initialSale?.status ?? 'active',
      startsAt: schedule.first.startsAt,
      endsAt: schedule.last.endsAt,
      ownerId: widget.initialSale?.ownerId,
      latitude: selectedLocation!.latitude,
      longitude: selectedLocation!.longitude,
      photoUrls: widget.initialSale?.photoUrls ?? const [],
      schedule: schedule,
    );

    try {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isEditing ? 'Saving sale changes...' : 'Uploading sale photos...',
          ),
        ),
      );
      await widget.onSalePosted(
        newSale,
        List<SelectedPhoto>.unmodifiable(selectedPhotos),
      );
      if (!mounted) return;
      if (isEditing) {
        Navigator.pop(context, true);
        return;
      }
      await widget.onDraftChanged?.call(null);
      if (!mounted) return;
      clearDraftForm();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sale posted successfully.')),
      );
    } catch (error) {
      debugPrint('Could not ${isEditing ? 'update' : 'post'} sale: $error');
      if (!mounted) return;
      setState(() => posting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not save the sale. Please try again.'),
        ),
      );
    }
  }

  Widget buildStepHeader() {
    const titles = [
      'Add photos',
      'Sale details',
      'Location',
      'Date and time',
      'Review your sale',
    ];
    const subtitles = [
      'Choose the photo shoppers will see first.',
      'Tell shoppers what they can expect.',
      'Help shoppers find the sale.',
      'Let shoppers know when to arrive.',
      'Make sure everything looks right.',
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 8, 2, 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'Step ${currentStep + 1} of 5',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const Spacer(),
              Text(
                isEditing || draftStatus.isEmpty
                    ? '${((currentStep + 1) * 20)}%'
                    : draftStatus,
                style: TextStyle(
                  color: draftStatus == 'Saving draft...'
                      ? mutedTextColor(context)
                      : Theme.of(context).colorScheme.primary,
                  fontWeight: draftStatus.isEmpty
                      ? FontWeight.normal
                      : FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          LinearProgressIndicator(
            value: (currentStep + 1) / 5,
            minHeight: 7,
            borderRadius: BorderRadius.circular(8),
          ),
          const SizedBox(height: 22),
          Text(
            titles[currentStep],
            style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 5),
          Text(
            subtitles[currentStep],
            style: TextStyle(color: mutedTextColor(context), fontSize: 16),
          ),
        ],
      ),
    );
  }

  Widget buildPhotosStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Featured photo',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        Text(
          'Required. This is the main photo shown in the sales list.',
          style: TextStyle(color: mutedTextColor(context)),
        ),
        const SizedBox(height: 12),
        InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: showFeaturedPhotoPicker,
          child: Container(
            height: 210,
            width: double.infinity,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.secondaryContainer,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: selectedPhotos.isEmpty
                ? const Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.add_photo_alternate_outlined,
                        size: 48,
                        color: Color(0xFF6C4CF1),
                      ),
                      SizedBox(height: 10),
                      Text(
                        'Add featured photo',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ],
                  )
                : Stack(
                    fit: StackFit.expand,
                    children: [
                      selectedPhotoImage(selectedPhotos.first),
                      Align(
                        alignment: Alignment.bottomCenter,
                        child: Container(
                          color: const Color(0xAA201D27),
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.swap_horiz,
                                color: Colors.white,
                                size: 18,
                              ),
                              SizedBox(width: 6),
                              Text(
                                'Change featured photo',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        ),
        const SizedBox(height: 26),
        Row(
          children: [
            const Expanded(
              child: Text(
                'Additional photos',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
            ),
            Text(
              '${selectedPhotos.isEmpty ? 0 : selectedPhotos.length - 1}/4',
              style: TextStyle(color: mutedTextColor(context)),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          'Optional. Add up to four more photos shoppers can browse.',
          style: TextStyle(color: mutedTextColor(context)),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 96,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              if (selectedPhotos.length < 5)
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: OutlinedButton(
                    onPressed: selectedPhotos.isEmpty ? null : showPhotoPicker,
                    style: OutlinedButton.styleFrom(
                      fixedSize: const Size(96, 96),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    child: const Icon(Icons.add_photo_alternate_outlined),
                  ),
                ),
              for (var index = 1; index < selectedPhotos.length; index++)
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: SizedBox(
                    width: 96,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: selectedPhotoImage(selectedPhotos[index]),
                        ),
                        Align(
                          alignment: Alignment.topRight,
                          child: Padding(
                            padding: const EdgeInsets.all(5),
                            child: IconButton.filled(
                              onPressed: () {
                                setState(() => selectedPhotos.removeAt(index));
                                scheduleDraftSave();
                              },
                              icon: const Icon(Icons.close, size: 16),
                              style: IconButton.styleFrom(
                                minimumSize: const Size(30, 30),
                                fixedSize: const Size(30, 30),
                                backgroundColor: const Color(0xCC201D27),
                                foregroundColor: Colors.white,
                              ),
                              tooltip: 'Remove photo',
                            ),
                          ),
                        ),
                        Align(
                          alignment: Alignment.bottomCenter,
                          child: TextButton(
                            onPressed: () {
                              setState(() {
                                final selected = selectedPhotos.removeAt(index);
                                selectedPhotos.insert(0, selected);
                              });
                              scheduleDraftSave();
                            },
                            style: TextButton.styleFrom(
                              backgroundColor: const Color(0xAA201D27),
                              foregroundColor: Colors.white,
                              minimumSize: const Size.fromHeight(30),
                              shape: const RoundedRectangleBorder(),
                            ),
                            child: const Text(
                              'Make main',
                              style: TextStyle(fontSize: 11),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget buildDetailsStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextFormField(
          controller: titleController,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Sale title',
            hintText: 'Example: Huge moving sale',
            prefixIcon: Icon(Icons.sell_outlined),
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (context, constraints) => PopupMenuButton<String>(
            key: const Key('sale-type-dropdown'),
            position: PopupMenuPosition.under,
            constraints: BoxConstraints.tightFor(width: constraints.maxWidth),
            tooltip: 'Choose a sale type',
            onSelected: (value) {
              setState(() => saleType = value);
              scheduleDraftSave();
            },
            itemBuilder: (context) => saleTypes
                .map(
                  (type) => PopupMenuItem<String>(
                    value: type,
                    child: Row(
                      children: [
                        SaleTypeSymbol(
                          saleType: type,
                          color: mapMarkerColorForSaleType(type),
                          size: 20,
                        ),
                        const SizedBox(width: 12),
                        Expanded(child: Text(saleTypeDisplayLabel(type))),
                        if (saleType == type)
                          Icon(
                            Icons.check,
                            color: Theme.of(context).colorScheme.primary,
                            size: 20,
                          ),
                      ],
                    ),
                  ),
                )
                .toList(),
            child: InputDecorator(
              decoration: const InputDecoration(
                labelText: 'Sale type',
                floatingLabelBehavior: FloatingLabelBehavior.always,
                border: OutlineInputBorder(),
              ),
              child: Row(
                children: [
                  if (saleType != null) ...[
                    SaleTypeSymbol(
                      saleType: saleType!,
                      color: mapMarkerColorForSaleType(saleType!),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Text(
                      saleType == null
                          ? 'Choose a sale type'
                          : saleTypeDisplayLabel(saleType!),
                      style: TextStyle(
                        color: saleType == null
                            ? mutedTextColor(context)
                            : null,
                      ),
                    ),
                  ),
                  const Icon(Icons.arrow_drop_down),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 22),
        const Text(
          'Categories',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 5),
        Text(
          'Choose at least one so shoppers can find it.',
          style: TextStyle(color: mutedTextColor(context)),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ...categories.map((category) {
              final selected = selectedCategories.contains(category);
              return FilterChip(
                label: Text(category),
                selected: selected,
                onSelected: (value) {
                  setState(() {
                    if (value) {
                      selectedCategories.add(category);
                    } else {
                      selectedCategories.remove(category);
                    }
                  });
                  scheduleDraftSave();
                },
              );
            }),
            ...customCategories.map(
              (category) => InputChip(
                label: Text(category),
                selected: true,
                onDeleted: () {
                  setState(() => customCategories.remove(category));
                  scheduleDraftSave();
                },
              ),
            ),
            ActionChip(
              avatar: const Icon(Icons.add, size: 18),
              label: const Text('Add tag'),
              onPressed: showCustomCategoryDialog,
            ),
          ],
        ),
        const SizedBox(height: 22),
        TextFormField(
          controller: descriptionController,
          minLines: 4,
          maxLines: 7,
          maxLength: 500,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Description',
            hintText: 'Mention the best items and any useful details.',
            alignLabelWithHint: true,
            border: OutlineInputBorder(),
          ),
        ),
      ],
    );
  }

  Widget buildLocationStep() {
    final hasUsableAddress = isCompleteAddress(addressController.text.trim());
    final hasPin = selectedLocation != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextFormField(
          controller: addressController,
          textCapitalization: TextCapitalization.words,
          keyboardType: TextInputType.streetAddress,
          autofillHints: const [AutofillHints.fullStreetAddress],
          decoration: InputDecoration(
            labelText: 'Sale address',
            hintText: 'Start typing an address',
            prefixIcon: const Icon(Icons.location_on_outlined),
            suffixIcon: searchingAddresses
                ? const Padding(
                    padding: EdgeInsets.all(14),
                    child: SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : hasPin || (placesClient == null && hasUsableAddress)
                ? IconButton(
                    onPressed: pickMapLocation,
                    tooltip: hasPin ? 'Adjust map pin' : 'Place map pin',
                    icon: Icon(
                      hasPin
                          ? Icons.location_on
                          : Icons.add_location_alt_outlined,
                      color: hasPin ? const Color(0xFF247A45) : null,
                    ),
                  )
                : null,
            border: const OutlineInputBorder(),
          ),
        ),
        if (addressSuggestions.isNotEmpty) ...[
          const SizedBox(height: 4),
          Material(
            color: Theme.of(context).colorScheme.surface,
            elevation: 3,
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (
                  var index = 0;
                  index < addressSuggestions.length;
                  index++
                ) ...[
                  ListTile(
                    leading: const Icon(Icons.location_on_outlined),
                    title: Text(
                      addressSuggestions[index].primaryText ??
                          addressSuggestions[index].fullText ??
                          'Suggested address',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle:
                        addressSuggestions[index].secondaryText?.isNotEmpty ==
                            true
                        ? Text(
                            addressSuggestions[index].secondaryText!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          )
                        : null,
                    onTap: () =>
                        selectSuggestedAddress(addressSuggestions[index]),
                  ),
                  if (index < addressSuggestions.length - 1)
                    const Divider(height: 1, indent: 56),
                ],
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Image(
                      image: places
                          .FlutterGooglePlacesSdk
                          .assetPoweredByGoogleOnWhite,
                      height: 14,
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        TextFormField(
          controller: unitController,
          textCapitalization: TextCapitalization.words,
          maxLength: 40,
          decoration: const InputDecoration(
            labelText: 'Apartment, suite, or unit (optional)',
            hintText: 'Example: Apt 4B',
            prefixIcon: Icon(Icons.meeting_room_outlined),
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 6),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          child: hasPin
              ? Row(
                  key: const ValueKey('pin-placed'),
                  children: [
                    const Icon(
                      Icons.check_circle,
                      size: 18,
                      color: Color(0xFF247A45),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        pinWasAutomatic
                            ? 'Pin placed automatically'
                            : 'Pin location confirmed',
                        style: const TextStyle(
                          color: Color(0xFF247A45),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: pickMapLocation,
                      child: const Text('Adjust'),
                    ),
                  ],
                )
              : addressLookupError.isNotEmpty
              ? Row(
                  key: const ValueKey('pin-error'),
                  children: [
                    Icon(
                      Icons.location_off_outlined,
                      size: 18,
                      color: mutedTextColor(context),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        addressLookupError,
                        style: TextStyle(color: mutedTextColor(context)),
                      ),
                    ),
                    TextButton(
                      onPressed: pickMapLocation,
                      child: const Text('Place manually'),
                    ),
                  ],
                )
              : Padding(
                  key: const ValueKey('pin-help'),
                  padding: const EdgeInsets.only(left: 4, top: 4),
                  child: Text(
                    placesClient != null
                        ? 'Choose a suggested address to place the pin automatically.'
                        : hasUsableAddress
                        ? 'Tap the pin to confirm the exact location.'
                        : 'Enter the full address so shoppers can find the sale.',
                    style: TextStyle(color: mutedTextColor(context)),
                  ),
                ),
        ),
      ],
    );
  }

  Widget buildScheduleStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Sale dates',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 4),
        Text(
          'Choose one day or set the first and last day.',
          style: TextStyle(color: mutedTextColor(context)),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => pickDate(isStart: true),
                icon: const Icon(Icons.calendar_today_outlined, size: 18),
                label: Text(
                  startDate == null ? 'First day' : formatDate(startDate),
                  overflow: TextOverflow.ellipsis,
                ),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: startDate == null
                    ? null
                    : () => pickDate(isStart: false),
                icon: const Icon(Icons.event_outlined, size: 18),
                label: Text(
                  endDate == null ? 'Last day' : formatDate(endDate),
                  overflow: TextOverflow.ellipsis,
                ),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
              ),
            ),
          ],
        ),
        if (dayHours.isNotEmpty) ...[
          const SizedBox(height: 24),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Daily hours',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ...dayHours.entries.map((entry) {
            final date = entry.key;
            final hours = entry.value;
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surface,
                  border: Border.all(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      formatSaleDate(date),
                      style: const TextStyle(fontWeight: FontWeight.w900),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => pickDayTime(date, isOpening: true),
                            child: Text('Opens ${formatTime(hours.opens)}'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () =>
                                pickDayTime(date, isOpening: false),
                            child: Text('Closes ${formatTime(hours.closes)}'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          }),
        ],
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.secondaryContainer,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.schedule,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(
                  'New days start with the same hours. Adjust any day below without '
                  'changing the others. The listing disappears after the final closing time.',
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget buildReviewStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ReviewPhotoGallery(photos: selectedPhotos),
        const SizedBox(height: 18),
        Text(
          titleController.text.trim(),
          style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 4),
        if (saleType != null)
          SaleTypeLabel(saleType: saleType!, compact: false)
        else
          Text(
            'Sale type not selected',
            style: TextStyle(
              color: Theme.of(context).colorScheme.error,
              fontWeight: FontWeight.w700,
            ),
          ),
        const SizedBox(height: 18),
        DailyScheduleView(schedule: buildDailySchedule()),
        const SizedBox(height: 12),
        DetailRow(
          icon: Icons.location_on_outlined,
          text: addressController.text.trim(),
        ),
        const SizedBox(height: 18),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: {
            ...selectedCategories,
            ...customCategories,
          }.map((category) => Chip(label: Text(category))).toList(),
        ),
        const SizedBox(height: 18),
        Text(
          descriptionController.text.trim(),
          style: const TextStyle(fontSize: 16, height: 1.5),
        ),
        if (selectedPhotos.length > 1) ...[
          const SizedBox(height: 18),
          Text(
            '${selectedPhotos.length} photos included',
            style: TextStyle(
              color: mutedTextColor(context),
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ],
    );
  }

  Widget buildCurrentStep() {
    switch (currentStep) {
      case 0:
        return buildPhotosStep();
      case 1:
        return buildDetailsStep();
      case 2:
        return buildLocationStep();
      case 3:
        return buildScheduleStep();
      default:
        return buildReviewStep();
    }
  }

  @override
  Widget build(BuildContext context) {
    final reviewing = currentStep == 4;

    return Scaffold(
      appBar: AppBar(
        leading: !isEditing && widget.onSaveDraftAndExit != null
            ? IconButton(
                tooltip: 'Close posting form',
                onPressed: showExitChoices,
                icon: const Icon(Icons.close),
              )
            : null,
        title: Text(
          isEditing ? 'Edit sale' : 'Post a sale',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: const [BetaInfoButton()],
      ),
      body: Form(
        key: formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 4, 18, 32),
          children: [
            buildStepHeader(),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              child: KeyedSubtree(
                key: ValueKey(currentStep),
                child: buildCurrentStep(),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Container(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            border: Border(
              top: BorderSide(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
          ),
          child: Row(
            children: [
              if (currentStep > 0) ...[
                Expanded(
                  child: OutlinedButton(
                    onPressed: posting ? null : returnToPreviousStep,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                    ),
                    child: const Text('Back'),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                flex: currentStep > 0 ? 1 : 2,
                child: FilledButton(
                  onPressed: posting
                      ? null
                      : reviewing
                      ? submitSale
                      : continueToNextStep,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                  ),
                  child: Text(
                    posting
                        ? 'Saving...'
                        : reviewing
                        ? isEditing
                              ? 'Save changes'
                              : 'Post sale'
                        : 'Continue',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ReviewPhotoGallery extends StatefulWidget {
  const ReviewPhotoGallery({super.key, required this.photos});

  final List<SelectedPhoto> photos;

  @override
  State<ReviewPhotoGallery> createState() => _ReviewPhotoGalleryState();
}

class _ReviewPhotoGalleryState extends State<ReviewPhotoGallery> {
  final PageController controller = PageController();
  int currentIndex = 0;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void showPhoto(int index) {
    if (index < 0 || index >= widget.photos.length) return;
    controller.animateToPage(
      index,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasMultiple = widget.photos.length > 1;

    return AspectRatio(
      aspectRatio: 16 / 9,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Stack(
          fit: StackFit.expand,
          children: [
            PageView.builder(
              controller: controller,
              itemCount: widget.photos.length,
              onPageChanged: (index) => setState(() => currentIndex = index),
              itemBuilder: (context, index) =>
                  selectedPhotoImage(widget.photos[index]),
            ),
            if (hasMultiple) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: IconButton.filled(
                    onPressed: currentIndex == 0
                        ? null
                        : () => showPhoto(currentIndex - 1),
                    icon: const Icon(Icons.chevron_left),
                    style: IconButton.styleFrom(
                      backgroundColor: const Color(0xCC201D27),
                      disabledBackgroundColor: const Color(0x55201D27),
                      foregroundColor: Colors.white,
                    ),
                    tooltip: 'Previous photo',
                  ),
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: IconButton.filled(
                    onPressed: currentIndex == widget.photos.length - 1
                        ? null
                        : () => showPhoto(currentIndex + 1),
                    icon: const Icon(Icons.chevron_right),
                    style: IconButton.styleFrom(
                      backgroundColor: const Color(0xCC201D27),
                      disabledBackgroundColor: const Color(0x55201D27),
                      foregroundColor: Colors.white,
                    ),
                    tooltip: 'Next photo',
                  ),
                ),
              ),
            ],
            Align(
              alignment: Alignment.bottomRight,
              child: Container(
                margin: const EdgeInsets.all(12),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xCC201D27),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  '${currentIndex + 1}/${widget.photos.length}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            Align(
              alignment: Alignment.bottomLeft,
              child: Container(
                margin: const EdgeInsets.all(12),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xCC6C4CF1),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  currentIndex == 0 ? 'Featured' : 'Additional',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class LocationPickerScreen extends StatefulWidget {
  const LocationPickerScreen({super.key, required this.initialLocation});

  final LatLng initialLocation;

  @override
  State<LocationPickerScreen> createState() => _LocationPickerScreenState();
}

class _LocationPickerScreenState extends State<LocationPickerScreen> {
  late LatLng selectedLocation;

  @override
  void initState() {
    super.initState();
    selectedLocation = widget.initialLocation;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Set sale location',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: Stack(
        children: [
          Positioned.fill(
            child: GoogleMap(
              initialCameraPosition: CameraPosition(
                target: selectedLocation,
                zoom: 14,
              ),
              onTap: (location) => setState(() => selectedLocation = location),
              markers: {
                Marker(
                  markerId: const MarkerId('selected-sale-location'),
                  position: selectedLocation,
                  icon: BitmapDescriptor.defaultMarkerWithHue(
                    BitmapDescriptor.hueViolet,
                  ),
                ),
              },
              mapToolbarEnabled: false,
              zoomControlsEnabled: false,
            ),
          ),
          Positioned(
            left: 18,
            right: 18,
            bottom: 24,
            child: FilledButton.icon(
              onPressed: () => Navigator.pop(context, selectedLocation),
              icon: const Icon(Icons.check),
              label: const Text('Use this location'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(54),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class FormSectionTitle extends StatelessWidget {
  const FormSectionTitle({
    super.key,
    required this.title,
    required this.subtitle,
  });

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 26, bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 3),
          Text(
            subtitle,
            style: const TextStyle(color: Color(0xFF716D79), height: 1.3),
          ),
        ],
      ),
    );
  }
}

void openSale(BuildContext context, Sale sale) {
  unawaited(PilotMeasurement.instance.record('listing_detail_open'));
  Navigator.of(
    context,
  ).push(MaterialPageRoute(builder: (_) => SaleDetailScreen(sale: sale)));
}

Uri directionsUriForProvider(DirectionsProvider provider, Sale sale) {
  final destination = '${sale.latitude},${sale.longitude}';
  return switch (provider) {
    DirectionsProvider.appleMaps => Uri.https('maps.apple.com', '/', {
      'daddr': destination,
      'dirflg': 'd',
    }),
    DirectionsProvider.googleMaps => Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'destination': destination,
    }),
    DirectionsProvider.waze => Uri.https('www.waze.com', '/ul', {
      'll': destination,
      'navigate': 'yes',
    }),
  };
}

Future<DirectionsProvider?> showDirectionsProviderPicker(
  BuildContext context, {
  DirectionsProvider? selected,
}) {
  return showModalBottomSheet<DirectionsProvider>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(12, 4, 12, 8),
              child: Text(
                'Choose directions app',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
              ),
            ),
            for (final provider in DirectionsProvider.values)
              ListTile(
                leading: Icon(directionsProviderIcon(provider)),
                title: Text(directionsProviderLabel(provider)),
                subtitle: provider == selected
                    ? const Text('Current choice')
                    : null,
                trailing: provider == selected
                    ? const Icon(Icons.check_circle)
                    : const Icon(Icons.chevron_right),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                onTap: () => Navigator.pop(context, provider),
              ),
            Padding(
              padding: EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Text(
                'BuyMour will remember this choice. You can change it later in Settings & privacy.',
                style: TextStyle(color: mutedTextColor(context), height: 1.35),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

Future<void> openDirections(
  BuildContext context,
  Sale sale, {
  DirectionsPreferences? preferences,
  Future<bool> Function(Uri uri)? launcher,
}) async {
  if (!sale.hasLocation) return;
  unawaited(PilotMeasurement.instance.record('directions_request'));
  final userPreferences = preferences ?? DirectionsPreferences.instance;
  var provider = userPreferences.provider;
  if (provider == null) {
    provider = await showDirectionsProviderPicker(context);
    if (provider == null || !context.mounted) return;
    await userPreferences.setProvider(provider);
  }
  final directionsUri = directionsUriForProvider(provider, sale);

  try {
    final launched =
        await (launcher?.call(directionsUri) ??
            launchUrl(directionsUri, mode: LaunchMode.externalApplication));
    if (launched || !context.mounted) return;
  } catch (error) {
    debugPrint('Could not launch directions: $error');
    if (!context.mounted) return;
  }

  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(content: Text('Could not open directions on this device.')),
  );
}
