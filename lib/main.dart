import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'dart:typed_data';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:image_picker/image_picker.dart';

import 'firebase_options.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
  if (FirebaseAuth.instance.currentUser == null) {
    await FirebaseAuth.instance.signInAnonymously();
  }
  runApp(const BuymourApp());
}

class BuymourApp extends StatelessWidget {
  const BuymourApp({super.key});

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF6C4CF1);

    return MaterialApp(
      title: 'Buymour',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: seed),
        scaffoldBackgroundColor: const Color(0xFFF7F6FB),
        useMaterial3: true,
      ),
      home: const HomeScreen(),
    );
  }
}

class Sale {
  const Sale({
    required this.title,
    required this.address,
    required this.time,
    required this.distance,
    required this.description,
    required this.categories,
    required this.color,
    required this.pinAlignment,
    this.type = 'Garage sale',
    this.startsAt,
    this.endsAt,
    this.ownerId,
    this.latitude,
    this.longitude,
    this.photoUrls = const [],
  });

  final String title;
  final String address;
  final String time;
  final String distance;
  final String description;
  final List<String> categories;
  final Color color;
  final Alignment pinAlignment;
  final String type;
  final DateTime? startsAt;
  final DateTime? endsAt;
  final String? ownerId;
  final double? latitude;
  final double? longitude;
  final List<String> photoUrls;

  LatLng get location {
    if (latitude != null && longitude != null) {
      return LatLng(latitude!, longitude!);
    }
    return LatLng(
      43.8260 + (pinAlignment.y * .025),
      -111.7897 + (pinAlignment.x * .035),
    );
  }

  factory Sale.fromFirestore(
    DocumentSnapshot<Map<String, dynamic>> document,
  ) {
    final data = document.data()!;
    final pinX = (data['pinX'] as num?)?.toDouble() ?? 0;
    final pinY = (data['pinY'] as num?)?.toDouble() ?? 0;
    return Sale(
      title: data['title'] as String,
      address: data['address'] as String,
      time: data['timeLabel'] as String,
      distance: 'New',
      description: data['description'] as String,
      categories: List<String>.from(data['categories'] as List),
      color: const Color(0xFF6C4CF1),
      pinAlignment: Alignment(pinX, pinY),
      type: data['type'] as String? ?? 'Garage sale',
      startsAt: (data['startsAt'] as Timestamp).toDate(),
      endsAt: (data['endsAt'] as Timestamp).toDate(),
      ownerId: data['ownerId'] as String?,
      latitude: (data['latitude'] as num?)?.toDouble(),
      longitude: (data['longitude'] as num?)?.toDouble(),
      photoUrls: (data['photoUrls'] as List?)
              ?.whereType<String>()
              .toList() ??
          const [],
    );
  }

  Map<String, dynamic> toFirestore(
    String uid, {
    List<String>? uploadedPhotoUrls,
  }) {
    return {
      'title': title,
      'address': address,
      'timeLabel': time,
      'description': description,
      'categories': categories,
      'type': type,
      'startsAt': Timestamp.fromDate(startsAt!),
      'endsAt': Timestamp.fromDate(endsAt!),
      'ownerId': uid,
      'pinX': pinAlignment.x,
      'pinY': pinAlignment.y,
      'latitude': latitude,
      'longitude': longitude,
      'photoUrls': uploadedPhotoUrls ?? photoUrls,
      'createdAt': FieldValue.serverTimestamp(),
    };
  }
}

const initialSales = [
  Sale(
    title: 'Moving Sale',
    address: '182 N 2nd E, Rexburg',
    time: 'Today · 8:00 AM–2:00 PM',
    distance: '0.8 mi',
    description:
        'Furniture, kitchen supplies, tools, camping gear, and a few electronics. Everything needs to go.',
    categories: ['Furniture', 'Tools', 'Electronics'],
    color: Color(0xFFEF6C57),
    pinAlignment: Alignment(-0.48, -0.25),
  ),
  Sale(
    title: 'Huge Garage Sale',
    address: '625 S 5th W, Rexburg',
    time: 'Today · 7:00 AM–1:00 PM',
    distance: '1.6 mi',
    description:
        'A little bit of everything including power tools, fishing gear, home decor, clothes, and kids items.',
    categories: ['Tools', 'Sporting goods', 'Household'],
    color: Color(0xFF3E9B74),
    pinAlignment: Alignment(0.35, 0.35),
  ),
  Sale(
    title: 'Vintage & Collectibles',
    address: '74 E Main St, Rexburg',
    time: 'Today · 9:00 AM–4:00 PM',
    distance: '0.4 mi',
    description:
        'Vintage signs, records, cameras, collectibles, and antique furniture from a multi-family sale.',
    categories: ['Antiques', 'Collectibles', 'Furniture'],
    color: Color(0xFFCB8B2B),
    pinAlignment: Alignment(0.20, -0.52),
  ),
  Sale(
    title: 'Community Yard Sale',
    address: 'Park St, Sugar City',
    time: 'Tomorrow · 8:00 AM–3:00 PM',
    distance: '4.9 mi',
    description:
        'Several homes participating. Expect clothing, baby items, small appliances, and outdoor equipment.',
    categories: ['Community sale', 'Baby/kids', 'Household'],
    color: Color(0xFF4F79C6),
    pinAlignment: Alignment(0.65, -0.05),
  ),
];

class SelectedPhoto {
  const SelectedPhoto({required this.file, required this.bytes});

  final XFile file;
  final Uint8List bytes;
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int selectedIndex = 0;

  Stream<QuerySnapshot<Map<String, dynamic>>> get salesStream {
    return FirebaseFirestore.instance.collection('sales').snapshots();
  }

  Future<void> saveSale(
    Sale sale,
    List<SelectedPhoto> photos,
  ) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('No signed-in Firebase user.');

    final saleReference =
        FirebaseFirestore.instance.collection('sales').doc();
    final uploadedReferences = <Reference>[];
    final photoUrls = <String>[];

    try {
      for (var index = 0; index < photos.length; index++) {
        final photo = photos[index];
        final rawExtension = photo.file.name.contains('.')
            ? photo.file.name.split('.').last.toLowerCase()
            : 'jpg';
        final extension = RegExp(r'^[a-z0-9]+$').hasMatch(rawExtension)
            ? rawExtension
            : 'jpg';
        final storageReference = FirebaseStorage.instance.ref().child(
              'salePhotos/${user.uid}/${saleReference.id}/'
              '${DateTime.now().microsecondsSinceEpoch}-$index.$extension',
            );

        await storageReference.putData(
          photo.bytes,
          SettableMetadata(
            contentType: photo.file.mimeType ?? 'image/jpeg',
          ),
        );
        uploadedReferences.add(storageReference);
        photoUrls.add(await storageReference.getDownloadURL());
      }

      await saleReference.set(
        sale.toFirestore(user.uid, uploadedPhotoUrls: photoUrls),
      );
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

    if (mounted) setState(() => selectedIndex = 0);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: salesStream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          debugPrint('Could not load Firestore sales: ${snapshot.error}');
        }

        final now = DateTime.now();
        final cloudSales = <Sale>[];
        if (snapshot.hasData) {
          for (final document in snapshot.data!.docs) {
            try {
              final sale = Sale.fromFirestore(document);
              if (sale.endsAt == null || sale.endsAt!.isAfter(now)) {
                cloudSales.add(sale);
              }
            } catch (error) {
              debugPrint('Skipping invalid sale ${document.id}: $error');
            }
          }
        }
        cloudSales.sort((a, b) {
          final aStart = a.startsAt ?? DateTime.fromMillisecondsSinceEpoch(0);
          final bStart = b.startsAt ?? DateTime.fromMillisecondsSinceEpoch(0);
          return aStart.compareTo(bStart);
        });

        final visibleSales = [...cloudSales, ...initialSales];

        final pages = [
          SalesListScreen(sales: visibleSales),
          MapScreen(sales: visibleSales),
          PostSalePlaceholder(onSalePosted: saveSale),
        ];

        return Scaffold(
          body: IndexedStack(index: selectedIndex, children: pages),
          bottomNavigationBar: NavigationBar(
            selectedIndex: selectedIndex,
            onDestinationSelected: (index) =>
                setState(() => selectedIndex = index),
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
                icon: Icon(Icons.add_circle_outline),
                selectedIcon: Icon(Icons.add_circle),
                label: 'Post',
              ),
            ],
          ),
        );
      },
    );
  }
}

class MapScreen extends StatelessWidget {
  const MapScreen({super.key, required this.sales});

  static const rexburg = LatLng(43.8260, -111.7897);
  final List<Sale> sales;

  @override
  Widget build(BuildContext context) {
    final markers = sales.map((sale) {
      return Marker(
        markerId: MarkerId('${sale.title}-${sale.address}'),
        position: sale.location,
        infoWindow: InfoWindow(
          title: sale.title,
          snippet: sale.time,
          onTap: () => openSale(context, sale),
        ),
        icon: BitmapDescriptor.defaultMarkerWithHue(
          BitmapDescriptor.hueViolet,
        ),
        onTap: () {},
      );
    }).toSet();

    return SafeArea(
      bottom: false,
      child: Stack(
        children: [
          Positioned.fill(
            child: GoogleMap(
              initialCameraPosition: const CameraPosition(
                target: rexburg,
                zoom: 12.5,
              ),
              markers: markers,
              mapToolbarEnabled: false,
              zoomControlsEnabled: false,
              compassEnabled: true,
              myLocationButtonEnabled: false,
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            top: 14,
            child: Row(
              children: [
                const Expanded(child: SearchBox()),
                const SizedBox(width: 10),
                _MapButton(
                  icon: Icons.tune,
                  onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Filters are coming next.')),
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            left: 16,
            bottom: 20,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white,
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
                '${sales.length} sales nearby',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class SearchBox extends StatelessWidget {
  const SearchBox({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 52,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: const [
          BoxShadow(
            color: Color(0x22000000),
            blurRadius: 18,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: const Row(
        children: [
          SizedBox(width: 16),
          Icon(Icons.search, color: Color(0xFF686572)),
          SizedBox(width: 10),
          Text(
            'Search sales near Rexburg',
            style: TextStyle(color: Color(0xFF686572)),
          ),
        ],
      ),
    );
  }
}

class _MapButton extends StatelessWidget {
  const _MapButton({required this.icon, required this.onPressed});

  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      elevation: 4,
      shadowColor: const Color(0x33000000),
      borderRadius: BorderRadius.circular(16),
      child: IconButton(
        onPressed: onPressed,
        icon: Icon(icon),
        style: IconButton.styleFrom(
          fixedSize: const Size(52, 52),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
      ),
    );
  }
}

class SalePin extends StatelessWidget {
  const SalePin({super.key, required this.sale, required this.onTap});

  final Sale sale;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: sale.title,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 54,
          height: 54,
          decoration: BoxDecoration(
            color: sale.color,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 4),
            boxShadow: const [
              BoxShadow(
                color: Color(0x44000000),
                blurRadius: 10,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: const Icon(Icons.sell, color: Colors.white, size: 25),
        ),
      ),
    );
  }
}

class MapBackground extends StatelessWidget {
  const MapBackground({super.key});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _MapPainter(),
      child: const Center(
        child: Padding(
          padding: EdgeInsets.only(top: 170),
          child: Text(
            'REXBURG',
            style: TextStyle(
              color: Color(0xFF9EA79E),
              fontWeight: FontWeight.w800,
              letterSpacing: 4,
              fontSize: 18,
            ),
          ),
        ),
      ),
    );
  }
}

class _MapPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawColor(const Color(0xFFE9EFE7), BlendMode.src);

    final parkPaint = Paint()..color = const Color(0xFFD2E5CC);
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(size.width * .2, size.height * .62),
        width: size.width * .45,
        height: size.height * .28,
      ),
      parkPaint,
    );

    final blockPaint = Paint()..color = const Color(0xFFF4F1E9);
    const blocks = [
      Rect.fromLTWH(30, 130, 170, 105),
      Rect.fromLTWH(240, 115, 210, 125),
      Rect.fromLTWH(490, 140, 180, 100),
      Rect.fromLTWH(90, 300, 230, 110),
      Rect.fromLTWH(370, 300, 200, 120),
      Rect.fromLTWH(610, 305, 190, 100),
      Rect.fromLTWH(230, 485, 250, 115),
      Rect.fromLTWH(540, 500, 230, 120),
    ];
    for (final block in blocks) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(block, const Radius.circular(18)),
        blockPaint,
      );
    }

    final roadPaint = Paint()
      ..color = Colors.white
      ..strokeWidth = 16
      ..style = PaintingStyle.stroke;
    final roadEdge = Paint()
      ..color = const Color(0xFFD2D5D1)
      ..strokeWidth = 18
      ..style = PaintingStyle.stroke;

    final roads = [
      [Offset(0, size.height * .25), Offset(size.width, size.height * .31)],
      [Offset(0, size.height * .53), Offset(size.width, size.height * .48)],
      [Offset(size.width * .28, 0), Offset(size.width * .34, size.height)],
      [Offset(size.width * .68, 0), Offset(size.width * .62, size.height)],
    ];

    for (final road in roads) {
      canvas.drawLine(road[0], road[1], roadEdge);
      canvas.drawLine(road[0], road[1], roadPaint);
    }

    final smallRoad = Paint()
      ..color = const Color(0xFFFDFDFC)
      ..strokeWidth = 7;
    for (var i = 1; i < 7; i++) {
      final y = size.height * i / 7;
      canvas.drawLine(Offset(0, y), Offset(size.width, y + 18), smallRoad);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class SalesListScreen extends StatelessWidget {
  const SalesListScreen({super.key, required this.sales});

  final List<Sale> sales;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Nearby sales',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: [
          IconButton(
            onPressed: () {},
            icon: const Icon(Icons.tune),
            tooltip: 'Filters',
          ),
        ],
      ),
      body: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        itemCount: sales.length,
        separatorBuilder: (_, __) => const SizedBox(height: 12),
        itemBuilder: (context, index) {
          final sale = sales[index];
          return SaleCard(sale: sale, onTap: () => openSale(context, sale));
        },
      ),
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
      color: Colors.white,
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
                          child: Icon(
                            Icons.sell,
                            color: sale.color,
                            size: 34,
                          ),
                        )
                      : Image.network(
                          sale.photoUrls.first,
                          fit: BoxFit.cover,
                          webHtmlElementStrategy:
                              WebHtmlElementStrategy.prefer,
                          errorBuilder: (_, __, ___) => ColoredBox(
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
                    const SizedBox(height: 5),
                    Text(
                      sale.time,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      '${sale.distance} · ${sale.address}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Color(0xFF686572)),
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

class SaleDetailScreen extends StatelessWidget {
  const SaleDetailScreen({super.key, required this.sale});

  final Sale sale;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          sale.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Saved sales are coming soon.')),
            ),
            icon: const Icon(Icons.bookmark_border),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          Text(
            sale.title,
            style: const TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 18),
          DetailRow(icon: Icons.schedule, text: sale.time),
          const SizedBox(height: 12),
          DetailRow(
            icon: Icons.location_on_outlined,
            text: '${sale.address} · ${sale.distance}',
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
            onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Directions will use the real map later.'),
              ),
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
              itemBuilder: (context, index) => Image.network(
                widget.photoUrls[index],
                fit: BoxFit.cover,
                webHtmlElementStrategy: WebHtmlElementStrategy.prefer,
                errorBuilder: (_, error, __) {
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

class DetailRow extends StatelessWidget {
  const DetailRow({super.key, required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, color: Theme.of(context).colorScheme.primary),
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
  });

  final Future<void> Function(Sale, List<SelectedPhoto>) onSalePosted;

  @override
  State<PostSalePlaceholder> createState() => _PostSalePlaceholderState();
}

class _PostSalePlaceholderState extends State<PostSalePlaceholder> {
  final formKey = GlobalKey<FormState>();
  final titleController = TextEditingController();
  final addressController = TextEditingController();
  final descriptionController = TextEditingController();
  final customCategoryController = TextEditingController();
  final imagePicker = ImagePicker();
  final selectedPhotos = <SelectedPhoto>[];

  String saleType = 'Garage sale';
  bool posting = false;
  final selectedCategories = <String>{};
  final customCategories = <String>{};
  DateTime? startDate;
  TimeOfDay? startTime;
  DateTime? endDate;
  TimeOfDay? endTime;
  LatLng? selectedLocation;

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
  void dispose() {
    titleController.dispose();
    addressController.dispose();
    descriptionController.dispose();
    customCategoryController.dispose();
    super.dispose();
  }

  Future<void> pickDate({required bool isStart}) async {
    final initialDate = isStart
        ? (startDate ?? DateTime.now())
        : (endDate ?? startDate ?? DateTime.now());
    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked == null) return;

    setState(() {
      if (isStart) {
        startDate = picked;
        if (endDate != null && endDate!.isBefore(picked)) endDate = picked;
      } else {
        endDate = picked;
      }
    });
  }

  Future<void> pickTime({required bool isStart}) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: isStart
          ? (startTime ?? const TimeOfDay(hour: 8, minute: 0))
          : (endTime ?? const TimeOfDay(hour: 14, minute: 0)),
    );
    if (picked == null) return;

    setState(() {
      if (isStart) {
        startTime = picked;
      } else {
        endTime = picked;
      }
    });
  }

  String formatDate(DateTime? date) {
    if (date == null) return 'Choose date';
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${months[date.month - 1]} ${date.day}, ${date.year}';
  }

  String formatTime(TimeOfDay? time) {
    if (time == null) return 'Choose time';
    return time.format(context);
  }

  bool addCustomCategory() {
    final value = customCategoryController.text.trim();
    if (value.isEmpty) return false;

    if (customCategories.length >= 3) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('You can add up to 3 custom item tags.')),
      );
      return false;
    }

    final alreadyExists = categories.any(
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

    for (final file in acceptedFiles) {
      final bytes = await file.readAsBytes();
      if (bytes.lengthInBytes > 10 * 1024 * 1024) {
        oversizedCount++;
        continue;
      }
      additions.add(SelectedPhoto(file: file, bytes: bytes));
    }

    if (!mounted) return;
    setState(() => selectedPhotos.addAll(additions));

    if (files.length > remaining || oversizedCount > 0) {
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
    final files = await imagePicker.pickMultiImage(
      maxWidth: 1600,
      imageQuality: 82,
    );
    await addSelectedFiles(files);
  }

  Future<void> takePhoto() async {
    final file = await imagePicker.pickImage(
      source: ImageSource.camera,
      maxWidth: 1600,
      imageQuality: 82,
    );
    if (file != null) await addSelectedFiles([file]);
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
          initialLocation:
              selectedLocation ?? const LatLng(43.8260, -111.7897),
        ),
      ),
    );
    if (location != null) {
      setState(() => selectedLocation = location);
    }
  }

  void previewSale() {
    final formIsValid = formKey.currentState?.validate() ?? false;
    if (!formIsValid || startDate == null || startTime == null ||
        endDate == null || endTime == null ||
        (selectedCategories.isEmpty && customCategories.isEmpty) ||
        selectedLocation == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Finish the required fields before previewing.'),
        ),
      );
      return;
    }

    final startsAt = DateTime(
      startDate!.year,
      startDate!.month,
      startDate!.day,
      startTime!.hour,
      startTime!.minute,
    );
    final endsAt = DateTime(
      endDate!.year,
      endDate!.month,
      endDate!.day,
      endTime!.hour,
      endTime!.minute,
    );

    if (!endsAt.isAfter(startsAt)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('End time must be after the start time.')),
      );
      return;
    }

    if (!endsAt.isAfter(DateTime.now())) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('This sale has already ended. Choose a future end time.'),
        ),
      );
      return;
    }

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 4, 22, 22),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Sale preview',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 18),
                ClipRRect(
                  borderRadius: BorderRadius.circular(22),
                  child: SizedBox(
                    height: 150,
                    width: double.infinity,
                    child: selectedPhotos.isEmpty
                        ? const ColoredBox(
                            color: Color(0xFFEAE5FF),
                            child: Center(
                              child: Icon(
                                Icons.photo_camera_outlined,
                                size: 52,
                                color: Color(0xFF6C4CF1),
                              ),
                            ),
                          )
                        : Image.memory(
                            selectedPhotos.first.bytes,
                            fit: BoxFit.cover,
                          ),
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  titleController.text.trim(),
                  style: const TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  saleType,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 18),
                DetailRow(
                  icon: Icons.schedule,
                  text:
                      '${formatDate(startDate)} · ${formatTime(startTime)}–${formatTime(endTime)}',
                ),
                const SizedBox(height: 12),
                DetailRow(
                  icon: Icons.location_on_outlined,
                  text: addressController.text.trim(),
                ),
                const SizedBox(height: 18),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: {...selectedCategories, ...customCategories}
                      .map((category) => Chip(label: Text(category)))
                      .toList(),
                ),
                const SizedBox(height: 18),
                Text(
                  descriptionController.text.trim(),
                  style: const TextStyle(fontSize: 16, height: 1.5),
                ),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: () async {
                    if (posting) return;
                    setState(() => posting = true);

                    final title = titleController.text.trim();
                    final titleLength = title.length;
                    final startsAt = DateTime(
                      startDate!.year,
                      startDate!.month,
                      startDate!.day,
                      startTime!.hour,
                      startTime!.minute,
                    );
                    final endsAt = DateTime(
                      endDate!.year,
                      endDate!.month,
                      endDate!.day,
                      endTime!.hour,
                      endTime!.minute,
                    );
                    final newSale = Sale(
                      title: title,
                      address: addressController.text.trim(),
                      time:
                          '${formatDate(startDate)} · ${formatTime(startTime)}–${formatTime(endTime)}',
                      distance: 'New',
                      description: descriptionController.text.trim(),
                      categories: [
                        ...selectedCategories,
                        ...customCategories,
                      ],
                      color: const Color(0xFF6C4CF1),
                      pinAlignment: Alignment(
                        ((titleLength % 7) - 3) / 4,
                        ((titleLength % 5) - 2) / 3,
                      ),
                      type: saleType,
                      startsAt: startsAt,
                      endsAt: endsAt,
                      latitude: selectedLocation!.latitude,
                      longitude: selectedLocation!.longitude,
                    );

                    try {
                      ScaffoldMessenger.of(this.context).showSnackBar(
                        const SnackBar(content: Text('Uploading sale photos...')),
                      );
                      await widget.onSalePosted(
                        newSale,
                        List<SelectedPhoto>.unmodifiable(selectedPhotos),
                      );
                      if (!mounted) return;
                      Navigator.pop(context);
                      setState(() {
                        titleController.clear();
                        addressController.clear();
                        descriptionController.clear();
                        customCategoryController.clear();
                        saleType = 'Garage sale';
                        selectedCategories.clear();
                        customCategories.clear();
                        startDate = null;
                        startTime = null;
                        endDate = null;
                        endTime = null;
                        selectedLocation = null;
                        selectedPhotos.clear();
                        posting = false;
                      });
                      ScaffoldMessenger.of(this.context).showSnackBar(
                        const SnackBar(
                          content: Text('Sale posted successfully.'),
                        ),
                      );
                    } catch (error) {
                      debugPrint('Could not post sale: $error');
                      if (!mounted) return;
                      setState(() => posting = false);
                      ScaffoldMessenger.of(this.context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Could not post the sale. Please try again.',
                          ),
                        ),
                      );
                    }
                  },
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                  ),
                  child: const Text('Post sale'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Post a sale',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: Form(
        key: formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
          children: [
            const FormSectionTitle(
              title: 'Photos',
              subtitle: 'Show shoppers what they can expect.',
            ),
            InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: showPhotoPicker,
              child: Container(
                height: selectedPhotos.isEmpty ? 132 : 76,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xFFDCD8E5)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(
                      Icons.add_photo_alternate_outlined,
                      size: 34,
                      color: Color(0xFF6C4CF1),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      selectedPhotos.isEmpty
                          ? 'Add photos'
                          : 'Add more (${selectedPhotos.length}/5)',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
              ),
            ),
            if (selectedPhotos.isNotEmpty) ...[
              const SizedBox(height: 10),
              const Text(
                'Tap a photo to make it the main photo.',
                style: TextStyle(color: Color(0xFF686572)),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 100,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: selectedPhotos.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 10),
                  itemBuilder: (context, index) {
                    final photo = selectedPhotos[index];
                    return GestureDetector(
                      onTap: index == 0
                          ? null
                          : () => setState(() {
                                final selected = selectedPhotos.removeAt(index);
                                selectedPhotos.insert(0, selected);
                              }),
                      child: Container(
                        width: 100,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: index == 0
                                ? const Color(0xFF6C4CF1)
                                : Colors.transparent,
                            width: 3,
                          ),
                        ),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Padding(
                              padding: const EdgeInsets.all(2),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                child: Image.memory(
                                  photo.bytes,
                                  fit: BoxFit.cover,
                                ),
                              ),
                            ),
                            if (index == 0)
                              Align(
                                alignment: Alignment.bottomLeft,
                                child: Container(
                                  margin: const EdgeInsets.all(6),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xDD6C4CF1),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: const Text(
                                    'Main',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ),
                            Align(
                              alignment: Alignment.topRight,
                              child: Padding(
                                padding: const EdgeInsets.all(5),
                                child: IconButton.filled(
                                  onPressed: () => setState(
                                    () => selectedPhotos.removeAt(index),
                                  ),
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
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
            const FormSectionTitle(
              title: 'Sale details',
              subtitle: 'Give your sale a clear, simple title.',
            ),
            TextFormField(
              controller: titleController,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Sale title',
                hintText: 'Example: Huge moving sale',
                prefixIcon: Icon(Icons.sell_outlined),
                border: OutlineInputBorder(),
              ),
              validator: (value) {
                if (value == null || value.trim().length < 3) {
                  return 'Enter a sale title';
                }
                return null;
              },
            ),
            const SizedBox(height: 14),
            DropdownButtonFormField<String>(
              initialValue: saleType,
              decoration: const InputDecoration(
                labelText: 'Sale type',
                prefixIcon: Icon(Icons.storefront_outlined),
                border: OutlineInputBorder(),
              ),
              items: saleTypes
                  .map(
                    (type) => DropdownMenuItem(value: type, child: Text(type)),
                  )
                  .toList(),
              onChanged: (value) => setState(() => saleType = value!),
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: addressController,
              textCapitalization: TextCapitalization.words,
              keyboardType: TextInputType.streetAddress,
              decoration: const InputDecoration(
                labelText: 'Address',
                hintText: 'Street address, city, state',
                prefixIcon: Icon(Icons.location_on_outlined),
                border: OutlineInputBorder(),
              ),
              validator: (value) {
                if (value == null || value.trim().length < 6) {
                  return 'Enter the sale address';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: pickMapLocation,
              icon: Icon(
                selectedLocation == null
                    ? Icons.add_location_alt_outlined
                    : Icons.check_circle,
              ),
              label: Text(
                selectedLocation == null
                    ? 'Set exact map location'
                    : 'Map location selected',
              ),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
                alignment: Alignment.centerLeft,
              ),
            ),
            const FormSectionTitle(
              title: 'Date and time',
              subtitle: 'Listings will expire automatically after the end time.',
            ),
            DateTimePickerRow(
              label: 'Starts',
              dateText: formatDate(startDate),
              timeText: formatTime(startTime),
              onDateTap: () => pickDate(isStart: true),
              onTimeTap: () => pickTime(isStart: true),
            ),
            const SizedBox(height: 12),
            DateTimePickerRow(
              label: 'Ends',
              dateText: formatDate(endDate),
              timeText: formatTime(endTime),
              onDateTap: () => pickDate(isStart: false),
              onTimeTap: () => pickTime(isStart: false),
            ),
            const FormSectionTitle(
              title: 'Categories',
              subtitle: 'Choose at least one so shoppers can find it.',
            ),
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
                    },
                  );
                }),
                ...customCategories.map(
                  (category) => InputChip(
                    label: Text(category),
                    selected: true,
                    onDeleted: () => setState(
                      () => customCategories.remove(category),
                    ),
                  ),
                ),
                ActionChip(
                  avatar: const Icon(Icons.add, size: 18),
                  label: const Text('Add tag'),
                  onPressed: showCustomCategoryDialog,
                ),
              ],
            ),
            const FormSectionTitle(
              title: 'Description',
              subtitle: 'Mention the best items and any useful details.',
            ),
            TextFormField(
              controller: descriptionController,
              textCapitalization: TextCapitalization.sentences,
              minLines: 4,
              maxLines: 7,
              maxLength: 500,
              decoration: const InputDecoration(
                hintText: 'Tools, furniture, electronics, collectibles...',
                alignLabelWithHint: true,
                border: OutlineInputBorder(),
              ),
              validator: (value) {
                if (value == null || value.trim().length < 10) {
                  return 'Add a short description';
                }
                return null;
              },
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: previewSale,
              icon: const Icon(Icons.visibility_outlined),
              label: const Text('Preview sale'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(54),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class LocationPickerScreen extends StatefulWidget {
  const LocationPickerScreen({
    super.key,
    required this.initialLocation,
  });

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
              onTap: (location) =>
                  setState(() => selectedLocation = location),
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

class DateTimePickerRow extends StatelessWidget {
  const DateTimePickerRow({
    super.key,
    required this.label,
    required this.dateText,
    required this.timeText,
    required this.onDateTap,
    required this.onTimeTap,
  });

  final String label;
  final String dateText;
  final String timeText;
  final VoidCallback onDateTap;
  final VoidCallback onTimeTap;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 54,
          child: Text(label, style: const TextStyle(fontWeight: FontWeight.w800)),
        ),
        Expanded(
          flex: 3,
          child: OutlinedButton.icon(
            onPressed: onDateTap,
            icon: const Icon(Icons.calendar_today_outlined, size: 18),
            label: Text(dateText, overflow: TextOverflow.ellipsis),
            style: OutlinedButton.styleFrom(
              alignment: Alignment.centerLeft,
              minimumSize: const Size.fromHeight(50),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 2,
          child: OutlinedButton.icon(
            onPressed: onTimeTap,
            icon: const Icon(Icons.schedule, size: 18),
            label: Text(timeText, overflow: TextOverflow.ellipsis),
            style: OutlinedButton.styleFrom(
              alignment: Alignment.centerLeft,
              minimumSize: const Size.fromHeight(50),
            ),
          ),
        ),
      ],
    );
  }
}

void openSale(BuildContext context, Sale sale) {
  Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => SaleDetailScreen(sale: sale)),
  );
}
