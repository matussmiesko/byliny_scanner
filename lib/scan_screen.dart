import 'dart:async';
import 'dart:io';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  CameraController? _controller;
  bool _isCameraReady = false;

  // Nastavenia
  final TextEditingController _herbNameController = TextEditingController(text: 'Bylina1');
  final TextEditingController _intervalController = TextEditingController(text: '10');
  final TextEditingController _countController = TextEditingController(text: '5');
  String _selectedView = 'POH1';

  // Zoznam existujúcich priečinkov bylín
  List<String> _existingHerbs = [];

  // Stav časovača a fotenia
  Timer? _timer;
  bool _isScanning = false;
  bool _isTakingPhoto = false; // Zámok proti dvojitému foteniu
  int _secondsLeft = 0;
  int _photosTakenInSession = 0;
  int _targetPhotosInSession = 5;
  int _startIndexForSession = 1;
  int _intervalSeconds = 10;

  // Zoznam odfotených fotiek pre aktuálnu bylinu a pohľad
  List<File> _currentPhotos = [];

  @override
  void initState() {
    super.initState();
    _initCamera();
    _loadExistingHerbs();
    _loadPhotos();
  }

  Future<void> _initCamera() async {
    final availableCams = await availableCameras();
    if (availableCams.isEmpty) return;

    final backCamera = availableCams.firstWhere(
      (c) => c.lensDirection == CameraLensDirection.back,
      orElse: () => availableCams.first,
    );

    _controller = CameraController(backCamera, ResolutionPreset.high, enableAudio: false);
    await _controller!.initialize();
    if (!mounted) return;
    setState(() {
      _isCameraReady = true;
    });
  }

  String _getCurrentHerbName() {
    return _herbNameController.text.trim().isEmpty
        ? 'Bylina1'
        : _herbNameController.text.trim();
  }

  String _getViewLabel(String code) {
    switch (code) {
      case 'POH1':
        return 'Pohľad 1 (z boku)';
      case 'POH2':
        return 'Pohľad 2 (zo spodu)';
      case 'POH3':
        return 'Pohľad 3 (zvrchu)';
      default:
        return code;
    }
  }

  // Načítanie všetkých existujúcich priečinkov bylín z Herbar/
  Future<void> _loadExistingHerbs() async {
    final appDir = await getApplicationDocumentsDirectory();
    final herbarDir = Directory('${appDir.path}/Herbar');

    if (!await herbarDir.exists()) {
      if (!mounted) return;
      setState(() {
        _existingHerbs = [];
      });
      return;
    }

    final dirs = herbarDir
        .listSync()
        .whereType<Directory>()
        .map((d) => d.path.split('/').last)
        .toList()
      ..sort();

    if (!mounted) return;
    setState(() {
      _existingHerbs = dirs;
    });
  }

  // Načítanie existujúcich fotiek z priečinka Herbar/<Bylina>/<Pohľad>/
  Future<void> _loadPhotos() async {
    final herbName = _getCurrentHerbName();
    final appDir = await getApplicationDocumentsDirectory();
    final viewDir = Directory('${appDir.path}/Herbar/$herbName/${_getViewLabel(_selectedView)}');

    if (!await viewDir.exists()) {
      if (!mounted) return;
      setState(() {
        _currentPhotos = [];
      });
      return;
    }

    final files = viewDir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.jpg'))
        .toList();

    // Zoradenie podľa čísla za podčiarkovníkom (POH1_1, POH1_2, ...)
    files.sort((a, b) {
      final numA = int.tryParse(a.path.split('_').last.replaceAll('.jpg', '')) ?? 0;
      final numB = int.tryParse(b.path.split('_').last.replaceAll('.jpg', '')) ?? 0;
      return numA.compareTo(numB);
    });

    if (!mounted) return;
    setState(() {
      _currentPhotos = files;
    });
  }

  // Zistenie ďalšieho voľného čísla fotky (append, nie prepisovanie)
  Future<int> _getNextPhotoIndex(String herbName) async {
    final appDir = await getApplicationDocumentsDirectory();
    final viewDir = Directory('${appDir.path}/Herbar/$herbName/${_getViewLabel(_selectedView)}');

    if (!await viewDir.exists()) return 1;

    final files = viewDir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.jpg'));

    int maxIndex = 0;
    for (final file in files) {
      final fileName = file.path.split('/').last;
      final numberPart = fileName.split('_').last.replaceAll('.jpg', '');
      final parsed = int.tryParse(numberPart) ?? 0;
      if (parsed > maxIndex) {
        maxIndex = parsed;
      }
    }
    return maxIndex + 1;
  }

  // Otvorenie aplikácie Files (Súbory) na iOS priamo v priečinku byliny
  Future<void> _openInFilesApp() async {
    final herbName = _getCurrentHerbName();
    final appDir = await getApplicationDocumentsDirectory();
    final targetDir = Directory('${appDir.path}/Herbar/$herbName/${_getViewLabel(_selectedView)}');

    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }

    final uri = Uri.parse('shareddocuments://${Uri.encodeFull(targetDir.path)}');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Nepodarilo sa otvoriť aplikáciu Súbory (Files).'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  // Spustenie automatického skenovania v intervale (pridáva fotky za existujúce)
  Future<void> _startScanning() async {
    if (!_isCameraReady || _isScanning) return;

    final herbName = _getCurrentHerbName();
    _intervalSeconds = int.tryParse(_intervalController.text) ?? 10;
    _targetPhotosInSession = int.tryParse(_countController.text) ?? 5;

    if (_intervalSeconds < 1) _intervalSeconds = 1;
    if (_targetPhotosInSession < 1) _targetPhotosInSession = 1;

    _startIndexForSession = await _getNextPhotoIndex(herbName);

    _timer?.cancel();
    if (!mounted) return;
    setState(() {
      _isScanning = true;
      _isTakingPhoto = false;
      _photosTakenInSession = 0;
      _secondsLeft = _intervalSeconds;
    });

    // Odpočítavanie po 1 sekunde
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) async {
      if (_isTakingPhoto) return;

      if (_secondsLeft > 1) {
        setState(() {
          _secondsLeft--;
        });
      } else {
        _isTakingPhoto = true;
        final nextSessionCount = _photosTakenInSession + 1;
        final fileIndex = _startIndexForSession + _photosTakenInSession;

        await _takeAndSavePhoto(herbName, fileIndex);

        if (!mounted || !_isScanning) {
          _isTakingPhoto = false;
          return;
        }

        await _loadExistingHerbs();
        await _loadPhotos();

        if (nextSessionCount >= _targetPhotosInSession) {
          _isTakingPhoto = false;
          _stopScanning(completed: true);
        } else {
          setState(() {
            _photosTakenInSession = nextSessionCount;
            _secondsLeft = _intervalSeconds;
          });
          _isTakingPhoto = false;
        }
      }
    });
  }

  // Uloženie fotky ako Herbar/Bylina1/Pohľad 1 (z boku)/POH1_6.jpg
  Future<void> _takeAndSavePhoto(String herbName, int index) async {
    if (_controller == null || !_controller!.value.isInitialized) return;
    if (_controller!.value.isTakingPicture) return;

    try {
      final XFile rawPhoto = await _controller!.takePicture();
      final appDir = await getApplicationDocumentsDirectory();
      final herbDir = Directory('${appDir.path}/Herbar/$herbName/${_getViewLabel(_selectedView)}');

      if (!await herbDir.exists()) {
        await herbDir.create(recursive: true);
      }

      final fileName = '${_selectedView}_$index.jpg';
      final savedPath = '${herbDir.path}/$fileName';
      await File(rawPhoto.path).copy(savedPath);
    } catch (e) {
      debugPrint('Chyba pri ukladaní fotky: $e');
    }
  }

  // Prefotenie a nahradenie jednej konkrétnej fotky
  Future<void> _retakeSinglePhoto(File oldFile) async {
    if (!_isCameraReady || _controller == null || !_controller!.value.isInitialized) return;
    if (_isScanning || _isTakingPhoto || _controller!.value.isTakingPicture) return;

    setState(() {
      _isTakingPhoto = true;
    });

    try {
      final XFile rawPhoto = await _controller!.takePicture();
      await File(rawPhoto.path).copy(oldFile.path);
      await FileImage(oldFile).evict();
      await _loadPhotos();

      if (mounted) {
        final fileName = oldFile.path.split('/').last;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Fotka $fileName bola nahradená novou.'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      debugPrint('Chyba pri nahrádzaní fotky: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isTakingPhoto = false;
        });
      }
    }
  }

  // Vymazanie jednej konkrétnej fotky
  Future<void> _deleteSinglePhoto(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
      await FileImage(file).evict();
      await _loadPhotos();

      if (mounted) {
        final fileName = file.path.split('/').last;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Fotka $fileName bola vymazaná.'),
            backgroundColor: Colors.orange,
          ),
        );
      }
    } catch (e) {
      debugPrint('Chyba pri mazaní fotky: $e');
    }
  }

  // Zobrazenie detailu fotky s možnosťami Vymazať / Prefotiť
  void _showPhotoDialog(File file) {
    final fileName = file.path.split('/').last;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(fileName),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.file(
                file,
                key: ValueKey('${file.path}_${DateTime.now().millisecondsSinceEpoch}'),
                fit: BoxFit.contain,
                height: 300,
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Chceš túto fotku vymazať alebo ju rovno nahradiť novým záberom z kamery?',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Zavrieť'),
          ),
          TextButton.icon(
            onPressed: () {
              Navigator.of(ctx).pop();
              _deleteSinglePhoto(file);
            },
            icon: const Icon(Icons.delete, color: Colors.red),
            label: const Text('Vymazať', style: TextStyle(color: Colors.red)),
          ),
          ElevatedButton.icon(
            onPressed: () {
              Navigator.of(ctx).pop();
              _retakeSinglePhoto(file);
            },
            icon: const Icon(Icons.camera_alt),
            label: const Text('Prefotiť'),
          ),
        ],
      ),
    );
  }

  // Zastavenie / Cancel skenovania
  void _stopScanning({bool completed = false}) {
    _timer?.cancel();
    _isTakingPhoto = false;
    setState(() {
      _isScanning = false;
      if (completed) {
        _photosTakenInSession = _targetPhotosInSession;
      }
      _secondsLeft = 0;
    });

    if (completed && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Hotovo! Pridaných $_targetPhotosInSession fotiek pre ${_getViewLabel(_selectedView)}.',
          ),
          backgroundColor: Colors.green,
        ),
      );
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller?.dispose();
    _herbNameController.dispose();
    _intervalController.dispose();
    _countController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final progressValue = _targetPhotosInSession > 0
        ? _photosTakenInSession / _targetPhotosInSession
        : 0.0;

    return Scaffold(
      // 1. Názov aplikácie hore v AppBare
      appBar: AppBar(title: const Text('Byliny Scanner')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Náhľad kamery + odpočítavanie
            Container(
              height: 260,
              decoration: BoxDecoration(
                color: Colors.black,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.grey.shade800, width: 2),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (_isCameraReady && _controller != null)
                    SizedBox.expand(child: CameraPreview(_controller!))
                  else
                    const Text('Načítavam kameru...', style: TextStyle(color: Colors.grey)),
                  if (_isScanning || _isTakingPhoto)
                    Container(
                      color: Colors.black45,
                      alignment: Alignment.center,
                      child: Text(
                        _isTakingPhoto ? '📸' : '$_secondsLeft',
                        style: const TextStyle(
                          fontSize: 68,
                          fontWeight: FontWeight.bold,
                          color: Colors.greenAccent,
                        ),
                      ),
                    ),
                ],
              ),
            ),

            // 6. Progress indikátor pod kamerou - viditeľný IBA počas fotenia
            if (_isScanning) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.grey.shade900,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  children: [
                    Text(
                      'Skenujem ${_getViewLabel(_selectedView)}: $_photosTakenInSession / $_targetPhotosInSession',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: Colors.lightBlueAccent,
                      ),
                    ),
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                      value: progressValue,
                      backgroundColor: Colors.grey.shade700,
                      color: Colors.greenAccent,
                      minHeight: 8,
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),

            // 7. Názov byliny s možnosťou napísať nový ALEBO vybrať z existujúcich
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _herbNameController,
                    enabled: !_isScanning,
                    onChanged: (_) => _loadPhotos(),
                    decoration: const InputDecoration(
                      labelText: 'Názov byliny (priečinok)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                PopupMenuButton<String>(
                  enabled: !_isScanning,
                  icon: const Icon(Icons.folder_open),
                  tooltip: 'Vybrať existujúcu bylinu',
                  onSelected: (selectedHerb) {
                    _herbNameController.text = selectedHerb;
                    _loadPhotos();
                  },
                  itemBuilder: (context) {
                    if (_existingHerbs.isEmpty) {
                      return const [
                        PopupMenuItem<String>(
                          enabled: false,
                          child: Text('Zatiaľ žiadne uložené byliny'),
                        ),
                      ];
                    }
                    return _existingHerbs
                        .map(
                          (herb) => PopupMenuItem<String>(
                            value: herb,
                            child: Text(herb),
                          ),
                        )
                        .toList();
                  },
                ),
              ],
            ),
            const SizedBox(height: 12),

            // 3. & 4. Celé názvy všetkých pohľadov + „Pohľad 2 (zo spodu)“
            DropdownButtonFormField<String>(
              initialValue: _selectedView,
              decoration: const InputDecoration(
                labelText: 'Uhol pohľadu',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(value: 'POH1', child: Text('Pohľad 1 (z boku)')),
                DropdownMenuItem(value: 'POH2', child: Text('Pohľad 2 (zo spodu)')),
                DropdownMenuItem(value: 'POH3', child: Text('Pohľad 3 (zvrchu)')),
              ],
              onChanged: _isScanning
                  ? null
                  : (val) {
                      if (val != null) {
                        setState(() => _selectedView = val);
                        _loadPhotos();
                      }
                    },
            ),
            const SizedBox(height: 12),

            // 5. Interval a „Počet fotiek spolu“
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _intervalController,
                    enabled: !_isScanning,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Interval (sek)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _countController,
                    enabled: !_isScanning,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Počet fotiek spolu',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Tlačidlá ŠTART / STOP (CANCEL)
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: _isScanning ? null : _startScanning,
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('ŠTART', style: TextStyle(fontWeight: FontWeight.bold)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.green,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: _isScanning ? () => _stopScanning(completed: false) : null,
                    icon: const Icon(Icons.stop),
                    label: const Text('STOP / CANCEL', style: TextStyle(fontWeight: FontWeight.bold)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.red,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),

            // Galéria odfotených fotiek pre aktuálnu bylinu a pohľad
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    'Fotky v ${_getCurrentHerbName()}/${_getViewLabel(_selectedView)} (${_currentPhotos.length})',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  onPressed: () {
                    _loadExistingHerbs();
                    _loadPhotos();
                  },
                  icon: const Icon(Icons.refresh),
                  tooltip: 'Obnoviť zoznam fotiek',
                ),
              ],
            ),
            const SizedBox(height: 8),

            if (_currentPhotos.isEmpty)
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.grey.shade800),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Text(
                  'Zatiaľ tu nie sú žiadne fotky pre tento pohľad.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.grey),
                ),
              )
            else
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  crossAxisSpacing: 8,
                  mainAxisSpacing: 8,
                ),
                itemCount: _currentPhotos.length,
                itemBuilder: (context, index) {
                  final file = _currentPhotos[index];
                  final fileName = file.path.split('/').last;
                  return GestureDetector(
                    onTap: _isScanning ? null : () => _showPhotoDialog(file),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Image.file(
                            file,
                            key: ValueKey(
                              '${file.path}_${file.lastModifiedSync().millisecondsSinceEpoch}',
                            ),
                            fit: BoxFit.cover,
                          ),
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: Container(
                              color: Colors.black54,
                              padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 4),
                              child: Text(
                                fileName,
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.white, fontSize: 10),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),

            const SizedBox(height: 16),

            // 8. Tlačidlo na otvorenie priečinka v aplikácii Súbory (Files)
            OutlinedButton.icon(
              onPressed: _openInFilesApp,
              icon: const Icon(Icons.folder),
              label: const Text('Otvoriť v Súboroch (Files)'),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
