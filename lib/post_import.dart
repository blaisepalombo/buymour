// Admin tool: open a Facebook (or any) sale post in a built-in browser, read
// it on the phone, and let Claude (through the draftSaleFromPost function)
// turn it into a draft. Only the import accounts see it.
import 'dart:async';
import 'dart:convert';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:webview_flutter/webview_flutter.dart';

import 'accounts.dart';
import 'main.dart';

/// SHA-256 of each account allowed to import posts (lowercase email). The
/// app ships to the public, so it holds fingerprints rather than personal
/// emails; the draftSaleFromPost function keeps the real list and checks
/// every call itself.
const _importAccountHashes = {
  // buymour@gmail.com
  '4c4dc61c453aaf617662b8d5e9e7a9d12002843849a990c397af78a00eec9b9a',
  // A tester's account (#81: no personal emails in shipped code).
  '0e9e8163be323a01c0d5348af29f5d21e1a13b2b31c2babd06efbeca58afa7d3',
};

/// The link import is for the verified import accounts, on a phone.
bool canImportPostLinks(AccountUser? user) {
  final email = user?.email?.trim().toLowerCase();
  if (kIsWeb || user == null || !user.isVerified || email == null) {
    return false;
  }
  final hash = sha256.convert(utf8.encode(email)).toString();
  return _importAccountHashes.contains(hash);
}

/// Reads the open page: its text, and the large photos in it.
const _readPostScript = r'''
(() => {
  const metas = {};
  for (const meta of document.querySelectorAll('meta[property^="og:"]')) {
    metas[meta.getAttribute('property')] = meta.getAttribute('content') || '';
  }
  const seen = new Set();
  const images = [];
  const add = (src) => {
    if (src && src.startsWith('https://') && !seen.has(src)) {
      seen.add(src);
      images.push(src);
    }
  };
  add(metas['og:image']);
  for (const img of Array.from(document.images)) {
    const src = img.currentSrc || img.src;
    if (img.naturalWidth >= 250 && img.naturalHeight >= 250) add(src);
  }
  const text = [metas['og:title'], metas['og:description'], document.body ? document.body.innerText : '']
    .filter(Boolean)
    .join('\n\n');
  return JSON.stringify({ text: text.slice(0, 20000), images: images.slice(0, 10), url: location.href });
})()
''';

/// What the page script found.
class ReadPost {
  const ReadPost({
    required this.text,
    required this.imageUrls,
    required this.url,
  });

  final String text;
  final List<String> imageUrls;
  final String url;

  /// The script's result comes back JSON-encoded, and on Android encoded twice.
  static ReadPost? fromScriptResult(Object? result) {
    Object? value = result;
    for (var i = 0; i < 2 && value is String; i++) {
      try {
        value = jsonDecode(value);
      } on FormatException {
        return null;
      }
    }
    if (value is! Map) return null;
    final images = value['images'];
    return ReadPost(
      text: (value['text'] as String?)?.trim() ?? '',
      imageUrls: images is List
          ? images.whereType<String>().toList()
          : const [],
      url: (value['url'] as String?) ?? '',
    );
  }
}

/// Claude's draft, already checked by the function.
class PostImportResult {
  const PostImportResult({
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

  /// The post gave an area, not a street address; [address] is that area.
  final bool addressLater;

  /// The post gave the days but not the hours; each day is a whole day.
  final bool hoursLater;

  factory PostImportResult.fromJson(Map<Object?, Object?> json) {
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
    return PostImportResult(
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

/// Opens a post in a built-in browser and turns it into a draft.
/// Pops with the [SaleDraft], or null.
class PostLinkImportScreen extends StatefulWidget {
  const PostLinkImportScreen({super.key, this.initialUrl = ''});

  final String initialUrl;

  @override
  State<PostLinkImportScreen> createState() => _PostLinkImportScreenState();
}

class _PostLinkImportScreenState extends State<PostLinkImportScreen> {
  late final WebViewController controller;
  late final TextEditingController urlController;
  bool pageLoading = true;
  bool importing = false;
  String status = '';

  @override
  void initState() {
    super.initState();
    urlController = TextEditingController(text: widget.initialUrl);
    controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (mounted) setState(() => pageLoading = true);
          },
          onPageFinished: (_) {
            if (mounted) setState(() => pageLoading = false);
          },
          onWebResourceError: (_) {
            if (mounted) setState(() => pageLoading = false);
          },
        ),
      )
      ..loadRequest(_uriFor(widget.initialUrl));
  }

  @override
  void dispose() {
    urlController.dispose();
    super.dispose();
  }

  /// A bare link without https still opens; an empty one opens Facebook,
  /// where the admin can sign in once.
  Uri _uriFor(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return Uri.parse('https://m.facebook.com/');
    final withScheme = trimmed.startsWith('http')
        ? trimmed
        : 'https://$trimmed';
    return Uri.tryParse(withScheme) ?? Uri.parse('https://m.facebook.com/');
  }

  void openLink() {
    FocusScope.of(context).unfocus();
    controller.loadRequest(_uriFor(urlController.text));
  }

  Future<List<SaleDraftPhoto>> downloadPhotos(List<String> urls) async {
    final photos = <SaleDraftPhoto>[];
    for (final url in urls.take(maxSalePhotos)) {
      try {
        final response = await http
            .get(Uri.parse(url))
            .timeout(const Duration(seconds: 15));
        final bytes = response.bodyBytes;
        final mime = _imageMime(bytes);
        if (response.statusCode != 200 ||
            mime == null ||
            bytes.lengthInBytes > 10 * 1024 * 1024) {
          continue;
        }
        photos.add(
          SaleDraftPhoto(
            name: 'post-photo-${photos.length + 1}',
            mimeType: mime,
            bytes: bytes,
          ),
        );
      } catch (error) {
        debugPrint('Could not download a post photo: $error');
      }
    }
    return photos;
  }

  Future<void> importPost() async {
    setState(() {
      importing = true;
      status = 'Reading the post…';
    });
    try {
      final read = ReadPost.fromScriptResult(
        await controller.runJavaScriptReturningResult(_readPostScript),
      );
      if (read == null || read.text.length < 20) {
        throw const _ImportProblem(
          'Could not find a post on this page. Open the post itself, then try again.',
        );
      }
      if (mounted) setState(() => status = 'Getting the photos…');
      final photos = await downloadPhotos(read.imageUrls);
      if (mounted) setState(() => status = 'Claude is writing the listing…');
      final now = DateTime.now();
      final today =
          '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      final response = await FirebaseFunctions.instance
          .httpsCallable(
            'draftSaleFromPost',
            options: HttpsCallableOptions(
              timeout: const Duration(seconds: 120),
            ),
          )
          .call<Map<Object?, Object?>>({
            'text': read.text,
            'sourceUrl': read.url,
            'today': today,
            'images': [
              for (final photo in photos.take(4))
                if (photo.bytes.lengthInBytes <= 1400 * 1024)
                  {
                    'mimeType': photo.mimeType,
                    'data': base64Encode(photo.bytes),
                  },
            ],
          });
      final result = PostImportResult.fromJson(response.data);
      if (!result.isSale) {
        throw const _ImportProblem('That doesn’t look like a sale post.');
      }
      if (!mounted) return;
      setState(() => status = '');
      final review = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Draft ready'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${photos.length} ${photos.length == 1 ? 'photo' : 'photos'} and '
                '${result.days.length} sale ${result.days.length == 1 ? 'day' : 'days'} found. '
                'Check every step before posting, and remove any photos you don’t have permission to use.',
              ),
              if (result.missing.isNotEmpty) ...[
                const SizedBox(height: 12),
                const Text(
                  'Check these:',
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
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Review draft'),
            ),
          ],
        ),
      );
      if (review == true && mounted) {
        Navigator.pop(context, result.toDraft(photos));
      }
    } on _ImportProblem catch (problem) {
      if (mounted) setState(() => status = problem.message);
    } on FirebaseFunctionsException catch (error) {
      final message = error.message ?? 'Could not import that post.';
      if (mounted) setState(() => status = message);
    } catch (error) {
      debugPrint('Could not import post: $error');
      if (mounted) {
        setState(() => status = 'Could not import that post. Try again.');
      }
    } finally {
      if (mounted) setState(() => importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final busy = importing || pageLoading;
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Import a post',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: [
          IconButton(
            tooltip: 'Back a page',
            onPressed: () async {
              if (await controller.canGoBack()) await controller.goBack();
            },
            icon: const Icon(Icons.arrow_back_ios_new),
          ),
          IconButton(
            tooltip: 'Reload',
            onPressed: controller.reload,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: TextField(
              key: const Key('post-link-field'),
              controller: urlController,
              keyboardType: TextInputType.url,
              autocorrect: false,
              textInputAction: TextInputAction.go,
              onSubmitted: (_) => openLink(),
              decoration: InputDecoration(
                labelText: 'Post link',
                hintText: 'Paste a Facebook share link',
                prefixIcon: const Icon(Icons.link),
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: 'Open link',
                  onPressed: openLink,
                  icon: const Icon(Icons.arrow_forward),
                ),
              ),
            ),
          ),
          if (pageLoading)
            const LinearProgressIndicator(
              minHeight: 3,
              semanticsLabel: 'Loading page',
            ),
          Expanded(child: WebViewWidget(controller: controller)),
        ],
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
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              FilledButton.icon(
                key: const Key('import-post-button'),
                onPressed: busy ? null : importPost,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
                icon: importing
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.auto_awesome),
                label: const Text('Import this post'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ImportProblem implements Exception {
  const _ImportProblem(this.message);
  final String message;
}
