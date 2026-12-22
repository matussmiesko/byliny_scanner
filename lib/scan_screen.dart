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

  @override
  void initState() {
    super.initState();
    _initCamera();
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

  // Spustenie automatického skenovania v intervale
  void _startScanning() {
    if (!_isCameraReady || _isScanning) return;

    final herbName = _herbNameController.text.trim().isEmpty
        ? 'Bylina1'
        : _herbNameController.text.trim();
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

  // Uloženie fotky ako Herbar/Bylina1/POH1_1.jpg
  Future<void> _takeAndSavePhoto(String herbName, int index) async {
    if (_controller == null || !_controller!.value.isInitialized) return;
    if (_controller!.value.isTakingPicture) return;

    try {
      final XFile rawPhoto = await _controller!.takePicture();
      final appDir = await getApplicationDocumentsDirectory();
      final herbDir = Directory('${appDir.path}/Herbar/$herbName');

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
                  if (_isScanning)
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
                      if (val != null) setState(() => _selectedView = val);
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
          ],
        ),
      ),
    );
  }
}
