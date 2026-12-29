import 'dart:async';
import 'dart:io';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  CameraController? _controller;
  bool _isCameraReady = false;

  // Nastavenia podľa tabule
  final TextEditingController _herbNameController = TextEditingController(text: 'Bylina1');
  final TextEditingController _intervalController = TextEditingController(text: '10');
  final TextEditingController _countController = TextEditingController(text: '5');
  String _selectedView = 'POH1';

  // Stav časovača a fotenia
  Timer? _timer;
  bool _isScanning = false;
  bool _isTakingPhoto = false; // Zámok proti dvojitému foteniu
  int _secondsLeft = 0;
  int _photosTaken = 0;
  int _targetPhotos = 5;
  int _intervalSeconds = 10;

  // Zoznam odfotených fotiek pre aktuálnu bylinu a pohľad
  List<File> _currentPhotos = [];

  @override
  void initState() {
    super.initState();
    _initCamera();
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

  // Načítanie existujúcich fotiek z priečinka Herbar/<Bylina>/<POH>/
  Future<void> _loadPhotos() async {
    final herbName = _getCurrentHerbName();
    final appDir = await getApplicationDocumentsDirectory();
    final viewDir = Directory('${appDir.path}/Herbar/$herbName/$_selectedView');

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

  // Spustenie automatického skenovania v intervale
  void _startScanning() {
    if (!_isCameraReady || _isScanning) return;

    final herbName = _getCurrentHerbName();
    _intervalSeconds = int.tryParse(_intervalController.text) ?? 10;
    _targetPhotos = int.tryParse(_countController.text) ?? 5;

    if (_intervalSeconds < 1) _intervalSeconds = 1;
    if (_targetPhotos < 1) _targetPhotos = 1;

    _timer?.cancel();
    setState(() {
      _isScanning = true;
      _isTakingPhoto = false;
      _photosTaken = 0;
      _secondsLeft = _intervalSeconds;
    });

    // Odpočítavanie po 1 sekunde
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) async {
      // Ak sa práve fotí/ukladá, tento tik preskočíme
      if (_isTakingPhoto) return;

      if (_secondsLeft > 1) {
        setState(() {
          _secondsLeft--;
        });
      } else {
        _isTakingPhoto = true;
        final currentPhotoIndex = _photosTaken + 1;

        await _takeAndSavePhoto(herbName, currentPhotoIndex);

        if (!mounted || !_isScanning) {
          _isTakingPhoto = false;
          return;
        }

        await _loadPhotos();

        if (currentPhotoIndex >= _targetPhotos) {
          _isTakingPhoto = false;
          _stopScanning(completed: true);
        } else {
          setState(() {
            _photosTaken = currentPhotoIndex;
            _secondsLeft = _intervalSeconds;
          });
          _isTakingPhoto = false;
        }
      }
    });
  }

  // Uloženie fotky ako Herbar/Bylina1/POH1/POH1_1.jpg
  Future<void> _takeAndSavePhoto(String herbName, int index) async {
    if (_controller == null || !_controller!.value.isInitialized) return;
    if (_controller!.value.isTakingPicture) return;

    try {
      final XFile rawPhoto = await _controller!.takePicture();
      final appDir = await getApplicationDocumentsDirectory();
      final herbDir = Directory('${appDir.path}/Herbar/$herbName/$_selectedView');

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
      // Vyčistí cache obrázka, aby sa v náhľade okamžite zobrazila nová fotka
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
        _photosTaken = _targetPhotos;
      }
      _secondsLeft = 0;
    });

    if (completed && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Hotovo! Uložených $_targetPhotos fotiek pre $_selectedView.'),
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
    return Scaffold(
      appBar: AppBar(title: const Text('Nový Scan')),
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
            const SizedBox(height: 16),

            // Názov byliny
            TextField(
              controller: _herbNameController,
              enabled: !_isScanning,
              onChanged: (_) => _loadPhotos(),
              decoration: const InputDecoration(
                labelText: 'Názov byliny (priečinok)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),

            // Výber pohľadu POH1 / POH2 / POH3
            DropdownButtonFormField<String>(
              initialValue: _selectedView,
              decoration: const InputDecoration(
                labelText: 'Uhol pohľadu (POH)',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(value: 'POH1', child: Text('POH1 (Z boku)')),
                DropdownMenuItem(value: 'POH2', child: Text('POH2 (Pod uhlom)')),
                DropdownMenuItem(value: 'POH3', child: Text('POH3 (Zvrchu)')),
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

            // Interval a počet fotiek vedľa seba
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
                      labelText: 'Počet fotiek',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Stavový ukazovateľ
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.grey.shade900,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                _isScanning
                    ? 'Skenujem $_selectedView: $_photosTaken / $_targetPhotos fotiek'
                    : 'Pripravené ($_photosTaken / $_targetPhotos)',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: Colors.lightBlueAccent,
                ),
              ),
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
                Text(
                  'Fotky v ${_getCurrentHerbName()}/$_selectedView (${_currentPhotos.length})',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                IconButton(
                  onPressed: _loadPhotos,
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
                            key: ValueKey('${file.path}_${file.lastModifiedSync().millisecondsSinceEpoch}'),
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
          ],
        ),
      ),
    );
  }
}
