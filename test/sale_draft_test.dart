import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:buymour2/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';

final _testPhotoBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

SaleDraft buildDraft({
  int currentStep = 1,
  String title = 'Weekend sale',
  String saleType = 'Moving sale',
  String description = 'Furniture, tools, and household items for sale.',
  int photoCount = 1,
}) {
  final firstDay = DateTime.now().add(const Duration(days: 2));
  final startsAt = DateTime(firstDay.year, firstDay.month, firstDay.day, 8);
  final endsAt = DateTime(firstDay.year, firstDay.month, firstDay.day, 14);
  return SaleDraft(
    updatedAt: DateTime.now(),
    currentStep: currentStep,
    title: title,
    address: '50 W Main St, Rexburg, ID 83440',
    unit: 'Apt 4B',
    description: description,
    saleType: saleType,
    selectedCategories: const ['Furniture'],
    customCategories: const ['Camping'],
    photos: List.generate(
      photoCount,
      (index) => SaleDraftPhoto(
        name: index == 0 ? 'featured.png' : 'photo-$index.png',
        mimeType: 'image/png',
        bytes: Uint8List.fromList(_testPhotoBytes),
      ),
    ),
    startDate: DateTime(firstDay.year, firstDay.month, firstDay.day),
    endDate: DateTime(firstDay.year, firstDay.month, firstDay.day),
    schedule: [SaleDayHours(startsAt: startsAt, endsAt: endsAt)],
    hasCustomizedDailyHours: false,
    latitude: 43.826,
    longitude: -111.7897,
  );
}

Widget buildPostForm({
  required SaleDraft draft,
  Future<void> Function(SaleDraft?)? onDraftChanged,
  Future<void> Function(Sale, List<SelectedPhoto>)? onSalePosted,
  VoidCallback? onSaveDraftAndExit,
  Future<void> Function()? onDiscardDraftAndExit,
  Future<DuplicateSaleMatch?> Function(Sale)? duplicateSaleFinder,
}) {
  return MaterialApp(
    home: PostSalePlaceholder(
      initialDraft: draft,
      onDraftChanged: onDraftChanged,
      onSalePosted: onSalePosted ?? (_, _) async {},
      onSaveDraftAndExit: onSaveDraftAndExit,
      onDiscardDraftAndExit: onDiscardDraftAndExit,
      duplicateSaleFinder: duplicateSaleFinder,
    ),
  );
}

class DraftTabHarness extends StatefulWidget {
  const DraftTabHarness({super.key, required this.draft});

  final SaleDraft draft;

  @override
  State<DraftTabHarness> createState() => _DraftTabHarnessState();
}

class _DraftTabHarnessState extends State<DraftTabHarness> {
  final postKey = GlobalKey();
  late SaleDraft draft = widget.draft;
  var selectedIndex = 0;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: IndexedStack(
          index: selectedIndex,
          children: [
            PostSalePlaceholder(
              key: postKey,
              initialDraft: draft,
              onDraftChanged: (updated) async {
                if (updated != null && mounted) setState(() => draft = updated);
              },
              onSalePosted: (_, _) async {},
            ),
            const Center(child: Text('Other tab')),
          ],
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: selectedIndex,
          onDestinationSelected: (index) =>
              setState(() => selectedIndex = index),
          destinations: const [
            NavigationDestination(icon: Icon(Icons.add), label: 'Post'),
            NavigationDestination(icon: Icon(Icons.map), label: 'Other'),
          ],
        ),
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('an untouched posting form is not meaningful draft content', () {
    final draft = SaleDraft(
      updatedAt: DateTime.now(),
      currentStep: 0,
      title: '',
      address: '',
      description: '',
      saleType: '',
      selectedCategories: const [],
      customCategories: const [],
      photos: const [],
      schedule: const [],
      hasCustomizedDailyHours: false,
    );

    expect(draft.hasContent, isFalse);
  });

  testWidgets('backgrounding an untouched form does not create a draft', (
    tester,
  ) async {
    final savedDrafts = <SaleDraft?>[];
    final emptyDraft = SaleDraft(
      updatedAt: DateTime.now(),
      currentStep: 0,
      title: '',
      address: '',
      description: '',
      saleType: '',
      selectedCategories: const [],
      customCategories: const [],
      photos: const [],
      schedule: const [],
      hasCustomizedDailyHours: false,
    );
    await tester.pumpWidget(
      buildPostForm(
        draft: emptyDraft,
        onDraftChanged: (draft) async => savedDrafts.add(draft),
      ),
    );

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();

    expect(savedDrafts, isNotEmpty);
    expect(savedDrafts.last, isNull);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
  });

  testWidgets('sale type symbol appears only after a type is selected', (
    tester,
  ) async {
    await tester.pumpWidget(buildPostForm(draft: buildDraft(saleType: '')));

    expect(find.text('Choose a sale type'), findsOneWidget);
    expect(find.byKey(const Key('sale-type-symbol-Garage sale')), findsNothing);

    await tester.tap(find.byKey(const Key('sale-type-dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Estate Sale').last);
    await tester.pumpAndSettle();

    expect(find.text('Estate Sale'), findsOneWidget);
    expect(
      find.byKey(const Key('sale-type-symbol-Estate sale')),
      findsOneWidget,
    );
  });

  test('draft data and photo bytes survive persistent storage', () async {
    final directory = await Directory.systemTemp.createTemp('buymour-draft-');
    Hive.init(directory.path);
    final box = await Hive.openBox<dynamic>('draft-test');
    final store = HiveSaleDraftStore(box);
    final original = buildDraft();

    await store.save(original);
    final restored = await store.load();

    expect(restored, isNotNull);
    expect(restored!.title, original.title);
    expect(restored.currentStep, original.currentStep);
    expect(restored.address, original.address);
    expect(restored.unit, original.unit);
    expect(restored.selectedCategories, original.selectedCategories);
    expect(restored.customCategories, original.customCategories);
    expect(
      restored.schedule.single.startsAt,
      original.schedule.single.startsAt,
    );
    expect(restored.photos.single.name, 'featured.png');
    expect(restored.photos.single.bytes, orderedEquals(_testPhotoBytes));

    await store.saveShellState(
      const AppShellState(selectedIndex: 2, isPosting: true),
    );
    final shellState = await store.loadShellState();
    expect(shellState.selectedIndex, 2);
    expect(shellState.isPosting, isTrue);

    expect(await store.loadWelcomeSeen(), isFalse);
    await store.saveWelcomeSeen();
    expect(await store.loadWelcomeSeen(), isTrue);

    expect(await store.loadSalesView(), isNull);
    await store.saveSalesView(SalesViewMode.grid);
    expect(await store.loadSalesView(), SalesViewMode.grid);

    expect(await store.loadBrowseArea(), isNull);
    await store.saveBrowseArea(
      const BrowseArea(label: 'Gilbert, AZ', center: LatLng(33.35, -111.79)),
    );
    expect((await store.loadBrowseArea())?.label, 'Gilbert, AZ');
    await store.saveBrowseArea(null);
    expect(await store.loadBrowseArea(), isNull);

    await store.clear();
    expect(await store.load(), isNull);
    await box.close();
    await directory.delete(recursive: true);
  });

  testWidgets('saved draft restores the posting step and fields', (
    tester,
  ) async {
    await tester.pumpWidget(buildPostForm(draft: buildDraft()));
    await tester.pumpAndSettle();

    expect(find.text('Draft restored'), findsOneWidget);
    expect(find.text('Sale details'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Weekend sale'), findsOneWidget);
    expect(find.text('Moving Sale'), findsOneWidget);
    expect(find.text('Furniture'), findsOneWidget);
    expect(find.text('Camping'), findsOneWidget);
  });

  testWidgets('tapping outside a text box puts the keyboard away', (
    tester,
  ) async {
    await tester.pumpWidget(buildPostForm(draft: buildDraft()));
    await tester.pumpAndSettle();

    final title = find.widgetWithText(TextFormField, 'Weekend sale');
    await tester.tap(title);
    await tester.pump();
    expect(tester.testTextInput.hasAnyClients, isTrue);
    expect(FocusManager.instance.primaryFocus?.context, isNotNull);

    await tester.tap(find.text('Sale details'));
    await tester.pump();
    expect(
      find.descendant(
        of: title,
        matching: find.byWidgetPredicate(
          (widget) => widget is EditableText && widget.focusNode.hasFocus,
        ),
      ),
      findsNothing,
    );

    final listView = tester.widget<ListView>(find.byType(ListView).first);
    expect(
      listView.keyboardDismissBehavior,
      ScrollViewKeyboardDismissBehavior.onDrag,
    );
  });

  testWidgets('imported photo bytes appear on the photo review step', (
    tester,
  ) async {
    await tester.pumpWidget(buildPostForm(draft: buildDraft(currentStep: 0)));
    await tester.pumpAndSettle();

    expect(find.text('Add photos'), findsOneWidget);
    expect(find.text('Featured photo'), findsOneWidget);
    expect(find.text('Replace'), findsNothing);
    expect(find.byKey(const Key('add-photo-tile')), findsOneWidget);
    expect(find.text('1/10'), findsOneWidget);
  });

  testWidgets('an imported source match warns before the organizer posts', (
    tester,
  ) async {
    final savedDrafts = <SaleDraft?>[];
    final existing = Sale(
      id: 'existing-sale',
      title: 'Existing weekend sale',
      address: '50 W Main St, Rexburg, ID 83440',
      time: 'Saturday · 8:00 AM–2:00 PM',
      description:
          'Already posted.\n\nOriginal post: https://facebook.com/events/123',
      categories: const ['Furniture'],
      color: const Color(0xFF6C4CF1),
      pinAlignment: Alignment.center,
      type: 'Moving sale',
    );

    await tester.pumpWidget(
      buildPostForm(
        draft: buildDraft(
          currentStep: 0,
          description:
              'Imported details.\n\nOriginal post: https://facebook.com/events/123?fbclid=tracking',
        ),
        onDraftChanged: (draft) async => savedDrafts.add(draft),
        duplicateSaleFinder: (candidate) async {
          expect(
            originalListingUrl(candidate.description),
            contains('facebook.com/events/123'),
          );
          return DuplicateSaleMatch(
            sale: existing,
            reason: 'It uses the same original listing link.',
          );
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('early-duplicate-warning')), findsOneWidget);
    expect(find.text('This sale may already be listed'), findsOneWidget);
    expect(
      find.text('It uses the same original listing link.'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('view-duplicate-listing')));
    await tester.pumpAndSettle();

    expect(find.text('Existing weekend sale'), findsOneWidget);
    expect(savedDrafts.whereType<SaleDraft>(), isNotEmpty);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('early-duplicate-warning')), findsOneWidget);
    expect(find.text('Add photos'), findsOneWidget);
  });

  testWidgets('photo review browses every selected image', (tester) async {
    await tester.pumpWidget(
      buildPostForm(draft: buildDraft(currentStep: 0, photoCount: 3)),
    );
    await tester.pumpAndSettle();

    expect(find.text('1/3'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('Next photo'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Next photo'));
    await tester.pumpAndSettle();

    expect(find.text('2/3'), findsOneWidget);
    expect(find.text('Set as featured'), findsOneWidget);

    await tester.fling(find.byType(PageView), const Offset(-500, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.text('3/3'), findsOneWidget);
  });

  testWidgets('photo add tile stays available at the ten-photo limit', (
    tester,
  ) async {
    await tester.pumpWidget(
      buildPostForm(draft: buildDraft(currentStep: 0, photoCount: 10)),
    );
    await tester.pumpAndSettle();

    final addTile = find.byKey(const Key('add-photo-tile'));
    expect(addTile, findsOneWidget);
    await tester.drag(find.byType(ListView).first, const Offset(0, -500));
    await tester.pumpAndSettle();
    await tester.tap(addTile);
    await tester.pump();

    expect(find.text('You can only add 10 photos.'), findsOneWidget);
  });

  testWidgets('location step restores apartment or unit details', (
    tester,
  ) async {
    await tester.pumpWidget(buildPostForm(draft: buildDraft(currentStep: 2)));
    await tester.pumpAndSettle();

    expect(find.text('Location'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Apt 4B'), findsOneWidget);
  });

  testWidgets('field changes autosave after a short pause', (tester) async {
    final savedDrafts = <SaleDraft?>[];
    await tester.pumpWidget(
      buildPostForm(
        draft: buildDraft(),
        onDraftChanged: (draft) async => savedDrafts.add(draft),
      ),
    );

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Weekend sale'),
      'Updated weekend sale',
    );
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();

    expect(savedDrafts.last?.title, 'Updated weekend sale');
    expect(find.text('Draft saved'), findsOneWidget);
  });

  testWidgets('close action can keep editing or save the draft and exit', (
    tester,
  ) async {
    final savedDrafts = <SaleDraft?>[];
    var exited = false;
    await tester.pumpWidget(
      buildPostForm(
        draft: buildDraft(),
        onDraftChanged: (draft) async => savedDrafts.add(draft),
        onSaveDraftAndExit: () => exited = true,
      ),
    );

    await tester.tap(find.byTooltip('Close posting form'));
    await tester.pumpAndSettle();

    expect(find.text('Leave this listing?'), findsOneWidget);
    expect(find.text('Save draft and exit'), findsOneWidget);
    expect(find.text('Discard listing'), findsOneWidget);
    expect(find.text('Keep editing'), findsOneWidget);

    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(find.text('Leave this listing?'), findsNothing);

    await tester.tap(find.byTooltip('Close posting form'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save draft and exit'));
    await tester.pumpAndSettle();

    expect(savedDrafts.last?.title, 'Weekend sale');
    expect(exited, isTrue);
  });

  testWidgets('close action can discard the unfinished listing', (
    tester,
  ) async {
    var discarded = false;
    await tester.pumpWidget(
      buildPostForm(
        draft: buildDraft(),
        onSaveDraftAndExit: () {},
        onDiscardDraftAndExit: () async => discarded = true,
      ),
    );

    await tester.tap(find.byTooltip('Close posting form'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard listing'));
    await tester.pumpAndSettle();

    expect(discarded, isTrue);
  });

  testWidgets('switching tabs keeps the in-progress form intact', (
    tester,
  ) async {
    await tester.pumpWidget(DraftTabHarness(draft: buildDraft()));
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Weekend sale'),
      'Still here after navigation',
    );
    await tester.pump(const Duration(milliseconds: 600));

    await tester.tap(find.text('Other'));
    await tester.pumpAndSettle();
    expect(find.text('Other tab'), findsOneWidget);

    await tester.tap(find.text('Post'));
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(TextFormField, 'Still here after navigation'),
      findsOneWidget,
    );
  });

  testWidgets('successful post clears the saved draft', (tester) async {
    final savedDrafts = <SaleDraft?>[];
    var posted = false;
    await tester.pumpWidget(
      buildPostForm(
        draft: buildDraft(currentStep: 4),
        onDraftChanged: (draft) async => savedDrafts.add(draft),
        onSalePosted: (_, _) async => posted = true,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Post sale'));
    await tester.pumpAndSettle();

    expect(posted, isTrue);
    expect(savedDrafts, contains(null));
    expect(find.text('Add photos'), findsOneWidget);
  });

  testWidgets('post button shows progress and then a success animation', (
    tester,
  ) async {
    final posting = Completer<void>();
    await tester.pumpWidget(
      buildPostForm(
        draft: buildDraft(currentStep: 4),
        onSalePosted: (_, _) => posting.future,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Post sale'));
    await tester.pump();

    expect(find.byKey(const Key('post-sale-progress')), findsOneWidget);
    expect(find.text('Uploading sale photos...'), findsNothing);

    posting.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const Key('sale-posted-success')), findsOneWidget);
    expect(find.text('Sale posted!'), findsOneWidget);
    expect(find.text('Your listing is now live.'), findsOneWidget);

    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sale-posted-success')), findsNothing);
  });

  testWidgets('My sales offers resume and confirmed discard', (tester) async {
    var opened = false;
    var discarded = false;
    await tester.pumpWidget(
      MaterialApp(
        home: MyListingsScreen(
          sales: const [],
          isLoading: false,
          isOffline: false,
          error: null,
          onRetry: () {},
          onEdit: (_) async {},
          onEnd: (_) async {},
          onDelete: (_) async {},
          onCreateSale: () {},
          draft: buildDraft(),
          onOpenDraft: () => opened = true,
          onDiscardDraft: () async => discarded = true,
        ),
      ),
    );

    expect(find.text('Drafts'), findsOneWidget);
    expect(find.text('Weekend sale'), findsOneWidget);
    await tester.tap(find.text('Continue draft'));
    expect(opened, isTrue);

    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.text('Discard this draft?'), findsOneWidget);
    expect(discarded, isFalse);

    await tester.tap(find.text('Discard draft'));
    await tester.pumpAndSettle();
    expect(discarded, isTrue);
  });

  testWidgets('each posting step opens scrolled to the top', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(430, 600);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      buildPostForm(draft: buildDraft(currentStep: 0, photoCount: 3)),
    );
    await tester.pumpAndSettle();

    ScrollPosition formPosition() => tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byWidgetPredicate(
                  (widget) => widget is ListView && widget.controller != null,
                ),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;

    formPosition().jumpTo(formPosition().maxScrollExtent);
    await tester.pump();
    expect(formPosition().pixels, greaterThan(0));

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(formPosition().pixels, 0);
  });

  testWidgets('selecting a category tag does not resize it', (tester) async {
    await tester.pumpWidget(buildPostForm(draft: buildDraft(currentStep: 1)));
    await tester.pumpAndSettle();

    final unselected = tester
        .widgetList<FilterChip>(find.byType(FilterChip))
        .firstWhere((chip) => !chip.selected);
    final label = (unselected.label as Text).data!;
    final chip = find.widgetWithText(FilterChip, label);
    await tester.ensureVisible(chip);
    await tester.pumpAndSettle();
    final widthBefore = tester.getSize(chip).width;

    await tester.tap(chip);
    await tester.pumpAndSettle();

    expect(tester.widget<FilterChip>(chip).selected, isTrue);
    expect(tester.widget<FilterChip>(chip).showCheckmark, isFalse);
    expect(tester.getSize(chip).width, widthBefore);
  });

  testWidgets('remove buttons sit in the thumbnail corner with a full touch '
      'area', (tester) async {
    await tester.pumpWidget(
      buildPostForm(draft: buildDraft(currentStep: 0, photoCount: 2)),
    );
    await tester.pumpAndSettle();

    final button = find.byKey(const Key('remove-photo-0'));
    final buttonRect = tester.getRect(button);
    final thumbnail = tester.getRect(
      find.ancestor(of: button, matching: find.byType(Stack)).first,
    );
    final circle = tester.getRect(
      find.descendant(of: button, matching: find.byType(DecoratedBox)),
    );

    expect(buttonRect.width, greaterThanOrEqualTo(44));
    expect(buttonRect.height, greaterThanOrEqualTo(44));
    expect(thumbnail.right - circle.right, lessThanOrEqualTo(4));
    expect(circle.top - thumbnail.top, lessThanOrEqualTo(4));
  });

  testWidgets('browsing photos keeps the thumbnails in place', (tester) async {
    await tester.pumpWidget(
      buildPostForm(draft: buildDraft(currentStep: 0, photoCount: 2)),
    );
    await tester.pumpAndSettle();

    final addTile = find.byKey(const Key('add-photo-tile'));
    final row = find.byKey(const Key('featured-photo-row'));
    expect(find.text('Featured photo'), findsOneWidget);
    final rowHeight = tester.getSize(row).height;

    await tester.ensureVisible(find.byTooltip('Next photo'));
    await tester.pumpAndSettle();
    final tileTopVisible = tester.getTopLeft(addTile).dy;
    await tester.tap(find.byTooltip('Next photo'));
    await tester.pumpAndSettle();

    expect(find.text('Set as featured'), findsOneWidget);
    expect(tester.getSize(row).height, rowHeight);
    expect(tester.getTopLeft(addTile).dy, tileTopVisible);
  });

  testWidgets('schedule time buttons show only the time under a label', (
    tester,
  ) async {
    await tester.pumpWidget(buildPostForm(draft: buildDraft(currentStep: 3)));
    await tester.pumpAndSettle();

    expect(find.text('Opens'), findsOneWidget);
    expect(find.text('Closes'), findsOneWidget);
    final opens = find.widgetWithText(FilledButton, '8:00 AM');
    final closes = find.widgetWithText(FilledButton, '2:00 PM');
    expect(opens, findsOneWidget);
    expect(closes, findsOneWidget);
    expect(tester.getSize(opens).height, greaterThanOrEqualTo(48));
    expect(
      tester.widget<Text>(find.text('8:00 AM')).maxLines,
      1,
      reason: 'times must not wrap at phone width',
    );
  });

  testWidgets('review photos open the full-screen viewer', (tester) async {
    await tester.pumpWidget(
      buildPostForm(draft: buildDraft(currentStep: 4, photoCount: 2)),
    );
    await tester.pumpAndSettle();

    final reviewPhoto = find.byKey(const ValueKey('review-photo-0'));
    expect(
      tester
          .widget<Image>(
            find.descendant(of: reviewPhoto, matching: find.byType(Image)),
          )
          .fit,
      BoxFit.contain,
    );

    await tester.tap(reviewPhoto);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('full-screen-photo-0')), findsOneWidget);
  });

  testWidgets('the empty photo box opens the multi-photo picker', (
    tester,
  ) async {
    await tester.pumpWidget(
      buildPostForm(draft: buildDraft(currentStep: 0, photoCount: 0)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Tap to add photos'), findsOneWidget);
    expect(find.textContaining('featured'), findsNothing);
    expect(find.textContaining('of 5'), findsNothing);
    expect(
      find.byKey(const Key('add-photo-tile')),
      findsNothing,
      reason: 'with no photos, the big box is the only way to add them',
    );

    await tester.ensureVisible(find.text('Tap to add photos'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tap to add photos'));
    await tester.pumpAndSettle();

    expect(find.text('Choose from library'), findsOneWidget);
    expect(find.text('Take a photo'), findsOneWidget);
  });
}
