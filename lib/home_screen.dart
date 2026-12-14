import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'scan_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<Directory> _herbFolders = [];

  @override
  void initState() {
    super.initState();
    _loadScannedHerbs();
  }

  // Načíta priečinky naskenovaných bylín z pamäte telefónu
  Future<void> _loadScannedHerbs() async {
    final appDir = await getApplicationDocumentsDirectory();
    final herbarDir = Directory('${appDir.path}/Herbar');

    if (await herbarDir.exists()) {
      final entities = herbarDir.listSync();
      setState(() {
        _herbFolders = entities.whereType<Directory>().toList();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('🌿 Herbár 3D Scanner'),
        centerTitle: true,
      ),
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Hlavné tlačidlo NOVÝ SCAN podľa nákresu na tabuli
            ElevatedButton.icon(
              onPressed: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(builder: (context) => const ScanScreen()),
                );
                // Po návrate zo skenovania obnoví zoznam bylín
                _loadScannedHerbs();
              },
              icon: const Icon(Icons.add_a_photo, size: 26),
              label: const Text(
                'NOVÝ SCAN',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.green,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            const SizedBox(height: 24),
            const Text(
              'Naskenované byliny:',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            // Zoznam priečinkov uložených bylín
            Expanded(
              child: _herbFolders.isEmpty
                  ? const Center(
                      child: Text(
                        'Zatiaľ nemáš žiadne skeny.\nKlikni na NOVÝ SCAN.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.grey, fontSize: 16),
                      ),
                    )
                  : ListView.builder(
                      itemCount: _herbFolders.length,
                      itemBuilder: (context, index) {
                        final folder = _herbFolders[index];
                        final folderName = folder.path.split(Platform.pathSeparator).last;
                        final filesCount = folder.listSync().whereType<File>().length;

                        return Card(
                          margin: const EdgeInsets.only(bottom: 10),
                          child: ListTile(
                            leading: const Icon(Icons.folder, color: Colors.green, size: 32),
                            title: Text(
                              folderName,
                              style: const TextStyle(fontWeight: FontWeight.bold),
                            ),
                            subtitle: Text('Počet fotiek: $filesCount'),
                            trailing: const Icon(Icons.chevron_right),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}