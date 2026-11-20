// Quick post: a host describes their sale in their own words (a sentence,
// or a post they wrote elsewhere) and may add a few photos. Claude, through
// the draftSaleFromPost function, turns it into a draft they review in the
// posting form before anything is published.
import 'dart:async';
import 'dart:convert';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'main.dart';

/// The function reads at most this many photos.
const quickPostMaxPhotos = 4;

/// The function's per-photo limit is about 1.5 MB of base64.
const _maxPhotoBytes = 1100 * 1024;

/// Claude's draft, already checked by the function.
class QuickPostResult {
  const QuickPostResult({
    required this.isSale,
    required this.title,
    required this.description,
    required this.saleType,
    required this.tags,
    required this.address,
    required this.days,
    required this.missing,
    this.addressLater = false,
    this.hoursLater = false,
  });

  final bool isSale;
  final String title;
  final String description;
  final String saleType;
  final List<String> tags;
  final String address;
  final List<SaleDayHours> days;
  final List<String> missing;

  /// The host gave an area, not a street address; [address] is that area.
  final bool addressLater;

  /// The host gave the days but not the hours; each day is a whole day.
  final bool hoursLater;

  factory QuickPostResult.fromJson(Map<Object?, Object?> json) {
    List<String> strings(Object? value) =>
        value is List ? value.whereType<String>().toList() : const [];
    DateTime? at(String date, String time) {
      final parts = time.split(':');
      final day = DateTime.tryParse(date);
      if (day == null || parts.length != 2) return null;
      final hour = int.tryParse(parts[0]);
      final minute = int.tryParse(parts[1]);
      if (hour == null || minute == null) return null;
      return DateTime(day.year, day.month, day.day, hour, minute);
    }

    final hoursLater = json['hoursLater'] == true;
    final days = <SaleDayHours>[];
    final rawDays = json['days'];
    if (rawDays is List) {
      for (final raw in rawDays.whereType<Map>()) {
        final date = raw['date'] as String? ?? '';
        final start = hoursLater
            ? at(date, '00:00')
            : at(date, raw['start'] as String? ?? '');
        final end = hoursLater
            ? at(date, '23:59')
            : at(date, raw['end'] as String? ?? '');
        if (start != null && end != null && end.isAfter(start)) {
          days.add(SaleDayHours(startsAt: start, endsAt: end));
        }
      }
    }
    days.sort((a, b) => a.startsAt.compareTo(b.startsAt));
    final addressLater = json['addressLater'] == true;
    return QuickPostResult(
      isSale: json['isSale'] == true,
      title: json['title'] as String? ?? '',
      description: json['description'] as String? ?? '',
      saleType: json['saleType'] as String? ?? 'Garage sale',
      tags: strings(json['tags']),
      address: addressLater
          ? json['area'] as String? ?? ''
          : json['address'] as String? ?? '',
      days: days,
      missing: strings(json['missing']),
      addressLater: addressLater,
      hoursLater: hoursLater,
    );
  }

  SaleDraft toDraft(List<SaleDraftPhoto> photos) {
    final first = days.isEmpty ? null : days.first.startsAt;
    final last = days.isEmpty ? null : days.last.startsAt;
    final sameHours = days.every(
      (day) =>
          day.startsAt.hour == days.first.startsAt.hour &&
          day.startsAt.minute == days.first.startsAt.minute &&
          day.endsAt.hour == days.first.endsAt.hour &&
          day.endsAt.minute == days.first.endsAt.minute,
    );
    return SaleDraft(
      updatedAt: DateTime.now(),
      // Start on the photo step, so the photos can be checked first.
      currentStep: 0,
      title: title,
      address: address,
      description: description,
      saleType: saleType,
      selectedCategories: tags,
      customCategories: const [],
      photos: List.unmodifiable(photos),
      startDate: first == null
          ? null
          : DateTime(first.year, first.month, first.day),
      endDate: last == null ? null : DateTime(last.year, last.month, last.day),
      schedule: days,
      hasCustomizedDailyHours: !hoursLater && !sameHours,
      addressLater: addressLater,
      hoursLater: hoursLater,
    );
  }
}

String? _imageMime(Uint8List bytes) {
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
  if (bytes.length >= 12 &&
      String.fromCharCodes(bytes.take(4)) == 'RIFF' &&
      String.fromCharCodes(bytes.skip(8).take(4)) == 'WEBP') {
    return 'image/webp';
  }
  return null;
}

/// Asks the host about their sale and turns it into a draft.
/// Pops with the [SaleDraft], or null.
class QuickPostScreen extends StatefulWidget {
  const QuickPostScreen({super.key, this.draftSale});

  /// Calls the function; replaced in tests.
  final Future<Map<Object?, Object?>> Function(Map<String, Object?> request)?
  draftSale;

  @override
  State<QuickPostScreen> createState() => _QuickPostScreenState();
}

class _QuickPostScreenState extends State<QuickPostScreen> {
  final textController = TextEditingController();
  final imagePicker = ImagePicker();
  final photos = <SaleDraftPhoto>[];
  bool working = false;
  String status = '';

  @override
  void dispose() {
    textController.dispose();
    super.dispose();
  }

  Future<void> addPhotos() async {
    try {
      final files = await imagePicker.pickMultiImage(
        maxWidth: 1600,
        imageQuality: 80,
        limit: quickPostMaxPhotos - photos.length,
      );
      final added = <SaleDraftPhoto>[];
      var skipped = false;
      for (final file in files) {
        if (photos.length + added.length >= quickPostMaxPhotos) break;
        final bytes = await file.readAsBytes();
        final mime = _imageMime(bytes);
        if (mime == null || bytes.lengthInBytes > _maxPhotoBytes) {
          skipped = true;
          continue;
        }
        added.add(
          SaleDraftPhoto(
            name: 'quick-post-${photos.length + added.length + 1}',
            mimeType: mime,
            bytes: bytes,
          ),
        );
      }
      if (!mounted) return;
      setState(() => photos.addAll(added));
      if (skipped) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Some photos were too large. Try other ones.'),
          ),
        );
      }
    } catch (error) {
      debugPrint('Could not pick Quick post photos: $error');
    }
  }

  Future<Map<Object?, Object?>> callFunction(
    Map<String, Object?> request,
  ) async {
    final response = await FirebaseFunctions.instance
        .httpsCallable(
          'draftSaleFromPost',
          options: HttpsCallableOptions(timeout: const Duration(seconds: 120)),
        )
        .call<Map<Object?, Object?>>(request);
    return response.data;
  }

  Future<void> fillIn() async {
    final text = textController.text.trim();
    if (text.length < 10) {
      setState(
        () =>
            status = 'Add a few words about your sale: what, when, and where.',
      );
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      working = true;
      status = 'Writing your listing…';
    });
    try {
      final now = DateTime.now();
      final today =
          '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      final data = await (widget.draftSale ?? callFunction)({
        'text': text,
        'today': today,
        'images': [
          for (final photo in photos)
            {'mimeType': photo.mimeType, 'data': base64Encode(photo.bytes)},
        ],
      });
      final result = QuickPostResult.fromJson(data);
      if (!result.isSale) {
        throw const _QuickPostProblem(
          'That doesn’t read like a sale. Say what you’re selling, when, and where.',
        );
      }
      if (!mounted) return;
      // Stop the spinner while the host reads the dialog.
      setState(() {
        status = '';
        working = false;
      });
      final review = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Your draft is ready'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Check each step before posting. You can change anything.',
              ),
              if (result.missing.isNotEmpty) ...[
                const SizedBox(height: 12),
                const Text(
                  'Still needed:',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
                for (final note in result.missing) Text('• $note'),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('quick-post-review'),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Review draft'),
            ),
          ],
        ),
      );
      if (review == true && mounted) {
        Navigator.pop(context, result.toDraft(photos));
      }
    } on _QuickPostProblem catch (problem) {
      if (mounted) setState(() => status = problem.message);
    } on FirebaseFunctionsException catch (error) {
      if (mounted) {
        setState(
          () => status = error.message ?? 'Quick post didn’t work. Try again.',
        );
      }
    } catch (error) {
      debugPrint('Quick post failed: $error');
      if (mounted) {
        setState(() => status = 'Quick post didn’t work. Try again.');
      }
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Quick post',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            Text(
              'Describe your sale in your own words, and we’ll fill in the '
              'form. You’ll check everything before it’s posted.',
              style: TextStyle(color: mutedTextColor(context)),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const Key('quick-post-text'),
              controller: textController,
              enabled: !working,
              minLines: 5,
              maxLines: 12,
              maxLength: 4000,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'About your sale',
                hintText:
                    'Moving sale this Saturday 8–2 at 123 Main St. Couch, '
                    'kids’ bikes, tools, kitchen stuff. Cash only.',
                alignLabelWithHint: true,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Photos (optional, up to $quickPostMaxPhotos)',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var index = 0; index < photos.length; index++)
                  Stack(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.memory(
                          photos[index].bytes,
                          width: 88,
                          height: 88,
                          fit: BoxFit.cover,
                          semanticLabel: 'Photo ${index + 1}',
                        ),
                      ),
                      // A small badge in the corner, inside a full-size
                      // 48px tap target.
                      Positioned(
                        top: 0,
                        right: 0,
                        child: IconButton(
                          tooltip: 'Remove photo ${index + 1}',
                          onPressed: working
                              ? null
                              : () => setState(() => photos.removeAt(index)),
                          padding: const EdgeInsets.all(4),
                          alignment: Alignment.topRight,
                          icon: Container(
                            width: 24,
                            height: 24,
                            decoration: BoxDecoration(
                              color: colors.inverseSurface.withValues(
                                alpha: .85,
                              ),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.close,
                              size: 16,
                              color: colors.onInverseSurface,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                if (photos.length < quickPostMaxPhotos)
                  SizedBox.square(
                    dimension: 88,
                    child: OutlinedButton(
                      key: const Key('quick-post-add-photos'),
                      onPressed: working ? null : addPhotos,
                      style: OutlinedButton.styleFrom(
                        padding: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: Icon(
                        Icons.add_photo_alternate_outlined,
                        color: colors.primary,
                        semanticLabel: 'Add photos',
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (status.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      status,
                      key: const Key('quick-post-status'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              FilledButton.icon(
                key: const Key('quick-post-fill-in'),
                onPressed: working ? null : fillIn,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
                icon: working
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.auto_awesome),
                label: const Text('Fill in my sale'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickPostProblem implements Exception {
  const _QuickPostProblem(this.message);
  final String message;
}
