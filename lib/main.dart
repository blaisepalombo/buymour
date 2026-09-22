import 'package:flutter/material.dart';

void main() {
  runApp(const BuymourApp());
}

class BuymourApp extends StatelessWidget {
  const BuymourApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Buymour',
      debugShowCheckedModeBanner: false,
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int selectedIndex = 0;

  final screens = const [
    Center(child: Text('Map Screen')),
    Center(child: Text('Sales List')),
    Center(child: Text('Post a Sale')),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Buymour')),
      body: screens[selectedIndex],
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: selectedIndex,
        onTap: (index) {
          setState(() {
            selectedIndex = index;
          });
        },
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.map), label: 'Map'),
          BottomNavigationBarItem(icon: Icon(Icons.list), label: 'Sales'),
          BottomNavigationBarItem(icon: Icon(Icons.add_circle), label: 'Post'),
        ],
      ),
    );
  }
}
