import 'dart:async';
import 'dart:io';
import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

const kServer = 'https://audio-extractor-demo.onrender.com';
String? lastAudioPath;

void main() => runApp(const App());

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Video to Audio',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(colorSchemeSeed: const Color(0xFF1F6F54), useMaterial3: true),
        home: const Root(),
      );
}

class Root extends StatelessWidget {
  const Root({super.key});
  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 2,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Video to Audio'),
            bottom: const TabBar(tabs: [Tab(text: 'Extract audio'), Tab(text: 'Merge audio + video')]),
          ),
          body: const TabBarView(children: [Home(), MergePage()]),
        ),
      );
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  final _url = TextEditingController();
  final _player = AudioPlayer();
  String _fmt = 'mp3';
  bool _busy = false;
  bool _playing = false;
  String? _error;
  String? _path;
  String _status = '';
  int _secs = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _player.onPlayerComplete.listen((_) => setState(() => _playing = false));
  }

  @override
  void dispose() {
    _timer?.cancel();
    _player.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final d = await Clipboard.getData('text/plain');
    if (d?.text != null) setState(() => _url.text = d!.text!.trim());
  }

  Future<void> _extract() async {
    final link = _url.text.trim();
    if (!link.startsWith('http')) {
      setState(() => _error = 'Paste a full video link starting with http');
      return;
    }
    await _player.stop();
    setState(() {
      _busy = true;
      _error = null;
      _path = null;
      _playing = false;
      _secs = 0;
    });
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() => _secs++));
    try {
      final uri = Uri.parse('$kServer/api/audio').replace(queryParameters: {'url': link, 'format': _fmt});
      final r = await http.get(uri).timeout(const Duration(minutes: 4));
      if (r.statusCode != 200) {
        var msg = 'Failed (${r.statusCode})';
        final m = RegExp(r'"error":\s*"([^"]*)"').firstMatch(r.body);
        if (m != null) msg = m.group(1)!;
        throw Exception(msg);
      }
      final dir = await getApplicationDocumentsDirectory();
      final cd = r.headers['content-disposition'] ?? '';
      final n = RegExp(r'filename="([^"]+)"').firstMatch(cd)?.group(1) ?? 'audio.$_fmt';
      final f = File('${dir.path}/$n');
      await f.writeAsBytes(r.bodyBytes);
      setState(() {
        _path = f.path;
        lastAudioPath = f.path;
        _status = '$n  (${(r.bodyBytes.length / 1048576).toStringAsFixed(1)} MB)';
      });
    } catch (e) {
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      _timer?.cancel();
      setState(() => _busy = false);
    }
  }

  Future<void> _togglePlay() async {
    if (_path == null) return;
    if (_playing) {
      await _player.pause();
      setState(() => _playing = false);
    } else {
      await _player.play(DeviceFileSource(_path!));
      setState(() => _playing = true);
    }
  }

  Future<void> _share() async {
    if (_path == null) return;
    await Share.shareXFiles([XFile(_path!)], text: 'Audio');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: ListView(padding: const EdgeInsets.all(20), children: [
        TextField(
          controller: _url,
          keyboardType: TextInputType.url,
          decoration: InputDecoration(
            labelText: 'Video link',
            hintText: 'https://...',
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(icon: const Icon(Icons.content_paste), tooltip: 'Paste', onPressed: _paste),
          ),
        ),
        const SizedBox(height: 12),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'mp3', label: Text('MP3')),
            ButtonSegment(value: 'm4a', label: Text('M4A')),
            ButtonSegment(value: 'wav', label: Text('WAV')),
          ],
          selected: {_fmt},
          onSelectionChanged: _busy ? null : (s) => setState(() => _fmt = s.first),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _busy ? null : _extract,
          icon: const Icon(Icons.audiotrack),
          label: const Text('Extract audio'),
        ),
        const SizedBox(height: 16),
        if (_busy)
          Column(children: [
            const LinearProgressIndicator(),
            const SizedBox(height: 8),
            Text('Working... ${_secs}s'),
            const SizedBox(height: 4),
            const Text(
              'The free server sleeps when idle. The first request can take 30-60 seconds to wake it up.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.black54),
            ),
          ]),
        if (_error != null) Text(_error!, style: const TextStyle(color: Colors.red)),
        if (_path != null)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_status, style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                Row(children: [
                  FilledButton.tonalIcon(
                    onPressed: _togglePlay,
                    icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
                    label: Text(_playing ? 'Pause' : 'Play'),
                  ),
                  const SizedBox(width: 12),
                  FilledButton.tonalIcon(
                    onPressed: _share,
                    icon: const Icon(Icons.save_alt),
                    label: const Text('Save / Share'),
                  ),
                ]),
              ]),
            ),
          ),
        const SizedBox(height: 24),
        const Text(
          'Use only on videos you own or have permission to use.',
          style: TextStyle(color: Colors.black54, fontSize: 12),
        ),
      ]),
    );
  }
}

class MergePage extends StatefulWidget {
  const MergePage({super.key});
  @override
  State<MergePage> createState() => _MergePageState();
}

class _MergePageState extends State<MergePage> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  String? _video, _audio, _out, _error;
  bool _busy = false;
  int _secs = 0;
  Timer? _timer;

  String _name(String p) => p.split('/').last;

  Future<void> _pick(bool video) async {
    final r = await FilePicker.platform.pickFiles(type: video ? FileType.video : FileType.audio);
    final p = r?.files.single.path;
    if (p != null) setState(() => video ? _video = p : _audio = p);
  }

  Future<void> _merge() async {
    if (_video == null || _audio == null) {
      setState(() => _error = 'Pick a video and an audio file first');
      return;
    }
    final total = File(_video!).lengthSync() + File(_audio!).lengthSync();
    if (total > 100 * 1024 * 1024) {
      setState(() => _error = 'Files are too big. Max 100 MB total (yours: ${(total / 1048576).toStringAsFixed(0)} MB)');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _out = null;
      _secs = 0;
    });
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() => _secs++));
    try {
      final req = http.MultipartRequest('POST', Uri.parse('$kServer/api/merge'))
        ..files.add(await http.MultipartFile.fromPath('video', _video!))
        ..files.add(await http.MultipartFile.fromPath('audio', _audio!));
      final resp = await req.send().timeout(const Duration(minutes: 8));
      final bytes = await resp.stream.toBytes();
      if (resp.statusCode != 200) {
        var msg = 'Failed (${resp.statusCode})';
        final m = RegExp(r'"error":\s*"([^"]*)"').firstMatch(String.fromCharCodes(bytes));
        if (m != null) msg = m.group(1)!;
        throw Exception(msg);
      }
      final dir = await getApplicationDocumentsDirectory();
      final f = File('${dir.path}/merged_${DateTime.now().millisecondsSinceEpoch}.mp4');
      await f.writeAsBytes(bytes);
      setState(() => _out = f.path);
    } catch (e) {
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      _timer?.cancel();
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ListView(padding: const EdgeInsets.all(20), children: [
      OutlinedButton.icon(
        onPressed: _busy ? null : () => _pick(true),
        icon: const Icon(Icons.video_file),
        label: Text(_video == null ? 'Pick video' : _name(_video!)),
      ),
      const SizedBox(height: 10),
      OutlinedButton.icon(
        onPressed: _busy ? null : () => _pick(false),
        icon: const Icon(Icons.audio_file),
        label: Text(_audio == null ? 'Pick audio (MP3 etc.)' : _name(_audio!)),
      ),
      if (lastAudioPath != null && _audio != lastAudioPath)
        TextButton(
          onPressed: _busy ? null : () => setState(() => _audio = lastAudioPath),
          child: const Text('Use the audio I just extracted'),
        ),
      const SizedBox(height: 10),
      FilledButton.icon(
        onPressed: _busy ? null : _merge,
        icon: const Icon(Icons.merge_type),
        label: const Text('Merge into new video'),
      ),
      const SizedBox(height: 16),
      if (_busy)
        Column(children: [
          const LinearProgressIndicator(),
          const SizedBox(height: 8),
          Text('Uploading and merging... ${_secs}s'),
          const SizedBox(height: 4),
          const Text(
            'The free server sleeps when idle. The first request can take 30-60 seconds to wake it up.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.black54),
          ),
        ]),
      if (_error != null) Text(_error!, style: const TextStyle(color: Colors.red)),
      if (_out != null)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Done: ${_name(_out!)} (${(File(_out!).lengthSync() / 1048576).toStringAsFixed(1)} MB)',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              FilledButton.tonalIcon(
                onPressed: () => Share.shareXFiles([XFile(_out!)]),
                icon: const Icon(Icons.save_alt),
                label: const Text('Save / Share video'),
              ),
            ]),
          ),
        ),
      const SizedBox(height: 24),
      const Text(
        'Max 100 MB total. The video picture is kept, its own sound is replaced by the audio you pick. Output is shortened to the shorter of the two.',
        style: TextStyle(color: Colors.black54, fontSize: 12),
      ),
    ]);
  }
}
