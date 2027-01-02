import 'dart:async';
import 'dart:io';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

class GoogleAuthClient extends http.BaseClient {
  final Map<String, String> _headers;
  final http.Client _client = http.Client();

  GoogleAuthClient(this._headers);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    return _client.send(request..headers.addAll(_headers));
  }
}

class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  // Univerzálny preset zhodný s Pybricks kódom pre LEGO scanner
  static const int _presetIntervalSeconds = 5;
  static const int _presetPhotosCount = 24;

  // Google Sign-In pre Drive
  final GoogleSignIn _googleSignIn = GoogleSignIn(
    scopes: [drive.DriveApi.driveFileScope],
  );
  bool _isUploadingToDrive = false;

  CameraController? _controller;
  bool _isCameraReady = false;

  // Jazyk (false = SK, true = EN)
  bool _isEnglish = false;

  // Zoom
  double _currentZoom = 1.0;
  double _minZoom = 1.0;
  double _maxZoom = 1.0;
  double _baseZoom = 1.0;

  // Nastavenia
  final TextEditingController _herbNameController = TextEditingController(text: 'Bylina1');
  final TextEditingController _delayController = TextEditingController(text: '10');
  String _selectedView = 'POH1';

  // Zoznam existujúcich priečinkov bylín
  List<String> _existingHerbs = [];

  // Stav časovača a fotenia
  Timer? _timer;
  bool _isScanning = false;
  bool _isInitialDelay = false;
  bool _isTakingPhoto = false;
  int _secondsLeft = 0;
  int _photosTakenInSession = 0;
  int _startIndexForSession = 1;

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
    _minZoom = await _controller!.getMinZoomLevel();
    _maxZoom = await _controller!.getMaxZoomLevel();
    _currentZoom = _minZoom;

    if (!mounted) return;
    setState(() {
      _isCameraReady = true;
    });
  }

  Future<void> _setZoom(double zoom) async {
    if (_controller == null || !_controller!.value.isInitialized) return;
    final clamped = zoom.clamp(_minZoom, _maxZoom);
    await _controller!.setZoomLevel(clamped);
    if (!mounted) return;
    setState(() {
      _currentZoom = clamped;
    });
  }

  String _getCurrentHerbName() {
    return _herbNameController.text.trim().isEmpty
        ? 'Bylina1'
        : _herbNameController.text.trim();
  }

  String _getViewLabel(String code) {
    if (_isEnglish) {
      switch (code) {
        case 'POH1':
          return 'View 1 (side)';
        case 'POH2':
          return 'View 2 (bottom)';
        case 'POH3':
          return 'View 3 (top)';
        default:
          return code;
      }
    }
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

  String _getFolderLabel(String code) {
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

  Future<void> _loadExistingHerbs() async {
    final appDir = await getApplicationDocumentsDirectory();
    final herbarDir = Directory('${appDir.path}/Herbar');

    if (!await herbarDir.exists()) {
      if (!mounted) return;
      setState(() => _existingHerbs = []);
      return;
    }

    final dirs = herbarDir
        .listSync()
        .whereType<Directory>()
        .map((d) => d.path.split('/').last)
        .toList()
      ..sort();

    if (!mounted) return;
    setState(() => _existingHerbs = dirs);
  }

  Future<void> _loadPhotos() async {
    final herbName = _getCurrentHerbName();
    final appDir = await getApplicationDocumentsDirectory();
    final viewDir = Directory('${appDir.path}/Herbar/$herbName/${_getFolderLabel(_selectedView)}');

    if (!await viewDir.exists()) {
      if (!mounted) return;
      setState(() => _currentPhotos = []);
      return;
    }

    final files = viewDir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.jpg'))
        .toList();

    files.sort((a, b) {
      final numA = int.tryParse(a.path.split('_').last.replaceAll('.jpg', '')) ?? 0;
      final numB = int.tryParse(b.path.split('_').last.replaceAll('.jpg', '')) ?? 0;
      return numA.compareTo(numB);
    });

    if (!mounted) return;
    setState(() => _currentPhotos = files);
  }

  Future<int> _getNextPhotoIndex(String herbName) async {
    final appDir = await getApplicationDocumentsDirectory();
    final viewDir = Directory('${appDir.path}/Herbar/$herbName/${_getFolderLabel(_selectedView)}');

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
      if (parsed > maxIndex) maxIndex = parsed;
    }
    return maxIndex + 1;
  }

  Future<String> _getOrCreateFolder(
    drive.DriveApi driveApi,
    String name, {
    String? parentId,
  }) async {
    final query = parentId == null
        ? "mimeType = 'application/vnd.google-apps.folder' and name = '$name' and trashed = false"
        : "mimeType = 'application/vnd.google-apps.folder' and name = '$name' and '$parentId' in parents and trashed = false";
    final result = await driveApi.files.list(q: query, spaces: 'drive', $fields: 'files(id, name)');
    if (result.files != null && result.files!.isNotEmpty) {
      return result.files!.first.id!;
    }
    final folder = drive.File()
      ..name = name
      ..mimeType = 'application/vnd.google-apps.folder';
    if (parentId != null) {
      folder.parents = [parentId];
    }
    final created = await driveApi.files.create(folder, $fields: 'id');
    return created.id!;
  }

  Future<void> _uploadCurrentPhotosToDrive() async {
    if (_isUploadingToDrive) return;
    if (_currentPhotos.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_isEnglish
              ? 'No photos to upload in this view.'
              : 'V tomto pohľade nie sú žiadne fotky na nahratie.'),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }

    setState(() => _isUploadingToDrive = true);

    try {
      final account = await _googleSignIn.signInSilently() ?? await _googleSignIn.signIn();
      if (account == null) {
        setState(() => _isUploadingToDrive = false);
        return;
      }

      final authHeaders = await account.authHeaders;
      final client = GoogleAuthClient(authHeaders);
      final driveApi = drive.DriveApi(client);

      final herbName = _getCurrentHerbName();
      final viewFolderName = _getFolderLabel(_selectedView);

      final rootId = await _getOrCreateFolder(driveApi, 'Flora 360°');
      final herbId = await _getOrCreateFolder(driveApi, herbName, parentId: rootId);
      final viewId = await _getOrCreateFolder(driveApi, viewFolderName, parentId: herbId);

      // Zistíme už nahrané súbory, aby sme ich neduplikovali
      final existing = await driveApi.files.list(
        q: "'$viewId' in parents and trashed = false",
        $fields: 'files(name)',
      );
      final existingNames = (existing.files ?? []).map((f) => f.name).toSet();

      int uploadedCount = 0;
      for (final file in _currentPhotos) {
        final fileName = file.path.split('/').last;
        if (existingNames.contains(fileName)) continue;

        final driveFile = drive.File()
          ..name = fileName
          ..parents = [viewId];
        final media = drive.Media(file.openRead(), await file.length());
        await driveApi.files.create(driveFile, uploadMedia: media);
        uploadedCount++;
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_isEnglish
                ? 'Uploaded $uploadedCount new photo(s) to Google Drive!'
                : 'Nahraných $uploadedCount nových fotiek na Google Drive!'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_isEnglish
                ? 'Drive upload error: $e'
                : 'Chyba pri nahrávaní na Drive: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isUploadingToDrive = false);
    }
  }

  Future<void> _openInFilesApp() async {
    final herbName = _getCurrentHerbName();
    final appDir = await getApplicationDocumentsDirectory();
    final targetDir = Directory('${appDir.path}/Herbar/$herbName/${_getFolderLabel(_selectedView)}');

    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }

    final uri = Uri.parse('shareddocuments://${Uri.encodeFull(targetDir.path)}');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_isEnglish
              ? 'Could not open Files app.'
              : 'Nepodarilo sa otvoriť aplikáciu Súbory (Files).'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Future<void> _startScanning() async {
    if (!_isCameraReady || _isScanning) return;

    final herbName = _getCurrentHerbName();
    final initialDelay = int.tryParse(_delayController.text) ?? 10;
    _startIndexForSession = await _getNextPhotoIndex(herbName);

    _timer?.cancel();
    if (!mounted) return;
    setState(() {
      _isScanning = true;
      _isInitialDelay = initialDelay > 0;
      _isTakingPhoto = false;
      _photosTakenInSession = 0;
      _secondsLeft = initialDelay > 0 ? initialDelay : _presetIntervalSeconds;
    });

    _timer = Timer.periodic(const Duration(seconds: 1), (timer) async {
      if (_isTakingPhoto) return;

      if (_secondsLeft > 1) {
        setState(() => _secondsLeft--);
      } else {
        if (_isInitialDelay) {
          setState(() {
            _isInitialDelay = false;
            _secondsLeft = _presetIntervalSeconds;
          });
          return;
        }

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

        if (nextSessionCount >= _presetPhotosCount) {
          _isTakingPhoto = false;
          _stopScanning(completed: true);
        } else {
          setState(() {
            _photosTakenInSession = nextSessionCount;
            _secondsLeft = _presetIntervalSeconds;
          });
          _isTakingPhoto = false;
        }
      }
    });
  }

  Future<void> _takeAndSavePhoto(String herbName, int index) async {
    if (_controller == null || !_controller!.value.isInitialized) return;
    if (_controller!.value.isTakingPicture) return;

    try {
      final XFile rawPhoto = await _controller!.takePicture();
      final appDir = await getApplicationDocumentsDirectory();
      final herbDir = Directory('${appDir.path}/Herbar/$herbName/${_getFolderLabel(_selectedView)}');

      if (!await herbDir.exists()) {
        await herbDir.create(recursive: true);
      }

      final fileName = '${_selectedView}_$index.jpg';
      final savedPath = '${herbDir.path}/$fileName';
      await File(rawPhoto.path).copy(savedPath);
    } catch (e) {
      debugPrint('Error saving photo: $e');
    }
  }

  Future<void> _retakeSinglePhoto(File oldFile) async {
    if (!_isCameraReady || _controller == null || !_controller!.value.isInitialized) return;
    if (_isScanning || _isTakingPhoto || _controller!.value.isTakingPicture) return;

    setState(() => _isTakingPhoto = true);

    try {
      final XFile rawPhoto = await _controller!.takePicture();
      await File(rawPhoto.path).copy(oldFile.path);
      await FileImage(oldFile).evict();
      await _loadPhotos();

      if (mounted) {
        final fileName = oldFile.path.split('/').last;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_isEnglish
                ? 'Photo $fileName replaced.'
                : 'Fotka $fileName bola nahradená novou.'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      debugPrint('Error replacing photo: $e');
    } finally {
      if (mounted) setState(() => _isTakingPhoto = false);
    }
  }

  Future<void> _deleteSinglePhoto(File file) async {
    try {
      if (await file.exists()) await file.delete();
      await FileImage(file).evict();
      await _loadPhotos();

      if (mounted) {
        final fileName = file.path.split('/').last;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_isEnglish
                ? 'Photo $fileName deleted.'
                : 'Fotka $fileName bola vymazaná.'),
            backgroundColor: Colors.orange,
          ),
        );
      }
    } catch (e) {
      debugPrint('Error deleting photo: $e');
    }
  }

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
            Text(
              _isEnglish
                  ? 'Do you want to delete this photo or retake it?'
                  : 'Chceš túto fotku vymazať alebo ju rovno nahradiť novým záberom z kamery?',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(_isEnglish ? 'Close' : 'Zavrieť'),
          ),
          TextButton.icon(
            onPressed: () {
              Navigator.of(ctx).pop();
              _deleteSinglePhoto(file);
            },
            icon: const Icon(Icons.delete, color: Colors.red),
            label: Text(_isEnglish ? 'Delete' : 'Vymazať', style: const TextStyle(color: Colors.red)),
          ),
          ElevatedButton.icon(
            onPressed: () {
              Navigator.of(ctx).pop();
              _retakeSinglePhoto(file);
            },
            icon: const Icon(Icons.camera_alt),
            label: Text(_isEnglish ? 'Retake' : 'Prefotiť'),
          ),
        ],
      ),
    );
  }

  void _stopScanning({bool completed = false}) {
    _timer?.cancel();
    _isTakingPhoto = false;
    setState(() {
      _isScanning = false;
      _isInitialDelay = false;
      if (completed) _photosTakenInSession = _presetPhotosCount;
      _secondsLeft = 0;
    });

    if (completed && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_isEnglish
              ? 'Done! Added $_presetPhotosCount photos for ${_getViewLabel(_selectedView)}.'
              : 'Hotovo! Pridaných $_presetPhotosCount fotiek pre ${_getViewLabel(_selectedView)}.'),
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
    _delayController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final progressValue = _photosTakenInSession / _presetPhotosCount;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Flora 360°', style: TextStyle(fontWeight: FontWeight.bold)),
        backgroundColor: const Color(0xFF1B3A23),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: false, label: Text('🇸🇰 SK', style: TextStyle(fontSize: 12))),
                ButtonSegment(value: true, label: Text('🇬🇧 EN', style: TextStyle(fontSize: 12))),
              ],
              selected: {_isEnglish},
              onSelectionChanged: (selection) {
                setState(() => _isEnglish = selection.first);
              },
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          Positioned.fill(
            child: Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xFF122618), Color(0xFF0A140D)],
                ),
              ),
              child: Opacity(
                opacity: 0.08,
                child: Image.asset(
                  'assets/logo_dark.jpg.jpeg',
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
            ),
          ),

          SingleChildScrollView(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                GestureDetector(
                  onScaleStart: (_) => _baseZoom = _currentZoom,
                  onScaleUpdate: (details) {
                    if (details.scale != 1.0) {
                      _setZoom(_baseZoom * details.scale);
                    }
                  },
                  child: Container(
                    height: 280,
                    decoration: BoxDecoration(
                      color: Colors.black,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Colors.greenAccent.withValues(alpha: 0.5), width: 2),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        if (_isCameraReady && _controller != null)
                          SizedBox.expand(child: CameraPreview(_controller!))
                        else
                          Text(
                            _isEnglish ? 'Loading camera...' : 'Načítavam kameru...',
                            style: const TextStyle(color: Colors.grey),
                          ),
                        IgnorePointer(
                          child: Container(
                            width: 190,
                            height: 190,
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: Colors.greenAccent.withValues(alpha: 0.7),
                                width: 2,
                              ),
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                        if (_isScanning || _isTakingPhoto)
                          Container(
                            color: Colors.black45,
                            alignment: Alignment.center,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (_isInitialDelay)
                                  Text(
                                    _isEnglish ? 'Get ready (pole)...' : 'Priprav tyč...',
                                    style: const TextStyle(color: Colors.amberAccent, fontSize: 16),
                                  ),
                                Text(
                                  _isTakingPhoto ? '📸' : '$_secondsLeft',
                                  style: const TextStyle(
                                    fontSize: 68,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.greenAccent,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),

                if (_isCameraReady && _maxZoom > _minZoom) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      const Icon(Icons.zoom_out, size: 18, color: Colors.greenAccent),
                      Expanded(
                        child: Slider(
                          value: _currentZoom,
                          min: _minZoom,
                          max: _maxZoom,
                          activeColor: Colors.greenAccent,
                          onChanged: _setZoom,
                        ),
                      ),
                      Text(
                        '${_currentZoom.toStringAsFixed(1)}x',
                        style: const TextStyle(fontSize: 12, color: Colors.greenAccent),
                      ),
                      const SizedBox(width: 4),
                      const Icon(Icons.zoom_in, size: 18, color: Colors.greenAccent),
                    ],
                  ),
                ],

                if (_isScanning) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      children: [
                        Text(
                          _isInitialDelay
                              ? (_isEnglish
                                  ? 'Starting in $_secondsLeft s...'
                                  : 'Štartujem o $_secondsLeft s...')
                              : '${_isEnglish ? "Scanning" : "Skenujem"} ${_getViewLabel(_selectedView)}: $_photosTakenInSession / $_presetPhotosCount',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            color: Colors.lightBlueAccent,
                          ),
                        ),
                        const SizedBox(height: 8),
                        LinearProgressIndicator(
                          value: _isInitialDelay ? null : progressValue,
                          backgroundColor: Colors.grey.shade700,
                          color: Colors.greenAccent,
                          minHeight: 8,
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 16),

                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _herbNameController,
                        enabled: !_isScanning,
                        onChanged: (_) => _loadPhotos(),
                        decoration: InputDecoration(
                          labelText: _isEnglish
                              ? 'Plant name (folder)'
                              : 'Názov byliny (priečinok)',
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    PopupMenuButton<String>(
                      enabled: !_isScanning,
                      icon: const Icon(Icons.folder_open),
                      tooltip: _isEnglish ? 'Select existing plant' : 'Vybrať existujúcu bylinu',
                      onSelected: (selectedHerb) {
                        _herbNameController.text = selectedHerb;
                        _loadPhotos();
                      },
                      itemBuilder: (context) {
                        if (_existingHerbs.isEmpty) {
                          return [
                            PopupMenuItem<String>(
                              enabled: false,
                              child: Text(_isEnglish
                                  ? 'No saved plants yet'
                                  : 'Zatiaľ žiadne uložené byliny'),
                            ),
                          ];
                        }
                        return _existingHerbs
                            .map((herb) => PopupMenuItem<String>(value: herb, child: Text(herb)))
                            .toList();
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                DropdownButtonFormField<String>(
                  initialValue: _selectedView,
                  decoration: InputDecoration(
                    labelText: _isEnglish ? 'Camera angle' : 'Uhol pohľadu',
                    border: const OutlineInputBorder(),
                  ),
                  items: [
                    DropdownMenuItem(value: 'POH1', child: Text(_getViewLabel('POH1'))),
                    DropdownMenuItem(value: 'POH2', child: Text(_getViewLabel('POH2'))),
                    DropdownMenuItem(value: 'POH3', child: Text(_getViewLabel('POH3'))),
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

                TextField(
                  controller: _delayController,
                  enabled: !_isScanning,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: _isEnglish ? 'Start delay (s)' : 'Štartovací delay (sek)',
                    helperText: _isEnglish
                        ? 'Auto preset: $_presetPhotosCount photos • ${_presetIntervalSeconds}s interval'
                        : 'Automatický preset: $_presetPhotosCount fotiek • interval ${_presetIntervalSeconds}s',
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),

                SizedBox(
                  height: 58,
                  child: ElevatedButton.icon(
                    onPressed: _isScanning
                        ? () => _stopScanning(completed: false)
                        : _startScanning,
                    icon: Icon(_isScanning ? Icons.stop : Icons.play_arrow, size: 28),
                    label: Text(
                      _isScanning
                          ? (_isEnglish ? 'CANCEL' : 'ZRUŠIŤ / CANCEL')
                          : (_isEnglish ? 'START' : 'ŠTART'),
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _isScanning ? Colors.red : Colors.green,
                      foregroundColor: _isScanning ? Colors.white : Colors.black,
                    ),
                  ),
                ),
                const SizedBox(height: 24),

                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        '${_isEnglish ? "Photos in" : "Fotky v"} ${_getCurrentHerbName()}/${_getViewLabel(_selectedView)} (${_currentPhotos.length})',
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
                      tooltip: _isEnglish ? 'Refresh photos' : 'Obnoviť zoznam fotiek',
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
                    child: Text(
                      _isEnglish
                          ? 'No photos for this view yet.'
                          : 'Zatiaľ tu nie sú žiadne fotky pre tento pohľad.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.grey),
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

                ElevatedButton.icon(
                  onPressed: (_isScanning || _isUploadingToDrive)
                      ? null
                      : _uploadCurrentPhotosToDrive,
                  icon: _isUploadingToDrive
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.cloud_upload),
                  label: Text(
                    _isUploadingToDrive
                        ? (_isEnglish ? 'Uploading...' : 'Nahrávam...')
                        : (_isEnglish ? 'Upload to Google Drive' : 'Nahrať na Google Drive'),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1A73E8),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),

                const SizedBox(height: 10),

                OutlinedButton.icon(
                  onPressed: _openInFilesApp,
                  icon: const Icon(Icons.folder),
                  label: Text(_isEnglish ? 'Open in Files' : 'Otvoriť v Súboroch (Files)'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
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
