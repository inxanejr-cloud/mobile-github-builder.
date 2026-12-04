import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:file_picker/file_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  runApp(const GitHubAppBuilder());
}

class GitHubAppBuilder extends StatelessWidget {
  const GitHubAppBuilder({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AppForge Mobile',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: Colors.indigo,
        useMaterial3: true,
      ),
      home: const BuilderHomePage(),
    );
  }
}

class BuilderHomePage extends StatefulWidget {
  const BuilderHomePage({super.key});

  @override
  State<BuilderHomePage> createState() => _BuilderHomePageState();
}

class _BuilderHomePageState extends State<BuilderHomePage> {
  final TextEditingController _tokenController = TextEditingController();
  final TextEditingController _repoController = TextEditingController();
  final TextEditingController _targetPathController =
      TextEditingController(text: 'lib/main.dart');

  String _username = '';
  String _statusLog = 'Ready! Enter your GitHub Token to begin.';
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _loadSavedToken();
  }

  Future<void> _loadSavedToken() async {
    final prefs = await SharedPreferences.getInstance();
    final savedToken = prefs.getString('gh_token') ?? '';
    if (savedToken.isNotEmpty) {
      _tokenController.text = savedToken;
      _fetchGitHubUser(savedToken);
    }
  }

  Future<void> _saveTokenAndVerify() async {
    final token = _tokenController.text.trim();
    if (token.isEmpty) return;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('gh_token', token);
    await _fetchGitHubUser(token);
  }

  Future<void> _fetchGitHubUser(String token) async {
    setState(() {
      _isLoading = true;
      _statusLog = 'Verifying GitHub token...';
    });

    try {
      final res = await http.get(
        Uri.parse('https://api.github.com/user'),
        headers: {
          'Authorization': 'Bearer $token',
          'Accept': 'application/vnd.github+json',
        },
      );

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        setState(() {
          _username = data['login'];
          _statusLog = 'Connected as @$_username';
        });
      } else {
        setState(() {
          _statusLog = 'Invalid Token (Error ${res.statusCode})';
        });
      }
    } catch (e) {
      setState(() => _statusLog = 'Network error: $e');
    } finally {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _createRepoWithWorkflow() async {
    final token = _tokenController.text.trim();
    final repoName = _repoController.text.trim();
    if (token.isEmpty || repoName.isEmpty || _username.isEmpty) {
      setState(() => _statusLog = 'Connect token and enter a repo name first.');
      return;
    }

    setState(() {
      _isLoading = true;
      _statusLog = 'Creating repository "$repoName"...';
    });

    try {
      final createRes = await http.post(
        Uri.parse('https://api.github.com/user/repos'),
        headers: {
          'Authorization': 'Bearer $token',
          'Accept': 'application/vnd.github+json',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'name': repoName,
          'description': 'Created via Mobile GitHub App Builder',
          'auto_init': true,
          'private': false,
        }),
      );

      if (createRes.statusCode == 201 || createRes.statusCode == 422) {
        await _uploadContentToGitHub(
          repoName: repoName,
          filePath: '.github/workflows/build-apk.yml',
          rawBytes: utf8.encode(_defaultFlutterWorkflow),
          commitMessage: 'Setup auto APK build workflow',
        );
        setState(() {
          _statusLog = 'Repo "$repoName" ready with Auto-APK Build Workflow!';
        });
      } else {
        setState(() => _statusLog = 'Failed to create repo: ${createRes.body}');
      }
    } catch (e) {
      setState(() => _statusLog = 'Error: $e');
    } finally {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _pickAndUploadFile() async {
    final repoName = _repoController.text.trim();
    final targetPath = _targetPathController.text.trim();

    if (_username.isEmpty || repoName.isEmpty || targetPath.isEmpty) {
      setState(() => _statusLog = 'Fill Repo Name & Target File Path first.');
      return;
    }

    final result = await FilePicker.platform.pickFiles();
    if (result == null || result.files.single.path == null) return;

    setState(() {
      _isLoading = true;
      _statusLog = 'Uploading to $repoName/$targetPath...';
    });

    try {
      final file = File(result.files.single.path!);
      final bytes = await file.readAsBytes();

      await _uploadContentToGitHub(
        repoName: repoName,
        filePath: targetPath,
        rawBytes: bytes,
        commitMessage: 'Upload $targetPath from mobile app',
      );

      setState(() {
        _statusLog = 'Uploaded "$targetPath"! GitHub Actions build triggered.';
      });
    } catch (e) {
      setState(() => _statusLog = 'Upload failed: $e');
    } finally {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _uploadContentToGitHub({
    required String repoName,
    required String filePath,
    required List<int> rawBytes,
    required String commitMessage,
  }) async {
    final token = _tokenController.text.trim();
    final apiUrl =
        'https://api.github.com/repos/$_username/$repoName/contents/$filePath';

    String? existingSha;
    final checkRes = await http.get(
      Uri.parse(apiUrl),
      headers: {
        'Authorization': 'Bearer $token',
        'Accept': 'application/vnd.github+json',
      },
    );
    if (checkRes.statusCode == 200) {
      existingSha = jsonDecode(checkRes.body)['sha'];
    }

    final bodyMap = <String, dynamic>{
      'message': commitMessage,
      'content': base64Encode(rawBytes),
    };
    if (existingSha != null) {
      bodyMap['sha'] = existingSha;
    }

    final putRes = await http.put(
      Uri.parse(apiUrl),
      headers: {
        'Authorization': 'Bearer $token',
        'Accept': 'application/vnd.github+json',
        'Content-Type': 'application/json',
      },
      body: jsonEncode(bodyMap),
    );

    if (putRes.statusCode != 200 && putRes.statusCode != 201) {
      throw Exception('GitHub API ${putRes.statusCode}: ${putRes.body}');
    }
  }

  static const String _defaultFlutterWorkflow = '''
name: Build Flutter Android APK
on:
  push:
    branches: [ "main" ]
  workflow_dispatch:
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: subosito/flutter-action@v2
        with:
          channel: 'stable'
      - run: flutter pub get
      - run: flutter build apk --debug
      - uses: actions/upload-artifact@v4
        with:
          name: app-debug-apk
          path: build/app/outputs/flutter-apk/app-debug.apk
''';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('AppForge Mobile Builder'),
        centerTitle: true,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.indigo.shade50,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.indigo.shade200),
              ),
              child: Text(
                _statusLog,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(height: 16),
            const Text('1. Connect GitHub Account',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            TextField(
              controller: _tokenController,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'GitHub Personal Access Token (repo + workflow)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            ElevatedButton.icon(
              onPressed: _isLoading ? null : _saveTokenAndVerify,
              icon: const Icon(Icons.login),
              label: const Text('Connect GitHub'),
            ),
            const Divider(height: 32),
            const Text('2. Project Setup (One-Tap)',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            TextField(
              controller: _repoController,
              decoration: const InputDecoration(
                labelText: 'New or Existing Repo Name (e.g. my-app)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: _isLoading ? null : _createRepoWithWorkflow,
              icon: const Icon(Icons.create_new_folder),
              label: const Text('Create Repo + Auto Build Setup'),
            ),
            const Divider(height: 32),
            const Text('3. Upload File & Build APK',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            TextField(
              controller: _targetPathController,
              decoration: const InputDecoration(
                labelText: 'Repo File Path (e.g. lib/main.dart or pubspec.yaml)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            FilledButton.tonalIcon(
              onPressed: _isLoading ? null : _pickAndUploadFile,
              icon: const Icon(Icons.upload_file),
              label: const Text('Pick File from Phone & Push'),
            ),
          ],
        ),
      ),
    );
  }
}
