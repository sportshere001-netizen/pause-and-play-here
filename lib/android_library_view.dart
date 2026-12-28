// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'media_library.dart';
import 'playback_store.dart';

class AndroidLibraryView extends StatefulWidget {
  final List<ResumeEntry> recentEntries;
  final void Function(String path, {String? title, List<String>? queue}) onOpenItem;
  final VoidCallback onOpenSystemPicker;
  final VoidCallback onOpenNetworkUrl;
  final VoidCallback onOpenGuide;
  final void Function(String path) onRemoveResume;

  const AndroidLibraryView({
    super.key,
    required this.recentEntries,
    required this.onOpenItem,
    required this.onOpenSystemPicker,
    required this.onOpenNetworkUrl,
    required this.onOpenGuide,
    required this.onRemoveResume,
  });

  @override
  State<AndroidLibraryView> createState() => _AndroidLibraryViewState();
}

class _AndroidLibraryViewState extends State<AndroidLibraryView> {
  bool _hasPermission = false;
  bool _loading = true;
  String _search = '';
  String _sortBy = 'date'; // date | name | size | duration
  List<MediaLibraryItem> _allItems = [];
  String? _selectedFolder;
  String? _selectedSeries;

  @override
  void initState() {
    super.initState();
    _initLibrary();
  }

  Future<void> _initLibrary() async {
    setState(() => _loading = true);
    final granted = await AndroidNativeBridge.hasMediaPermission();
    List<MediaLibraryItem> items = const [];
    if (granted) {
      items = await AndroidNativeBridge.scanMediaLibrary();
    }
    if (!mounted) return;
    setState(() {
      _hasPermission = granted;
      _allItems = items;
      _loading = false;
    });
  }

  Future<void> _requestAndScan() async {
    final granted = await AndroidNativeBridge.requestMediaPermission();
    if (!granted && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Grant Video/Audio access to browse folders & series.'),
          action: SnackBarAction(
            label: 'Settings',
            onPressed: AndroidNativeBridge.openAppSettings,
          ),
        ),
      );
    }
    await _initLibrary();
  }

  List<MediaLibraryItem> _filterAndSort(List<MediaLibraryItem> source) {
    final q = _search.trim().toLowerCase();
    final filtered = q.isEmpty
        ? List<MediaLibraryItem>.from(source)
        : source
            .where((i) =>
                i.title.toLowerCase().contains(q) ||
                i.folder.toLowerCase().contains(q))
            .toList();

    switch (_sortBy) {
      case 'name':
        filtered.sort((a, b) => PlaybackStore.naturalCompare(a.title, b.title));
        break;
      case 'size':
        filtered.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
        break;
      case 'duration':
        filtered.sort((a, b) => b.durationMs.compareTo(a.durationMs));
        break;
      default:
        filtered.sort((a, b) => b.modifiedSec.compareTo(a.modifiedSec));
    }
    return filtered;
  }

  String _fmtDur(int ms) {
    final d = Duration(milliseconds: ms);
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  String _fmtSize(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
    }
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(0)} MB';
    }
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }

  @override
  Widget build(BuildContext context) {
    final videos = _filterAndSort(_allItems.where((i) => i.isVideo).toList());
    final audios = _filterAndSort(_allItems.where((i) => !i.isVideo).toList());
    final folders = MediaCategorizer.groupByFolder(videos);
    final series = MediaCategorizer.groupIntoSeries(videos);

    return DefaultTabController(
      length: 4,
      child: SafeArea(
        child: Column(
          children: [
            // App Bar
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 8, 6),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Pause&PlayHere',
                      style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Refresh Library',
                    icon: const Icon(Icons.refresh),
                    onPressed: _initLibrary,
                  ),
                  IconButton(
                    tooltip: 'Open Network Stream',
                    icon: const Icon(Icons.wifi_tethering),
                    onPressed: widget.onOpenNetworkUrl,
                  ),
                  IconButton(
                    tooltip: 'Open Any File (SAF)',
                    icon: const Icon(Icons.folder_open),
                    onPressed: widget.onOpenSystemPicker,
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Sort / Guide',
                    icon: const Icon(Icons.sort),
                    onSelected: (v) {
                      if (v == 'guide') {
                        widget.onOpenGuide();
                      } else {
                        setState(() => _sortBy = v);
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'date', child: Text('Sort: Newest')),
                      PopupMenuItem(value: 'name', child: Text('Sort: Name (A–Z)')),
                      PopupMenuItem(value: 'size', child: Text('Sort: File Size')),
                      PopupMenuItem(value: 'duration', child: Text('Sort: Duration')),
                      PopupMenuDivider(),
                      PopupMenuItem(value: 'guide', child: Text('User Guide & Legal')),
                    ],
                  ),
                ],
              ),
            ),

            // Search bar
            if (_hasPermission)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                child: TextField(
                  onChanged: (v) => setState(() => _search = v),
                  decoration: InputDecoration(
                    isDense: true,
                    prefixIcon: const Icon(Icons.search, size: 20),
                    hintText: 'Search videos, series, folders, audio...',
                    filled: true,
                    fillColor: const Color.fromRGBO(255, 255, 255, 0.08),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),

            // Continue Watching horizontal strip
            if (widget.recentEntries.isNotEmpty)
              SizedBox(
                height: 78,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  itemCount: widget.recentEntries.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, idx) {
                    final e = widget.recentEntries[idx];
                    return InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => widget.onOpenItem(e.path, title: e.title),
                      child: Container(
                        width: 210,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color.fromRGBO(0, 212, 184, 0.12),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: const Color.fromRGBO(0, 212, 184, 0.35),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.play_arrow,
                                    size: 16, color: Color(0xFF00D4B8)),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    e.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600),
                                  ),
                                ),
                                GestureDetector(
                                  onTap: () => widget.onRemoveResume(e.path),
                                  child: const Icon(Icons.close,
                                      size: 14, color: Colors.white54),
                                ),
                              ],
                            ),
                            LinearProgressIndicator(
                              value: e.progress,
                              minHeight: 3,
                              backgroundColor: Colors.white12,
                              color: const Color(0xFF00D4B8),
                            ),
                            Text(
                              'Resume ${_fmtDur(e.positionMs)}',
                              style: const TextStyle(
                                  fontSize: 10.5, color: Colors.white70),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),

            if (!_hasPermission)
              Expanded(child: _buildPermissionOnboarding())
            else if (_loading)
              const Expanded(
                child: Center(
                  child: CircularProgressIndicator(color: Color(0xFF00D4B8)),
                ),
              )
            else ...[
              const TabBar(
                indicatorColor: Color(0xFF00D4B8),
                labelColor: Color(0xFF00D4B8),
                unselectedLabelColor: Colors.white70,
                tabs: [
                  Tab(text: 'Folders'),
                  Tab(text: 'Series'),
                  Tab(text: 'Videos'),
                  Tab(text: 'Audio'),
                ],
              ),
              Expanded(
                child: TabBarView(
                  children: [
                    _buildFoldersTab(folders),
                    _buildSeriesTab(series),
                    _buildItemList(videos),
                    _buildItemList(audios),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPermissionOnboarding() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.video_library_outlined,
                size: 64, color: Color(0xFF00D4B8)),
            const SizedBox(height: 14),
            const Text(
              'Access Your Device Media',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            const Text(
              'Allow video & audio access to browse folders, auto-group TV series/episodes, and play offline media instantly. Zero data ever leaves your phone.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white70, height: 1.4),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: _requestAndScan,
              icon: const Icon(Icons.lock_open),
              label: const Text('Allow Media Library Access'),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: widget.onOpenSystemPicker,
              icon: const Icon(Icons.folder_open),
              label: const Text('Or Pick a Single File (No Permission)'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFoldersTab(List<FolderGroup> folders) {
    if (_selectedFolder != null) {
      final match = folders.where((f) => f.folderName == _selectedFolder);
      final items = match.isNotEmpty ? match.first.items : <MediaLibraryItem>[];
      return Column(
        children: [
          ListTile(
            leading: const Icon(Icons.arrow_back, color: Color(0xFF00D4B8)),
            title: Text(_selectedFolder!,
                style: const TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text('${items.length} videos'),
            onTap: () => setState(() => _selectedFolder = null),
          ),
          const Divider(height: 1),
          Expanded(child: _buildItemList(items)),
        ],
      );
    }

    if (folders.isEmpty) {
      return const Center(
        child: Text('No local videos found.', style: TextStyle(color: Colors.white60)),
      );
    }

    return ListView.builder(
      itemCount: folders.length,
      itemBuilder: (_, idx) {
        final f = folders[idx];
        return ListTile(
          leading: const Icon(Icons.folder, color: Color(0xFF00D4B8), size: 32),
          title: Text(f.folderName, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text('${f.items.length} video${f.items.length == 1 ? '' : 's'}'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => setState(() => _selectedFolder = f.folderName),
        );
      },
    );
  }

  Widget _buildSeriesTab(List<SeriesGroup> series) {
    if (_selectedSeries != null) {
      final match = series.where((s) => s.seriesName == _selectedSeries);
      final eps = match.isNotEmpty ? match.first.episodes : <MediaLibraryItem>[];
      return Column(
        children: [
          ListTile(
            leading: const Icon(Icons.arrow_back, color: Color(0xFF00D4B8)),
            title: Text(_selectedSeries!,
                style: const TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text('${eps.length} episodes (Auto-Play queue enabled)'),
            onTap: () => setState(() => _selectedSeries = null),
          ),
          const Divider(height: 1),
          Expanded(child: _buildItemList(eps)),
        ],
      );
    }

    if (series.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'No series episodes detected yet.\nFiles named like "Show S01E02.mkv" or "Anime - 04.mp4" are grouped here automatically.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white60),
          ),
        ),
      );
    }

    return ListView.builder(
      itemCount: series.length,
      itemBuilder: (_, idx) {
        final s = series[idx];
        return ListTile(
          leading: const Icon(Icons.tv_rounded, color: Color(0xFF00D4B8), size: 30),
          title: Text(s.seriesName, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text('${s.episodes.length} episodes'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => setState(() => _selectedSeries = s.seriesName),
        );
      },
    );
  }

  Widget _buildItemList(List<MediaLibraryItem> items) {
    if (items.isEmpty) {
      return const Center(
        child: Text('No media found.', style: TextStyle(color: Colors.white60)),
      );
    }
    final queuePaths = items.map((e) => e.path).toList();
    return ListView.builder(
      itemCount: items.length,
      itemBuilder: (_, idx) {
        final item = items[idx];
        return ListTile(
          leading: CircleAvatar(
            backgroundColor: const Color.fromRGBO(0, 212, 184, 0.16),
            child: Icon(
              item.isVideo ? Icons.movie_outlined : Icons.music_note,
              color: const Color(0xFF00D4B8),
            ),
          ),
          title: Text(
            item.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            '${item.resolutionBadge}  •  ${_fmtDur(item.durationMs)}  •  ${_fmtSize(item.sizeBytes)}  •  ${item.folder}',
            style: const TextStyle(fontSize: 11.5, color: Colors.white60),
          ),
          onTap: () => widget.onOpenItem(
            item.path,
            title: item.title,
            queue: queuePaths,
          ),
        );
      },
    );
  }
}
