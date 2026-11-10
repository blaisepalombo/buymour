import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:google_places_sdk_plus/google_places_sdk_plus.dart' as places;
import 'package:geolocator/geolocator.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';
import 'package:url_launcher/link.dart';
import 'package:url_launcher/url_launcher.dart';

import 'accounts.dart';
import 'firebase_options.dart';
import 'floating_tab_bar.dart';
import 'garage_intro.dart';
import 'motion.dart';
import 'place_names.dart';
import 'post_import.dart';
import 'reports.dart';
import 'saved_sales.dart';
import 'web_image_drop_bridge.dart';

const buymourPlacesApiKey = String.fromEnvironment('BUYMOUR_PLACES_API_KEY');
const buymourImageProxyUrl = String.fromEnvironment('BUYMOUR_IMAGE_PROXY_URL');

/// Developer-only: points the app at the local Firebase emulators so demo
/// data (see tool/seed-demo-sales.mjs) never touches production. Off unless
/// built with --dart-define=BUYMOUR_USE_EMULATORS=true.
const buymourUseEmulators = bool.fromEnvironment('BUYMOUR_USE_EMULATORS');
const buymourRecaptchaSiteKey = String.fromEnvironment(
  'BUYMOUR_RECAPTCHA_SITE_KEY',
);
const buymourAndroidRecaptchaSiteKey = String.fromEnvironment(
  'BUYMOUR_ANDROID_RECAPTCHA_SITE_KEY',
);
const buymourTermsUrl = 'https://buymour.com/terms';
const buymourPrivacyUrl = 'https://buymour.com/privacy';
const maxSalePhotos = 10;
const maxSaleDescriptionLength = 2000;

// Brand palette. Values are checked against WCAG 2.2 AA: text pairs reach
// 4.5:1 and sale-type colors reach 3:1 on light and dark cards.
const buymourGreen = Color(0xFF3D6B50);
const buymourGreenDark = Color(0xFF9FCBAE);
const buymourInk = Color(0xFF16201A);

class PilotMeasurement {
  PilotMeasurement._();

  static final instance = PilotMeasurement._();

  bool get isSupported =>
      !buymourUseEmulators &&
      (kIsWeb ||
          defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// The phone apps turn ad features off in their native config; the web app
  /// does the same here, keeping only the visit counts.
  Future<void> configure() async {
    if (!isSupported || !kIsWeb) return;
    try {
      await FirebaseAnalytics.instance.setConsent(
        analyticsStorageConsentGranted: true,
        adStorageConsentGranted: false,
        adUserDataConsentGranted: false,
        adPersonalizationSignalsConsentGranted: false,
      );
    } catch (error) {
      debugPrint('Could not configure web analytics: $error');
    }
  }

  Future<void> record(String eventName) async {
    if (!isSupported) return;
    try {
      await FirebaseAnalytics.instance.logEvent(name: eventName);
    } catch (error) {
      debugPrint('Could not record pilot event $eventName: $error');
    }
  }
}

/// Lets Firebase tell the real BuyMour apps apart from scripts. Requests are
/// only rejected once enforcement is turned on in the Firebase console (see
/// docs/BETA_SECURITY.md).
Future<void> activateAppCheck() async {
  if (buymourUseEmulators) return;
  if (kIsWeb && buymourRecaptchaSiteKey.isEmpty) return;
  try {
    await FirebaseAppCheck.instance.activate(
      providerWeb: kIsWeb
          ? ReCaptchaEnterpriseProvider(buymourRecaptchaSiteKey)
          : null,
      // Play Integrity only vouches for installs from Google Play, so builds
      // shared through App Distribution can use reCAPTCHA instead.
      providerAndroid: kDebugMode
          ? const AndroidDebugProvider()
          : buymourAndroidRecaptchaSiteKey.isNotEmpty
          ? const AndroidReCaptchaProvider(buymourAndroidRecaptchaSiteKey)
          : const AndroidPlayIntegrityProvider(),
      providerApple: kDebugMode
          ? const AppleDebugProvider()
          : const AppleAppAttestWithDeviceCheckFallbackProvider(),
    );
  } catch (error) {
    debugPrint('App Check is unavailable: $error');
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Hive.initFlutter();
  final draftBox = await Hive.openBox<dynamic>('saleDrafts');
  final appStore = HiveSaleDraftStore(draftBox);
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  if (buymourUseEmulators) {
    await FirebaseAuth.instance.useAuthEmulator('localhost', 9099);
    FirebaseFirestore.instance.useFirestoreEmulator('localhost', 8080);
  }
  await activateAppCheck();
  if (FirebaseAuth.instance.currentUser == null) {
    await FirebaseAuth.instance.signInAnonymously();
  }
  await AccountController.instance.start();
  final accounts = AccountController.instance;
  // The account offer on a guest's first save shows once per device.
  SavedSales.instance
    ..guestNudgeShown = draftBox.get('saveNudgeShown') == true
    ..onGuestNudgeShown = (() {
      unawaited(draftBox.put('saveNudgeShown', true));
    })
    ..follow(accounts.user);
  accounts.addListener(() => SavedSales.instance.follow(accounts.user));
  await DirectionsPreferences.instance.initialize(
    appStore,
    FirebaseAuth.instance.currentUser!.uid,
  );
  await DisplayPreferences.instance.initialize(appStore);
  await PilotMeasurement.instance.configure();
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
        // The garage door opens while Sales loads underneath (#98).
        builder: (context, child) => GarageIntro(child: child!),
        home: HomeScreen(draftStore: draftStore),
      ),
    );
  }
}

ThemeData buymourTheme(Brightness brightness) {
  final isLight = brightness == Brightness.light;
  // Green is the accent only; surfaces and text stay warm cream neutrals.
  final cardColor = isLight ? const Color(0xFFFFFCF7) : const Color(0xFF211E1A);
  final cardBorderColor = isLight
      ? const Color(0xFFE3D9CC)
      : const Color(0xFF433C35);
  final colors = ColorScheme.fromSeed(
    seedColor: buymourGreen,
    brightness: brightness,
    primary: isLight ? buymourGreen : buymourGreenDark,
    onPrimary: isLight ? Colors.white : const Color(0xFF0E2A1A),
    surface: cardColor,
    onSurface: isLight ? const Color(0xFF2B2520) : const Color(0xFFEDE7DF),
    onSurfaceVariant: isLight
        ? const Color(0xFF6B6158)
        : const Color(0xFFB8AEA3),
    outline: isLight ? const Color(0xFF8C8177) : const Color(0xFF8E847A),
    outlineVariant: cardBorderColor,
    surfaceContainerLowest: isLight
        ? const Color(0xFFFFFFFF)
        : const Color(0xFF12100E),
    surfaceContainerLow: isLight
        ? const Color(0xFFFAF6F0)
        : const Color(0xFF1C1A17),
    surfaceContainer: isLight
        ? const Color(0xFFF2ECE3)
        : const Color(0xFF25221E),
    surfaceContainerHigh: isLight
        ? const Color(0xFFEDE5DA)
        : const Color(0xFF2E2A25),
    surfaceContainerHighest: isLight
        ? const Color(0xFFE7DED1)
        : const Color(0xFF38332D),
  );
  return ThemeData(
    colorScheme: colors,
    scaffoldBackgroundColor: isLight
        ? const Color(0xFFF6F1EA)
        : const Color(0xFF171512),
    cardTheme: CardThemeData(
      color: cardColor,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cardBorderColor),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: colors.surfaceContainer,
      indicatorColor: colors.secondaryContainer,
    ),
    // Selected AM/PM matches the dial's green rather than the generated
    // tertiary color, which reads as an unrelated blue.
    timePickerTheme: TimePickerThemeData(
      dayPeriodColor: WidgetStateColor.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? colors.primary
            : Colors.transparent,
      ),
      dayPeriodTextColor: WidgetStateColor.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? colors.onPrimary
            : colors.onSurfaceVariant,
      ),
      dayPeriodBorderSide: BorderSide(color: colors.outline),
    ),
    pageTransitionsTheme: buymourPageTransitionsTheme,
    useMaterial3: true,
  );
}

Color mutedTextColor(BuildContext context) =>
    Theme.of(context).colorScheme.onSurfaceVariant;

Color successColor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.light
    ? const Color(0xFF2E6B47)
    : const Color(0xFF8FCB9F);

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

/// Updates one day's hours. Until any later day has been changed, changing
/// the first day sets every day to the same hours; after that, each day is
/// independent.
Map<DateTime, EditableSaleDayHours> updateSaleDayHours(
  Map<DateTime, EditableSaleDayHours> current,
  DateTime date,
  EditableSaleDayHours updated, {
  required DateTime firstDay,
  required bool laterDaysCustomized,
}) {
  if (date != firstDay || laterDaysCustomized) {
    return {...current, date: updated};
  }
  return {for (final day in current.keys) day: updated};
}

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

List<String> formatSaleCardScheduleLines(
  List<SaleDayHours> schedule, {
  String? fallbackText,
}) {
  if (schedule.isEmpty) {
    final fallback = fallbackText?.trim() ?? '';
    return fallback.isEmpty ? const [] : [fallback];
  }
  final lines = formatSaleScheduleLines(schedule);
  if (lines.length <= 2) return lines;

  final ordered = [...schedule]
    ..sort((first, second) => first.startsAt.compareTo(second.startsAt));
  final remainingDays = ordered.length - 1;
  return [
    formatSaleDayHours(ordered.first, includeYear: false),
    '+ $remainingDays more ${remainingDays == 1 ? 'day' : 'days'}',
  ];
}

String _formatCompactSaleTime(DateTime value, {bool showPeriod = true}) {
  final hour = value.hour % 12 == 0 ? 12 : value.hour % 12;
  final minute = value.minute == 0
      ? ''
      : ':${value.minute.toString().padLeft(2, '0')}';
  if (!showPeriod) return '$hour$minute';
  return '$hour$minute ${value.hour < 12 ? 'AM' : 'PM'}';
}

String _formatCompactSaleTimeRange(
  SaleDayHours day, {
  bool showPeriods = true,
}) {
  if (!showPeriods) {
    return '${_formatCompactSaleTime(day.startsAt, showPeriod: false)}–'
        '${_formatCompactSaleTime(day.endsAt, showPeriod: false)}';
  }
  final samePeriod = (day.startsAt.hour < 12) == (day.endsAt.hour < 12);
  return '${_formatCompactSaleTime(day.startsAt, showPeriod: !samePeriod)}–'
      '${_formatCompactSaleTime(day.endsAt)}';
}

String formatSaleCardScheduleLine(
  List<SaleDayHours> schedule, {
  String? fallbackText,
}) {
  if (schedule.isEmpty) return fallbackText?.trim() ?? '';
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

  final visibleGroups = groups.take(2).map((group) {
    final first = group.first;
    final last = group.last;
    final dayLabel = group.length == 1
        ? _weekdayNames[first.startsAt.weekday - 1]
        : '${_weekdayNames[first.startsAt.weekday - 1]}–'
              '${_weekdayNames[last.startsAt.weekday - 1]}';
    return '$dayLabel ${_formatCompactSaleTimeRange(first, showPeriods: groups.length == 1)}';
  }).toList();
  if (groups.length > 2) visibleGroups.add('+${groups.length - 2} more');
  return visibleGroups.join(' · ');
}

String formatSaleCardLocation(String address) {
  final parts = address
      .split(',')
      .map((part) => part.trim())
      .where((part) => part.isNotEmpty)
      .toList();
  if (parts.length < 3) return address.trim();
  if (parts.last.toUpperCase() == 'USA') parts.removeLast();
  if (parts.length < 3) return address.trim();

  final regionIndex = parts.lastIndexWhere(
    (part) =>
        RegExp(r'^(?:[A-Z]{2}|[A-Za-z ]+)\s+\d{5}(?:-\d{4})?$').hasMatch(part),
  );
  if (regionIndex < 2) return address.trim();
  final city = parts[regionIndex - 1];
  final street = parts.take(regionIndex - 1).join(', ');
  return '$street · $city';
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
    this.organizerName,
    this.hidden = false,
    this.source,
    this.createdAt,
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

  /// The organizer's public account name, on sales posted after accounts.
  final String? organizerName;

  /// Set by BuyMour from the Firebase console after a report. Hidden sales
  /// disappear for shoppers; the owner still sees them in My sales.
  final bool hidden;

  /// Where BuyMour found the sale when no host posted it, like a city's
  /// garage sale permits. Null for sales hosts post themselves.
  final SaleSource? source;

  /// When the sale was posted (or first imported). Null while a new post is
  /// still being saved.
  final DateTime? createdAt;

  List<SaleDayHours> get effectiveSchedule {
    if (schedule.isNotEmpty) return schedule;
    if (startsAt == null || endsAt == null) return const [];
    return [SaleDayHours(startsAt: startsAt!, endsAt: endsAt!)];
  }

  /// The schedule to show shoppers. Empty when the hours aren't known, so
  /// screens show [time] ("Nov 6–Nov 7 · Hours not listed") instead of the
  /// all-day window the sale is stored with.
  List<SaleDayHours> get shownSchedule =>
      source?.hoursListed == false ? const [] : effectiveSchedule;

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
        !hidden &&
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
      color: buymourGreen,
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
      organizerName: data['organizerName'] as String?,
      hidden: data['hidden'] == true,
      source: SaleSource.fromMap(data['source']),
      createdAt: switch (data['createdAt']) {
        final Timestamp stamp => stamp.toDate(),
        _ => null,
      },
    );
  }

  Map<String, dynamic> toFirestore(
    String uid, {
    List<String>? uploadedPhotoUrls,
    bool includeCreatedAt = true,
    String? organizerName,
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
    if (organizerName != null) data['organizerName'] = organizerName;
    return data;
  }
}

/// Soonest first. On the same day, sales with photos come before sales
/// without, so imported permit sales don't crowd out hosts' own posts.
int compareSalesForShoppers(Sale a, Sale b) {
  final aStart = a.startsAt ?? DateTime.fromMillisecondsSinceEpoch(0);
  final bStart = b.startsAt ?? DateTime.fromMillisecondsSinceEpoch(0);
  final byDay = dateOnly(aStart).compareTo(dateOnly(bStart));
  if (byDay != 0) return byDay;
  final aHasPhotos = a.photoUrls.isNotEmpty;
  if (aHasPhotos != b.photoUrls.isNotEmpty) return aHasPhotos ? -1 : 1;
  return aStart.compareTo(bStart);
}

/// A sale BuyMour copied from public records (functions/city-permits.js)
/// instead of one a host posted.
class SaleSource {
  const SaleSource({
    required this.name,
    this.permit = '',
    this.items = const [],
    this.postUrl,
    this.hoursListed = true,
  });

  /// Who published it, like "City of McKinney".
  final String name;
  final String permit;

  /// What the permit says is for sale, like "Kitchen" or "Toys".
  final List<String> items;

  /// The host's own post about the sale, added by hand when one is found.
  final String? postUrl;

  /// False when the permit gave dates but no hours.
  final bool hoursListed;

  static SaleSource? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name'];
    if (name is! String || name.trim().isEmpty) return null;
    final postUrl = raw['postUrl'];
    return SaleSource(
      name: name.trim(),
      permit: raw['permit'] is String ? raw['permit'] as String : '',
      items: raw['items'] is List
          ? (raw['items'] as List).whereType<String>().toList()
          : const [],
      postUrl: postUrl is String && Uri.tryParse(postUrl)?.hasScheme == true
          ? postUrl
          : null,
      hoursListed: raw['hoursListed'] != false,
    );
  }
}

class DuplicateSaleMatch {
  const DuplicateSaleMatch({required this.sale, required this.reason});

  final Sale sale;
  final String reason;
}

String? originalListingUrl(String description) {
  final match = RegExp(
    r'Original post:\s*(https?://\S+)',
    caseSensitive: false,
  ).firstMatch(description);
  return match?.group(1)?.replaceFirst(RegExp(r'[,.;)\]]+$'), '');
}

String normalizedListingUrl(String url) {
  final parsed = Uri.tryParse(url.trim());
  if (parsed == null || parsed.host.isEmpty) {
    return url.trim().toLowerCase().replaceFirst(RegExp(r'/+$'), '');
  }
  const trackingParameters = {
    'fbclid',
    'mibextid',
    'ref',
    'refsrc',
    'utm_campaign',
    'utm_content',
    'utm_medium',
    'utm_source',
    'utm_term',
  };
  final queryEntries =
      parsed.queryParametersAll.entries
          .where(
            (entry) => !trackingParameters.contains(entry.key.toLowerCase()),
          )
          .toList()
        ..sort((left, right) => left.key.compareTo(right.key));
  final query = <String, dynamic>{
    for (final entry in queryEntries)
      entry.key: entry.value.length == 1 ? entry.value.single : entry.value,
  };
  final normalizedPath = parsed.path.replaceFirst(RegExp(r'/+$'), '');
  final normalizedQuery = query.isEmpty
      ? ''
      : Uri(queryParameters: query).query;
  return parsed
      .replace(
        scheme: parsed.scheme.toLowerCase(),
        host: parsed.host.toLowerCase(),
        path: normalizedPath,
        query: normalizedQuery,
        fragment: '',
      )
      .toString();
}

String normalizedSaleAddress(String address) {
  const replacements = <String, String>{
    'street': 'st',
    'avenue': 'ave',
    'road': 'rd',
    'drive': 'dr',
    'lane': 'ln',
    'court': 'ct',
    'boulevard': 'blvd',
    'parkway': 'pkwy',
    'circle': 'cir',
  };
  final words = address
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim()
      .split(RegExp(r'\s+'))
      .where(
        (word) =>
            word.isNotEmpty &&
            word != 'usa' &&
            word != 'united' &&
            word != 'states',
      )
      .map((word) => replacements[word] ?? word);
  return words.join('');
}

String normalizedSaleTitle(String title) => title
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
    .trim()
    .replaceAll(RegExp(r'\s+'), ' ');

bool saleDatesOverlap(Sale left, Sale right) {
  final leftStart = left.startsAt;
  final leftEnd = left.endsAt;
  final rightStart = right.startsAt;
  final rightEnd = right.endsAt;
  if (leftStart == null ||
      leftEnd == null ||
      rightStart == null ||
      rightEnd == null) {
    return false;
  }
  return !leftEnd.isBefore(rightStart) && !rightEnd.isBefore(leftStart);
}

String? potentialDuplicateReason(Sale candidate, Sale existing) {
  if (candidate.id != null && candidate.id == existing.id) return null;

  final candidateUrl = originalListingUrl(candidate.description);
  final existingUrl = originalListingUrl(existing.description);
  if (candidateUrl != null &&
      existingUrl != null &&
      normalizedListingUrl(candidateUrl) == normalizedListingUrl(existingUrl)) {
    return 'It uses the same original listing link.';
  }

  if (!saleDatesOverlap(candidate, existing)) return null;

  final candidateAddress = normalizedSaleAddress(candidate.address);
  final existingAddress = normalizedSaleAddress(existing.address);
  if (candidateAddress.isNotEmpty && candidateAddress == existingAddress) {
    return 'It has the same address and overlapping sale dates.';
  }

  final candidateTitle = normalizedSaleTitle(candidate.title);
  final existingTitle = normalizedSaleTitle(existing.title);
  if (candidateTitle.length >= 18 && candidateTitle == existingTitle) {
    return 'It has the same title and overlapping sale dates.';
  }
  return null;
}

enum SaleDateFilter { any, today, tomorrow, thisWeekend }

/// How recently a sale was posted, for finding what's new.
enum PostedFilter {
  any(null),
  day(Duration(days: 1)),
  threeDays(Duration(days: 3)),
  week(Duration(days: 7));

  const PostedFilter(this.within);

  /// Null for any time.
  final Duration? within;
}

String postedFilterLabel(PostedFilter filter) => switch (filter) {
  PostedFilter.any => 'Any time',
  PostedFilter.day => 'Last 24 hours',
  PostedFilter.threeDays => 'Last 3 days',
  PostedFilter.week => 'Last week',
};

/// Shoppers see sales this close to their area unless they pick another
/// distance, so someone far from any sale isn't shown sales across the country.
const defaultShopperDistanceMiles = 50.0;

/// Distances shoppers can pick; null means any distance.
const shopperDistanceChoices = <double?>[10, 25, 50, 100, null];

String shopperDistanceLabel(double? miles) =>
    miles == null ? 'Any distance' : '${miles.round()} mi';

class ShopperFilters {
  const ShopperFilters({
    this.saleTypes = const {},
    this.categories = const {},
    this.date = SaleDateFilter.any,
    this.posted = PostedFilter.any,
    this.maxDistanceMiles = defaultShopperDistanceMiles,
  });

  final Set<String> saleTypes;
  final Set<String> categories;
  final SaleDateFilter date;
  final PostedFilter posted;

  /// Null shows sales at any distance.
  final double? maxDistanceMiles;

  bool get isEmpty => activeCount == 0;

  /// The default distance isn't counted; the area bar already shows it.
  int get activeCount =>
      saleTypes.length +
      categories.length +
      (date == SaleDateFilter.any ? 0 : 1) +
      (posted == PostedFilter.any ? 0 : 1) +
      (maxDistanceMiles == defaultShopperDistanceMiles ? 0 : 1);

  ShopperFilters copyWith({
    Set<String>? saleTypes,
    Set<String>? categories,
    SaleDateFilter? date,
    PostedFilter? posted,
  }) => ShopperFilters(
    saleTypes: saleTypes ?? this.saleTypes,
    categories: categories ?? this.categories,
    date: date ?? this.date,
    posted: posted ?? this.posted,
    maxDistanceMiles: maxDistanceMiles,
  );

  ShopperFilters withDistance(double? miles) => ShopperFilters(
    saleTypes: saleTypes,
    categories: categories,
    date: date,
    posted: posted,
    maxDistanceMiles: miles,
  );

  ShopperFilters withoutDistance() => withDistance(null);
}

/// A city or ZIP code a shopper chose to browse instead of where they are.
class BrowseArea {
  const BrowseArea({required this.label, required this.center});

  final String label;
  final LatLng center;

  Map<String, Object> toMap() => {
    'label': label,
    'latitude': center.latitude,
    'longitude': center.longitude,
  };

  static BrowseArea? fromMap(Object? value) {
    if (value is! Map) return null;
    final label = value['label'];
    final latitude = value['latitude'];
    final longitude = value['longitude'];
    if (label is! String || latitude is! num || longitude is! num) return null;
    return BrowseArea(
      label: label,
      center: LatLng(latitude.toDouble(), longitude.toDouble()),
    );
  }
}

/// Turns a Places suggestion like "Gilbert, AZ, USA" into "Gilbert, AZ".
/// ZIP codes come back as "83440, Rexburg, ID, USA" and read better as
/// "Rexburg, ID 83440".
String browseAreaLabel(String fullText) {
  var label = fullText.trim();
  if (label.endsWith(', USA')) {
    label = label.substring(0, label.length - ', USA'.length);
  }
  final zipFirst = RegExp(r'^(\d{5}), (.+)$').firstMatch(label);
  return zipFirst == null ? label : '${zipFirst.group(2)} ${zipFirst.group(1)}';
}

/// Distance only applies once BuyMour knows where to measure from
/// ([shopperLocation] is the shopper's device or a city they chose).
/// Until then every sale shows, and the area bar asks for a location.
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
        // A sale still being saved has no post time yet; it's brand new.
        final within = filters.posted.within;
        final postedAt = sale.createdAt;
        if (within != null &&
            postedAt != null &&
            now.difference(postedAt) > within) {
          return false;
        }

        final maxDistance = filters.maxDistanceMiles;
        if (maxDistance != null && shopperLocation != null) {
          if (!sale.hasLocation) return false;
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

class ImportedSaleContent {
  const ImportedSaleContent({
    required this.title,
    required this.address,
    required this.description,
    required this.saleType,
    required this.categories,
    required this.startDate,
    required this.endDate,
    required this.schedule,
  });

  final String title;
  final String address;
  final String description;
  final String saleType;
  final List<String> categories;
  final DateTime? startDate;
  final DateTime? endDate;
  final List<SaleDayHours> schedule;
}

ImportedSaleContent parseImportedSaleText(
  String rawText, {
  String sourceUrl = '',
  DateTime? now,
}) {
  final lines = rawText
      .split(RegExp(r'[\r\n]+'))
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .toList(growable: false);
  final flattened = lines.join(' ');
  final lower = flattened.toLowerCase();
  final current = now ?? DateTime.now();

  const knownTypes = <String, List<String>>{
    'Garage sale': ['garage sale'],
    'Yard sale': ['yard sale'],
    'Estate sale': ['estate sale'],
    'Community sale': ['community sale', 'neighborhood sale'],
    'Moving sale': ['moving sale', 'moving out sale'],
    'Church sale': ['church sale', 'rummage sale'],
  };
  var saleType = 'Other';
  for (final entry in knownTypes.entries) {
    if (entry.value.any(lower.contains)) {
      saleType = entry.key;
      break;
    }
  }

  const categoryKeywords = <String, List<String>>{
    'Tools': ['tool', 'drill', 'saw'],
    'Electronics': ['electronic', 'computer', 'tv', 'television'],
    'Furniture': ['furniture', 'table', 'chair', 'couch', 'sofa'],
    'Antiques': ['antique'],
    'Collectibles': ['collectible', 'collection'],
    'Clothing': ['clothing', 'clothes', 'shoes'],
    'Baby/kids': ['baby', 'kids', 'children', 'toys'],
    'Automotive': ['automotive', 'car parts', 'tires'],
    'Sporting goods': ['sporting', 'camping', 'bicycle', 'bike'],
    'Household': ['household', 'kitchen', 'decor'],
  };
  final categories = <String>[];
  for (final entry in categoryKeywords.entries) {
    if (entry.value.any(lower.contains)) categories.add(entry.key);
  }

  final streetAddressPattern = RegExp(
    r"\b\d{1,6}\s+(?:[NSEW]\.?(?:\s+|$))?[A-Za-z0-9][A-Za-z0-9 .#'\-]*?\s+(?:St(?:reet)?|Ave(?:nue)?|Rd|Road|Dr(?:ive)?|Ln|Lane|Ct|Court|Way|Blvd|Boulevard|Pkwy|Parkway|Cir|Circle)\.?\b(?:\s*,\s*[A-Za-z .'\-]+\s*,\s*[A-Z]{2}(?:\s+\d{5}(?:-\d{4})?)?)?",
    caseSensitive: false,
  );
  final gridAddressPattern = RegExp(
    r"\b\d{1,6}\s+[NSEW]\.?\s+\d{1,6}\s+[NSEW]\.?\b(?:\s*,\s*[A-Za-z .'\-]+\s*,\s*[A-Z]{2}(?:\s+\d{5}(?:-\d{4})?)?)?",
    caseSensitive: false,
  );
  final broadAddressPattern = RegExp(
    r"\b\d{1,6}\s+[^,\n]{2,80},\s*[A-Za-z .'\-]+,\s*[A-Z]{2}\s+\d{5}(?:-\d{4})?\b",
    caseSensitive: false,
  );

  String addressFromLine(String line) {
    var candidate = line.trim().replaceFirst(RegExp(r'^[^0-9A-Za-z]+'), '');
    candidate = candidate
        .replaceFirst(
          RegExp(
            r'^(?:address|location|where)\s*[:\-]\s*',
            caseSensitive: false,
          ),
          '',
        )
        .trim()
        .replaceFirst(RegExp(r'^[^0-9A-Za-z]+'), '');
    for (final pattern in [
      gridAddressPattern,
      streetAddressPattern,
      broadAddressPattern,
    ]) {
      final match = pattern.firstMatch(candidate);
      if (match != null) return match.group(0)!.trim();
    }
    return '';
  }

  final address = lines
      .map(addressFromLine)
      .firstWhere((value) => value.isNotEmpty, orElse: () => '');

  final urlPattern = RegExp(r'https?://\S+', caseSensitive: false);
  final title = lines.firstWhere(
    (line) =>
        !urlPattern.hasMatch(line) &&
        addressFromLine(line).isEmpty &&
        !RegExp(
          r'^(date|time|address|location|where|when)\s*:',
          caseSensitive: false,
        ).hasMatch(line),
    orElse: () => saleType == 'Other' ? 'Imported sale' : saleType,
  );

  final normalizedText = flattened
      .replaceAll(RegExp(r'[\u00a0\u202f]'), ' ')
      .replaceAll(RegExp(r'[–—]'), '-');
  final normalizedLines = lines
      .map(
        (line) => line
            .replaceAll(RegExp(r'[\u00a0\u202f]'), ' ')
            .replaceAll(RegExp(r'[–—]'), '-'),
      )
      .toList(growable: false);
  const months = <String, int>{
    'jan': 1,
    'feb': 2,
    'mar': 3,
    'apr': 4,
    'may': 5,
    'jun': 6,
    'jul': 7,
    'aug': 8,
    'sep': 9,
    'oct': 10,
    'nov': 11,
    'dec': 12,
  };
  final monthDatePattern = RegExp(
    r'\b(Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:tember)?|Sept(?:ember)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)\.?\s+(\d{1,2})(?:st|nd|rd|th)?(?:,?\s+(\d{4}))?',
    caseSensitive: false,
  );
  final sameMonthRangePattern = RegExp(
    r'\b(Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:tember)?|Sept(?:ember)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)\.?\s+(\d{1,2})(?:st|nd|rd|th)?\s*(?:-|to|through)\s*(\d{1,2})(?:st|nd|rd|th)?(?:,?\s+(\d{4}))?',
    caseSensitive: false,
  );
  final numericDatePattern = RegExp(
    r'(?<!\d)(\d{1,2})/(\d{1,2})(?:/(\d{2,4}))?(?!\d)',
  );

  DateTime? parsedDate(int year, int month, int day) {
    final value = DateTime(year, month, day);
    return value.year == year && value.month == month && value.day == day
        ? value
        : null;
  }

  int resolvedYear(String? text, int month, int day, [DateTime? previous]) {
    var year = int.tryParse(text ?? '') ?? current.year;
    if (year < 100) year += 2000;
    var candidate = DateTime(year, month, day);
    if (text == null && previous != null && candidate.isBefore(previous)) {
      year = previous.year + 1;
      candidate = DateTime(year, month, day);
    }
    if (text == null &&
        previous == null &&
        candidate.isBefore(dateOnly(current))) {
      year++;
    }
    return year;
  }

  DateTime? startDate;
  DateTime? endDate;
  final monthDates = monthDatePattern.allMatches(normalizedText).toList();
  if (monthDates.isNotEmpty) {
    final parsedDates = <DateTime>[];
    DateTime? previous;
    for (final match in monthDates) {
      final month = months[match.group(1)!.substring(0, 3).toLowerCase()]!;
      final day = int.parse(match.group(2)!);
      final year = resolvedYear(match.group(3), month, day, previous);
      final date = parsedDate(year, month, day);
      if (date != null) {
        parsedDates.add(date);
        previous = date;
      }
    }
    if (parsedDates.isNotEmpty) {
      parsedDates.sort();
      startDate = parsedDates.first;
      endDate = parsedDates.last;
    }

    final rangeMatch = sameMonthRangePattern.firstMatch(normalizedText);
    if (rangeMatch != null) {
      final month = months[rangeMatch.group(1)!.substring(0, 3).toLowerCase()]!;
      final firstDay = int.parse(rangeMatch.group(2)!);
      final lastDay = int.parse(rangeMatch.group(3)!);
      final year = resolvedYear(rangeMatch.group(4), month, firstDay);
      startDate = parsedDate(year, month, firstDay) ?? startDate;
      endDate = parsedDate(year, month, lastDay) ?? endDate;
    }
  } else {
    final numericDates = numericDatePattern.allMatches(normalizedText).toList();
    if (numericDates.isNotEmpty) {
      final parsedDates = <DateTime>[];
      DateTime? previous;
      for (final match in numericDates) {
        final month = int.parse(match.group(1)!);
        final day = int.parse(match.group(2)!);
        final year = resolvedYear(match.group(3), month, day, previous);
        final date = parsedDate(year, month, day);
        if (date != null) {
          parsedDates.add(date);
          previous = date;
        }
      }
      if (parsedDates.isNotEmpty) {
        parsedDates.sort();
        startDate = parsedDates.first;
        endDate = parsedDates.last;
      }
    }
  }

  final timePattern = RegExp(
    r'\b(\d{1,2})(?::(\d{2}))?\s*(a\.?m\.?|p\.?m\.?)?\s*(?:-|to)\s*(\d{1,2})(?::(\d{2}))?\s*(a\.?m\.?|p\.?m\.?)\b',
    caseSensitive: false,
  );
  int hour24(String hourText, String meridiem) {
    var hour = int.parse(hourText) % 12;
    if (meridiem.toLowerCase().startsWith('p')) hour += 12;
    return hour;
  }

  ({TimeOfDay opens, TimeOfDay closes})? parsedHours(String text) {
    final match = timePattern.firstMatch(text);
    if (match == null) return null;
    final openingHour = int.parse(match.group(1)!);
    final closingHour = int.parse(match.group(4)!);
    final openingMinute = int.tryParse(match.group(2) ?? '') ?? 0;
    final closingMinute = int.tryParse(match.group(5) ?? '') ?? 0;
    if (openingHour < 1 ||
        openingHour > 12 ||
        closingHour < 1 ||
        closingHour > 12 ||
        openingMinute > 59 ||
        closingMinute > 59) {
      return null;
    }
    final closingMeridiem = match.group(6)!;
    var openingMeridiem = match.group(3);
    openingMeridiem ??=
        closingMeridiem.toLowerCase().startsWith('p') &&
            (openingHour >= 7 || openingHour >= closingHour)
        ? 'am'
        : closingMeridiem;
    final opens = TimeOfDay(
      hour: hour24('$openingHour', openingMeridiem),
      minute: openingMinute,
    );
    final closes = TimeOfDay(
      hour: hour24('$closingHour', closingMeridiem),
      minute: closingMinute,
    );
    final openMinutes = opens.hour * 60 + opens.minute;
    final closeMinutes = closes.hour * 60 + closes.minute;
    if (closeMinutes <= openMinutes) return null;
    return (opens: opens, closes: closes);
  }

  ({TimeOfDay opens, TimeOfDay closes})? parsedEndpointHours(String text) {
    final matches = RegExp(
      r'\b(\d{1,2})(?::(\d{2}))?\s*(a\.?m\.?|p\.?m\.?)\b',
      caseSensitive: false,
    ).allMatches(text).toList();
    if (matches.length < 2) return null;
    final first = matches.first;
    final last = matches.last;
    final opens = TimeOfDay(
      hour: hour24(first.group(1)!, first.group(3)!),
      minute: int.tryParse(first.group(2) ?? '') ?? 0,
    );
    final closes = TimeOfDay(
      hour: hour24(last.group(1)!, last.group(3)!),
      minute: int.tryParse(last.group(2) ?? '') ?? 0,
    );
    if (closes.hour * 60 + closes.minute <= opens.hour * 60 + opens.minute) {
      return null;
    }
    return (opens: opens, closes: closes);
  }

  const weekdayNames = <int, List<String>>{
    DateTime.monday: ['monday', 'mon'],
    DateTime.tuesday: ['tuesday', 'tue', 'tues'],
    DateTime.wednesday: ['wednesday', 'wed'],
    DateTime.thursday: ['thursday', 'thu', 'thur', 'thurs'],
    DateTime.friday: ['friday', 'fri'],
    DateTime.saturday: ['saturday', 'sat'],
    DateTime.sunday: ['sunday', 'sun'],
  };

  bool lineNamesDay(String line, DateTime day) {
    final lowerLine = line.toLowerCase();
    final weekdayPattern = RegExp(
      '\\b(?:${weekdayNames[day.weekday]!.join('|')})\\b',
      caseSensitive: false,
    );
    if (weekdayPattern.hasMatch(lowerLine)) return true;
    final monthName = _monthNames[day.month - 1].substring(0, 3);
    return RegExp(
          '\\b$monthName(?:[a-z]+)?\\.?\\s+${day.day}(?:st|nd|rd|th)?\\b',
          caseSensitive: false,
        ).hasMatch(line) ||
        RegExp('(?<!\\d)${day.month}/${day.day}(?!\\d)').hasMatch(line);
  }

  final schedule = <SaleDayHours>[];
  final defaultHours =
      parsedHours(normalizedText) ?? parsedEndpointHours(normalizedText);
  if (startDate != null && endDate != null && defaultHours != null) {
    for (
      var day = startDate;
      !day.isAfter(endDate);
      day = day.add(const Duration(days: 1))
    ) {
      final matchingLine = normalizedLines.cast<String?>().firstWhere(
        (line) => lineNamesDay(line!, day) && parsedHours(line) != null,
        orElse: () => null,
      );
      final hours = matchingLine == null
          ? defaultHours
          : parsedHours(matchingLine)!;
      schedule.add(
        SaleDayHours(
          startsAt: DateTime(
            day.year,
            day.month,
            day.day,
            hours.opens.hour,
            hours.opens.minute,
          ),
          endsAt: DateTime(
            day.year,
            day.month,
            day.day,
            hours.closes.hour,
            hours.closes.minute,
          ),
        ),
      );
    }
  }

  final cleanSource = sourceUrl.trim();
  final description = cleanSource.isEmpty
      ? rawText.trim()
      : '${rawText.trim()}\n\nOriginal post: $cleanSource';
  return ImportedSaleContent(
    title: title.length > 80 ? title.substring(0, 80) : title,
    address: address,
    description: description,
    saleType: saleType,
    categories: categories,
    startDate: startDate,
    endDate: endDate,
    schedule: schedule,
  );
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
  Future<bool> loadWelcomeSeen() async => false;
  Future<void> saveWelcomeSeen() async {}
  Future<SalesViewMode?> loadSalesView() async => null;
  Future<void> saveSalesView(SalesViewMode view) async {}
  Future<BrowseArea?> loadBrowseArea() async => null;
  Future<bool> loadLocationAsked() async => false;
  Future<void> saveLocationAsked() async {}

  /// Null goes back to the shopper's own location.
  Future<void> saveBrowseArea(BrowseArea? area) async {}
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

  @override
  Future<bool> loadWelcomeSeen() async => box.get('welcomeSeen') == true;

  @override
  Future<void> saveWelcomeSeen() => box.put('welcomeSeen', true);

  @override
  Future<SalesViewMode?> loadSalesView() async {
    final value = box.get('salesView');
    return SalesViewMode.values.where((view) => view.name == value).firstOrNull;
  }

  @override
  Future<void> saveSalesView(SalesViewMode view) =>
      box.put('salesView', view.name);

  @override
  Future<bool> loadLocationAsked() async => box.get('locationAsked') == true;

  @override
  Future<void> saveLocationAsked() => box.put('locationAsked', true);

  @override
  Future<BrowseArea?> loadBrowseArea() async =>
      BrowseArea.fromMap(box.get('browseArea'));

  @override
  Future<void> saveBrowseArea(BrowseArea? area) => area == null
      ? box.delete('browseArea')
      : box.put('browseArea', area.toMap());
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
  SalesViewMode? _salesView;

  ThemeMode get themeMode => _themeMode;

  /// The list or grid choice on Sales, or null to pick one by screen width.
  SalesViewMode? get salesView => _salesView;

  Future<void> initialize(SaleDraftStore store) async {
    _store = store;
    _themeMode = await store.loadThemeMode();
    _salesView = await store.loadSalesView();
    notifyListeners();
  }

  Future<void> setSalesView(SalesViewMode view) async {
    if (_salesView == view) return;
    _salesView = view;
    notifyListeners();
    await _store?.saveSalesView(view);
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
    return 'Add at least one photo before continuing.';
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
    if (trimmedDescription.length > maxSaleDescriptionLength) {
      return 'Keep the description under $maxSaleDescriptionLength characters.';
    }
    if (categoryCount == 0) return 'Choose at least one tag.';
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

  /// A city or ZIP the shopper chose; null uses their own location.
  BrowseArea? browseArea;

  /// The city the shopper is in, like "Rexburg, ID", once looked up.
  String? shopperCityLabel;

  /// Where distances are measured from, or null until BuyMour knows.
  LatLng? get searchCenter => browseArea?.center ?? shopperLocation;

  String? get searchAreaLabel =>
      browseArea?.label ??
      (shopperLocation == null ? null : shopperCityLabel ?? 'your location');
  GlobalKey<_PostSalePlaceholderState> postSaleKey =
      GlobalKey<_PostSalePlaceholderState>();
  SaleDraft? saleDraft;
  bool draftLoaded = false;
  bool showWelcome = false;
  late Stream<QuerySnapshot<Map<String, dynamic>>> salesStream;
  bool hasReceivedServerSales = false;

  @override
  void initState() {
    super.initState();
    salesStream = createSalesStream();
    loadSavedState();
    AccountController.instance.addListener(onAccountChanged);
    SavedSales.instance.addListener(onAccountChanged);
  }

  @override
  void dispose() {
    AccountController.instance.removeListener(onAccountChanged);
    SavedSales.instance.removeListener(onAccountChanged);
    super.dispose();
  }

  // My sales follows whoever is signed in, and what they've saved.
  void onAccountChanged() {
    if (mounted) setState(() {});
  }

  Future<void> loadSavedState() async {
    final draft = await widget.draftStore.load();
    final welcomeSeen = await widget.draftStore.loadWelcomeSeen();
    final savedArea = await widget.draftStore.loadBrowseArea();
    if (!mounted) return;
    // The app always opens on Sales. An unfinished sale stays saved as a
    // draft in My sales instead of reopening the posting form.
    setState(() {
      saleDraft = draft;
      showWelcome = !welcomeSeen && !AccountController.instance.isSignedIn;
      browseArea = savedArea;
      draftLoaded = true;
    });
    if (savedArea == null && !showWelcome) unawaited(askForLocationOnce());
  }

  /// Finds nearby sales at launch only when location access was already
  /// allowed, so opening BuyMour never starts with a permission prompt.
  Future<void> loadShopperLocationIfAllowed() async {
    try {
      final permission = await Geolocator.checkPermission();
      if (permission != LocationPermission.whileInUse &&
          permission != LocationPermission.always) {
        return;
      }
    } catch (error) {
      debugPrint('Could not check location access: $error');
      return;
    }
    await loadShopperLocation();
  }

  /// The first time BuyMour opens, asks for location access. If the
  /// shopper says no, asks where they're shopping instead. Asked only once;
  /// after that the location button above the sales list changes it.
  Future<void> askForLocationOnce() async {
    if (browseArea != null || shopperLocation != null) return;
    if (await widget.draftStore.loadLocationAsked()) {
      await loadShopperLocationIfAllowed();
      return;
    }
    unawaited(widget.draftStore.saveLocationAsked());
    final location = await loadShopperLocation();
    if (location != null || !mounted) return;
    await openBrowseAreaSheet(askingWhereShopperIs: true);
  }

  /// From the "Where are you shopping?" message on Sales.
  Future<void> useMyLocation() async {
    final location = await loadShopperLocation();
    if (location != null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Allow location access, or enter a city or ZIP code instead.',
        ),
      ),
    );
  }

  Future<void> openBrowseAreaSheet({bool askingWhereShopperIs = false}) async {
    final choice = await showModalBottomSheet<BrowseAreaChoice>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => BrowseAreaSheet(
        initialArea: browseArea,
        usingMyLocation: browseArea == null && shopperLocation != null,
        myLocationLabel: shopperCityLabel,
        onUseMyLocation: locateAndNameShopper,
        askingWhereShopperIs: askingWhereShopperIs,
      ),
    );
    if (choice == null || !mounted) return;

    final area = choice.area;
    if (area == null) {
      final location = await loadShopperLocation();
      if (!mounted) return;
      if (location == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Allow location access, or search for a city or ZIP code.',
            ),
          ),
        );
        return;
      }
    }
    setState(() => browseArea = area);
    unawaited(widget.draftStore.saveBrowseArea(area));
  }

  void showAllSales() {
    setState(() => shopperFilters = shopperFilters.withoutDistance());
  }

  Future<void> finishWelcome({required bool signIn}) async {
    if (signIn) await openAccountSignIn(context);
    unawaited(widget.draftStore.saveWelcomeSeen());
    if (!mounted) return;
    setState(() => showWelcome = false);
    if (browseArea == null) unawaited(askForLocationOnce());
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

  Future<void> startPosting() async {
    if (!await ensurePostingAccount(context) || !mounted) return;
    setState(() {
      selectedIndex = 2;
      isPosting = true;
    });
    saveShellState();
  }

  Future<void> startImporting() async {
    if (!await ensurePostingAccount(context) || !mounted) return;
    if (saleDraft?.hasContent ?? false) {
      final replace = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Replace your current draft?'),
          content: const Text(
            'Importing another listing will replace the unfinished draft currently saved in My Sales.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Keep current draft'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Replace draft'),
            ),
          ],
        ),
      );
      if (replace != true || !mounted) return;
    }

    final importedDraft = await Navigator.of(context).push<SaleDraft>(
      MaterialPageRoute(
        builder: (_) => ImportSaleScreen(
          showPostLinkImport: canImportPostLinks(
            AccountController.instance.user,
          ),
        ),
      ),
    );
    if (importedDraft == null || !mounted) return;
    await widget.draftStore.save(importedDraft);
    if (!mounted) return;
    setState(() {
      // The posting form lives inside an IndexedStack, so it may already have
      // state from before the import. Recreate it once so every imported field,
      // including in-memory photo bytes, is restored from this draft.
      postSaleKey = GlobalKey<_PostSalePlaceholderState>();
      saleDraft = importedDraft;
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
    if (index != selectedIndex || isPosting) {
      unawaited(HapticFeedback.selectionClick());
    }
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
      unawaited(nameShopperLocation(location));
    }
    return location;
  }

  /// Looks up the city name shown on the location button.
  Future<String?> nameShopperLocation(LatLng location) async {
    final label = await cityNameForLocation(
      location.latitude,
      location.longitude,
    );
    if (mounted && label != null && shopperLocation == location) {
      setState(() => shopperCityLabel = label);
    }
    return label;
  }

  /// For "Use my location" in the location sheet: null if the location
  /// isn't available, otherwise its city name ('' if it can't be named).
  Future<String?> locateAndNameShopper() async {
    final location = await loadShopperLocation();
    if (location == null) return null;
    return shopperCityLabel ?? await nameShopperLocation(location) ?? '';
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

  /// Finishes when fresh sales arrive from the server (or the feed errors).
  Completer<void>? salesRefresh;

  /// Pull to refresh on Sales: reconnects the feed and, if the shopper
  /// already shared their location, updates it (they may have driven
  /// somewhere new). Gives up waiting after a few seconds.
  Future<void> refreshSales() async {
    final refresh = salesRefresh = Completer<void>();
    retrySales();
    Future<void> updateLocation() async {
      final location = await getShopperLocation();
      if (location != null && mounted) {
        setState(() => shopperLocation = location);
        unawaited(nameShopperLocation(location));
      }
    }

    await Future.wait([
      refresh.future,
      if (shopperLocation != null) updateLocation(),
    ]).timeout(const Duration(seconds: 8), onTimeout: () => const []);
  }

  Future<void> openShopperFilters(
    List<Sale> availableSales, {
    bool showDistance = true,
  }) async {
    // Every sale type is offered, even before sales of that type exist.
    final saleTypes = {
      ..._mapPinSaleTypes,
      ...availableSales.map((sale) => sale.type),
    }.toList();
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
        showDistance: showDistance,
      ),
    );
    if (nextFilters == null || !mounted) return;

    final distanceChanged =
        nextFilters.maxDistanceMiles != shopperFilters.maxDistanceMiles;
    if (distanceChanged &&
        nextFilters.maxDistanceMiles != null &&
        searchCenter == null) {
      final location = await loadShopperLocation();
      if (!mounted) return;
      if (location == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Distance applies once you set your area. Allow location access or search for a city.',
            ),
          ),
        );
      }
    }

    setState(() => shopperFilters = nextFilters);
  }

  Future<LatLng?> getShopperLocation() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return null;
      var permission = await Geolocator.checkPermission();
      if (kIsWeb) return await getWebShopperLocation(permission);
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return null;
      }
      final lastKnownPosition = await Geolocator.getLastKnownPosition();
      if (lastKnownPosition != null) {
        return LatLng(lastKnownPosition.latitude, lastKnownPosition.longitude);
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

  /// Browsers ask for permission as part of the location request itself, so
  /// this skips the plugin's separate permission step, which would look up
  /// the location a second time. A reading from the last few minutes is
  /// reused. The plugin turns timeLimit into hours on the web, so the time
  /// limit is applied here; it's longer while the browser's prompt is open.
  Future<LatLng?> getWebShopperLocation(LocationPermission permission) async {
    if (permission == LocationPermission.deniedForever) return null;
    final alreadyAllowed =
        permission == LocationPermission.whileInUse ||
        permission == LocationPermission.always;
    final position =
        await Geolocator.getCurrentPosition(
          locationSettings: WebSettings(
            accuracy: LocationAccuracy.low,
            maximumAge: const Duration(minutes: 5),
          ),
        ).timeout(
          alreadyAllowed
              ? const Duration(seconds: 10)
              : const Duration(minutes: 1),
        );
    return LatLng(position.latitude, position.longitude);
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
    final account = AccountController.instance;
    if (!account.canPost) {
      throw const AccountException('Sign in to your account to post sales.');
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
        organizerName: account.displayName,
      );
      if (isEditing) {
        await saleReference.update(saleData);
      } else {
        await createSaleWithPostingStamp(
          firestore: FirebaseFirestore.instance,
          uid: user.uid,
          saleReference: saleReference,
          saleData: saleData,
        );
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
    if (!await ensurePostingAccount(context) || !mounted) return;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PostSalePlaceholder(
          onSalePosted: saveSale,
          initialSale: sale,
          mapCenter: shopperLocation ?? browseArea?.center,
        ),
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
    if (showWelcome) {
      return WelcomeScreen(
        onBrowse: () => finishWelcome(signIn: false),
        onSignIn: () => finishWelcome(signIn: true),
      );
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
        visibleSales.sort(compareSalesForShoppers);
        final center = searchCenter;
        final filteredSales = filterSales(
          visibleSales,
          shopperFilters,
          now: now,
          shopperLocation: center,
        );
        // Nothing is close by, but there are sales farther away.
        final hasSalesFartherAway =
            filteredSales.isEmpty &&
            center != null &&
            shopperFilters.maxDistanceMiles != null &&
            filterSales(
              visibleSales,
              shopperFilters.withoutDistance(),
              now: now,
            ).isNotEmpty;
        // The Map has no distance filter, so shoppers can pan anywhere.
        final mapSales = filterSales(
          visibleSales,
          shopperFilters.withoutDistance(),
          now: now,
        );
        BrowseAreaBar areaBar() => BrowseAreaBar(
          areaLabel: browseArea?.label,
          usingMyLocation: browseArea == null && shopperLocation != null,
          myLocationLabel: shopperCityLabel,
          onPressed: openBrowseAreaSheet,
        );

        final isLoading =
            snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData;
        final isFromCache =
            snapshot.hasData && snapshot.data!.metadata.isFromCache;
        if (isFreshServerSnapshot(
          connectionState: snapshot.connectionState,
          hasData: snapshot.hasData,
          isFromCache: isFromCache,
        )) {
          hasReceivedServerSales = true;
        }
        final pendingRefresh = salesRefresh;
        if (pendingRefresh != null &&
            !pendingRefresh.isCompleted &&
            snapshot.connectionState == ConnectionState.active &&
            (snapshot.hasError || (snapshot.hasData && !isFromCache))) {
          pendingRefresh.complete();
        }
        final isOffline = shouldShowOfflineSales(
          isFromCache: isFromCache,
          hasReceivedServerData: hasReceivedServerSales,
          hasPendingWrites:
              snapshot.hasData && snapshot.data!.metadata.hasPendingWrites,
        );
        final currentUserId = FirebaseAuth.instance.currentUser?.uid;
        // Imported sales have no owner, so a signed-out shopper (no uid)
        // must not match them.
        final ownSales =
            allSales
                .where(
                  (sale) =>
                      currentUserId != null && sale.ownerId == currentUserId,
                )
                .toList()
              ..sort((a, b) {
                final aStart =
                    a.startsAt ?? DateTime.fromMillisecondsSinceEpoch(0);
                final bStart =
                    b.startsAt ?? DateTime.fromMillisecondsSinceEpoch(0);
                return bStart.compareTo(aStart);
              });
        // Only upcoming saved sales; saves of deleted or ended sales simply
        // have nothing to show. The Sales filters apply, except distance.
        final savedIds = SavedSales.instance.ids;
        final upcomingSaved = visibleSales
            .where((sale) => savedIds.contains(sale.id))
            .toList();
        final savedFilters = shopperFilters.withoutDistance();
        final savedSales = filterSales(upcomingSaved, savedFilters, now: now);

        // Without a location there's nothing to measure distance from, so
        // Sales asks where the shopper is instead of listing sales from
        // everywhere (unless they chose any distance).
        final needsLocation =
            center == null && shopperFilters.maxDistanceMiles != null;

        final pages = [
          SalesListScreen(
            sales: needsLocation ? const [] : filteredSales,
            locationNeeded: needsLocation
                ? LocationNeededState(
                    onUseMyLocation: useMyLocation,
                    onEnterLocation: openBrowseAreaSheet,
                  )
                : null,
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
            onRefresh: refreshSales,
            areaBar: areaBar(),
            nearbyEmptyState: hasSalesFartherAway
                ? NearbyEmptyState(
                    areaLabel: searchAreaLabel!,
                    maxDistanceMiles: shopperFilters.maxDistanceMiles!,
                    onChangeArea: openBrowseAreaSheet,
                    onShowAllSales: showAllSales,
                  )
                : null,
          ),
          MapScreen(
            sales: mapSales,
            shopperLocation: shopperLocation,
            onLocateMe: loadShopperLocation,
            hasUpcomingSales: visibleSales.isNotEmpty,
            // The list's distance isn't a Map filter, so it isn't counted.
            filters: shopperFilters.withDistance(defaultShopperDistanceMiles),
            onOpenFilters: () =>
                openShopperFilters(visibleSales, showDistance: false),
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
            onImportSale: startImporting,
            draft: saleDraft,
            onOpenDraft: startPosting,
            onDiscardDraft: discardDraft,
            savedSales: savedSales,
            hasSavedSales: upcomingSaved.isNotEmpty,
            // Saved ignores distance, so its chips leave distance out.
            savedFilters: shopperFilters.withDistance(
              defaultShopperDistanceMiles,
            ),
            onSavedFiltersChanged: (filters) => setState(
              () => shopperFilters = filters.withDistance(
                shopperFilters.maxDistanceMiles,
              ),
            ),
            onOpenSavedFilters: () =>
                openShopperFilters(visibleSales, showDistance: false),
            onClearSavedFilters: clearShopperFilters,
          ),
          PostSalePlaceholder(
            key: postSaleKey,
            onSalePosted: saveSale,
            initialDraft: saleDraft,
            onDraftChanged: saveDraft,
            onSaveDraftAndExit: saveDraftAndExit,
            onDiscardDraftAndExit: discardDraftAndExit,
            mapCenter: shopperLocation ?? browseArea?.center,
          ),
        ];

        const tabs = [
          FloatingTab(
            label: 'Sales',
            icon: AnimatedNavIcon(kind: NavIconKind.sales, selected: false),
            selectedIcon: AnimatedNavIcon(
              kind: NavIconKind.sales,
              selected: true,
            ),
          ),
          FloatingTab(
            label: 'Map',
            icon: AnimatedNavIcon(kind: NavIconKind.map, selected: false),
            selectedIcon: AnimatedNavIcon(
              kind: NavIconKind.map,
              selected: true,
            ),
          ),
          FloatingTab(
            label: 'My sales',
            icon: AnimatedNavIcon(
              kind: NavIconKind.myListings,
              selected: false,
            ),
            selectedIcon: AnimatedNavIcon(
              kind: NavIconKind.myListings,
              selected: true,
            ),
          ),
        ];
        // While posting, the tab bar is hidden so the form has the screen to
        // itself. The form's close button (or Back) offers save or discard.
        return PopScope(
          canPop: !isPosting,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && isPosting) {
              unawaited(postSaleKey.currentState?.showExitChoices());
            }
          },
          child: Scaffold(
            // The tabs scroll behind the floating bar.
            extendBody: true,
            body: FadeIndexedStack(
              index: isPosting ? 3 : selectedIndex,
              children: pages,
            ),
            bottomNavigationBar: isPosting
                ? null
                : FloatingTabBar(
                    tabs: tabs,
                    selectedIndex: selectedIndex,
                    onDestinationSelected: selectDestination,
                  ),
          ),
        );
      },
    );
  }
}

/// Shown once on first launch. Browsing is the main path; an account is only
/// needed to post, so signing in is offered but never required.
class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({
    super.key,
    required this.onBrowse,
    required this.onSignIn,
  });

  final VoidCallback onBrowse;
  final VoidCallback onSignIn;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final animate = !reduceMotionOf(context);
    const points = [
      (
        Icons.storefront_outlined,
        'See garage, yard, and estate sales near you',
      ),
      (Icons.map_outlined, 'Browse on a list or a map'),
      (Icons.directions_outlined, 'Get directions in one tap'),
    ];
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(24, 48, 24, 32),
              children: [
                EntranceMotion(
                  animate: animate,
                  order: 0,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.sell_outlined,
                        size: 52,
                        color: colorScheme.primary,
                      ),
                      const SizedBox(height: 18),
                      Semantics(
                        header: true,
                        child: const Text(
                          'Welcome to BuyMour',
                          style: TextStyle(
                            fontSize: 32,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Find local sales this weekend and the treasures waiting at them.',
                        style: TextStyle(
                          fontSize: 17,
                          height: 1.45,
                          color: mutedTextColor(context),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 30),
                for (var index = 0; index < points.length; index++)
                  EntranceMotion(
                    animate: animate,
                    order: index + 1,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Row(
                        children: [
                          Icon(points[index].$1, color: colorScheme.primary),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Text(
                              points[index].$2,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 26),
                FilledButton(
                  key: const Key('welcome-browse'),
                  onPressed: onBrowse,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(54),
                  ),
                  child: const Text('Browse sales'),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  key: const Key('welcome-sign-in'),
                  onPressed: onSignIn,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(54),
                  ),
                  child: const Text('Sign in or create an account'),
                ),
                const SizedBox(height: 14),
                Text(
                  'You only need an account to post a sale.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: mutedTextColor(context)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens a buymour.com page in a new browser tab. On the web this is a real
/// link, because browsers block new tabs opened from script as pop-ups.
class ExternalPageLink extends StatelessWidget {
  const ExternalPageLink({super.key, required this.url, required this.builder});

  final String url;
  final Widget Function(BuildContext context, VoidCallback? open) builder;

  @override
  Widget build(BuildContext context) {
    return Link(
      uri: Uri.parse(url),
      target: LinkTarget.blank,
      builder: (context, followLink) => builder(context, followLink),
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
  const FeedbackPrivacyScreen({
    super.key,
    this.onSendFeedback,
    this.accountController,
  });

  final Future<bool> Function(Uri uri)? onSendFeedback;
  final AccountController? accountController;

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
              'Account',
              style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 10),
            AccountSettingsSection(accountController: accountController),
            const SizedBox(height: 30),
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
                  'You can browse without an account. To post, you sign in with Apple, Google, or an email and password. Your public name appears on your sales; your email address stays private. You can delete your account and all of your sales in Settings at any time.',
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
            Card(
              margin: EdgeInsets.zero,
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.rule_outlined),
                    title: const Text('Community rules'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => openCommunityRules(context),
                  ),
                  ExternalPageLink(
                    url: buymourTermsUrl,
                    builder: (context, open) => ListTile(
                      leading: const Icon(Icons.description_outlined),
                      title: const Text('Terms of use'),
                      trailing: const Icon(Icons.open_in_new),
                      onTap: open,
                    ),
                  ),
                  ExternalPageLink(
                    url: buymourPrivacyUrl,
                    builder: (context, open) => ListTile(
                      leading: const Icon(Icons.privacy_tip_outlined),
                      title: const Text('Privacy policy'),
                      trailing: const Icon(Icons.open_in_new),
                      onTap: open,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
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

  /// On web the map is an HTML element under the Flutter content, so clicks
  /// on the preview, the sale page, or its Back arrow can also reach the map
  /// and look like "tapped the map". Those must not dismiss the preview.
  DateTime _ignoreMapTapsUntil = DateTime(0);

  void _ignoreMapTapsBriefly() {
    _ignoreMapTapsUntil = DateTime.now().add(const Duration(milliseconds: 600));
  }

  bool _sheetExpanded = false;

  void _onMapTap() {
    final mapIsOnTop = ModalRoute.of(context)?.isCurrent ?? true;
    if (!mapIsOnTop ||
        _sheetExpanded ||
        DateTime.now().isBefore(_ignoreMapTapsUntil)) {
      return;
    }
    dismissSalePreview();
  }

  void dismissSalePreview() {
    _sheetExpanded = false;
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
              // Google's logo has to stay visible above the tab bar.
              padding: EdgeInsets.only(bottom: tabBarInset(context)),
              compassEnabled: true,
              myLocationEnabled: widget.shopperLocation != null,
              myLocationButtonEnabled: false,
              onTap: (_) => _onMapTap(),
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
                bottom: 20 + tabBarInset(context),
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
          Positioned(
            top: 12,
            right: 12,
            child: _MapLocationButton(
              onPressed: centerOnShopper,
              isLoading: isLocating,
            ),
          ),
          // Last, so the expanded sheet covers the map controls.
          Positioned.fill(
            child: AnimatedSwitcher(
              duration: reduceMotionOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 340),
              reverseDuration: const Duration(milliseconds: 220),
              switchInCurve: Curves.fastEaseInToSlowEaseOut,
              switchOutCurve: Curves.easeInCubic,
              layoutBuilder: (current, previous) => Stack(
                fit: StackFit.expand,
                children: [...previous, ?current],
              ),
              transitionBuilder: (child, animation) => SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 1),
                  end: Offset.zero,
                ).animate(animation),
                child: child,
              ),
              child: selectedSale == null
                  ? const SizedBox.shrink(key: ValueKey('no-sale-sheet'))
                  : _MapSaleSheet(
                      key: const ValueKey('sale-sheet'),
                      sale: selectedSale!,
                      onClose: dismissSalePreview,
                      onInteraction: _ignoreMapTapsBriefly,
                      onExpandedChanged: (expanded) =>
                          _sheetExpanded = expanded,
                    ),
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

/// Sale-type colors are tuned for icons (3:1). Text needs 4.5:1, so labels
/// blend the type color toward the theme's text color.
Color saleTypeTextColor(ColorScheme scheme, String saleType) =>
    Color.lerp(mapMarkerColorForSaleType(saleType), scheme.onSurface, .4)!;

/// Soft tint of a sale type over the card surface, for chips and placeholders.
Color saleTypeTintColor(ColorScheme scheme, String saleType) =>
    Color.alphaBlend(
      mapMarkerColorForSaleType(saleType).withValues(alpha: .14),
      scheme.surface,
    );

String saleTypeDisplayLabel(String saleType) {
  final normalized = mapPinSaleType(saleType);
  if (!normalized.endsWith(' sale')) return normalized;
  return '${normalized.substring(0, normalized.length - 5)} Sale';
}

double mapMarkerHueForSaleType(String saleType) {
  return switch (mapPinSaleType(saleType)) {
    'Garage sale' => 264.0,
    'Yard sale' => 93.0,
    'Estate sale' => 27.0,
    'Community sale' => 212.0,
    'Moving sale' => 340.0,
    'Church sale' => 178.0,
    _ => 45.0,
  };
}

Color mapMarkerColorForSaleType(String saleType) {
  return switch (mapPinSaleType(saleType)) {
    'Garage sale' => const Color(0xFF8467B0),
    'Yard sale' => const Color(0xFF5F8A3E),
    'Estate sale' => const Color(0xFFB8733A),
    'Community sale' => const Color(0xFF4A7DB5),
    'Moving sale' => const Color(0xFFB85E7C),
    'Church sale' => const Color(0xFF2E8582),
    _ => const Color(0xFF9A8130),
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
  // The classic map pin (Material's "place" icon, scaled up): a round head
  // centered at (42, 40) with radius 30, tapering to a point at the bottom.
  final path = Path()
    ..moveTo(42, 10)
    ..cubicTo(25.41, 10, 12, 23.41, 12, 40)
    ..cubicTo(12, 62.5, 42, 95.71, 42, 95.71)
    ..cubicTo(42, 95.71, 72, 62.5, 72, 40)
    ..cubicTo(72, 23.41, 58.59, 10, 42, 10)
    ..close();

  canvas.drawShadow(path, const Color(0x55000000), 5, true);
  canvas.drawPath(
    path,
    Paint()
      ..color = mapMarkerColorForSaleType(saleType)
      ..style = PaintingStyle.fill,
  );
  // Selected pins get a slim dark ring under the usual white edge: enough to
  // stand out on both map styles without looking heavy.
  if (selected) {
    canvas.drawPath(
      path,
      Paint()
        ..color = buymourInk
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6,
    );
  }
  canvas.drawPath(
    path,
    Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3,
  );

  _paintSaleTypeSymbol(
    canvas,
    const Rect.fromLTWH(25, 23, 34, 34),
    saleType,
    Colors.white,
  );

  final image = await recorder.endRecording().toImage(
    width.toInt(),
    height.toInt(),
  );
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  // The selected pin is drawn about a quarter larger so it stands out.
  return BitmapDescriptor.bytes(
    data!.buffer.asUint8List(),
    width: selected ? 52 : 42,
    height: selected ? 62 : 50,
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
                      color: buymourInk,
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

/// The selected sale on the map: a compact preview that grows, with the
/// finger, into the full sale page. Fully open it looks exactly like the sale
/// page; Back or dragging down shrinks it back into the preview. Swiping down
/// on the preview or tapping the map dismisses it, and screen readers can
/// dismiss it with their escape gesture.
class _MapSaleSheet extends StatefulWidget {
  const _MapSaleSheet({
    super.key,
    required this.sale,
    required this.onClose,
    required this.onInteraction,
    required this.onExpandedChanged,
  });

  final Sale sale;
  final VoidCallback onClose;

  /// Called whenever the sheet is touched, so stray map taps are ignored.
  final VoidCallback onInteraction;
  final ValueChanged<bool> onExpandedChanged;

  @override
  State<_MapSaleSheet> createState() => _MapSaleSheetState();
}

class _MapSaleSheetState extends State<_MapSaleSheet>
    with TickerProviderStateMixin {
  static const _handleHeight = 28.0;
  static const _dismissDistance = 56.0;
  static const _flingVelocity = 450.0;
  // Critically damped: settles quickly and naturally, without bouncing.
  static final _spring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 380,
  );

  /// 0 is the compact preview, 1 is the full sale page.
  late final AnimationController _expand = AnimationController(vsync: this)
    ..addListener(_onExpandChanged);

  /// How far the compact preview has been pulled down toward dismissal.
  late final AnimationController _pull = AnimationController.unbounded(
    vsync: this,
  );

  final _previewKey = GlobalKey();
  double _collapsedHeight = 132;
  double _available = 0;
  bool _expanded = false;
  bool _countedOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _measurePreview());
  }

  @override
  void didUpdateWidget(_MapSaleSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sale != widget.sale) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _measurePreview());
    }
  }

  @override
  void dispose() {
    _expand.dispose();
    _pull.dispose();
    super.dispose();
  }

  /// The compact sheet is exactly as tall as the handle and preview row.
  void _measurePreview() {
    if (!mounted) return;
    final box = _previewKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    if ((box.size.height - _collapsedHeight).abs() < .5) return;
    setState(() => _collapsedHeight = box.size.height);
  }

  void _onExpandChanged() {
    final expanded = _expand.value > .5;
    if (expanded != _expanded) {
      // Rebuild so Back knows whether to shrink the sheet or leave the map.
      setState(() => _expanded = expanded);
      widget.onExpandedChanged(expanded);
    }
    // Count a sale-detail view once each time the page is fully open.
    if (_expand.value >= 1 && !_countedOpen) {
      _countedOpen = true;
      unawaited(PilotMeasurement.instance.record('listing_detail_open'));
    } else if (_expand.value <= 0) {
      _countedOpen = false;
    }
  }

  static const _cardMargin = 12.0;
  static const _cardGap = 8.0;

  // Space under the compact card: the floating tab bar plus a small gap.
  double _cardBottom = 0;
  double get _range => math.max(1, _available - _collapsedHeight - _cardBottom);

  void _settle(double target, {double velocity = 0}) {
    if (reduceMotionOf(context)) {
      _expand.value = target;
      return;
    }
    _expand
        .animateWith(
          SpringSimulation(_spring, _expand.value, target, -velocity / _range),
        )
        .then((_) {
          // A spring only gets within a hair of its target; land exactly so
          // the open page takes taps and the preview fully returns.
          if (mounted) _expand.value = target;
        });
  }

  void _expandFully() {
    widget.onInteraction();
    _settle(1);
  }

  void _collapse() {
    widget.onInteraction();
    _settle(0);
  }

  void _onDragStart(DragStartDetails details) {
    widget.onInteraction();
    _expand.stop();
    _pull.stop();
  }

  void _onDragUpdate(double dy) {
    // On the compact preview, a downward drag pulls it toward dismissal.
    if (_expand.value <= 0 && (dy > 0 || _pull.value > 0)) {
      _pull.value = math.max(0, _pull.value + dy);
      return;
    }
    _expand.value -= dy / _range;
  }

  void _onDragEnd(double velocity) {
    if (_pull.value > 0) {
      if (_pull.value > _dismissDistance || velocity > _flingVelocity) {
        widget.onClose();
        return;
      }
      if (reduceMotionOf(context)) {
        _pull.value = 0;
      } else {
        _pull.animateWith(SpringSimulation(_spring, _pull.value, 0, 0));
      }
      return;
    }
    final double target;
    if (velocity < -_flingVelocity) {
      target = 1;
    } else if (velocity > _flingVelocity) {
      target = 0;
    } else {
      target = _expand.value > (_expanded ? .7 : .25) ? 1 : 0;
    }
    _settle(target, velocity: velocity);
  }

  /// Pulling down past the top of the open page shrinks the sheet.
  bool _onPageScroll(ScrollNotification notification) {
    if (notification is OverscrollNotification &&
        notification.dragDetails != null &&
        notification.overscroll < 0) {
      _onDragUpdate(-notification.overscroll);
    } else if (notification is ScrollUpdateNotification &&
        notification.dragDetails != null &&
        _expand.value < 1 &&
        (notification.scrollDelta ?? 0) > 0) {
      // Pushing back up while partly shrunk grows the sheet first.
      _onDragUpdate(-(notification.scrollDelta ?? 0));
    } else if (notification is ScrollEndNotification &&
        _expand.value > 0 &&
        _expand.value < 1) {
      _onDragEnd(notification.dragDetails?.primaryVelocity ?? 0);
    }
    return false;
  }

  Widget _buildPreview(Sale sale) {
    return Column(
      key: _previewKey,
      mainAxisSize: MainAxisSize.min,
      children: [
        _SheetHandle(onTap: _expandFully, height: _handleHeight),
        Stack(
          children: [
            _buildPreviewHeader(sale),
            if (sale.id case final saleId?)
              Positioned(
                right: 0,
                top: 0,
                bottom: 12,
                child: Center(child: SaveSaleButton(saleId: saleId)),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildPreviewHeader(Sale sale) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        KeyedSubtree(
          key: ValueKey('map-sale-sheet-header-${sale.id ?? sale.title}'),
          child: Semantics(
            button: true,
            label: 'Open details for ${sale.title}',
            child: InkWell(
              onTap: _expandFully,
              child: Padding(
                // Leaves room on the right for the save button.
                padding: const EdgeInsets.fromLTRB(12, 0, 48, 12),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: SizedBox(
                        width: 82,
                        height: 82,
                        child: sale.photoUrls.isEmpty
                            ? sale.source == null
                                  ? ColoredBox(
                                      color: saleTypeTintColor(
                                        Theme.of(context).colorScheme,
                                        sale.type,
                                      ),
                                      child: Icon(
                                        Icons.sell,
                                        color: mapMarkerColorForSaleType(
                                          sale.type,
                                        ),
                                        size: 34,
                                      ),
                                    )
                                  : SaleNoPhotoArt(sale: sale)
                            : Image.network(
                                sale.photoUrls.first,
                                key: const Key('map-sale-featured-photo'),
                                fit: BoxFit.cover,
                                webHtmlElementStrategy:
                                    WebHtmlElementStrategy.prefer,
                                errorBuilder: (_, _, _) => ColoredBox(
                                  color: saleTypeTintColor(
                                    Theme.of(context).colorScheme,
                                    sale.type,
                                  ),
                                  child: Icon(
                                    Icons.broken_image_outlined,
                                    color: mapMarkerColorForSaleType(sale.type),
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
                            schedule: sale.shownSchedule,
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
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPage(Sale sale) {
    return Column(
      children: [
        GestureDetector(
          onVerticalDragStart: _onDragStart,
          onVerticalDragUpdate: (details) => _onDragUpdate(details.delta.dy),
          onVerticalDragEnd: (details) =>
              _onDragEnd(details.primaryVelocity ?? 0),
          child: AppBar(
            primary: false,
            automaticallyImplyLeading: false,
            leading: BackButton(onPressed: _collapse),
            title: const SizedBox.shrink(),
            actions: [
              if (sale.id case final saleId?) SaveSaleButton(saleId: saleId),
            ],
          ),
        ),
        Expanded(
          child: ColoredBox(
            color: Theme.of(context).scaffoldBackgroundColor,
            child: NotificationListener<ScrollNotification>(
              onNotification: _onPageScroll,
              child: ListView(
                // Clamping, so pulling down at the top shrinks the sheet
                // instead of bouncing the page.
                physics: const ClampingScrollPhysics(),
                padding: saleDetailsPadding.copyWith(
                  bottom: saleDetailsPadding.bottom + tabBarInset(context),
                ),
                children: saleDetailsSections(context, sale),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final sale = widget.sale;
    final colorScheme = Theme.of(context).colorScheme;
    return PopScope(
      canPop: !_expanded,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _collapse();
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          _available = constraints.maxHeight;
          _cardBottom = tabBarInset(context) + _cardGap;
          return AnimatedBuilder(
            animation: Listenable.merge([_expand, _pull]),
            builder: (context, _) {
              final t = _expand.value;
              // Compact, it floats above the tab bar as its own card; open,
              // it fills the screen.
              final height = ui.lerpDouble(
                _collapsedHeight,
                constraints.maxHeight,
                t,
              )!;
              final margin = _cardMargin * (1 - t);
              // The preview fades out early; the page fades in after it.
              final previewOpacity =
                  1 - Curves.easeOut.transform((t / .35).clamp(0.0, 1.0));
              final pageOpacity = Curves.easeOut.transform(
                ((t - .15) / .55).clamp(0.0, 1.0),
              );
              return Padding(
                padding: EdgeInsets.fromLTRB(
                  margin,
                  0,
                  margin,
                  _cardBottom * (1 - t),
                ),
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Transform.translate(
                    offset: Offset(0, _pull.value),
                    child: SizedBox(
                      height: height,
                      width: double.infinity,
                      child: Semantics(
                        onDismiss: widget.onClose,
                        child: GestureDetector(
                          onVerticalDragStart: _onDragStart,
                          onVerticalDragUpdate: (details) =>
                              _onDragUpdate(details.delta.dy),
                          onVerticalDragEnd: (details) =>
                              _onDragEnd(details.primaryVelocity ?? 0),
                          // On web the map is an HTML element; without this,
                          // touches on the sheet also reach the map.
                          child: PointerInterceptor(
                            child: Material(
                              key: const Key('map-sale-preview'),
                              color: colorScheme.surface,
                              elevation: 8,
                              clipBehavior: Clip.antiAlias,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  20 * (1 - t),
                                ),
                              ),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  // Built ahead of time (kept offstage), so
                                  // nothing is created mid-gesture.
                                  Visibility(
                                    visible: t > 0,
                                    maintainState: true,
                                    maintainAnimation: true,
                                    child: IgnorePointer(
                                      ignoring: t < 1,
                                      child: Opacity(
                                        opacity: pageOpacity,
                                        child: _buildPage(sale),
                                      ),
                                    ),
                                  ),
                                  if (previewOpacity > 0)
                                    Positioned(
                                      top: 0,
                                      left: 0,
                                      right: 0,
                                      child: IgnorePointer(
                                        ignoring: t > .3,
                                        child: Opacity(
                                          opacity: previewOpacity,
                                          child: _buildPreview(sale),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

/// The small bar at the top of the preview. Tapping it opens the sale page.
class _SheetHandle extends StatelessWidget {
  const _SheetHandle({required this.onTap, required this.height});

  final VoidCallback onTap;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Open sale details',
      excludeSemantics: true,
      child: GestureDetector(
        key: const Key('map-sale-sheet-handle'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          height: height,
          width: double.infinity,
          child: Center(
            child: Container(
              width: 40,
              height: 5,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.outline,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
        ),
      ),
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
    this.iconOnly = false,
  });

  final int activeCount;
  final VoidCallback? onPressed;
  final bool compact;
  final bool iconOnly;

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
        : iconOnly
        ? IconButton(
            key: const Key('sales-filter-button'),
            tooltip: 'Filters',
            onPressed: onPressed,
            icon: const Icon(Icons.tune),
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
    this.inline = false,
  });

  final ShopperFilters filters;
  final ValueChanged<ShopperFilters> onChanged;
  final VoidCallback? onClear;
  final bool inline;

  @override
  Widget build(BuildContext context) {
    final chips = <Widget>[
      for (final type in filters.saleTypes)
        InputChip(
          label: Text(saleTypeDisplayLabel(type)),
          onDeleted: () => onChanged(
            filters.copyWith(saleTypes: {...filters.saleTypes}..remove(type)),
          ),
        ),
      for (final category in filters.categories)
        InputChip(
          label: Text(category),
          onDeleted: () => onChanged(
            filters.copyWith(
              categories: {...filters.categories}..remove(category),
            ),
          ),
        ),
      if (filters.date != SaleDateFilter.any)
        InputChip(
          label: Text(saleDateFilterLabel(filters.date)),
          onDeleted: () =>
              onChanged(filters.copyWith(date: SaleDateFilter.any)),
        ),
      if (filters.posted != PostedFilter.any)
        InputChip(
          label: Text(
            'Posted ${postedFilterLabel(filters.posted).toLowerCase()}',
          ),
          onDeleted: () =>
              onChanged(filters.copyWith(posted: PostedFilter.any)),
        ),
      if (filters.maxDistanceMiles != defaultShopperDistanceMiles)
        InputChip(
          label: Text(
            filters.maxDistanceMiles == null
                ? 'Any distance'
                : '${filters.maxDistanceMiles!.round()} miles',
          ),
          onDeleted: () =>
              onChanged(filters.withDistance(defaultShopperDistanceMiles)),
        ),
    ];

    // One chip's × already clears it; "Clear all" is only worth it for more.
    if (chips.length >= 2) {
      chips.add(TextButton(onPressed: onClear, child: const Text('Clear all')));
    }
    return SizedBox(
      height: inline ? 40 : 52,
      // The right edge fades, so chips running off it read as "swipe for
      // more" rather than cut off.
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (bounds) => const LinearGradient(
          colors: [Colors.black, Colors.black, Colors.transparent],
          stops: [0, 0.9, 1],
        ).createShader(bounds),
        child: ListView.separated(
          key: const Key('active-filter-chips'),
          padding: inline
              ? const EdgeInsets.only(right: 24)
              : const EdgeInsets.fromLTRB(16, 6, 40, 6),
          scrollDirection: Axis.horizontal,
          itemCount: chips.length,
          separatorBuilder: (_, _) => const SizedBox(width: 8),
          itemBuilder: (context, index) => chips[index],
        ),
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
    this.showDistance = true,
  });

  final ShopperFilters initialFilters;
  final List<String> saleTypes;
  final List<String> categories;

  /// The Map has no distance filter; shoppers pan instead.
  final bool showDistance;

  @override
  State<ShopperFilterSheet> createState() => _ShopperFilterSheetState();
}

class _ShopperFilterSheetState extends State<ShopperFilterSheet> {
  late Set<String> saleTypes;
  late Set<String> categories;
  late SaleDateFilter date;
  late PostedFilter posted;
  double? maxDistanceMiles;

  @override
  void initState() {
    super.initState();
    saleTypes = {...widget.initialFilters.saleTypes};
    categories = {...widget.initialFilters.categories};
    date = widget.initialFilters.date;
    posted = widget.initialFilters.posted;
    maxDistanceMiles = widget.initialFilters.maxDistanceMiles;
  }

  ShopperFilters get currentFilters => ShopperFilters(
    saleTypes: saleTypes,
    categories: categories,
    date: date,
    posted: posted,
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
      posted = PostedFilter.any;
      maxDistanceMiles = defaultShopperDistanceMiles;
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
                      // No "Any date" chip: picking nothing means any day,
                      // and tapping the chosen day again clears it.
                      for (final option in SaleDateFilter.values)
                        if (option != SaleDateFilter.any)
                          ChoiceChip(
                            key: Key('date-filter-${option.name}'),
                            label: Text(saleDateFilterLabel(option)),
                            selected: date == option,
                            onSelected: (selected) => setState(
                              () =>
                                  date = selected ? option : SaleDateFilter.any,
                            ),
                          ),
                    ],
                  ),
                  const _FilterSectionTitle('Posted'),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      // Like When: nothing picked means any time.
                      for (final option in PostedFilter.values)
                        if (option != PostedFilter.any)
                          ChoiceChip(
                            key: Key('posted-filter-${option.name}'),
                            label: Text(postedFilterLabel(option)),
                            selected: posted == option,
                            onSelected: (selected) => setState(
                              () =>
                                  posted = selected ? option : PostedFilter.any,
                            ),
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
                  if (widget.showDistance) ...[
                    const _FilterSectionTitle('Distance'),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final miles in shopperDistanceChoices)
                          ChoiceChip(
                            label: Text(shopperDistanceLabel(miles)),
                            selected: maxDistanceMiles == miles,
                            onSelected: (_) =>
                                setState(() => maxDistanceMiles = miles),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Distance is measured from your location, or from the city you choose above the sales list.',
                      style: TextStyle(color: mutedTextColor(context)),
                    ),
                  ],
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

enum SalesViewMode { list, grid }

class SalesListScreen extends StatefulWidget {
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
    this.onRefresh,
    this.displayPreferences,
    this.areaBar,
    this.nearbyEmptyState,
    this.locationNeeded,
  });

  final List<Sale> sales;
  final bool hasUpcomingSales;

  /// Shows and changes where sales are listed from.
  final Widget? areaBar;

  /// Shown instead of the usual empty message when sales exist farther away.
  final NearbyEmptyState? nearbyEmptyState;

  /// Shown instead of sales until BuyMour knows where the shopper is.
  final LocationNeededState? locationNeeded;
  final DisplayPreferences? displayPreferences;
  final ShopperFilters filters;
  final VoidCallback? onOpenFilters;
  final VoidCallback? onClearFilters;
  final ValueChanged<ShopperFilters>? onFiltersChanged;
  final bool isLoading;
  final bool isOffline;
  final Object? error;
  final VoidCallback onRetry;

  /// Pulling down at the top of the list calls this; the spinner shows until
  /// it finishes.
  final Future<void> Function()? onRefresh;

  @override
  State<SalesListScreen> createState() => _SalesListScreenState();
}

class _SalesListScreenState extends State<SalesListScreen> {
  // Remembered across launches, so grid stays grid after reopening the app.
  late SalesViewMode? _selectedView = _preferences.salesView;
  final _enteredSaleIds = <String>{};
  final _refreshKey = GlobalKey<RefreshIndicatorState>();

  DisplayPreferences get _preferences =>
      widget.displayPreferences ?? DisplayPreferences.instance;

  void _selectView(SalesViewMode view) {
    setState(() => _selectedView = view);
    unawaited(_preferences.setSalesView(view));
  }

  @override
  void didUpdateWidget(SalesListScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // New filter results ease in again; live updates only animate new sales.
    if (!identical(oldWidget.filters, widget.filters)) _enteredSaleIds.clear();
  }

  SalesViewMode _effectiveView(double width) =>
      _selectedView ?? (width >= 700 ? SalesViewMode.grid : SalesViewMode.list);

  @override
  Widget build(BuildContext context) {
    Widget body;
    if (widget.isLoading) {
      body = const _SalesStateView(
        icon: Icons.cloud_download_outlined,
        title: 'Loading sales…',
        message: 'Checking for current and upcoming listings.',
        showProgress: true,
      );
    } else if (widget.error != null && widget.sales.isEmpty) {
      body = _SalesStateView(
        icon: Icons.cloud_off_outlined,
        title: 'Could not load sales',
        message: 'Check your connection and try again.',
        actionLabel: 'Try again',
        onAction: widget.onRetry,
      );
    } else if (widget.isOffline && widget.sales.isEmpty) {
      body = _SalesStateView(
        icon: Icons.wifi_off_outlined,
        title: 'You appear to be offline',
        message: 'Connect to the internet to find current sales.',
        actionLabel: 'Try again',
        onAction: widget.onRetry,
      );
    } else if (widget.locationNeeded case final needed?) {
      body = _SalesStateView(
        icon: Icons.location_searching,
        title: 'Where are you shopping?',
        message:
            'Turn on location, or enter a city or ZIP code, to see sales '
            'near you.',
        actionLabel: 'Use my location',
        onAction: needed.onUseMyLocation,
        secondaryActionLabel: 'Enter a location',
        onSecondaryAction: needed.onEnterLocation,
      );
    } else if (widget.sales.isEmpty && widget.nearbyEmptyState != null) {
      final nearby = widget.nearbyEmptyState!;
      body = _SalesStateView(
        icon: Icons.travel_explore_outlined,
        title: nearby.title,
        message: nearby.message,
        actionLabel: 'Change area',
        onAction: nearby.onChangeArea,
        secondaryActionLabel: 'Show all sales',
        onSecondaryAction: nearby.onShowAllSales,
      );
    } else if (widget.sales.isEmpty) {
      body = _SalesStateView(
        icon: widget.filters.isEmpty || !widget.hasUpcomingSales
            ? Icons.storefront_outlined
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
      );
    } else {
      body = Column(
        children: [
          if (widget.isOffline || widget.error != null)
            _ConnectionNotice(
              text: widget.error != null
                  ? 'Could not refresh. Showing saved results.'
                  : 'Showing saved results. They may be out of date.',
              onRetry: widget.onRetry,
            ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final view = _effectiveView(constraints.maxWidth);
                final toolbar = _SalesToolbar(
                  selectedView: view,
                  // Cards ease in again in the new layout; the toolbar stays put.
                  onViewSelected: (nextView) {
                    _enteredSaleIds.clear();
                    _selectView(nextView);
                  },
                  filters: widget.filters,
                  onOpenFilters: widget.onOpenFilters,
                  onFiltersChanged: widget.onFiltersChanged,
                  onClearFilters: widget.onClearFilters,
                );
                late final Widget content;
                if (view == SalesViewMode.list) {
                  content = Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 900),
                      child: CustomScrollView(
                        // Short lists can still be pulled down to refresh.
                        physics: const AlwaysScrollableScrollPhysics(),
                        slivers: [
                          SliverToBoxAdapter(child: toolbar),
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(
                              16,
                              4,
                              16,
                              24 + tabBarInset(context),
                            ),
                            sliver: SliverList(
                              delegate: SliverChildBuilderDelegate((
                                context,
                                index,
                              ) {
                                if (index.isOdd) {
                                  return const SizedBox(height: 12);
                                }
                                final sale = widget.sales[index ~/ 2];
                                return EntranceMotion(
                                  animate: _enteredSaleIds.add(
                                    sale.id ?? sale.title,
                                  ),
                                  order: index ~/ 2,
                                  child: SaleCard(
                                    sale: sale,
                                    onTap: () => openSale(context, sale),
                                  ),
                                );
                              }, childCount: widget.sales.length * 2 - 1),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                } else {
                  final isCompactGrid = constraints.maxWidth < 700;
                  final columnCount = constraints.maxWidth >= 1100 ? 3 : 2;
                  final tileWidth =
                      (math.min(constraints.maxWidth, 1280) -
                          40 -
                          16 * (columnCount - 1)) /
                      columnCount;
                  // Phone tiles keep a square photo: photo side plus the
                  // card padding, type chip, gaps, and details below it.
                  final compactTileHeight =
                      (tileWidth - 20) +
                      20 +
                      MediaQuery.textScalerOf(context).scale(12) * 1.2 +
                      4 +
                      8 +
                      10 +
                      76;
                  content = Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1280),
                      child: CustomScrollView(
                        // Short lists can still be pulled down to refresh.
                        physics: const AlwaysScrollableScrollPhysics(),
                        slivers: [
                          SliverToBoxAdapter(child: toolbar),
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(
                              20,
                              4,
                              20,
                              28 + tabBarInset(context),
                            ),
                            sliver: SliverGrid(
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: columnCount,
                                    crossAxisSpacing: 16,
                                    mainAxisSpacing: 16,
                                    mainAxisExtent: isCompactGrid
                                        ? compactTileHeight
                                        : 360,
                                  ),
                              delegate: SliverChildBuilderDelegate((
                                context,
                                index,
                              ) {
                                final sale = widget.sales[index];
                                return EntranceMotion(
                                  animate: _enteredSaleIds.add(
                                    sale.id ?? sale.title,
                                  ),
                                  order: index,
                                  child: SaleCard(
                                    sale: sale,
                                    gridLayout: true,
                                    compactGrid: isCompactGrid,
                                    onTap: () => openSale(context, sale),
                                  ),
                                );
                              }, childCount: widget.sales.length),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }
                final onRefresh = widget.onRefresh;
                if (onRefresh == null) return content;
                return Semantics(
                  // Screen readers get a way to refresh without the gesture.
                  customSemanticsActions: {
                    const CustomSemanticsAction(label: 'Refresh sales'): () =>
                        _refreshKey.currentState?.show(),
                  },
                  child: RefreshIndicator(
                    key: _refreshKey,
                    onRefresh: onRefresh,
                    semanticsLabel: 'Refreshing sales',
                    child: content,
                  ),
                );
              },
            ),
          ),
        ],
      );
    }

    return Scaffold(
      appBar: buymourPageAppBar(title: 'Upcoming sales'),
      body: widget.sales.isNotEmpty
          ? Column(
              children: [
                ?widget.areaBar,
                Expanded(child: body),
              ],
            )
          // The message is centered on the whole page, like My sales, so
          // switching tabs doesn't make it jump.
          : Stack(
              fit: StackFit.expand,
              children: [
                body,
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ?widget.areaBar,
                      LayoutBuilder(
                        builder: (context, constraints) => _SalesToolbar(
                          selectedView: _effectiveView(constraints.maxWidth),
                          onViewSelected: _selectView,
                          filters: widget.filters,
                          onOpenFilters: widget.onOpenFilters,
                          onFiltersChanged: widget.onFiltersChanged,
                          onClearFilters: widget.onClearFilters,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

/// The header shared by Sales and My sales, so the page names match.
PreferredSizeWidget buymourPageAppBar({
  required String title,
  List<Widget> actions = const [],
}) {
  return AppBar(
    title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
    actions: actions,
  );
}

class _SalesToolbar extends StatelessWidget {
  const _SalesToolbar({
    required this.selectedView,
    required this.onViewSelected,
    required this.filters,
    this.onOpenFilters,
    this.onFiltersChanged,
    this.onClearFilters,
  });

  final SalesViewMode selectedView;
  final ValueChanged<SalesViewMode> onViewSelected;
  final ShopperFilters filters;
  final VoidCallback? onOpenFilters;
  final ValueChanged<ShopperFilters>? onFiltersChanged;
  final VoidCallback? onClearFilters;

  @override
  Widget build(BuildContext context) {
    final chips = filters.isEmpty || onFiltersChanged == null
        ? null
        : _ActiveFilterChips(
            filters: filters,
            onChanged: onFiltersChanged!,
            onClear: onClearFilters,
            inline: true,
          );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Phones put the chips on their own row, so they get the width.
          final narrow = constraints.maxWidth < 500;
          final row = Row(
            children: [
              // No count badge: the chips already show what's on.
              _FilterButton(
                activeCount: 0,
                onPressed: onOpenFilters,
                iconOnly: narrow,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: narrow || chips == null
                    ? const SizedBox.shrink()
                    : chips,
              ),
              const SizedBox(width: 8),
              _SalesViewToggle(
                selected: selectedView,
                onSelected: onViewSelected,
              ),
            ],
          );
          if (!narrow || chips == null) return row;
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [row, const SizedBox(height: 4), chips],
          );
        },
      ),
    );
  }
}

class _SalesViewToggle extends StatelessWidget {
  const _SalesViewToggle({required this.selected, required this.onSelected});

  final SalesViewMode selected;
  final ValueChanged<SalesViewMode> onSelected;

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<SalesViewMode>(
      key: const Key('sales-view-toggle'),
      segments: const [
        ButtonSegment(
          value: SalesViewMode.list,
          icon: Icon(Icons.view_agenda_outlined, size: 18),
          tooltip: 'List view',
        ),
        ButtonSegment(
          value: SalesViewMode.grid,
          icon: Icon(Icons.grid_view_outlined, size: 18),
          tooltip: 'Grid view',
        ),
      ],
      selected: {selected},
      showSelectedIcon: false,
      onSelectionChanged: (selection) {
        unawaited(HapticFeedback.selectionClick());
        onSelected(selection.first);
      },
      style: const ButtonStyle(
        visualDensity: VisualDensity(horizontal: -2, vertical: -2),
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
    this.secondaryActionLabel,
    this.onSecondaryAction,
    this.showProgress = false,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final String? secondaryActionLabel;
  final VoidCallback? onSecondaryAction;
  final bool showProgress;

  @override
  Widget build(BuildContext context) {
    final heading = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showProgress)
          const SizedBox(
            width: 44,
            height: 44,
            child: CircularProgressIndicator(strokeWidth: 3),
          )
        else
          Icon(icon, size: 52, color: Theme.of(context).colorScheme.primary),
        const SizedBox(height: 18),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
      ],
    );
    final details = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 8),
        Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(color: mutedTextColor(context), height: 1.4),
        ),
        if (actionLabel != null) ...[
          const SizedBox(height: 18),
          FilledButton.tonal(onPressed: onAction, child: Text(actionLabel!)),
        ],
        if (secondaryActionLabel != null) ...[
          const SizedBox(height: 6),
          TextButton(
            onPressed: onSecondaryAction,
            child: Text(secondaryActionLabel!),
          ),
        ],
      ],
    );

    // The icon and title end at the middle of the page and the message
    // hangs below, so every tab's empty state lines up however long its
    // message is.
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.hasBoundedHeight) {
          return Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [heading, details],
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            children: [
              Expanded(
                child: Align(alignment: Alignment.bottomCenter, child: heading),
              ),
              Expanded(
                child: SingleChildScrollView(
                  physics: const ClampingScrollPhysics(),
                  child: details,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// What to say when nothing is near the shopper but sales exist elsewhere.
class NearbyEmptyState {
  const NearbyEmptyState({
    required this.areaLabel,
    required this.maxDistanceMiles,
    required this.onChangeArea,
    required this.onShowAllSales,
  });

  final String areaLabel;
  final double maxDistanceMiles;
  final VoidCallback onChangeArea;
  final VoidCallback onShowAllSales;

  String get title => 'No sales near $areaLabel yet';

  String get message =>
      'Nothing is posted within ${maxDistanceMiles.round()} miles. '
      'BuyMour is new, so check back soon or look somewhere else.';
}

/// Shown on Sales when BuyMour doesn't know where the shopper is, instead of
/// listing sales from all over.
class LocationNeededState {
  const LocationNeededState({
    required this.onUseMyLocation,
    required this.onEnterLocation,
  });

  final VoidCallback onUseMyLocation;
  final VoidCallback onEnterLocation;
}

/// The location button above the sales list. It shows where sales are
/// listed from and opens [BrowseAreaSheet] to change it.
class BrowseAreaBar extends StatelessWidget {
  const BrowseAreaBar({
    super.key,
    required this.areaLabel,
    required this.usingMyLocation,
    required this.onPressed,
    this.myLocationLabel,
  });

  /// A city or ZIP the shopper chose, or null.
  final String? areaLabel;
  final bool usingMyLocation;
  final VoidCallback onPressed;

  /// The city the shopper's device is in, once looked up, so they can see
  /// their location was found correctly.
  final String? myLocationLabel;

  String get label {
    final place = areaLabel ?? (usingMyLocation ? myLocationLabel : null);
    if (place != null) return 'Near $place';
    return usingMyLocation ? 'Near you' : 'Set your location';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final hasArea = areaLabel != null || usingMyLocation;
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 16, 0),
        child: TextButton.icon(
          key: const Key('sales-browse-area'),
          onPressed: onPressed,
          icon: Icon(
            areaLabel == null && usingMyLocation
                ? Icons.near_me_outlined
                : hasArea
                ? Icons.place_outlined
                : Icons.location_searching,
          ),
          label: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  semanticsLabel: hasArea
                      ? 'Showing sales ${label.toLowerCase().startsWith('near') ? label : 'near you'}. Change location'
                      : 'Set your location to see sales near you',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const Icon(Icons.expand_more, size: 20),
            ],
          ),
          style: TextButton.styleFrom(foregroundColor: colors.onSurface),
        ),
      ),
    );
  }
}

/// What the shopper picked in [BrowseAreaSheet].
class BrowseAreaChoice {
  const BrowseAreaChoice({required this.area});

  /// Null means use the shopper's own location.
  final BrowseArea? area;
}

/// Lets shoppers list sales near them or near a city or ZIP code they type.
class BrowseAreaSheet extends StatefulWidget {
  const BrowseAreaSheet({
    super.key,
    this.initialArea,
    this.usingMyLocation = false,
    this.askingWhereShopperIs = false,
    this.myLocationLabel,
    this.onUseMyLocation,
    this.placesClient,
  });

  final BrowseArea? initialArea;
  final bool usingMyLocation;

  /// The city the shopper's device is in, shown when using their location.
  final String? myLocationLabel;

  /// Finds the shopper and returns their city name, or null if location
  /// isn't available.
  final Future<String?> Function()? onUseMyLocation;

  /// Shown when the shopper declined location access: asks where they are
  /// and leaves out "Use my location".
  final bool askingWhereShopperIs;

  /// Tests can pass a client; the app builds one from the Places key.
  final places.FlutterGooglePlacesSdk? placesClient;

  @override
  State<BrowseAreaSheet> createState() => _BrowseAreaSheetState();
}

class _BrowseAreaSheetState extends State<BrowseAreaSheet> {
  late final places.FlutterGooglePlacesSdk? placesClient =
      widget.placesClient ??
      (buymourPlacesApiKey.isEmpty
          ? null
          : places.FlutterGooglePlacesSdk(buymourPlacesApiKey));
  late final searchController = TextEditingController(
    text:
        widget.initialArea?.label ??
        (widget.usingMyLocation ? widget.myLocationLabel ?? '' : ''),
  );
  late BrowseArea? selectedArea = widget.initialArea;
  late bool useMyLocation = widget.usingMyLocation;
  List<places.AutocompletePrediction> suggestions = const [];
  bool searching = false;
  String searchError = '';
  Timer? searchTimer;
  int searchGeneration = 0;
  bool startNewPlacesSession = true;

  bool get canApply => useMyLocation || selectedArea != null;

  @override
  void dispose() {
    searchTimer?.cancel();
    searchController.dispose();
    super.dispose();
  }

  void onSearchChanged(String text) {
    final query = text.trim();
    searchTimer?.cancel();
    final generation = ++searchGeneration;
    setState(() {
      if (query != selectedArea?.label) selectedArea = null;
      if (query.isNotEmpty) useMyLocation = false;
      searchError = '';
      suggestions = const [];
      searching = query.length >= 2 && placesClient != null;
    });
    if (query.length < 2 || placesClient == null) return;
    searchTimer = Timer(
      const Duration(milliseconds: 300),
      () => searchPlaces(query, generation),
    );
  }

  Future<void> searchPlaces(String query, int generation) async {
    final client = placesClient;
    if (client == null) return;
    try {
      final response = await client.findAutocompletePredictions(
        query,
        countries: const ['US'],
        placeTypesFilter: const ['(regions)'],
        newSessionToken: startNewPlacesSession,
      );
      if (!mounted || generation != searchGeneration) return;
      startNewPlacesSession = false;
      setState(() {
        searching = false;
        suggestions = response.predictions.take(5).toList();
        if (suggestions.isEmpty) {
          searchError = 'No matching city or ZIP code. Check the spelling.';
        }
      });
    } catch (error) {
      debugPrint('Could not suggest browse areas: $error');
      if (!mounted || generation != searchGeneration) return;
      setState(() {
        searching = false;
        suggestions = const [];
        searchError = 'City search isn\'t working right now. Try again soon.';
      });
    }
  }

  Future<void> selectSuggestion(
    places.AutocompletePrediction prediction,
  ) async {
    final client = placesClient;
    final placeId = prediction.placeId;
    if (client == null || placeId == null) return;
    searchTimer?.cancel();
    final generation = ++searchGeneration;
    setState(() {
      searching = true;
      suggestions = const [];
    });
    try {
      final response = await client.fetchPlace(
        placeId,
        fields: const [places.PlaceField.Location],
        regionCode: 'US',
      );
      final location = response.place?.latLng;
      if (location == null) {
        throw StateError('The selected place did not include coordinates.');
      }
      if (!mounted || generation != searchGeneration) return;
      final label = browseAreaLabel(
        prediction.fullText ?? prediction.primaryText ?? '',
      );
      searchController.text = label;
      setState(() {
        searching = false;
        startNewPlacesSession = true;
        useMyLocation = false;
        selectedArea = BrowseArea(
          label: label,
          center: LatLng(location.lat, location.lng),
        );
      });
    } catch (error) {
      debugPrint('Could not look up browse area: $error');
      if (!mounted || generation != searchGeneration) return;
      setState(() {
        searching = false;
        searchError = 'Could not find that place. Try another search.';
      });
    }
  }

  /// Switches to the shopper's location and fills in their city so they
  /// can see it was found correctly.
  Future<void> chooseMyLocation() async {
    searchTimer?.cancel();
    final generation = ++searchGeneration;
    searchController.text = widget.myLocationLabel ?? '';
    final locate = widget.onUseMyLocation;
    setState(() {
      useMyLocation = true;
      selectedArea = null;
      suggestions = const [];
      searching = locate != null;
      searchError = '';
    });
    if (locate == null) return;
    final label = await locate();
    if (!mounted || generation != searchGeneration) return;
    setState(() {
      searching = false;
      if (label == null) {
        useMyLocation = false;
        searchController.clear();
        searchError =
            'Couldn\'t find your location. Allow location access, or search for a city or ZIP code.';
      } else {
        searchController.text = label;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        12,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.askingWhereShopperIs
                      ? 'Where are you shopping?'
                      : 'Change location',
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Close',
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
                  const SizedBox(height: 8),
                  if (widget.askingWhereShopperIs)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        'Enter a city or ZIP code to see sales near you.',
                        style: TextStyle(color: mutedTextColor(context)),
                      ),
                    )
                  else
                    ListTile(
                      key: const Key('browse-use-my-location'),
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.my_location),
                      title: const Text('Use my location'),
                      trailing: useMyLocation
                          ? Icon(Icons.check_circle, color: colors.primary)
                          : null,
                      selected: useMyLocation,
                      onTap: chooseMyLocation,
                    ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('browse-area-search'),
                    controller: searchController,
                    enabled: placesClient != null,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      labelText: 'City or ZIP code',
                      hintText: 'Gilbert, AZ or 85234',
                      prefixIcon: const Icon(Icons.search),
                      border: const OutlineInputBorder(),
                      helperText: placesClient == null
                          ? 'City search isn\'t available in this version.'
                          : null,
                      suffixIcon: searching
                          ? const Padding(
                              padding: EdgeInsets.all(14),
                              child: SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            )
                          : selectedArea != null
                          ? Icon(Icons.check_circle, color: colors.primary)
                          : null,
                    ),
                    onChanged: onSearchChanged,
                  ),
                  if (searchError.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        searchError,
                        style: TextStyle(color: colors.error),
                      ),
                    ),
                  for (final prediction in suggestions)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.place_outlined),
                      title: Text(prediction.primaryText ?? ''),
                      subtitle: (prediction.secondaryText ?? '').isEmpty
                          ? null
                          : Text(prediction.secondaryText!),
                      onTap: () => selectSuggestion(prediction),
                    ),
                  const SizedBox(height: 22),
                ],
              ),
            ),
          ),
          FilledButton(
            key: const Key('apply-browse-area'),
            onPressed: canApply
                ? () => Navigator.pop(
                    context,
                    BrowseAreaChoice(area: useMyLocation ? null : selectedArea),
                  )
                : null,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            child: Text(
              canApply ? 'Show sales' : 'Choose a place to show sales',
            ),
          ),
        ],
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
    this.onImportSale,
    this.draft,
    this.onOpenDraft,
    this.onDiscardDraft,
    this.savedSales = const [],
    this.hasSavedSales = false,
    this.savedFilters = const ShopperFilters(),
    this.onSavedFiltersChanged,
    this.onOpenSavedFilters,
    this.onClearSavedFilters,
  });

  final List<Sale> sales;

  /// The upcoming sales this shopper has hearted that match the filters,
  /// soonest first. Ended sales are left out.
  final List<Sale> savedSales;

  /// Whether any upcoming sale is saved, before filters.
  final bool hasSavedSales;

  /// The filters applied to Saved, shown as chips.
  final ShopperFilters savedFilters;
  final ValueChanged<ShopperFilters>? onSavedFiltersChanged;
  final VoidCallback? onOpenSavedFilters;
  final VoidCallback? onClearSavedFilters;
  final bool isLoading;
  final bool isOffline;
  final Object? error;
  final VoidCallback onRetry;
  final Future<void> Function(Sale) onEdit;
  final Future<void> Function(Sale) onEnd;
  final Future<void> Function(Sale) onDelete;
  final VoidCallback onCreateSale;
  final VoidCallback? onImportSale;
  final SaleDraft? draft;
  final VoidCallback? onOpenDraft;
  final Future<void> Function()? onDiscardDraft;

  @override
  State<MyListingsScreen> createState() => _MyListingsScreenState();
}

enum MySalesView { saved, posted }

class _MyListingsScreenState extends State<MyListingsScreen> {
  String? busySaleId;
  bool discardingDraft = false;

  /// Null until the shopper picks one: hosts start on Posted, everyone else
  /// on Saved.
  MySalesView? chosenView;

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

  Widget buildSaved(BuildContext context) {
    final saved = widget.savedSales;
    if (saved.isEmpty) {
      if (widget.isLoading) {
        return const _SalesStateView(
          icon: Icons.cloud_download_outlined,
          title: 'Loading your saved sales…',
          message: 'This only takes a moment.',
          showProgress: true,
        );
      }
      if (widget.hasSavedSales) {
        return _SalesStateView(
          icon: Icons.filter_alt_off_outlined,
          title: 'No saved sales match',
          message: 'Change or clear your filters to see your saved sales.',
          actionLabel: 'Clear filters',
          onAction: widget.onClearSavedFilters,
        );
      }
      return const _SalesStateView(
        icon: Icons.favorite_border,
        title: 'No saved sales yet',
        message: 'Tap the heart on any sale to keep it here.',
      );
    }
    return ListView.separated(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 24 + tabBarInset(context)),
      itemCount: saved.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (context, index) => SaleCard(
        key: Key('saved-sale-${saved[index].id}'),
        sale: saved[index],
        onTap: () => openSale(context, saved[index]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasPosts = widget.sales.isNotEmpty || widget.draft != null;
    final view =
        chosenView ?? (hasPosts ? MySalesView.posted : MySalesView.saved);
    final onOpenSavedFilters = widget.onOpenSavedFilters;
    return Scaffold(
      appBar: buymourPageAppBar(
        title: 'My sales',
        actions: [
          if (widget.onImportSale != null)
            IconButton(
              key: const Key('import-sale-button'),
              onPressed: widget.onImportSale,
              tooltip: 'Import a listing',
              icon: const Icon(Icons.content_paste_go_outlined),
            ),
          const BetaInfoButton(),
        ],
      ),
      body: Column(
        children: [
          // Laid out like the Sales toolbar: filters on the left, a small
          // switch on the right.
          Container(
            // A fixed height, so the switch doesn't move when the filter
            // button comes and goes.
            height: 64,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                // No count badge: the chips below show what's on.
                if (view == MySalesView.saved && onOpenSavedFilters != null)
                  _FilterButton(
                    activeCount: 0,
                    onPressed: onOpenSavedFilters,
                    iconOnly: true,
                  ),
                const Spacer(),
                SegmentedButton<MySalesView>(
                  key: const Key('my-sales-view'),
                  segments: const [
                    ButtonSegment(
                      value: MySalesView.saved,
                      label: Text('Saved'),
                    ),
                    ButtonSegment(
                      value: MySalesView.posted,
                      label: Text('Posted'),
                    ),
                  ],
                  selected: {view},
                  showSelectedIcon: false,
                  onSelectionChanged: (selection) {
                    unawaited(HapticFeedback.selectionClick());
                    setState(() => chosenView = selection.first);
                  },
                  style: const ButtonStyle(
                    visualDensity: VisualDensity(horizontal: -2, vertical: -2),
                  ),
                ),
              ],
            ),
          ),
          if (view == MySalesView.saved &&
              !widget.savedFilters.isEmpty &&
              widget.onSavedFiltersChanged != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: _ActiveFilterChips(
                filters: widget.savedFilters,
                onChanged: widget.onSavedFiltersChanged!,
                onClear: widget.onClearSavedFilters,
                inline: true,
              ),
            ),
          Expanded(
            child: view == MySalesView.saved
                ? buildSaved(context)
                : buildPosted(context),
          ),
        ],
      ),
      // The Scaffold already lifts the button past the safe area; this lifts
      // it the rest of the way over the floating tab bar.
      floatingActionButton: Padding(
        padding: EdgeInsets.only(
          bottom: math.max(
            0,
            tabBarInset(context) - MediaQuery.viewPaddingOf(context).bottom,
          ),
        ),
        child: FloatingActionButton(
          key: const Key('post-sale-button'),
          onPressed: widget.onCreateSale,
          tooltip: 'Post a sale',
          shape: const CircleBorder(),
          child: const Icon(Icons.add, size: 30),
        ),
      ),
    );
  }

  Widget buildPosted(BuildContext context) {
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
              padding: EdgeInsets.fromLTRB(
                16,
                8,
                16,
                24 + tabBarInset(context),
              ),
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
    return body;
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
    final statusText = sale.hidden
        ? 'Hidden'
        : ended
        ? 'Ended'
        : active
        ? 'Active'
        : 'Upcoming';
    final statusColor = sale.hidden
        ? Theme.of(context).colorScheme.error
        : ended
        ? mutedTextColor(context)
        : active
        ? successColor(context)
        : Theme.of(context).colorScheme.tertiary;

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
              schedule: sale.shownSchedule,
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
    this.summarizeForCard = false,
    this.reservedLineCount = 0,
  });

  final List<SaleDayHours> schedule;
  final String? fallbackText;
  final bool showIcon;
  final bool compact;
  final bool summarizeForCard;
  final int reservedLineCount;

  @override
  Widget build(BuildContext context) {
    final lines = summarizeForCard
        ? formatSaleCardScheduleLines(schedule, fallbackText: fallbackText)
        : schedule.isEmpty
        ? [?fallbackText]
        : formatSaleScheduleLines(schedule);
    final fontSize = compact ? 13.0 : 16.0;
    const textHeight = 1.35;
    final textStyle = TextStyle(
      color: Theme.of(context).colorScheme.primary,
      fontWeight: FontWeight.w700,
      fontSize: fontSize,
      height: textHeight,
    );
    final scheduleColumn = Column(
      mainAxisSize: MainAxisSize.min,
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
    final scheduleText = reservedLineCount > 0
        ? SizedBox(
            height: fontSize * textHeight * reservedLineCount + 10,
            child: scheduleColumn,
          )
        : scheduleColumn;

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
  const SaleCard({
    super.key,
    required this.sale,
    required this.onTap,
    this.gridLayout = false,
    this.compactGrid = false,
  });

  final Sale sale;
  final VoidCallback onTap;
  final bool gridLayout;
  final bool compactGrid;

  @override
  Widget build(BuildContext context) {
    return PressableScale(child: _buildCard(context));
  }

  Widget _buildCard(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      elevation: 0,
      color: Theme.of(context).cardTheme.color,
      child: InkWell(
        onTap: onTap,
        child: gridLayout
            ? compactGrid
                  ? Padding(
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SaleTypeLabel(
                            key: Key('sale-card-type-${sale.id}'),
                            saleType: sale.type,
                            fontSize: 12,
                          ),
                          const SizedBox(height: 8),
                          Expanded(
                            child: _withSaveButton(
                              _SaleCardFeaturedPhoto(
                                key: Key('sale-card-photo-${sale.id}'),
                                sale: sale,
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          _SaleCardDetails(
                            sale: sale,
                            compact: true,
                            showSaleType: false,
                          ),
                        ],
                      ),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: _withSaveButton(
                            _SaleCardPhotoCarousel(
                              key: Key('sale-card-photo-${sale.id}'),
                              sale: sale,
                              showControls: true,
                              showCounter: true,
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(14),
                          child: _SaleCardDetails(sale: sale),
                        ),
                      ],
                    )
            : Padding(
                padding: const EdgeInsets.all(14),
                child: SizedBox(
                  height: 122,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 104,
                        height: 104,
                        child: _SaleCardFeaturedPhoto(
                          key: Key('sale-card-photo-${sale.id}'),
                          sale: sale,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(child: _SaleCardDetails(sale: sale)),
                      // The whole card opens the sale, so the heart can take
                      // the chevron's place, up in the corner.
                      SizedBox(
                        height: sale.id == null ? 104 : 122,
                        child: sale.id == null
                            ? const Center(child: Icon(Icons.chevron_right))
                            : Align(
                                alignment: Alignment.topCenter,
                                child: Transform.translate(
                                  offset: const Offset(8, -8),
                                  child: SaveSaleButton(saleId: sale.id!),
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }

  /// Puts the heart in the photo's top corner, clear of the carousel's
  /// arrows and photo counter.
  Widget _withSaveButton(Widget photo) {
    final saleId = sale.id;
    if (saleId == null) return photo;
    return Stack(
      fit: StackFit.expand,
      children: [
        _SaveButtonRoom(height: 46, child: photo),
        Positioned(
          top: 6,
          right: 6,
          child: SaveSaleButton(saleId: saleId, onPhoto: true, size: 22),
        ),
      ],
    );
  }
}

/// Tells item drawings under a corner heart to start below it.
class _SaveButtonRoom extends InheritedWidget {
  const _SaveButtonRoom({required this.height, required super.child});

  final double height;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_SaveButtonRoom>()?.height ??
      0;

  @override
  bool updateShouldNotify(_SaveButtonRoom oldWidget) =>
      height != oldWidget.height;
}

class _SaleCardDetails extends StatelessWidget {
  const _SaleCardDetails({
    required this.sale,
    this.compact = false,
    this.showSaleType = true,
  });

  final Sale sale;
  final bool compact;
  final bool showSaleType;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: compact ? (showSaleType ? 98 : 76) : 104,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showSaleType)
            SaleTypeLabel(
              key: Key('sale-card-type-${sale.id}'),
              saleType: sale.type,
              fontSize: compact ? 12 : 14,
            ),
          Text(
            sale.title,
            key: Key('sale-card-title-${sale.id}'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: compact ? 15 : 17,
              fontWeight: FontWeight.w800,
            ),
          ),
          Text(
            formatSaleCardScheduleLine(
              sale.shownSchedule,
              // Cards are narrow: "Oct 29–30 · Hours not listed" shows as
              // "Oct 29–30", and the sale page spells out the rest.
              fallbackText: sale.time.split(' · ').first,
            ),
            key: Key('sale-card-schedule-${sale.id}'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Theme.of(context).colorScheme.primary,
              fontSize: compact ? 12 : 14,
              fontWeight: FontWeight.w700,
            ),
          ),
          Text(
            formatSaleCardLocation(sale.displayAddress),
            key: Key('sale-card-address-${sale.id}'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: mutedTextColor(context),
              fontSize: compact ? 12 : 14,
            ),
          ),
        ],
      ),
    );
  }
}

const _saleItemIcons = <String, IconData>{
  'Kids': Icons.child_friendly_outlined,
  'Toys': Icons.toys_outlined,
  'Clothing': Icons.checkroom_outlined,
  'Furniture': Icons.chair_outlined,
  'Kitchen': Icons.restaurant_outlined,
  'Appliances': Icons.microwave_outlined,
  'Electronics': Icons.devices_outlined,
  'Decor': Icons.filter_frames_outlined,
  'Bedding': Icons.bed_outlined,
  'Books': Icons.menu_book_outlined,
  'Tools': Icons.handyman_outlined,
  'Sports': Icons.sports_baseball_outlined,
  'Fitness': Icons.fitness_center_outlined,
  'Antiques': Icons.hourglass_empty,
  'Purses': Icons.shopping_bag_outlined,
  'Crafts': Icons.palette_outlined,
  'Music': Icons.music_note_outlined,
  'Movies': Icons.movie_outlined,
  'Household': Icons.home_outlined,
};

/// What stands in for photos on a sale without any: drawings of the items a
/// city permit lists, or else the sale type's symbol.
class SaleNoPhotoArt extends StatelessWidget {
  const SaleNoPhotoArt({super.key, required this.sale, this.symbolSize = 38});

  final Sale sale;
  final double symbolSize;

  @override
  Widget build(BuildContext context) {
    final tint = saleTypeTintColor(Theme.of(context).colorScheme, sale.type);
    final ink = mapMarkerColorForSaleType(sale.type);
    final items = sale.source?.items ?? const <String>[];
    if (items.isEmpty) {
      return ColoredBox(
        color: tint,
        child: Center(
          child: SaleTypeSymbol(
            saleType: sale.type,
            color: ink,
            size: symbolSize,
          ),
        ),
      );
    }
    return Semantics(
      label: 'No photos. Items on the permit: ${items.join(', ')}',
      excludeSemantics: true,
      child: ColoredBox(
        color: tint,
        child: LayoutBuilder(
          builder: (context, constraints) {
            var roomy = constraints.maxWidth >= 150;
            final padding = roomy ? 14.0 : 8.0;
            // The grid is centered in the picture. With a heart in the top
            // corner, it keeps that far from the top and the bottom alike,
            // so it stays centered and clear of the heart.
            final inset = math.max(padding, _SaveButtonRoom.of(context) - 12);
            final width = math.max(0.0, constraints.maxWidth - padding * 2);
            final height = math.max(0.0, constraints.maxHeight - inset * 2);
            // Every cell is as wide as the longest label, so all the
            // drawings and labels come out the same size and never touch.
            var cellWidth = 36.0;
            if (roomy) {
              final scaler = MediaQuery.textScalerOf(context);
              for (final item in items.take(6)) {
                final painter = TextPainter(
                  text: TextSpan(text: item, style: _saleItemLabelStyle),
                  textDirection: TextDirection.ltr,
                  textScaler: scaler,
                  maxLines: 1,
                )..layout();
                cellWidth = math.max(cellWidth, painter.width + 16);
                painter.dispose();
              }
              // Labels that would leave one item per row aren't worth it;
              // the icons alone read better.
              if (items.length > 1 && width < cellWidth * 2) {
                roomy = false;
                cellWidth = 36;
              }
            }
            final cellHeight = roomy ? 48.0 : 34.0;
            final fitColumns = (width / cellWidth).floor().clamp(1, 3);
            final fitRows = (height / cellHeight).floor().clamp(1, 2);
            final shown = items.take(fitColumns * fitRows).toList();
            // One or two items sit side by side in the middle instead of
            // in the corner of an empty grid.
            final columns = math.min(shown.length, fitColumns);
            final rows = (shown.length / columns).ceil();
            return Padding(
              padding: EdgeInsets.symmetric(
                horizontal: padding,
                vertical: inset,
              ),
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var row = 0; row < rows; row++)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final item
                                in shown.skip(row * columns).take(columns))
                              SizedBox(
                                width: cellWidth,
                                height: cellHeight,
                                child: _SaleItemDrawing(
                                  item: item,
                                  color: ink,
                                  showLabel: roomy,
                                ),
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _SaleItemDrawing extends StatelessWidget {
  const _SaleItemDrawing({
    required this.item,
    required this.color,
    required this.showLabel,
  });

  final String item;
  final Color color;
  final bool showLabel;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(
          _saleItemIcons[item] ?? Icons.sell_outlined,
          color: color,
          size: 24,
        ),
        if (showLabel) ...[
          const SizedBox(height: 3),
          Text(
            item,
            maxLines: 1,
            softWrap: false,
            style: _saleItemLabelStyle.copyWith(color: color),
          ),
        ],
      ],
    );
  }
}

const _saleItemLabelStyle = TextStyle(
  fontSize: 11,
  fontWeight: FontWeight.w600,
  height: 1.2,
);

class _SaleCardFeaturedPhoto extends StatelessWidget {
  const _SaleCardFeaturedPhoto({super.key, required this.sale});

  final Sale sale;

  @override
  Widget build(BuildContext context) {
    final photo = sale.photoUrls.firstOrNull;
    return Container(
      key: Key('sale-card-photo-frame-${sale.id}'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: photo == null
          ? SaleNoPhotoArt(sale: sale)
          : Image.network(
              photo,
              width: double.infinity,
              height: double.infinity,
              fit: BoxFit.cover,
              webHtmlElementStrategy: WebHtmlElementStrategy.prefer,
              errorBuilder: (_, _, _) => ColoredBox(
                color: saleTypeTintColor(
                  Theme.of(context).colorScheme,
                  sale.type,
                ),
                child: Icon(
                  Icons.broken_image_outlined,
                  color: mapMarkerColorForSaleType(sale.type),
                  size: 34,
                ),
              ),
            ),
    );
  }
}

class _SaleCardPhotoCarousel extends StatefulWidget {
  const _SaleCardPhotoCarousel({
    super.key,
    required this.sale,
    this.showControls = false,
    this.showCounter = false,
  });

  final Sale sale;
  final bool showControls;
  final bool showCounter;

  @override
  State<_SaleCardPhotoCarousel> createState() => _SaleCardPhotoCarouselState();
}

class _SaleCardPhotoCarouselState extends State<_SaleCardPhotoCarousel> {
  late final PageController _controller;
  var _index = 0;

  @override
  void initState() {
    super.initState();
    _controller = PageController();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _showPhoto(int index) {
    _controller.animateToPage(
      index,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final photos = widget.sale.photoUrls;
    return Container(
      key: Key('sale-card-photo-frame-${widget.sale.id}'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: photos.isEmpty
          ? SaleNoPhotoArt(sale: widget.sale)
          : Stack(
              fit: StackFit.expand,
              children: [
                PageView.builder(
                  controller: _controller,
                  itemCount: photos.length,
                  onPageChanged: (index) => setState(() => _index = index),
                  itemBuilder: (context, index) => Image.network(
                    photos[index],
                    fit: BoxFit.cover,
                    webHtmlElementStrategy: WebHtmlElementStrategy.prefer,
                    errorBuilder: (_, _, _) => ColoredBox(
                      color: saleTypeTintColor(
                        Theme.of(context).colorScheme,
                        widget.sale.type,
                      ),
                      child: Icon(
                        Icons.broken_image_outlined,
                        color: mapMarkerColorForSaleType(widget.sale.type),
                        size: 34,
                      ),
                    ),
                  ),
                ),
                if (widget.showControls && photos.length > 1) ...[
                  Positioned(
                    left: 8,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: _SaleCardPhotoButton(
                        key: const Key('sale-card-photo-previous'),
                        icon: Icons.chevron_left,
                        onPressed: _index == 0
                            ? null
                            : () => _showPhoto(_index - 1),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 8,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: _SaleCardPhotoButton(
                        key: const Key('sale-card-photo-next'),
                        icon: Icons.chevron_right,
                        onPressed: _index == photos.length - 1
                            ? null
                            : () => _showPhoto(_index + 1),
                      ),
                    ),
                  ),
                ],
                if (widget.showCounter && photos.length > 1)
                  Positioned(
                    right: 10,
                    bottom: 10,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: .65),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        '${_index + 1}/${photos.length}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

class _SaleCardPhotoButton extends StatelessWidget {
  const _SaleCardPhotoButton({
    super.key,
    required this.icon,
    required this.onPressed,
  });

  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: onPressed == null ? .25 : .6),
      shape: const CircleBorder(),
      child: IconButton(
        onPressed: onPressed,
        visualDensity: VisualDensity.compact,
        icon: Icon(icon, color: Colors.white),
      ),
    );
  }
}

class SaleTypeLabel extends StatelessWidget {
  const SaleTypeLabel({
    super.key,
    required this.saleType,
    this.compact = true,
    this.fontSize,
  });

  final String saleType;
  final bool compact;
  final double? fontSize;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dotSize = compact ? 7.0 : 8.0;
    // Hug the label even when a parent column stretches its children.
    return Align(
      alignment: AlignmentDirectional.centerStart,
      widthFactor: 1,
      heightFactor: 1,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 8 : 10,
          vertical: compact ? 2 : 4,
        ),
        decoration: BoxDecoration(
          color: saleTypeTintColor(scheme, saleType),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              key: Key('sale-type-dot-${mapPinSaleType(saleType)}'),
              width: dotSize,
              height: dotSize,
              decoration: BoxDecoration(
                color: mapMarkerColorForSaleType(saleType),
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                saleTypeDisplayLabel(saleType),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: saleTypeTextColor(scheme, saleType),
                  fontSize: fontSize ?? (compact ? 12 : 14),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The sale page content, shared by the full sale page and the map sheet so
/// the fully open sheet looks exactly like the page.
List<Widget> saleDetailsSections(
  BuildContext context,
  Sale sale, {
  DirectionsPreferences? directionsPreferences,
  Future<bool> Function(Uri uri)? directionsLauncher,
  SaleReportSubmitter? onReport,
}) {
  return [
    Text(
      sale.title,
      style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w900),
    ),
    const SizedBox(height: 18),
    DailyScheduleView(schedule: sale.shownSchedule, fallbackText: sale.time),
    const SizedBox(height: 12),
    DetailRow(icon: Icons.location_on_outlined, text: sale.displayAddress),
    const SizedBox(height: 12),
    DetailRow(
      leading: SaleTypeSymbol(
        saleType: sale.type,
        color: Theme.of(context).colorScheme.primary,
      ),
      text: saleTypeDisplayLabel(sale.type),
    ),
    if (sale.organizerName != null) ...[
      const SizedBox(height: 12),
      DetailRow(
        icon: Icons.person_outline,
        text: 'Posted by ${sale.organizerName}',
      ),
    ],
    if (sale.source case final source?) ...[
      const SizedBox(height: 12),
      DetailRow(
        icon: Icons.account_balance_outlined,
        text: 'From ${source.name} garage sale permits',
      ),
    ],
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
      SalePhotoGallery(photoUrls: sale.photoUrls, fallbackColor: sale.color),
    ],
    const SizedBox(height: 26),
    const Text(
      'About this sale',
      style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
    ),
    const SizedBox(height: 8),
    Text(sale.description, style: const TextStyle(fontSize: 16, height: 1.5)),
    const SizedBox(height: 32),
    FilledButton.icon(
      onPressed: () => openDirections(
        context,
        sale,
        preferences: directionsPreferences ?? DirectionsPreferences.instance,
        launcher: directionsLauncher,
      ),
      icon: const Icon(Icons.directions),
      label: const Text('Get directions'),
      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
    ),
    if (sale.source?.postUrl case final postUrl?) ...[
      const SizedBox(height: 10),
      OutlinedButton.icon(
        key: const Key('open-host-post'),
        onPressed: () =>
            launchUrl(Uri.parse(postUrl), mode: LaunchMode.externalApplication),
        icon: const Icon(Icons.open_in_new),
        label: const Text("See the host's post and photos"),
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
      ),
    ],
    if (sale.source case final source?) ...[
      const SizedBox(height: 18),
      Center(
        child: TextButton.icon(
          key: const Key('claim-permit-sale'),
          onPressed: () => claimPermitSale(context, sale, source),
          icon: const Icon(Icons.home_outlined),
          label: const Text('Is this your sale?'),
        ),
      ),
    ],
    if (sale.id != null &&
        sale.ownerId != AccountController.instance.user?.uid) ...[
      const SizedBox(height: 18),
      Center(
        child: TextButton.icon(
          key: const Key('report-sale'),
          onPressed: () => showReportSaleSheet(
            context,
            onSubmit:
                onReport ?? (reason, note) => reportSale(sale, reason, note),
          ),
          icon: const Icon(Icons.flag_outlined),
          label: const Text('Report this sale'),
          style: TextButton.styleFrom(foregroundColor: mutedTextColor(context)),
        ),
      ),
    ],
  ];
}

/// Opens an email to BuyMour so a host can take over, add photos to, or
/// remove a sale copied from their permit.
Future<void> claimPermitSale(
  BuildContext context,
  Sale sale,
  SaleSource source,
) async {
  final subject = 'This is my sale (permit ${source.permit})';
  final body =
      'Hi BuyMour,\n\nThe sale at ${sale.displayAddress} is mine. '
      'Please (choose one): let me add photos and edit it / take it down.'
      '\n\nPermit: ${source.permit} (${source.name})';
  // Encoded by hand: Uri's queryParameters turns spaces into "+", which
  // some mail apps show as-is.
  final uri = Uri.parse(
    'mailto:beta@buymour.com?subject=${Uri.encodeComponent(subject)}'
    '&body=${Uri.encodeComponent(body)}',
  );
  final launched = await launchUrl(uri);
  if (!launched && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Email beta@buymour.com with permit ${source.permit} to add photos '
          'or take this sale down.',
        ),
      ),
    );
  }
}

Future<bool> reportSale(Sale sale, ReportReason reason, String note) {
  final reporterId = FirebaseAuth.instance.currentUser?.uid;
  if (reporterId == null) throw StateError('No signed-in Firebase user.');
  return submitSaleReport(
    firestore: FirebaseFirestore.instance,
    saleId: sale.id!,
    reporterId: reporterId,
    reason: reason,
    note: note,
  );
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
      appBar: AppBar(
        title: const SizedBox.shrink(),
        actions: [
          if (sale.id case final saleId?) SaveSaleButton(saleId: saleId),
        ],
      ),
      body: ListView(
        padding: saleDetailsPadding,
        children: saleDetailsSections(
          context,
          sale,
          directionsPreferences: directionsPreferences,
          directionsLauncher: directionsLauncher,
        ),
      ),
    );
  }
}

const saleDetailsPadding = EdgeInsets.fromLTRB(20, 12, 20, 32);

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

/// Whether this snapshot is server data from the current sales feed. While
/// pull to refresh reconnects, the builder still holds the old feed's server
/// data; counting that would make the new feed's first cached snapshot look
/// like being offline.
bool isFreshServerSnapshot({
  required ConnectionState connectionState,
  required bool hasData,
  required bool isFromCache,
}) {
  return connectionState == ConnectionState.active && hasData && !isFromCache;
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
    this.photoUrls = const [],
    this.photos,
    required this.initialIndex,
    required this.fallbackColor,
  });

  final List<String> photoUrls;

  /// Photos from the posting form, which may not be uploaded yet. When set,
  /// these are shown in place of [photoUrls].
  final List<SelectedPhoto>? photos;

  int get photoCount => photos?.length ?? photoUrls.length;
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
    if (currentIndex >= widget.photoCount - 1) return;
    controller.nextPage(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final showDesktopArrows = size.width >= 700 && widget.photoCount > 1;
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
                  itemCount: widget.photoCount,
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
                          child: widget.photos != null
                              ? KeyedSubtree(
                                  key: ValueKey('full-screen-photo-$index'),
                                  child: selectedPhotoImage(
                                    widget.photos![index],
                                    fit: BoxFit.contain,
                                  ),
                                )
                              : Image.network(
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
                    onPressed: currentIndex < widget.photoCount - 1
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
                    '${currentIndex + 1}/${widget.photoCount}',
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

class ImportSaleScreen extends StatefulWidget {
  const ImportSaleScreen({super.key, this.showPostLinkImport = false});

  /// The admin-only "Import from a link" tool (see post_import.dart).
  final bool showPostLinkImport;

  @override
  State<ImportSaleScreen> createState() => _ImportSaleScreenState();
}

class _ImportSaleScreenState extends State<ImportSaleScreen> {
  final postTextController = TextEditingController();
  final sourceUrlController = TextEditingController();
  final imagePicker = ImagePicker();
  final photos = <SaleDraftPhoto>[];
  bool readingPhotos = false;
  bool draggingPhotos = false;
  String photoImportStatus = '';
  bool importingWebImage = false;

  @override
  void initState() {
    super.initState();
    if (kIsWeb) {
      listenForDroppedWebImages(
        onImageUrl: importDroppedWebImage,
        onFiles: importDroppedWebFiles,
        onDragActive: setWebDragActive,
      );
    }
  }

  @override
  void dispose() {
    if (kIsWeb) stopListeningForDroppedWebImages();
    postTextController.dispose();
    sourceUrlController.dispose();
    super.dispose();
  }

  String? detectedImageMime(Uint8List bytes) {
    if (bytes.length >= 4 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'image/png';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'image/jpeg';
    }
    if (bytes.length >= 6 &&
        String.fromCharCodes(bytes.take(6)).startsWith('GIF8')) {
      return 'image/gif';
    }
    if (bytes.length >= 12 &&
        String.fromCharCodes(bytes.take(4)) == 'RIFF' &&
        String.fromCharCodes(bytes.skip(8).take(4)) == 'WEBP') {
      return 'image/webp';
    }
    return null;
  }

  Future<int> addPhotoFiles(Iterable<XFile> files) async {
    final candidates = files.toList(growable: false);
    if (candidates.isEmpty) return 0;
    final remaining = maxSalePhotos - photos.length;
    if (remaining <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('You can only add 10 photos.')),
      );
      return 0;
    }

    if (mounted) {
      setState(() {
        readingPhotos = true;
        photoImportStatus = 'Adding photos…';
      });
    }
    final additions = <SaleDraftPhoto>[];
    var skipped = 0;
    for (final file in candidates.take(remaining)) {
      try {
        final bytes = await file.readAsBytes();
        if (bytes.lengthInBytes > 10 * 1024 * 1024) {
          skipped++;
          continue;
        }
        final mimeType = detectedImageMime(bytes);
        if (mimeType == null) {
          skipped++;
          continue;
        }
        additions.add(
          SaleDraftPhoto(
            name: file.name.trim().isEmpty
                ? 'imported-photo-${photos.length + additions.length + 1}'
                : file.name,
            mimeType: mimeType,
            bytes: bytes,
          ),
        );
      } catch (error) {
        skipped++;
        debugPrint('Could not read imported photo: $error');
      }
    }
    if (!mounted) return 0;
    setState(() {
      photos.addAll(additions);
      readingPhotos = false;
      photoImportStatus = additions.isEmpty
          ? 'No photos were added.'
          : '${additions.length} ${additions.length == 1 ? 'photo' : 'photos'} added.';
    });
    if (candidates.length > remaining || skipped > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            additions.isEmpty
                ? 'That was not a supported saved image. Try a JPG, PNG, WebP, or GIF file under 10 MB.'
                : 'Some files were skipped. Use JPG, PNG, WebP, or GIF files under 10 MB.',
          ),
        ),
      );
    }
    return additions.length;
  }

  Future<void> choosePhotos() async {
    if (photos.length >= maxSalePhotos) return;
    try {
      final picked = await imagePicker.pickMultiImage(
        maxWidth: 1600,
        imageQuality: 82,
      );
      await addPhotoFiles(picked);
    } catch (error) {
      debugPrint('Could not import sale photos: $error');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not use those photos.')),
      );
    } finally {
      if (mounted && readingPhotos) setState(() => readingPhotos = false);
    }
  }

  void setWebDragActive(bool active) {
    if (!mounted || draggingPhotos == active) return;
    setState(() => draggingPhotos = active);
  }

  Future<void> importDroppedWebFiles(List<DroppedWebFile> files) async {
    if (!mounted) return;
    await addPhotoFiles(
      files.map(
        (file) => XFile.fromData(
          file.bytes,
          name: file.name,
          mimeType: file.mimeType,
        ),
      ),
    );
  }

  Future<void> importDroppedWebImage(String imageUrl) async {
    if (!mounted || importingWebImage || photos.length >= maxSalePhotos) return;
    setState(() {
      importingWebImage = true;
      draggingPhotos = false;
      readingPhotos = true;
      photoImportStatus = 'Downloading dragged image…';
    });

    try {
      if (buymourImageProxyUrl.isEmpty) {
        throw StateError('The image importer is not running.');
      }
      final proxy = Uri.parse(buymourImageProxyUrl);
      final requestUri = proxy.replace(
        queryParameters: {...proxy.queryParameters, 'url': imageUrl},
      );
      final response = await http
          .get(requestUri)
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) {
        throw StateError('The image website would not provide that photo.');
      }
      final sourceUri = Uri.tryParse(imageUrl);
      final sourceName = sourceUri != null && sourceUri.pathSegments.isNotEmpty
          ? sourceUri.pathSegments.last
          : '';
      final contentType = response.headers['content-type']?.split(';').first;
      await addPhotoFiles([
        XFile.fromData(
          response.bodyBytes,
          name: sourceName.trim().isEmpty ? 'dragged-web-image' : sourceName,
          mimeType: contentType,
        ),
      ]);
    } catch (error) {
      debugPrint('Could not import dragged web image: $error');
      if (!mounted) return;
      setState(() {
        readingPhotos = false;
        photoImportStatus =
            'That website blocked the image. Try another image or save this one first.';
      });
    } finally {
      importingWebImage = false;
    }
  }

  Future<void> importFromLink() async {
    final draft = await Navigator.of(context).push<SaleDraft>(
      MaterialPageRoute(
        builder: (_) =>
            PostLinkImportScreen(initialUrl: sourceUrlController.text),
      ),
    );
    if (draft != null && mounted) Navigator.pop(context, draft);
  }

  void reviewImport() {
    final rawText = postTextController.text.trim();
    if (rawText.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Paste the original listing text first.')),
      );
      return;
    }
    final imported = parseImportedSaleText(
      rawText,
      sourceUrl: sourceUrlController.text,
    );
    Navigator.pop(
      context,
      SaleDraft(
        updatedAt: DateTime.now(),
        // Begin review on the photo step so imported images are immediately
        // visible and can be confirmed or reordered before continuing.
        currentStep: 0,
        title: imported.title,
        address: imported.address,
        description: imported.description,
        saleType: imported.saleType,
        selectedCategories: imported.categories,
        customCategories: const [],
        photos: List.unmodifiable(photos),
        startDate: imported.startDate,
        endDate: imported.endDate,
        schedule: imported.schedule,
        hasCustomizedDailyHours: false,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Import a listing',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
        children: [
          Text(
            'Create a draft from a post',
            style: Theme.of(
              context,
            ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 8),
          Text(
            'Copy the post text, then add any photos you saved. You will review every detail before it is published.',
            style: TextStyle(color: mutedTextColor(context), height: 1.35),
          ),
          if (widget.showPostLinkImport) ...[
            const SizedBox(height: 18),
            Card.outlined(
              margin: EdgeInsets.zero,
              child: ListTile(
                key: const Key('import-from-link-button'),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                leading: const Icon(Icons.auto_awesome),
                title: const Text(
                  'Import from a link',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
                subtitle: const Text(
                  'Admin only. Open a Facebook post and Claude writes the listing.',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: importFromLink,
              ),
            ),
          ],
          const SizedBox(height: 22),
          TextField(
            key: const Key('import-post-text'),
            controller: postTextController,
            minLines: 8,
            maxLines: 14,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Original post text',
              hintText:
                  'Paste the title, address, dates, hours, and description here.',
              alignLabelWithHint: true,
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            key: const Key('import-source-url'),
            controller: sourceUrlController,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Original link (optional)',
              hintText: 'https://…',
              prefixIcon: Icon(Icons.link),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 22),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Photos (${photos.length}/$maxSalePhotos)',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              TextButton.icon(
                key: const Key('import-photos-button'),
                onPressed: readingPhotos || photos.length >= maxSalePhotos
                    ? null
                    : choosePhotos,
                icon: readingPhotos
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.add_photo_alternate_outlined),
                label: const Text('Add photos'),
              ),
            ],
          ),
          Text(
            photos.isEmpty
                ? 'Saved Facebook photos or screenshots can be added here.'
                : 'The first photo will be the featured image. You can change it in the normal form.',
            style: TextStyle(color: mutedTextColor(context)),
          ),
          if (photoImportStatus.isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                if (readingPhotos)
                  const SizedBox.square(
                    dimension: 15,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else
                  Icon(
                    photos.isEmpty ? Icons.error_outline : Icons.check_circle,
                    size: 18,
                    color: photos.isEmpty
                        ? Theme.of(context).colorScheme.error
                        : Theme.of(context).colorScheme.primary,
                  ),
                const SizedBox(width: 7),
                Text(
                  photoImportStatus,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ],
          if (kIsWeb) ...[
            const SizedBox(height: 12),
            AnimatedContainer(
              key: const Key('import-photo-drop-zone'),
              duration: const Duration(milliseconds: 140),
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
              decoration: BoxDecoration(
                color: draggingPhotos
                    ? Theme.of(context).colorScheme.primaryContainer
                    : Theme.of(context).colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: draggingPhotos
                      ? Theme.of(context).colorScheme.primary
                      : Theme.of(context).colorScheme.outlineVariant,
                  width: draggingPhotos ? 2 : 1,
                ),
              ),
              child: Column(
                children: [
                  Icon(
                    draggingPhotos
                        ? Icons.file_download_done_outlined
                        : Icons.cloud_upload_outlined,
                    size: 34,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    draggingPhotos ? 'Drop photos here' : 'Drag photos here',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'Saved files or images from another browser tab · up to 10 MB each',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      color: mutedTextColor(context),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (photos.isNotEmpty) ...[
            const SizedBox(height: 12),
            SizedBox(
              height: 88,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: photos.length,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (context, index) => Stack(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.memory(
                        photos[index].bytes,
                        width: 88,
                        height: 88,
                        fit: BoxFit.cover,
                      ),
                    ),
                    Positioned(
                      right: 2,
                      top: 2,
                      child: IconButton.filledTonal(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Remove photo',
                        onPressed: () => setState(() => photos.removeAt(index)),
                        icon: const Icon(Icons.close, size: 17),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 24),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.edit_note_outlined),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'BuyMour will make its best guess. Check the address, dates, hours, and sale type on the next screens.',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
          child: FilledButton.icon(
            key: const Key('review-import-button'),
            onPressed: readingPhotos ? null : reviewImport,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            icon: const Icon(Icons.arrow_forward),
            label: const Text('Review draft'),
          ),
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
    this.duplicateSaleFinder,
    this.mapCenter,
    this.findAddressAtPin = addressForLocation,
    this.findTypedAddress = locationForAddress,
  });

  final Future<void> Function(Sale, List<SelectedPhoto>) onSalePosted;

  /// Where the map pin picker opens when the typed address can't be found,
  /// usually the host's own location.
  final LatLng? mapCenter;
  final Future<PinAddress?> Function(double latitude, double longitude)
  findAddressAtPin;
  final Future<({double latitude, double longitude})?> Function(String address)
  findTypedAddress;
  final Sale? initialSale;
  final SaleDraft? initialDraft;
  final Future<void> Function(SaleDraft? draft)? onDraftChanged;
  final VoidCallback? onSaveDraftAndExit;
  final Future<void> Function()? onDiscardDraftAndExit;
  final Future<DuplicateSaleMatch?> Function(Sale candidate)?
  duplicateSaleFinder;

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
  final photoPreviewController = PageController();
  final formScrollController = ScrollController();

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
  Timer? duplicateCheckTimer;
  List<places.AutocompletePrediction> addressSuggestions = const [];
  bool searchingAddresses = false;
  bool applyingSuggestedAddress = false;
  bool startNewPlacesSession = true;
  bool pinWasAutomatic = false;
  int addressSearchGeneration = 0;
  String addressLookupError = '';
  bool draftReady = false;
  String draftStatus = '';
  int photoPreviewIndex = 0;
  DuplicateSaleMatch? earlyDuplicateMatch;
  bool checkingForDuplicate = false;
  int duplicateCheckGeneration = 0;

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
    titleController.addListener(handleDuplicateFieldChanged);
    addressController.addListener(handleAddressChanged);
    unitController.addListener(scheduleDraftSave);
    descriptionController.addListener(handleDuplicateFieldChanged);
    draftReady = true;
    if (!isEditing && widget.initialDraft != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) scheduleEarlyDuplicateCheck(immediate: true);
      });
    }
    if (!isEditing &&
        widget.initialDraft != null &&
        addressController.text.trim().isNotEmpty &&
        selectedLocation == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) handleAddressChanged();
      });
    }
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
    duplicateCheckTimer?.cancel();
    if (!isEditing && draftReady) unawaited(saveDraftNow());
    titleController.dispose();
    addressController.dispose();
    unitController.dispose();
    descriptionController.dispose();
    customCategoryController.dispose();
    photoPreviewController.dispose();
    formScrollController.dispose();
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

  void handleDuplicateFieldChanged() {
    scheduleDraftSave();
    scheduleEarlyDuplicateCheck();
  }

  bool get hasEnoughForEarlyDuplicateCheck {
    if (originalListingUrl(descriptionController.text) != null) return true;
    final schedule = buildDailySchedule();
    if (schedule.isEmpty) return false;
    return normalizedSaleAddress(addressController.text).isNotEmpty ||
        normalizedSaleTitle(titleController.text).length >= 18;
  }

  Sale buildDuplicateCandidate() {
    final schedule = buildDailySchedule();
    return Sale(
      id: widget.initialSale?.id,
      title: titleController.text.trim(),
      address: addressController.text.trim(),
      unit: unitController.text.trim(),
      time: formatSaleScheduleSummary(schedule),
      description: descriptionController.text.trim(),
      categories: [...selectedCategories, ...customCategories],
      color: buymourGreen,
      pinAlignment: Alignment.center,
      type: saleType ?? 'Other',
      status: widget.initialSale?.status ?? 'active',
      startsAt: schedule.isEmpty ? null : schedule.first.startsAt,
      endsAt: schedule.isEmpty ? null : schedule.last.endsAt,
      ownerId: widget.initialSale?.ownerId,
      latitude: selectedLocation?.latitude,
      longitude: selectedLocation?.longitude,
      schedule: schedule,
    );
  }

  void scheduleEarlyDuplicateCheck({bool immediate = false}) {
    if (!draftReady || isEditing) return;
    duplicateCheckTimer?.cancel();
    final generation = ++duplicateCheckGeneration;
    if (!hasEnoughForEarlyDuplicateCheck) {
      if (mounted && (earlyDuplicateMatch != null || checkingForDuplicate)) {
        setState(() {
          earlyDuplicateMatch = null;
          checkingForDuplicate = false;
        });
      }
      return;
    }
    duplicateCheckTimer = Timer(
      immediate ? Duration.zero : const Duration(milliseconds: 550),
      () => checkForEarlyDuplicate(generation),
    );
  }

  Future<void> checkForEarlyDuplicate(int generation) async {
    if (!mounted || generation != duplicateCheckGeneration) return;
    setState(() => checkingForDuplicate = true);
    final match = await findPotentialDuplicate(buildDuplicateCandidate());
    if (!mounted || generation != duplicateCheckGeneration) return;
    setState(() {
      checkingForDuplicate = false;
      earlyDuplicateMatch = match;
    });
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
    scheduleEarlyDuplicateCheck();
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
        // Favor addresses near the host, about 35 miles each way.
        locationBias: switch (widget.mapCenter) {
          final center? => places.LatLngBounds(
            southwest: places.LatLng(
              lat: center.latitude - 0.5,
              lng: center.longitude - 0.6,
            ),
            northeast: places.LatLng(
              lat: center.latitude + 0.5,
              lng: center.longitude + 0.6,
            ),
          ),
          null => null,
        },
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
      scheduleEarlyDuplicateCheck(immediate: true);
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
      earlyDuplicateMatch = null;
      checkingForDuplicate = false;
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
    scheduleEarlyDuplicateCheck();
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
      final firstDay = startDate ?? date;
      final nextHours = updateSaleDayHours(
        dayHours,
        date,
        updated,
        firstDay: firstDay,
        laterDaysCustomized: hasCustomizedDailyHours,
      );
      dayHours
        ..clear()
        ..addAll(nextHours);
      // Only editing a later day ends copying from the first day.
      if (date != firstDay) hasCustomizedDailyHours = true;
    });
    scheduleDraftSave();
    scheduleEarlyDuplicateCheck();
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
        const SnackBar(content: Text('You can add up to 3 of your own tags.')),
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
        const SnackBar(content: Text('That tag is already added.')),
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
        const SnackBar(content: Text('You can add up to 3 of your own tags.')),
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

    final remaining = maxSalePhotos - selectedPhotos.length;
    if (remaining <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('You can only add 10 photos.')),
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
    setState(() {
      selectedPhotos.addAll(additions);
      photoPreviewIndex = photoPreviewIndex.clamp(
        0,
        math.max(0, selectedPhotos.length - 1),
      );
    });
    scheduleDraftSave();

    if (files.length > remaining || oversizedCount > 0 || unreadableCount > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Some photos were skipped. Use up to 10 photos under 10 MB each.',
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
    if (selectedPhotos.length >= maxSalePhotos) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('You can only add 10 photos.')),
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

  /// Where the pin picker opens: the current pin, else the typed address,
  /// else the host's location. Null when none of those are known.
  Future<LatLng?> mapPickerStart() async {
    if (selectedLocation != null) return selectedLocation!;
    final typed = addressController.text.trim();
    if (isCompleteAddress(typed)) {
      setState(() => searchingAddresses = true);
      final found = await widget
          .findTypedAddress(typed)
          .timeout(const Duration(seconds: 6), onTimeout: () => null);
      if (mounted) setState(() => searchingAddresses = false);
      if (found != null) return LatLng(found.latitude, found.longitude);
    }
    return widget.mapCenter;
  }

  Future<void> pickMapLocation() async {
    final start = await mapPickerStart();
    if (!mounted) return;
    final location = await Navigator.of(context).push<LatLng>(
      MaterialPageRoute(
        builder: (_) => LocationPickerScreen(initialLocation: start),
      ),
    );
    if (location == null || !mounted) return;
    setState(() {
      selectedLocation = location;
      locatedAddress = addressController.text.trim();
      pinWasAutomatic = false;
      addressLookupError = '';
    });
    scheduleDraftSave();
    scheduleEarlyDuplicateCheck(immediate: true);
    await offerAddressAtPin(location);
  }

  /// Keeps the address and the pin in the same place. Fills in an empty
  /// address from the pin, and asks before replacing one in another city.
  Future<void> offerAddressAtPin(LatLng location) async {
    final found = await widget.findAddressAtPin(
      location.latitude,
      location.longitude,
    );
    if (found == null || !mounted || selectedLocation != location) return;
    final typed = addressController.text.trim();
    if (typed.isNotEmpty) {
      if (addressIsInCity(typed, found.city)) return;
      final useFound = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Update the address?'),
          content: Text(
            'The pin is at ${found.address}, but the address says $typed. '
            'Shoppers get directions to the pin.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Keep my address'),
            ),
            FilledButton(
              key: const Key('use-pin-address'),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Use pin address'),
            ),
          ],
        ),
      );
      if (useFound != true || !mounted) return;
    }
    applyingSuggestedAddress = true;
    addressController.value = TextEditingValue(
      text: found.address,
      selection: TextSelection.collapsed(offset: found.address.length),
    );
    applyingSuggestedAddress = false;
    setState(() {
      locatedAddress = found.address;
      addressSuggestions = const [];
    });
    scheduleDraftSave();
    scheduleEarlyDuplicateCheck(immediate: true);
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

  /// Shows a step from its top. All steps share one scroll view, so without
  /// this the next step would open at the previous step's scroll offset.
  void showStep(int step) {
    setState(() => currentStep = step);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (formScrollController.hasClients) formScrollController.jumpTo(0);
    });
  }

  void continueToNextStep() {
    final message = validationMessageForStep(currentStep);
    if (message != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
      return;
    }
    showStep(currentStep + 1);
    scheduleDraftSave();
    scheduleEarlyDuplicateCheck(immediate: true);
  }

  void returnToPreviousStep() {
    if (currentStep > 0) {
      showStep(currentStep - 1);
      scheduleDraftSave();
    }
  }

  Future<DuplicateSaleMatch?> findPotentialDuplicate(Sale candidate) async {
    final injectedFinder = widget.duplicateSaleFinder;
    if (injectedFinder != null) return injectedFinder(candidate);
    if (Firebase.apps.isEmpty) return null;
    try {
      final snapshot = await FirebaseFirestore.instance
          .collection('sales')
          .get(const GetOptions(source: Source.server));
      for (final document in snapshot.docs) {
        if (candidate.id == document.id) continue;
        try {
          final existing = Sale.fromFirestore(document);
          final reason = potentialDuplicateReason(candidate, existing);
          if (reason != null) {
            return DuplicateSaleMatch(sale: existing, reason: reason);
          }
        } catch (error) {
          debugPrint(
            'Could not compare sale ${document.id} for duplicates: $error',
          );
        }
      }
    } catch (error) {
      // Duplicate detection should never prevent a legitimate sale from being
      // posted when Firestore is temporarily unavailable.
      debugPrint('Could not check for duplicate sales: $error');
    }
    return null;
  }

  Future<bool> confirmPotentialDuplicate(DuplicateSaleMatch match) async {
    final shouldPost = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.content_copy_outlined),
        title: const Text('This may already be listed'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(match.reason),
            const SizedBox(height: 14),
            Text(
              match.sale.title,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            Text(
              match.sale.address,
              style: TextStyle(color: mutedTextColor(dialogContext)),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Go back'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Post anyway'),
          ),
        ],
      ),
    );
    return shouldPost == true;
  }

  Future<void> viewDuplicateListing(DuplicateSaleMatch match) async {
    await saveDraftNow();
    if (!mounted) return;
    unawaited(PilotMeasurement.instance.record('listing_detail_open'));
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => SaleDetailScreen(sale: match.sale)),
    );
  }

  Widget buildEarlyDuplicateWarning() {
    final match = earlyDuplicateMatch;
    if (match == null) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    return Container(
      key: const Key('early-duplicate-warning'),
      margin: const EdgeInsets.only(bottom: 18),
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      decoration: BoxDecoration(
        color: colors.errorContainer,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.error.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.content_copy_outlined, color: colors.onErrorContainer),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'This sale may already be listed',
                  style: TextStyle(
                    color: colors.onErrorContainer,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  match.reason,
                  style: TextStyle(color: colors.onErrorContainer),
                ),
              ],
            ),
          ),
          TextButton(
            key: const Key('view-duplicate-listing'),
            onPressed: () => viewDuplicateListing(match),
            child: const Text('View listing'),
          ),
        ],
      ),
    );
  }

  Future<void> submitSale() async {
    for (var step = 0; step < 4; step++) {
      final message = validationMessageForStep(step);
      if (message != null) {
        showStep(step);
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
      color: buymourGreen,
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

    if (!isEditing) {
      final duplicate = await findPotentialDuplicate(newSale);
      if (!mounted) return;
      if (duplicate != null) {
        setState(() => posting = false);
        final shouldPost = await confirmPotentialDuplicate(duplicate);
        if (!mounted || !shouldPost) return;
        setState(() => posting = true);
      }
    }

    try {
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
      await showGeneralDialog<void>(
        context: context,
        barrierDismissible: false,
        barrierLabel: 'Sale posted successfully',
        barrierColor: Colors.black.withValues(alpha: 0.58),
        transitionDuration: const Duration(milliseconds: 240),
        pageBuilder: (context, animation, secondaryAnimation) =>
            const _SalePostedSuccessDialog(),
        transitionBuilder: (context, animation, secondaryAnimation, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutBack,
            reverseCurve: Curves.easeIn,
          );
          return FadeTransition(
            opacity: animation,
            child: ScaleTransition(scale: curved, child: child),
          );
        },
      );
    } catch (error) {
      debugPrint('Could not ${isEditing ? 'update' : 'post'} sale: $error');
      if (!mounted) return;
      setState(() => posting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error is AccountException
                ? error.message
                : 'Could not save the sale. Please try again.',
          ),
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
      'Add up to 10 photos.',
      'Tell shoppers what they can expect.',
      'Help shoppers find the sale.',
      'Let shoppers know when to arrive.',
      'Make sure everything looks right.',
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 8, 0, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LinearProgressIndicator(
            value: (currentStep + 1) / 5,
            // The visible "Step N of 5" is gone, so screen readers get it here.
            semanticsLabel: 'Step ${currentStep + 1} of 5',
            minHeight: 6,
            borderRadius: BorderRadius.circular(8),
          ),
          const SizedBox(height: 20),
          Text(
            titles[currentStep],
            style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 4),
          Text(
            subtitles[currentStep],
            style: TextStyle(
              color: mutedTextColor(context),
              fontSize: 14,
              fontStyle: FontStyle.italic,
            ),
          ),
        ],
      ),
    );
  }

  Widget buildPhotosStep() {
    // Match the preview's width so the heading, preview, and thumbnail row
    // share one left edge on wide screens.
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // The step title already says "Add photos", so the count only
            // shows once there are some.
            if (selectedPhotos.isNotEmpty) ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      'The featured photo appears first. Browse with the arrows, thumbnails, or a swipe.',
                      style: TextStyle(color: mutedTextColor(context)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    '${selectedPhotos.length}/$maxSalePhotos',
                    style: TextStyle(
                      color: mutedTextColor(context),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: AspectRatio(
                  aspectRatio: 4 / 3,
                  child: Container(
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(
                        color: Theme.of(context).colorScheme.outlineVariant,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: selectedPhotos.isEmpty
                        ? InkWell(
                            key: const Key('add-photos-empty'),
                            onTap: showPhotoPicker,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(
                                  Icons.add_photo_alternate_outlined,
                                  size: 48,
                                  color: buymourGreen,
                                ),
                                const SizedBox(height: 10),
                                const Text(
                                  'Tap to add photos',
                                  style: TextStyle(fontWeight: FontWeight.w800),
                                ),
                              ],
                            ),
                          )
                        : Stack(
                            fit: StackFit.expand,
                            children: [
                              ColoredBox(
                                color: Theme.of(
                                  context,
                                ).colorScheme.surfaceContainerHighest,
                                child: PageView.builder(
                                  controller: photoPreviewController,
                                  itemCount: selectedPhotos.length,
                                  onPageChanged: (index) =>
                                      setState(() => photoPreviewIndex = index),
                                  itemBuilder: (context, index) =>
                                      selectedPhotoImage(
                                        selectedPhotos[index],
                                        fit: BoxFit.contain,
                                      ),
                                ),
                              ),
                              if (selectedPhotos.length > 1) ...[
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: Padding(
                                    padding: const EdgeInsets.all(10),
                                    child: IconButton.filled(
                                      tooltip: 'Previous photo',
                                      onPressed: photoPreviewIndex == 0
                                          ? null
                                          : () => photoPreviewController
                                                .previousPage(
                                                  duration: const Duration(
                                                    milliseconds: 220,
                                                  ),
                                                  curve: Curves.easeOut,
                                                ),
                                      icon: const Icon(Icons.chevron_left),
                                      style: IconButton.styleFrom(
                                        backgroundColor: const Color(
                                          0xB3201D27,
                                        ),
                                        foregroundColor: Colors.white,
                                        disabledBackgroundColor: const Color(
                                          0x55201D27,
                                        ),
                                        disabledForegroundColor: Colors.white54,
                                      ),
                                    ),
                                  ),
                                ),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: Padding(
                                    padding: const EdgeInsets.all(10),
                                    child: IconButton.filled(
                                      tooltip: 'Next photo',
                                      onPressed:
                                          photoPreviewIndex ==
                                              selectedPhotos.length - 1
                                          ? null
                                          : () =>
                                                photoPreviewController.nextPage(
                                                  duration: const Duration(
                                                    milliseconds: 220,
                                                  ),
                                                  curve: Curves.easeOut,
                                                ),
                                      icon: const Icon(Icons.chevron_right),
                                      style: IconButton.styleFrom(
                                        backgroundColor: const Color(
                                          0xB3201D27,
                                        ),
                                        foregroundColor: Colors.white,
                                        disabledBackgroundColor: const Color(
                                          0x55201D27,
                                        ),
                                        disabledForegroundColor: Colors.white54,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                              Align(
                                alignment: Alignment.topRight,
                                child: Container(
                                  margin: const EdgeInsets.all(10),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xB3201D27),
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Text(
                                    '${photoPreviewIndex + 1}/${selectedPhotos.length}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
              ),
            ),
            if (selectedPhotos.isNotEmpty) ...[
              const SizedBox(height: 12),
              // Fixed height so swiping between the featured photo and the
              // others never shifts the thumbnails below.
              SizedBox(
                key: const Key('featured-photo-row'),
                height: 48,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (photoPreviewIndex == 0)
                      Container(
                        height: 40,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.star,
                              size: 17,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                            const SizedBox(width: 6),
                            const Text(
                              'Featured photo',
                              style: TextStyle(fontWeight: FontWeight.w800),
                            ),
                          ],
                        ),
                      )
                    else
                      OutlinedButton.icon(
                        onPressed: () {
                          setState(() {
                            final selected = selectedPhotos.removeAt(
                              photoPreviewIndex,
                            );
                            selectedPhotos.insert(0, selected);
                            photoPreviewIndex = 0;
                          });
                          photoPreviewController.animateToPage(
                            0,
                            duration: const Duration(milliseconds: 220),
                            curve: Curves.easeOut,
                          );
                          scheduleDraftSave();
                        },
                        icon: const Icon(Icons.star_outline, size: 18),
                        label: const Text('Set as featured'),
                      ),
                  ],
                ),
              ),
            ],
            if (selectedPhotos.isNotEmpty) ...[
              const SizedBox(height: 18),
              SizedBox(
                height: 88,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: OutlinedButton(
                        key: const Key('add-photo-tile'),
                        onPressed: showPhotoPicker,
                        style: OutlinedButton.styleFrom(
                          fixedSize: const Size(88, 88),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: const Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.add_photo_alternate_outlined),
                            SizedBox(height: 4),
                            Text('Add'),
                          ],
                        ),
                      ),
                    ),
                    for (var index = 0; index < selectedPhotos.length; index++)
                      Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: SizedBox(
                          width: 88,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              InkWell(
                                onTap: () =>
                                    photoPreviewController.animateToPage(
                                      index,
                                      duration: const Duration(
                                        milliseconds: 220,
                                      ),
                                      curve: Curves.easeOut,
                                    ),
                                borderRadius: BorderRadius.circular(14),
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    border: Border.all(
                                      color: photoPreviewIndex == index
                                          ? Theme.of(
                                              context,
                                            ).colorScheme.primary
                                          : Theme.of(
                                              context,
                                            ).colorScheme.outlineVariant,
                                      width: photoPreviewIndex == index ? 3 : 1,
                                    ),
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(11),
                                    child: selectedPhotoImage(
                                      selectedPhotos[index],
                                    ),
                                  ),
                                ),
                              ),
                              if (index == 0)
                                Align(
                                  alignment: Alignment.bottomLeft,
                                  child: Container(
                                    margin: const EdgeInsets.all(5),
                                    padding: const EdgeInsets.all(4),
                                    decoration: const BoxDecoration(
                                      color: Color(0xCC201D27),
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(
                                      Icons.star,
                                      color: Colors.white,
                                      size: 14,
                                    ),
                                  ),
                                ),
                              // The visible circle sits in the corner; the 44px
                              // touch area extends inward so it stays easy to hit.
                              Positioned(
                                top: 0,
                                right: 0,
                                child: _PhotoRemoveButton(
                                  key: Key('remove-photo-$index'),
                                  onPressed: () {
                                    setState(() {
                                      selectedPhotos.removeAt(index);
                                      if (photoPreviewIndex >=
                                          selectedPhotos.length) {
                                        photoPreviewIndex = math.max(
                                          0,
                                          selectedPhotos.length - 1,
                                        );
                                      } else if (photoPreviewIndex > index) {
                                        photoPreviewIndex--;
                                      }
                                    });
                                    WidgetsBinding.instance
                                        .addPostFrameCallback((_) {
                                          if (photoPreviewController
                                              .hasClients) {
                                            photoPreviewController.jumpToPage(
                                              photoPreviewIndex,
                                            );
                                          }
                                        });
                                    scheduleDraftSave();
                                  },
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
          ],
        ),
      ),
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
        const SizedBox(height: 14),
        TextFormField(
          controller: descriptionController,
          minLines: 4,
          maxLines: 7,
          maxLength: maxSaleDescriptionLength,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Description',
            hintText: 'Mention the best items and any useful details.',
            alignLabelWithHint: true,
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 14),
        const Text(
          'Tags',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 5),
        Text(
          'Choose at least one so shoppers can find it.',
          style: TextStyle(color: mutedTextColor(context)),
        ),
        const SizedBox(height: 10),
        // On phones chips keep a 48px tap area, which already spaces the
        // rows apart; elsewhere the rows need the gap added.
        Wrap(
          spacing: 8,
          runSpacing:
              Theme.of(context).materialTapTargetSize ==
                  MaterialTapTargetSize.padded
              ? 0
              : 8,
          children: [
            ...categories.map((category) {
              final selected = selectedCategories.contains(category);
              return FilterChip(
                label: Text(category),
                selected: selected,
                // A checkmark would widen the chip and shift its neighbors;
                // the green fill marks the selection instead.
                showCheckmark: false,
                selectedColor: Theme.of(context).colorScheme.primary,
                labelStyle: TextStyle(
                  color: selected
                      ? Theme.of(context).colorScheme.onPrimary
                      : Theme.of(context).colorScheme.onSurface,
                ),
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
                showCheckmark: false,
                selectedColor: Theme.of(context).colorScheme.primary,
                labelStyle: TextStyle(
                  color: Theme.of(context).colorScheme.onPrimary,
                ),
                deleteIconColor: Theme.of(context).colorScheme.onPrimary,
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
                : hasPin || hasUsableAddress
                ? IconButton(
                    onPressed: pickMapLocation,
                    tooltip: hasPin ? 'Adjust map pin' : 'Place map pin',
                    icon: Icon(
                      hasPin
                          ? Icons.location_on
                          : Icons.add_location_alt_outlined,
                      color: hasPin ? successColor(context) : null,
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
          // 40 characters is plenty; a counter here is just clutter.
          buildCounter:
              (_, {required currentLength, required isFocused, maxLength}) =>
                  null,
          decoration: const InputDecoration(
            labelText: 'Apartment, suite, or unit (optional)',
            hintText: 'Example: Apt 4B',
            prefixIcon: Icon(Icons.meeting_room_outlined),
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 10),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          child: hasPin
              ? Row(
                  key: const ValueKey('pin-placed'),
                  children: [
                    Icon(
                      Icons.check_circle,
                      size: 18,
                      color: successColor(context),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        pinWasAutomatic
                            ? 'Pin placed automatically'
                            : 'Pin location confirmed',
                        style: TextStyle(
                          color: successColor(context),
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
                          child: _DayTimeButton(
                            label: 'Opens',
                            time: formatTime(hours.opens),
                            onPressed: () => pickDayTime(date, isOpening: true),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _DayTimeButton(
                            label: 'Closes',
                            time: formatTime(hours.closes),
                            onPressed: () =>
                                pickDayTime(date, isOpening: false),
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
                  "The first day's hours are copied to every day. Changing "
                  'another day only changes that day. After the final day, the '
                  'listing is automatically hidden from shoppers.',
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
        if (!isEditing) ...[
          const SizedBox(height: 24),
          Text(
            'Your sale and public name will be visible to everyone. By posting, '
            'you agree to the BuyMour terms of use and community rules.',
            style: TextStyle(color: mutedTextColor(context), height: 1.4),
          ),
          Wrap(
            spacing: 4,
            children: [
              ExternalPageLink(
                url: buymourTermsUrl,
                builder: (context, open) => TextButton(
                  onPressed: open,
                  child: const Text('Terms of use'),
                ),
              ),
              TextButton(
                onPressed: () => openCommunityRules(context),
                child: const Text('Community rules'),
              ),
            ],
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
        actions: [
          if (!isEditing && draftStatus.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 18),
              child: Center(
                child: Text(
                  draftStatus,
                  style: TextStyle(
                    color: draftStatus == 'Saving draft...'
                        ? mutedTextColor(context)
                        : Theme.of(context).colorScheme.primary,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
        ],
      ),
      // Tapping outside a text box or scrolling puts the keyboard away, so
      // the tags and buttons below it are reachable.
      body: GestureDetector(
        key: const Key('sale-form-dismiss-keyboard'),
        behavior: HitTestBehavior.translucent,
        onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
        child: Form(
          key: formKey,
          child: ListView(
            controller: formScrollController,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 32),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      buildStepHeader(),
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 180),
                        child: buildEarlyDuplicateWarning(),
                      ),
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
              ),
            ],
          ),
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
                    disabledBackgroundColor: posting
                        ? Theme.of(context).colorScheme.primary
                        : null,
                    disabledForegroundColor: posting
                        ? Theme.of(context).colorScheme.onPrimary
                        : null,
                  ),
                  child: posting
                      ? SizedBox.square(
                          key: const Key('post-sale-progress'),
                          dimension: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.5,
                            color: Theme.of(context).colorScheme.onPrimary,
                          ),
                        )
                      : Text(
                          reviewing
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

class _SalePostedSuccessDialog extends StatefulWidget {
  const _SalePostedSuccessDialog();

  @override
  State<_SalePostedSuccessDialog> createState() =>
      _SalePostedSuccessDialogState();
}

class _SalePostedSuccessDialogState extends State<_SalePostedSuccessDialog> {
  Timer? dismissTimer;

  @override
  void initState() {
    super.initState();
    dismissTimer = Timer(const Duration(milliseconds: 1700), () {
      if (mounted) Navigator.of(context).pop();
    });
  }

  @override
  void dispose() {
    dismissTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return PopScope(
      canPop: false,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Material(
            key: const Key('sale-posted-success'),
            color: colors.surface,
            elevation: 18,
            shadowColor: Colors.black38,
            borderRadius: BorderRadius.circular(28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 340),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(32, 30, 32, 28),
                child: Semantics(
                  liveRegion: true,
                  label: 'Sale posted successfully',
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0.35, end: 1),
                        duration: const Duration(milliseconds: 520),
                        curve: Curves.elasticOut,
                        builder: (context, scale, child) =>
                            Transform.scale(scale: scale, child: child),
                        child: Container(
                          width: 82,
                          height: 82,
                          decoration: BoxDecoration(
                            color: colors.primaryContainer,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.check_rounded,
                            size: 50,
                            color: colors.onPrimaryContainer,
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      Text(
                        'Sale posted!',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(fontWeight: FontWeight.w900),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Your listing is now live.',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PhotoRemoveButton extends StatelessWidget {
  const _PhotoRemoveButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Remove photo',
      child: Semantics(
        button: true,
        label: 'Remove photo',
        excludeSemantics: true,
        child: InkResponse(
          onTap: onPressed,
          radius: 22,
          child: const SizedBox.square(
            dimension: 44,
            child: Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: EdgeInsets.all(4),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Color(0xCC201D27),
                    shape: BoxShape.circle,
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(5),
                    child: Icon(Icons.close, size: 14, color: Colors.white),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A day's opening or closing time: a small label above a tinted button that
/// shows only the time, so it fits on one line at phone width.
class _DayTimeButton extends StatelessWidget {
  const _DayTimeButton({
    required this.label,
    required this.time,
    required this.onPressed,
  });

  final String label;
  final String time;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: mutedTextColor(context),
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          SizedBox(
            width: double.infinity,
            child: FilledButton.tonal(
              onPressed: onPressed,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
                textStyle: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: Text(time, maxLines: 1),
            ),
          ),
        ],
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

  void openPhotoViewer(int index) {
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close photo viewer',
      barrierColor: Colors.black.withValues(alpha: .92),
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (context, _, _) => SalePhotoViewer(
        photos: widget.photos,
        initialIndex: index,
        fallbackColor: buymourGreen,
      ),
      transitionBuilder: (context, animation, _, child) => FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
        child: child,
      ),
    );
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

    // Same frame as the published sale page, showing each whole photo.
    return AspectRatio(
      aspectRatio: 16 / 10,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Stack(
          fit: StackFit.expand,
          children: [
            PageView.builder(
              controller: controller,
              itemCount: widget.photos.length,
              onPageChanged: (index) => setState(() => currentIndex = index),
              itemBuilder: (context, index) => Material(
                color: buymourGreen.withValues(alpha: .08),
                child: InkWell(
                  key: ValueKey('review-photo-$index'),
                  onTap: () => openPhotoViewer(index),
                  child: selectedPhotoImage(
                    widget.photos[index],
                    fit: BoxFit.contain,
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
                  color: buymourGreen.withValues(alpha: .85),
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
  const LocationPickerScreen({super.key, this.initialLocation});

  /// Where the pin starts. Without one, the map shows the whole US and the
  /// pin waits for a tap.
  final LatLng? initialLocation;

  @override
  State<LocationPickerScreen> createState() => _LocationPickerScreenState();
}

class _LocationPickerScreenState extends State<LocationPickerScreen> {
  static const _wholeUs = LatLng(39.8283, -98.5795);

  late LatLng? selectedLocation;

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
                target: widget.initialLocation ?? _wholeUs,
                zoom: widget.initialLocation == null ? 3.5 : 14,
              ),
              onTap: (location) => setState(() => selectedLocation = location),
              markers: {
                if (selectedLocation case final location?)
                  Marker(
                    markerId: const MarkerId('selected-sale-location'),
                    position: location,
                    icon: BitmapDescriptor.defaultMarkerWithHue(145),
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
              onPressed: selectedLocation == null
                  ? null
                  : () => Navigator.pop(context, selectedLocation),
              icon: const Icon(Icons.check),
              label: Text(
                selectedLocation == null
                    ? 'Tap the map to place the pin'
                    : 'Use this location',
              ),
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
            style: TextStyle(color: mutedTextColor(context), height: 1.3),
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
