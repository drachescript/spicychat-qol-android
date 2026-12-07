import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class AndroidReleaseNote {
  final String title;
  final Map<String, List<String>> groups;
  AndroidReleaseNote(this.title, this.groups);
  bool get unreleased => title.toLowerCase().contains('unreleased');
  bool matches(String query) => ('$title ${groups.entries.map((e) => '${e.key} ${e.value.join(' ')}').join(' ')}').toLowerCase().contains(query);
  static List<AndroidReleaseNote> parse(String markdown) {
    final result = <AndroidReleaseNote>[];
    AndroidReleaseNote? release;
    var group = '';
    for (final line in markdown.split('\n')) {
      if (line.startsWith('## ')) {
        release = AndroidReleaseNote(line.substring(3).trim(), <String,List<String>>{});
        result.add(release);
        group = '';
      } else if (line.startsWith('### ')) {
        group = line.substring(4).trim();
      } else if (release != null && line.trim().isNotEmpty) {
        final value = line.trim().replaceFirst(RegExp(r'^[-*] '), '').replaceAll('**', '').replaceAll('`', '');
        release.groups.putIfAbsent(group, () => <String>[]).add(value);
      }
    }
    return result;
  }
}

class AndroidChangelogScreen extends StatefulWidget {
  final String installed;
  final String latest;
  final String qol;
  const AndroidChangelogScreen({super.key, required this.installed, required this.latest, required this.qol});
  @override
  State<AndroidChangelogScreen> createState() => _AndroidChangelogScreenState();
}

class _AndroidChangelogScreenState extends State<AndroidChangelogScreen> {
  List<AndroidReleaseNote>? _notes;
  String? _error;
  String _query = '';
  final _opened = <String>{};
  final _closed = <String>{};
  int _loadEpoch = 0;
  @override
  void initState() { super.initState(); _load(); }
  Future<void> _load() async {
    final epoch = ++_loadEpoch;
    try {
      final raw = await rootBundle.loadString('assets/options/android-CHANGELOG.md').timeout(const Duration(seconds: 8));
      final rows = AndroidReleaseNote.parse(raw);
      if (rows.isEmpty) { throw const FormatException('No release notes'); }
      if (!mounted || epoch != _loadEpoch) return;
      setState(() {
        _notes = rows; _error = null;
        if (_opened.isEmpty && _closed.isEmpty) {
          final latest = rows.firstWhere((row) => !row.unreleased, orElse: () => rows.first);
          _opened.add(latest.title);
          _opened.addAll(latest.groups.keys.map((key) => '${latest.title}/$key'));
        }
      });
    } catch (_) {
      if (mounted && epoch == _loadEpoch) {
        setState(() => _error = 'Bundled Android release notes are unavailable.');
      }
    }
  }
  bool _expanded(String key) => _query.isNotEmpty ? !_closed.contains(key) : _opened.contains(key);
  void _toggle(String key) => setState(() {
    if (_expanded(key)) { _opened.remove(key); _closed.add(key); }
    else { _opened.add(key); _closed.remove(key); }
  });
  void _all(bool open) => setState(() {
    _opened.clear(); _closed.clear();
    for (final note in _notes ?? <AndroidReleaseNote>[]) {
      final keys = [note.title, ...note.groups.keys.map((group) => '${note.title}/$group')];
      (open ? _opened : _closed).addAll(keys);
    }
  });
  Widget _group(AndroidReleaseNote note, MapEntry<String,List<String>> entry) {
    final key = '${note.title}/${entry.key}';
    final expand = entry.key.isEmpty || _expanded(key);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (entry.key.isNotEmpty) ListTile(dense: true, title: Text(entry.key),
        trailing: Icon(expand ? Icons.expand_less : Icons.expand_more), onTap: () => _toggle(key)),
      if (expand) for (final line in entry.value) Padding(
        padding: const EdgeInsets.fromLTRB(14, 3, 14, 8), child: Text(entry.key.isEmpty && (line.startsWith('APK:') || line.startsWith('Published:') || line.startsWith('Target build')) ? line : '• $line')),
    ]);
  }
  @override
  Widget build(BuildContext context) {
    final rows = (_notes ?? <AndroidReleaseNote>[]).where((row) => row.matches(_query)).toList(growable:false);
    return Scaffold(appBar: AppBar(title: const Text('Android release notes')), body: Column(children: [
      Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Installed APK: ${widget.installed}'), Text('Latest APK from update check: ${widget.latest}'),
        Text('Active QoL bundle: ${widget.qol}'),
        const Text('Offline notes bundled with this APK. Extension release notes are separate in QoL Options.'),
        TextField(decoration: const InputDecoration(labelText:'Search all Android releases',prefixIcon:Icon(Icons.search)),
          onChanged: (value) => setState(() { _query=value.trim().toLowerCase(); _closed.clear(); })),
        Wrap(spacing: 8, children: [TextButton(onPressed: () => _all(true), child: const Text('Expand all')),
          TextButton(onPressed: () => _all(false), child: const Text('Collapse all'))]),
      ])),
      if (_error != null) Padding(padding: const EdgeInsets.all(12), child: Column(children:[Text(_error!), TextButton(onPressed:_load,child:const Text('Retry'))])),
      if (_notes == null && _error == null) const Expanded(child:Center(child:CircularProgressIndicator()))
      else Expanded(child: rows.isEmpty ? const Center(child:Text('No matching releases')) : ListView.builder(
        itemCount:rows.length, itemBuilder:(context,index) {
          final note=rows[index]; final expand=_expanded(note.title);
          return Card(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            ListTile(title:Text(note.title),subtitle:note.unreleased?const Text('Development notes — publication not implied'):null,
              trailing:Icon(expand?Icons.expand_less:Icons.expand_more),onTap:()=>_toggle(note.title)),
            if(expand) for(final entry in note.groups.entries) _group(note,entry),
          ]));
        })),
    ]));
  }
}
