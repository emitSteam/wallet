import 'dart:io';
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gallery_saver_plus/gallery_saver.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:photo_manager/photo_manager.dart';

enum AlbumType {
  pending('영수증_미정산'),
  completed('영수증_정산완료');

  final String name;

  const AlbumType(this.name);
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  late CameraDescription firstCamera;

  try {
    // 기기에서 사용 가능한 카메라 목록을 가져옵니다.
    final cameras = await availableCameras();
    firstCamera = cameras.first;
  } catch (e) {
    print("카메라 초기화 실패: $e");
    // 기본 값을 설정하거나 앱이 계속 실행될 수 있도록 처리
  }

  runApp(MyApp(camera: firstCamera));
}

class MyApp extends StatelessWidget {
  final CameraDescription camera;

  const MyApp({Key? key, required this.camera}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '영수증',
      theme: ThemeData.dark(),
      home: GalleryScreen(camera: camera),
    );
  }
}

class GalleryScreen extends StatefulWidget {
  final CameraDescription camera;

  const GalleryScreen({Key? key, required this.camera}) : super(key: key);

  @override
  _GalleryScreenState createState() => _GalleryScreenState();
}

class _GalleryScreenState extends State<GalleryScreen> {
  List<Map<String, dynamic>> allImages = [];
  final List<String> placeholderImages = [
    'assets/images/album_guide.png',
    'assets/images/complete_guide.png',
    'assets/images/cancel_guide.png',
  ];

  @override
  void initState() {
    super.initState();
    _requestPermissions();
  }
  //
  // Future<void> _requestPermissions() async {
  //   final photosPermission = await Permission.photos.request();
  //   final storagePermission = await Permission.manageExternalStorage.request();
  //
  //   if (!photosPermission.isGranted || !storagePermission.isGranted) {
  //     await openAppSettings();
  //   } else {
  //     _loadImages();
  //   }
  // }

  Future<void> _requestPermissions() async {
    if (Platform.isAndroid) {
      // Android 11(API 30) 이상일 경우 MANAGE_EXTERNAL_STORAGE 요청
      if (await Permission.manageExternalStorage.isGranted) {
        print("MANAGE_EXTERNAL_STORAGE 권한이 이미 부여되었습니다.");
        _loadImages();
        return;
      }
      final managePermission = await Permission.manageExternalStorage.request();
      if (!managePermission.isGranted) {
        print("MANAGE_EXTERNAL_STORAGE 권한이 거부되었습니다. 설정 화면으로 이동합니다.");
        await openAppSettings();
      }
    } else if (Platform.isIOS) {
      final PermissionState ps = await PhotoManager.requestPermissionExtend(
        requestOption: const PermissionRequestOption(
          iosAccessLevel: IosAccessLevel.readWrite, // iOS에서 읽기/쓰기 권한 요청
          androidPermission:
              AndroidPermission(type: RequestType.image, mediaLocation: true),
        ),
      );
      if (!ps.isAuth) {
        print("권한이 제한적입니다. 제한된 사진 접근 화면 표시");
        await PhotoManager.presentLimited(
          type: RequestType.image,
        ); // 제한된 사진 접근 화면
      } else {
        _loadImages();
      }
    }
  }

  Future<void> saveAssetToGallery(String assetPath, String albumName) async {
    try {
      // Load the asset
      final byteData = await rootBundle.load(assetPath);

      // Create a temporary file
      final tempDir = await getTemporaryDirectory();
      final tempFile = File('${tempDir.path}/${assetPath.split('/').last}');

      // Write the asset to the temporary file
      await tempFile.writeAsBytes(byteData.buffer.asUint8List());

      // Save the temporary file to the gallery
      await GallerySaver.saveImage(tempFile.path, albumName: albumName);

      await tempFile.delete();

      print('Asset saved to gallery successfully.');
    } catch (e) {
      print('Error saving asset to gallery: $e');
    }
  }

  Future<void> _loadImages() async {
    final PermissionState ps = await PhotoManager.requestPermissionExtend(
      requestOption: const PermissionRequestOption(
        iosAccessLevel: IosAccessLevel.readWrite, // iOS에서 읽기/쓰기 권한 요청
        androidPermission:
            AndroidPermission(type: RequestType.image, mediaLocation: true),
      ),
    );
    if (!ps.isAuth) {
      print("권한이 제한적입니다. 제한된 사진 접근 화면 표시");
      await PhotoManager.presentLimited(
        type: RequestType.image,
      ); // 제한된 사진 접근 화면
    }
    if (ps.isAuth) {
      List<Map<String, dynamic>> images = [];

      final List<AssetPathEntity> albums = await PhotoManager.getAssetPathList(
        type: RequestType.image,
      );

      final targetAlbums = [AlbumType.pending.name, AlbumType.completed.name];
      for (final album in albums) {
        if (targetAlbums.contains(album.name)) {
          final assetCount = await album.assetCountAsync;
          final List<AssetEntity> assets = await album.getAssetListRange(
            start: 0,
            end: assetCount,
          );

          for (final asset in assets) {
            final File? file = await asset.file;
            if (file != null) {
              images.add({
                'path': file.path,
                'date': asset.createDateTime,
                'completed': album.name == AlbumType.completed.name,
              });
            }
          }
        }
      }

      if (images.isEmpty) {
        await saveAssetToGallery(
            "assets/images/cancel_guide.png", AlbumType.completed.name);
        await saveAssetToGallery(
            "assets/images/complete_guide.png", AlbumType.pending.name);
        await saveAssetToGallery(
            "assets/images/album_guide.png", AlbumType.pending.name);
        await _loadImages();
        return;
      }

      images.sort((a, b) => b['date'].compareTo(a['date']));

      setState(() {
        allImages = images;
      });
    } else {
      PhotoManager.openSetting();
    }
  }

  Future<void> _moveToCompletedAlbum(String imagePath) async {
    final Directory completedAlbumDir =
        Directory('/storage/emulated/0/Pictures/${AlbumType.completed.name}');
    if (!await completedAlbumDir.exists()) {
      await completedAlbumDir.create(recursive: true);
    }

    final fileName = imagePath.split('/').last;
    final newPath = '${completedAlbumDir.path}/$fileName';
    final File imageFile = File(imagePath);
    await imageFile.rename(newPath);

    _loadImages();
  }

  Future<void> _moveToPendingAlbum(String imagePath) async {
    final Directory pendingAlbumDir =
        Directory('/storage/emulated/0/Pictures/${AlbumType.pending.name}');
    if (!await pendingAlbumDir.exists()) {
      await pendingAlbumDir.create(recursive: true);
    }

    final fileName = imagePath.split('/').last;
    final newPath = '${pendingAlbumDir.path}/$fileName';
    final File imageFile = File(imagePath);
    await imageFile.rename(newPath);

    _loadImages();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: const Text('영수증'),
        backgroundColor: Colors.black.withOpacity(0.5),
      ),
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                Expanded(
                  child: GridView.builder(
                    padding: const EdgeInsets.only(bottom: 110),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      crossAxisSpacing: 4.0,
                      mainAxisSpacing: 4.0,
                    ),
                    itemCount: allImages.length,
                    itemBuilder: (context, index) {
                      final image = allImages[index];
                      final isCompleted = image['completed'];
                      final imagePath = image['path'];

                      return GestureDetector(
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (context) =>
                                  FullScreenImageScreen(imagePath: imagePath),
                            ),
                          );
                        },
                        onDoubleTap: () async {
                          if (isCompleted) {
                            await _moveToPendingAlbum(imagePath);
                          } else {
                            await _moveToCompletedAlbum(imagePath);
                          }
                        },
                        child: Stack(
                          children: [
                            ColoredBox(
                              color: Colors.white,
                              child: Image.file(
                                File(imagePath),
                                fit: BoxFit.cover,
                                width: double.infinity,
                                height: double.infinity,
                              ),
                            ),
                            if (isCompleted)
                              Stack(
                                children: [
                                  Container(
                                    color: Colors.black.withOpacity(0.5),
                                  ),
                                  const Center(
                                    child: Text(
                                      '완료',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 24,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
            Positioned(
              bottom: 0,
              child: Container(
                color: Colors.black.withOpacity(0.5),
                width: MediaQuery.of(context).size.width,
                padding: const EdgeInsets.all(20.0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    GestureDetector(
                      onTap: () async {
                        final imagePath = await Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (context) =>
                                CameraScreen(camera: widget.camera),
                          ),
                        );

                        if (imagePath != null) {
                          _loadImages();
                        }
                      },
                      child: Container(
                        width: 70,
                        height: 70,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 5),
                          color: Colors.transparent,
                        ),
                        child: Container(
                          margin: const EdgeInsets.all(5),
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class FullScreenImageScreen extends StatelessWidget {
  final String imagePath;

  const FullScreenImageScreen({Key? key, required this.imagePath})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Image.file(File(imagePath), fit: BoxFit.contain),
      ),
    );
  }
}

class CameraScreen extends StatefulWidget {
  final CameraDescription camera;

  const CameraScreen({Key? key, required this.camera}) : super(key: key);

  @override
  _CameraScreenState createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen> {
  late CameraController _controller;
  late Future<void> _initializeControllerFuture;

  @override
  void initState() {
    super.initState();
    _controller = CameraController(
      widget.camera,
      ResolutionPreset.high,
    );

    _initializeControllerFuture = _controller.initialize();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: FutureBuilder<void>(
        future: _initializeControllerFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.done) {
            return Stack(
              alignment: Alignment.center,
              children: [
                Positioned(
                  top: 0,
                  bottom: 0,
                  child: CameraPreview(_controller),
                ),
                Positioned(
                  bottom: 0,
                  child: Container(
                    color: Colors.black.withOpacity(0.5),
                    width: MediaQuery.of(context).size.width,
                    padding: const EdgeInsets.all(20.0),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        GestureDetector(
                          onTap: () async {
                            try {
                              await _initializeControllerFuture;

                              // 사진을 촬영하고 파일 경로를 지정합니다.
                              final image = await _controller.takePicture();

                              if (!mounted) return;

                              // 편집 화면으로 이동
                              final editedImagePath =
                                  await Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (context) =>
                                      EditScreen(imagePath: image.path),
                                ),
                              );

                              Navigator.of(context).pop(editedImagePath);
                            } catch (e) {
                              print(e);
                            }
                          },
                          child: Container(
                            width: 70,
                            height: 70,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 5),
                              color: Colors.transparent,
                            ),
                            child: Container(
                              margin: const EdgeInsets.all(5),
                              decoration: const BoxDecoration(
                                shape: BoxShape.circle,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          } else {
            return const Center(child: CircularProgressIndicator());
          }
        },
      ),
    );
  }
}

class EditScreen extends StatefulWidget {
  final String imagePath;

  const EditScreen({Key? key, required this.imagePath}) : super(key: key);

  @override
  _EditScreenState createState() => _EditScreenState();
}

class _EditScreenState extends State<EditScreen> {
  late TextEditingController _textController;

  @override
  void initState() {
    super.initState();
    final originalFile = File(widget.imagePath);
    final createdDate = originalFile.lastModifiedSync();
    final formattedDate = DateFormat('M/d').format(createdDate);
    _textController = TextEditingController(text: formattedDate);
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  Future<String> _saveEditedImage() async {
    final originalImage = File(widget.imagePath);
    final imageBytes = await originalImage.readAsBytes();
    final decodedImage = await decodeImageFromList(imageBytes);

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(
        recorder,
        Rect.fromLTWH(0, 0, decodedImage.width.toDouble(),
            decodedImage.height.toDouble()));

    // Draw original image
    final paint = Paint();
    canvas.drawImage(decodedImage, Offset.zero, paint);

    // Draw text
    final textPainter = TextPainter(
      text: TextSpan(
        text: _textController.text,
        style: TextStyle(
          fontFamily: 'NanumSquare',
          fontSize: 240,
          color: Colors.yellow.withOpacity(0.3),
        ),
      ),
      textAlign: TextAlign.center,
      textDirection: ui.TextDirection.ltr,
    );

    textPainter.layout();
    final x = (decodedImage.width - textPainter.width) / 2;
    final y = (decodedImage.height - textPainter.height) / 2;
    textPainter.paint(canvas, Offset(x, y));

    final picture = recorder.endRecording();
    final editedImage =
        await picture.toImage(decodedImage.width, decodedImage.height);
    final byteData =
        await editedImage.toByteData(format: ui.ImageByteFormat.png);

    // Create a temporary file
    final tempDir = await getTemporaryDirectory();
    final tempFile = File(
        '${tempDir.path}/edited_${DateTime.now().millisecondsSinceEpoch}.png');

    // Write the asset to the temporary file
    await tempFile.writeAsBytes(byteData!.buffer.asUint8List());

    // Save the temporary file to the gallery
    await GallerySaver.saveImage(tempFile.path,
        albumName: AlbumType.pending.name);

    // Delete the intermediate file after saving to gallery
    if (await tempFile.exists()) {
      await tempFile.delete();
    }

    return tempFile.path;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          Center(
            child: Image.file(File(widget.imagePath)),
          ),
          Center(
            child: TextField(
              controller: _textController,
              style: TextStyle(
                color: Colors.yellow.withOpacity(0.3),
                fontSize: 100,
                fontFamily: 'NanumSquare',
                fontWeight: FontWeight.bold,
              ),
              textAlign: TextAlign.center,
              decoration: const InputDecoration(
                border: InputBorder.none,
                isDense: true, // Ensures no extra padding
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ),
          Positioned(
            bottom: 0,
            child: GestureDetector(
              onTap: () async {
                final savedPath = await _saveEditedImage();
                Navigator.of(context).pop(savedPath);
              },
              child: Container(
                color: Colors.black.withOpacity(0.5),
                width: MediaQuery.of(context).size.width,
                alignment: Alignment.center,
                height: 110,
                child: const Text(
                  '저장',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 30,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
