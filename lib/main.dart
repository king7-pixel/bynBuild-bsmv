import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';
import 'package:url_launcher/url_launcher.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const BasharDownloaderApp());
}

class BasharDownloaderApp extends StatelessWidget {
  const BasharDownloaderApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'BASHAR Downloader',
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF006D77),
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF0F172A),
      ),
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
  final TextEditingController _urlController = TextEditingController();
  late StreamSubscription _intentSub;
  bool _isLoading = false;
  double _progress = 0.0;
  String _statusMessage = '';
  String? _downloadedFilePath;

  @override
  void initState() {
    super.initState();
    _initSharingIntent();
  }

  void _initSharingIntent() {
    _intentSub = ReceiveSharingIntent.instance.getMediaStream().listen(
      (List<SharedMediaFile> value) {
        if (value.isNotEmpty) {
          _extractAndSetUrl(value.first.path);
        }
      },
      onError: (_) {},
    );

    ReceiveSharingIntent.instance.getInitialMedia().then((List<SharedMediaFile> value) {
      if (value.isNotEmpty) {
        _extractAndSetUrl(value.first.path);
        ReceiveSharingIntent.instance.reset();
      }
    });
  }

  void _extractAndSetUrl(String text) {
    final regex = RegExp(r'(https?:\/\/[^\s]+)');
    final match = regex.firstMatch(text);
    if (match != null) {
      setState(() {
        _urlController.text = match.group(0)!;
      });
      _startDownloadProcess();
    }
  }

  @override
  void dispose() {
    _intentSub.cancel();
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (data?.text != null && data!.text!.isNotEmpty) {
      setState(() {
        _urlController.text = data.text!.trim();
      });
    }
  }

  Future<bool> _requestStoragePermission() async {
    if (Platform.isAndroid) {
      if (await Permission.videos.isGranted || await Permission.storage.isGranted) {
        return true;
      }
      final statuses = await [
        Permission.videos,
        Permission.storage,
      ].request();
      return statuses[Permission.videos] == PermissionStatus.granted ||
          statuses[Permission.storage] == PermissionStatus.granted ||
          await Permission.manageExternalStorage.isGranted;
    }
    return true;
  }

  Future<String?> _resolveDirectVideoUrl(String inputUrl) async {
    try {
      final response = await http.post(
        Uri.parse('https://api.cobalt.tools/api/json'),
        headers: {
          'Accept': 'application/json',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'url': inputUrl,
          'vQuality': '1080',
          'isNoTTWatermark': true,
        }),
      ).timeout(const Duration(seconds: 20));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['url'] != null) {
          return data['url'];
        }
      }
    } catch (_) {}

    if (inputUrl.contains('tiktok.com')) {
      try {
        final res = await http.post(
          Uri.parse('https://www.tikwm.com/api/'),
          body: {'url': inputUrl, 'hd': '1'},
        ).timeout(const Duration(seconds: 15));
        if (res.statusCode == 200) {
          final json = jsonDecode(res.body);
          if (json['code'] == 0 && json['data'] != null) {
            return json['data']['hdplay'] ?? json['data']['play'];
          }
        }
      } catch (_) {}
    }

    if (inputUrl.endsWith('.mp4') || inputUrl.contains('.mp4?')) {
      return inputUrl;
    }

    return null;
  }

  Future<void> _startDownloadProcess() async {
    final url = _urlController.text.trim();
    if (url.isEmpty || !url.startsWith('http')) {
      _showSnack('يرجى إدخال رابط فيديو صحيح', isError: true);
      return;
    }

    FocusScope.of(context).unfocus();

    setState(() {
      _isLoading = true;
      _progress = 0.0;
      _statusMessage = 'جاري جلب الفيديو بدون علامة مائية...';
      _downloadedFilePath = null;
    });

    try {
      await _requestStoragePermission();

      final directUrl = await _resolveDirectVideoUrl(url);
      if (directUrl == null) {
        setState(() {
          _isLoading = false;
          _statusMessage = 'تعذر استخراج الفيديو. تأكد أن الحساب عام والرابط صحيح.';
        });
        return;
      }

      setState(() {
        _statusMessage = 'جاري التنزيل...';
      });

      Directory? saveDir;
      if (Platform.isAndroid) {
        saveDir = Directory('/storage/emulated/0/Download/BASHAR_Videos');
        if (!await saveDir.exists()) {
          try {
            await saveDir.create(recursive: true);
          } catch (_) {
            saveDir = await getExternalStorageDirectory();
          }
        }
      } else {
        saveDir = await getApplicationDocumentsDirectory();
      }

      final fileName = 'BASHAR_${DateTime.now().millisecondsSinceEpoch}.mp4';
      final savePath = '${saveDir!.path}/$fileName';

      final dio = Dio();
      await dio.download(
        directUrl,
        savePath,
        onReceiveProgress: (received, total) {
          if (total != -1) {
            setState(() {
              _progress = received / total;
            });
          }
        },
      );

      setState(() {
        _isLoading = false;
        _progress = 1.0;
        _downloadedFilePath = savePath;
        _statusMessage = 'تم الحفظ بنجاح في مجلد التنزيلات (BASHAR_Videos)';
      });
      _showSnack('اكتمل تنزيل الفيديو بنجاح!');
    } on SocketException {
      setState(() {
        _isLoading = false;
        _statusMessage = 'لا يوجد اتصال بالإنترنت.';
      });
    } catch (e) {
      setState(() {
        _isLoading = false;
        _statusMessage = 'حدث خطأ أثناء التنزيل، حاول مرة أخرى.';
      });
    }
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: const TextStyle(color: Colors.white)),
        backgroundColor: isError ? Colors.redAccent : const Color(0xFF008080),
      ),
    );
  }

  Future<void> _launchExternalUrl(String urlString) async {
    final uri = Uri.parse(urlString);
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      _showSnack('تعذر فتح الرابط', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('محمّل الفيديوهات الشامل', style: TextStyle(fontWeight: FontWeight.bold)),
        centerTitle: true,
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20.0),
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E293B),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: Colors.white12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'يدعم: تيك توك • إنستغرام • فيسبوك • إكس',
                              style: TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.w600, fontSize: 13),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: _urlController,
                              textDirection: TextDirection.ltr,
                              decoration: InputDecoration(
                                hintText: 'https://...',
                                hintTextDirection: TextDirection.ltr,
                                filled: true,
                                fillColor: const Color(0xFF0F172A),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  borderSide: BorderSide.none,
                                ),
                                suffixIcon: IconButton(
                                  icon: const Icon(Icons.content_paste_rounded, color: Color(0xFF38BDF8)),
                                  tooltip: 'لصق الرابط',
                                  onPressed: _pasteFromClipboard,
                                ),
                              ),
                            ),
                            const SizedBox(height: 16),
                            SizedBox(
                              width: double.infinity,
                              height: 52,
                              child: FilledButton.icon(
                                onPressed: _isLoading ? null : _startDownloadProcess,
                                style: FilledButton.styleFrom(
                                  backgroundColor: const Color(0xFF0284C7),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                                ),
                                icon: _isLoading
                                    ? const SizedBox(
                                        width: 20,
                                        height: 20,
                                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                      )
                                    : const Icon(Icons.download_rounded),
                                label: Text(
                                  _isLoading ? 'جاري المعالجة...' : 'تنزيل بدون علامة مائية',
                                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),
                      if (_isLoading || _statusMessage.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1E293B),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Column(
                            children: [
                              if (_isLoading && _progress > 0) ...[
                                LinearProgressIndicator(
                                  value: _progress,
                                  borderRadius: BorderRadius.circular(8),
                                  minHeight: 8,
                                  color: const Color(0xFF38BDF8),
                                ),
                                const SizedBox(height: 8),
                                Text('${(_progress * 100).toStringAsFixed(0)}%',
                                    style: const TextStyle(fontWeight: FontWeight.bold)),
                                const SizedBox(height: 8),
                              ],
                              Text(
                                _statusMessage,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: _downloadedFilePath != null ? Colors.greenAccent : Colors.white70,
                                  fontSize: 14,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const Divider(color: Colors.white12),
              const SizedBox(height: 8),
              const Text(
                'تطوير وبرمجة: BASHAR',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _launchExternalUrl('https://wa.me/967773332124'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF25D366),
                        side: const BorderSide(color: Color(0xFF25D366)),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(Icons.chat_rounded, size: 20),
                      label: const Text('واتساب', style: TextStyle(fontWeight: FontWeight.bold)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _launchExternalUrl('https://www.instagram.com/sjn5t?gwpx=OTA0N2N1c250dGU3'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFFE1306C),
                        side: const BorderSide(color: Color(0xFFE1306C)),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(Icons.camera_alt_rounded, size: 20),
                      label: const Text('إنستغرام', style: TextStyle(fontWeight: FontWeight.bold)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
