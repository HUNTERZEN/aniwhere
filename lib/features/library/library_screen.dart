import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:go_router/go_router.dart';

import '../../ui/widgets/pressable.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/providers.dart';
import '../../core/widgets/glass_widgets.dart';
import '../../data/models/library_entry.dart';
import '../../data/models/app_settings.dart';
import '../../data/models/music_models.dart';
import '../../data/sources/source_registry.dart';
import '../../ui/widgets/glass_app_bar.dart';
import '../music/music_action_sheets.dart';
import '../music/music_providers.dart';
import '../youtube/youtube_downloads.dart';
import '../youtube/youtube_screen.dart';

/// Provider for filtered and sorted library entries
final filteredLibraryProvider = Provider<List<LibraryEntry>>((ref) {
  final entriesAsync = ref.watch(libraryEntriesProvider);
  final sortMode = ref.watch(librarySortModeProvider);
  final statusFilter = ref.watch(libraryStatusFilterProvider);
  
  return entriesAsync.when(
    data: (entries) {
      var filtered = entries.toList();
      
      // Apply status filter
      if (statusFilter != null) {
        filtered = filtered.where((e) => e.status == statusFilter).toList();
      }
      
      // Apply sorting
      switch (sortMode) {
        case LibrarySortMode.alphabetical:
          filtered.sort((a, b) => a.title.compareTo(b.title));
          break;
        case LibrarySortMode.lastRead:
          filtered.sort((a, b) => (b.lastProgress ?? DateTime(1970))
              .compareTo(a.lastProgress ?? DateTime(1970)));
          break;
        case LibrarySortMode.lastUpdated:
          filtered.sort((a, b) => b.lastUpdated.compareTo(a.lastUpdated));
          break;
        case LibrarySortMode.dateAdded:
          filtered.sort((a, b) => b.dateAdded.compareTo(a.dateAdded));
          break;
        case LibrarySortMode.unreadCount:
          filtered.sort((a, b) {
            final aUnread = (a.totalCount ?? 0) - a.currentProgress;
            final bUnread = (b.totalCount ?? 0) - b.currentProgress;
            return bUnread.compareTo(aUnread);
          });
          break;
        case LibrarySortMode.totalChapters:
          filtered.sort((a, b) => 
              (b.totalCount ?? 0).compareTo(a.totalCount ?? 0));
          break;
      }
      
      return filtered;
    },
    loading: () => [],
    error: (_, __) => [],
  );
});

/// Provider for status filter
final libraryStatusFilterProvider = StateProvider<MediaStatus?>((ref) => null);

/// Library screen displaying user's saved manga/anime/novels
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  String _searchQuery = '';
  bool _isSearching = false;

  final List<_LibraryTab> _tabs = [
    const _LibraryTab('Music', null, isMusic: true),
    const _LibraryTab('Videos', null, isVideos: true),
    const _LibraryTab('Manga', MediaType.manga),
    const _LibraryTab('Anime', MediaType.anime),
    const _LibraryTab('Novels', MediaType.novel),
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: _tabs.length, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final displayMode = ref.watch(libraryDisplayModeProvider);
    final statusFilter = ref.watch(libraryStatusFilterProvider);

    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: GlassAppBar(
        title: _isSearching
            ? TextField(
                autofocus: true,
                style: TextStyle(
                  color: isDark ? Colors.white : Colors.black,
                  fontSize: 16,
                ),
                decoration: InputDecoration(
                  hintText: 'Search library...',
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                  hintStyle: TextStyle(
                    color: isDark ? Colors.white.withValues(alpha: 0.4) : Colors.black.withValues(alpha: 0.4),
                  ),
                ),
                onChanged: (value) => setState(() => _searchQuery = value),
              )
            : const Text('Library'),
        actions: [
          // Search toggle
          IconButton(
            icon: Icon(_isSearching ? Icons.close : Icons.search),
            onPressed: () {
              setState(() {
                _isSearching = !_isSearching;
                if (!_isSearching) _searchQuery = '';
              });
            },
          ),
          // Display mode toggle
          IconButton(
            icon: Icon(
              displayMode == LibraryDisplayMode.grid
                  ? Icons.view_list
                  : Icons.grid_view,
            ),
            onPressed: () {
              ref.read(libraryDisplayModeProvider.notifier).state =
                  displayMode == LibraryDisplayMode.grid
                      ? LibraryDisplayMode.list
                      : LibraryDisplayMode.grid;
            },
          ),
          // Filter/Sort button
          IconButton(
            icon: Badge(
              isLabelVisible: statusFilter != null,
              child: const Icon(Icons.filter_list),
            ),
            onPressed: () => _showFilterSheet(context),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(60),
          child: _LibrarySegmentedControl(
            controller: _tabController,
            labels: _tabs.map((tab) => tab.label).toList(),
            onTap: (index) {
              _tabController.animateTo(index);
            },
          ),
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: _tabs.map((tab) {
          if (tab.isMusic) {
            return const _MusicLibraryTabView();
          }
          if (tab.isVideos) {
            return _DownloadedVideosTabView(searchQuery: _searchQuery);
          }
          return _LibraryTabView(
            mediaType: tab.type,
            searchQuery: _searchQuery,
          );
        }).toList(),
      ),
    );
  }

  void _showFilterSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => const _FilterSheet(),
    );
  }
}

class _LibraryTab {
  final String label;
  final MediaType? type;
  final bool isMusic;
  final bool isVideos;

  const _LibraryTab(
    this.label,
    this.type, {
    this.isMusic = false,
    this.isVideos = false,
  });
}

/// Tab view showing filtered library entries
class _LibraryTabView extends ConsumerWidget {
  final MediaType? mediaType;
  final String searchQuery;

  const _LibraryTabView({this.mediaType, this.searchQuery = ''});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries = ref.watch(filteredLibraryProvider);
    final displayMode = ref.watch(libraryDisplayModeProvider);

    // Filter by media type and search query
    var filtered = mediaType == null
        ? entries
        : entries.where((e) => e.mediaType == mediaType).toList();
    
    if (searchQuery.isNotEmpty) {
      filtered = filtered
          .where((e) => e.title.toLowerCase().contains(searchQuery.toLowerCase()))
          .toList();
    }

    if (filtered.isEmpty) {
      return _EmptyLibraryView(
        mediaType: mediaType,
        hasFilter: searchQuery.isNotEmpty || ref.watch(libraryStatusFilterProvider) != null,
      );
    }

    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(libraryEntriesProvider);
      },
      child: displayMode == LibraryDisplayMode.grid
          ? _LibraryGrid(entries: filtered)
          : _LibraryList(entries: filtered),
    );
  }
}

/// Empty state for library
class _EmptyLibraryView extends StatelessWidget {
  final MediaType? mediaType;
  final bool hasFilter;

  const _EmptyLibraryView({this.mediaType, this.hasFilter = false});

  @override
  Widget build(BuildContext context) {
    final typeLabel = mediaType?.name ?? 'content';

    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            hasFilter ? Icons.filter_list_off : Icons.collections_bookmark_outlined,
            size: 80,
            color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.5),
          ),
          const SizedBox(height: 24),
          Text(
            hasFilter ? 'No results found' : 'Your library is empty',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 8),
          Text(
            hasFilter 
                ? 'Try adjusting your filters'
                : 'Start by adding some $typeLabel from Browse',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 80),
        ],
      ),
    );
  }
}

/// Grid view for library entries
class _LibraryGrid extends StatelessWidget {
  final List<LibraryEntry> entries;

  const _LibraryGrid({required this.entries});

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 140),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        childAspectRatio: 0.6,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
      ),
      itemCount: entries.length,
      itemBuilder: (context, index) {
        return _LibraryGridItem(entry: entries[index]);
      },
    );
  }
}

/// Grid item for library entry with progress indicators
class _LibraryGridItem extends ConsumerWidget {
  final LibraryEntry entry;

  const _LibraryGridItem({required this.entry});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = _calculateProgress();
    final unreadCount = _calculateUnread();

    return Pressable(
      onTap: () {
        final source = ref.read(sourceByIdProvider(entry.sourceName));
        if (source != null) {
          final encodedId = Uri.encodeComponent(entry.mediaId);
          context.push(
            '/details/library/$encodedId',
            extra: source,
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Source "${entry.sourceName}" not found')),
          );
        }
      },
      onLongPress: () => _showEntryActions(context, ref),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Cover image with overlays
          Expanded(
            child: Builder(
              builder: (context) {
                final isDark = Theme.of(context).brightness == Brightness.dark;
                return Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    color: isDark ? AppColors.cardDark : Colors.white,
                    border: Border.all(
                      color: isDark
                          ? AppColors.glassBorderDark
                          : AppColors.glassBorderLight,
                      width: 0.5,
                    ),
                    boxShadow: isDark
                        ? []
                        : [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.04),
                              blurRadius: 6,
                              offset: const Offset(0, 3),
                            ),
                          ],
                  ),
                  clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // Cover image
                  if (entry.coverUrl != null)
                    CachedNetworkImage(
                      imageUrl: entry.coverUrl!,
                      fit: BoxFit.cover,
                      httpHeaders: _getImageHeaders(entry.coverUrl!),
                      placeholder: (_, __) => _buildPlaceholder(),
                      errorWidget: (_, __, ___) => _buildPlaceholder(),
                    )
                  else
                    _buildPlaceholder(),
                  // Status indicator (top left)
                  Positioned(
                    top: 4,
                    left: 4,
                    child: Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: _getStatusColor(),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.black38, width: 0.5),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.3),
                            blurRadius: 2,
                          ),
                        ],
                      ),
                    ),
                  ),
                  // Unread badge (top right)
                  if (unreadCount > 0)
                    Positioned(
                      top: 4,
                      right: 4,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.primary,
                          borderRadius: BorderRadius.circular(12),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.3),
                              blurRadius: 2,
                            ),
                          ],
                        ),
                        child: Text(
                          unreadCount > 99 ? '99+' : '$unreadCount',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  // Progress bar at bottom
                  if (entry.totalCount != null && entry.totalCount! > 0)
                    Positioned(
                      bottom: 0,
                      left: 0,
                      right: 0,
                      child: Container(
                        height: 4,
                        color: Colors.black.withValues(alpha: 0.5),
                        child: FractionallySizedBox(
                          alignment: Alignment.centerLeft,
                          widthFactor: progress,
                          child: Container(color: AppColors.primary),
                        ),
                      ),
                    ),
                ],
              ),
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          // Title
          Text(
            entry.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  Widget _buildPlaceholder() {
    return Container(
      color: AppColors.surfaceDark,
      child: Center(
        child: Text(
          entry.title.isNotEmpty ? entry.title[0].toUpperCase() : '?',
          style: const TextStyle(
            fontSize: 32,
            fontWeight: FontWeight.bold,
            color: AppColors.textTertiaryDark,
          ),
        ),
      ),
    );
  }

  double _calculateProgress() {
    if (entry.totalCount == null || entry.totalCount == 0) return 0;
    return (entry.currentProgress / entry.totalCount!).clamp(0.0, 1.0);
  }

  int _calculateUnread() {
    if (entry.totalCount == null) return 0;
    return (entry.totalCount! - entry.currentProgress).clamp(0, entry.totalCount!);
  }

  Color _getStatusColor() {
    switch (entry.status) {
      case MediaStatus.reading:
      case MediaStatus.watching:
        return AppColors.primary;
      case MediaStatus.completed:
        return Colors.green;
      case MediaStatus.onHold:
        return Colors.orange;
      case MediaStatus.dropped:
        return Colors.red;
      case MediaStatus.planToRead:
      case MediaStatus.planToWatch:
        return Colors.grey;
    }
  }

  /// Get appropriate headers for image loading based on URL
  Map<String, String> _getImageHeaders(String url) {
    if (url.contains('mangapill') || url.contains('readdetectiveconan')) {
      return {'Referer': 'https://mangapill.com/'};
    }
    return {};
  }

  void _showEntryActions(BuildContext context, WidgetRef ref) {
    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => _EntryActionSheet(entry: entry),
    );
  }
}

/// Placeholder cover widget
class _PlaceholderCover extends StatelessWidget {
  final LibraryEntry entry;

  const _PlaceholderCover({required this.entry});

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.surfaceDark,
      child: Center(
        child: Text(
          entry.title.isNotEmpty ? entry.title[0].toUpperCase() : '?',
          style: const TextStyle(
            fontSize: 32,
            fontWeight: FontWeight.bold,
            color: AppColors.textTertiaryDark,
          ),
        ),
      ),
    );
  }
}

/// List view for library entries
class _LibraryList extends StatelessWidget {
  final List<LibraryEntry> entries;

  const _LibraryList({required this.entries});

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 140),
      itemCount: entries.length,
      itemBuilder: (context, index) {
        return _LibraryListItem(entry: entries[index]);
      },
    );
  }
}

/// List item for library entry with full details
class _LibraryListItem extends ConsumerWidget {
  final LibraryEntry entry;

  const _LibraryListItem({required this.entry});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = _calculateProgress();
    final unreadCount = _calculateUnread();

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        onTap: () {
          final source = ref.read(sourceByIdProvider(entry.sourceName));
          if (source != null) {
            final encodedId = Uri.encodeComponent(entry.mediaId);
            context.push(
              '/details/library/$encodedId',
              extra: source,
            );
          } else {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Source "${entry.sourceName}" not found')),
            );
          }
        },
        onLongPress: () => _showEntryActions(context, ref),
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              // Cover image with status
              Stack(
                children: [
                  Container(
                    width: 60,
                    height: 80,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      color: AppColors.surfaceDark,
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: entry.coverUrl != null
                        ? CachedNetworkImage(
                            imageUrl: entry.coverUrl!,
                            fit: BoxFit.cover,
                            httpHeaders: _getImageHeaders(entry.coverUrl!),
                            placeholder: (_, __) => const Center(
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            errorWidget: (_, __, ___) => _PlaceholderCover(entry: entry),
                          )
                        : _PlaceholderCover(entry: entry),
                  ),
                  // Status dot
                  Positioned(
                    top: 4,
                    left: 4,
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: _getStatusColor(),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.black38, width: 0.5),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 12),
              // Info column
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Text(
                          entry.mediaType.name.toUpperCase(),
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: AppColors.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${entry.currentProgress}/${entry.totalCount ?? '?'}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        if (unreadCount > 0) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.primary,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              '$unreadCount new',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _getStatusLabel(),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: _getStatusColor(),
                      ),
                    ),
                    const SizedBox(height: 6),
                    // Progress bar
                    if (entry.totalCount != null && entry.totalCount! > 0)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: LinearProgressIndicator(
                          value: progress,
                          backgroundColor: AppColors.borderDark,
                          valueColor: const AlwaysStoppedAnimation(AppColors.primary),
                          minHeight: 4,
                        ),
                      ),
                  ],
                ),
              ),
              // Actions column
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: Icon(
                      entry.isFavorite ? Icons.favorite : Icons.favorite_border,
                      color: entry.isFavorite ? AppColors.error : null,
                      size: 20,
                    ),
                    onPressed: () => _toggleFavorite(ref),
                  ),
                  IconButton(
                    icon: const Icon(Icons.more_vert, size: 20),
                    onPressed: () => _showEntryActions(context, ref),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  double _calculateProgress() {
    if (entry.totalCount == null || entry.totalCount == 0) return 0;
    return (entry.currentProgress / entry.totalCount!).clamp(0.0, 1.0);
  }

  int _calculateUnread() {
    if (entry.totalCount == null) return 0;
    return (entry.totalCount! - entry.currentProgress).clamp(0, entry.totalCount!);
  }

  Color _getStatusColor() {
    switch (entry.status) {
      case MediaStatus.reading:
      case MediaStatus.watching:
        return AppColors.primary;
      case MediaStatus.completed:
        return Colors.green;
      case MediaStatus.onHold:
        return Colors.orange;
      case MediaStatus.dropped:
        return Colors.red;
      case MediaStatus.planToRead:
      case MediaStatus.planToWatch:
        return Colors.grey;
    }
  }

  /// Get appropriate headers for image loading based on URL
  Map<String, String> _getImageHeaders(String url) {
    if (url.contains('mangapill') || url.contains('readdetectiveconan')) {
      return {'Referer': 'https://mangapill.com/'};
    }
    return {};
  }

  String _getStatusLabel() {
    switch (entry.status) {
      case MediaStatus.reading:
        return 'Reading';
      case MediaStatus.watching:
        return 'Watching';
      case MediaStatus.completed:
        return 'Completed';
      case MediaStatus.onHold:
        return 'On Hold';
      case MediaStatus.dropped:
        return 'Dropped';
      case MediaStatus.planToRead:
        return 'Plan to Read';
      case MediaStatus.planToWatch:
        return 'Plan to Watch';
    }
  }

  void _toggleFavorite(WidgetRef ref) async {
    final repo = ref.read(libraryRepositoryProvider);
    final updatedEntry = entry..isFavorite = !entry.isFavorite;
    await repo.updateEntry(updatedEntry);
    ref.invalidate(libraryEntriesProvider);
  }

  void _showEntryActions(BuildContext context, WidgetRef ref) {
    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => _EntryActionSheet(entry: entry),
    );
  }
}

/// Filter and sort bottom sheet
class _FilterSheet extends ConsumerWidget {
  const _FilterSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sortMode = ref.watch(librarySortModeProvider);
    final statusFilter = ref.watch(libraryStatusFilterProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return DraggableScrollableSheet(
      initialChildSize: 0.6,
      minChildSize: 0.4,
      maxChildSize: 0.85,
      expand: false,
      builder: (context, scrollController) {
        return ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          child: GlassBackdrop(
            child: Container(
              decoration: BoxDecoration(
                borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
                border: Border(
                  top: BorderSide(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.16)
                        : Colors.black.withValues(alpha: 0.08),
                  ),
                ),
              ),
              padding: const EdgeInsets.all(16),
              child: ListView(
                controller: scrollController,
                children: [
                  // Handle bar
                  Center(
                    child: Container(
                      width: 42,
                      height: 4.5,
                      decoration: BoxDecoration(
                        color: isDark ? Colors.white30 : Colors.black26,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
              const SizedBox(height: 16),
              
              // Status Filter Section
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Filter by Status',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if (statusFilter != null)
                    TextButton(
                      onPressed: () {
                        ref.read(libraryStatusFilterProvider.notifier).state = null;
                      },
                      child: const Text('Clear'),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: MediaStatus.values.map((status) {
                  return FilterChip(
                    label: Text(_getStatusLabel(status)),
                    avatar: Icon(
                      _getStatusIcon(status),
                      size: 16,
                      color: statusFilter == status 
                          ? Colors.white 
                          : _getStatusColor(status),
                    ),
                    selected: statusFilter == status,
                    selectedColor: _getStatusColor(status),
                    onSelected: (selected) {
                      ref.read(libraryStatusFilterProvider.notifier).state = 
                          selected ? status : null;
                    },
                  );
                }).toList(),
              ),
              
              const SizedBox(height: 24),
              const Divider(),
              const SizedBox(height: 16),
              
              // Sort Section
              Text(
                'Sort By',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: LibrarySortMode.values.map((mode) {
                  return ChoiceChip(
                    label: Text(_getSortLabel(mode)),
                    selected: sortMode == mode,
                    onSelected: (selected) {
                      if (selected) {
                        ref.read(librarySortModeProvider.notifier).state = mode;
                      }
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 24),
              
              // Apply button
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Apply'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  },
);
  }

  String _getStatusLabel(MediaStatus status) {
    switch (status) {
      case MediaStatus.reading:
        return 'Reading';
      case MediaStatus.watching:
        return 'Watching';
      case MediaStatus.completed:
        return 'Completed';
      case MediaStatus.onHold:
        return 'On Hold';
      case MediaStatus.dropped:
        return 'Dropped';
      case MediaStatus.planToRead:
        return 'Plan to Read';
      case MediaStatus.planToWatch:
        return 'Plan to Watch';
    }
  }

  IconData _getStatusIcon(MediaStatus status) {
    switch (status) {
      case MediaStatus.reading:
      case MediaStatus.watching:
        return Icons.play_arrow;
      case MediaStatus.completed:
        return Icons.check_circle;
      case MediaStatus.onHold:
        return Icons.pause_circle;
      case MediaStatus.dropped:
        return Icons.cancel;
      case MediaStatus.planToRead:
      case MediaStatus.planToWatch:
        return Icons.schedule;
    }
  }

  Color _getStatusColor(MediaStatus status) {
    switch (status) {
      case MediaStatus.reading:
      case MediaStatus.watching:
        return AppColors.primary;
      case MediaStatus.completed:
        return Colors.green;
      case MediaStatus.onHold:
        return Colors.orange;
      case MediaStatus.dropped:
        return Colors.red;
      case MediaStatus.planToRead:
      case MediaStatus.planToWatch:
        return Colors.grey;
    }
  }

  String _getSortLabel(LibrarySortMode mode) {
    switch (mode) {
      case LibrarySortMode.alphabetical:
        return 'Alphabetical';
      case LibrarySortMode.lastRead:
        return 'Last Read';
      case LibrarySortMode.lastUpdated:
        return 'Last Updated';
      case LibrarySortMode.dateAdded:
        return 'Date Added';
      case LibrarySortMode.unreadCount:
        return 'Unread Count';
      case LibrarySortMode.totalChapters:
        return 'Total Chapters';
    }
  }
}

/// Entry action bottom sheet for managing library entries
class _EntryActionSheet extends ConsumerStatefulWidget {
  final LibraryEntry entry;

  const _EntryActionSheet({required this.entry});

  @override
  ConsumerState<_EntryActionSheet> createState() => _EntryActionSheetState();
}

class _EntryActionSheetState extends ConsumerState<_EntryActionSheet> {
  int _readChapters = 0;
  int _totalChapters = 0;
  bool _isLoadingProgress = true;

  @override
  void initState() {
    super.initState();
    _loadReadProgress();
  }

  Future<void> _loadReadProgress() async {
    final chapterRepo = ref.read(chapterRepositoryProvider);
    final readChapters = await chapterRepo.getReadChapters(widget.entry.sourceId);
    final allChapters = await chapterRepo.getAllChapters(widget.entry.sourceId);
    
    if (mounted) {
      setState(() {
        _readChapters = readChapters.length;
        _totalChapters = allChapters.length;
        _isLoadingProgress = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      child: GlassBackdrop(
        child: Container(
          decoration: BoxDecoration(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            border: Border(
              top: BorderSide(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.16)
                    : Colors.black.withValues(alpha: 0.08),
              ),
            ),
          ),
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Top drag handle
                Container(
                  width: 42,
                  height: 4.5,
                  decoration: BoxDecoration(
                    color: isDark ? Colors.white30 : Colors.black26,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                const SizedBox(height: 14),
                // Title
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Text(
                    entry.title,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(height: 14),
                FrostedGlassPillOption(
                  icon: Icons.flag_rounded,
                  title: 'Change Status',
                  subtitle: _getStatusLabel(entry.status),
                  onTap: () {
                    Navigator.pop(context);
                    _showStatusPicker(context, ref);
                  },
                ),
                FrostedGlassPillOption(
                  icon: Icons.done_all_rounded,
                  title: 'Mark All as Read',
                  subtitle: 'Mark all chapters as completed',
                  onTap: () async {
                    final repo = ref.read(libraryRepositoryProvider);
                    final updatedEntry = entry
                      ..currentProgress = entry.totalCount ?? entry.currentProgress
                      ..status = MediaStatus.completed;
                    await repo.updateEntry(updatedEntry);
                    ref.invalidate(libraryEntriesProvider);
                    if (context.mounted) Navigator.pop(context);
                  },
                ),
                FrostedGlassPillOption(
                  icon: Icons.auto_stories_rounded,
                  title: 'Reading Progress',
                  subtitle: _isLoadingProgress
                      ? 'Loading chapters...'
                      : '$_readChapters of $_totalChapters chapters read',
                  onTap: () {},
                ),
                FrostedGlassPillOption(
                  icon: Icons.delete_outline_rounded,
                  isDestructive: true,
                  title: 'Remove from Favorites',
                  subtitle: 'Removes entry from library',
                  onTap: () => _confirmRemove(context, ref),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _getStatusLabel(MediaStatus status) {
    switch (status) {
      case MediaStatus.reading:
        return 'Reading';
      case MediaStatus.watching:
        return 'Watching';
      case MediaStatus.completed:
        return 'Completed';
      case MediaStatus.onHold:
        return 'On Hold';
      case MediaStatus.dropped:
        return 'Dropped';
      case MediaStatus.planToRead:
        return 'Plan to Read';
      case MediaStatus.planToWatch:
        return 'Plan to Watch';
    }
  }

  void _showStatusPicker(BuildContext context, WidgetRef ref) {
    showFrostedGlassSheet(
      context: context,
      title: 'Change Status',
      children: MediaStatus.values.map((status) {
        final isSelected = widget.entry.status == status;
        return FrostedGlassPillOption(
          icon: isSelected
              ? Icons.check_circle_rounded
              : Icons.radio_button_unchecked_rounded,
          title: _getStatusLabel(status),
          isSelected: isSelected,
          onTap: () async {
            final repo = ref.read(libraryRepositoryProvider);
            widget.entry.status = status;
            await repo.updateEntry(widget.entry);
            ref.invalidate(libraryEntriesProvider);
            if (context.mounted) {
              Navigator.pop(context);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Status changed to ${_getStatusLabel(status)}'),
                  behavior: SnackBarBehavior.floating,
                ),
              );
            }
          },
        );
      }).toList(),
    );
  }

  void _confirmRemove(BuildContext context, WidgetRef ref) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Remove from Library?'),
        content: Text('Are you sure you want to remove "${widget.entry.title}" from your library?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.error,
            ),
            onPressed: () async {
              final navigator = Navigator.of(context);
              final repo = ref.read(libraryRepositoryProvider);
              
              // Delete the entry
              await repo.deleteEntry(widget.entry.id);
              
              // Refresh library
              ref.invalidate(libraryEntriesProvider);
              
              // Close dialog first
              if (dialogContext.mounted) {
                Navigator.of(dialogContext).pop();
              }
              
              // Then close action sheet
              if (context.mounted) {
                navigator.pop();
              }
              
              // Show snackbar
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('${widget.entry.title} removed from library')),
                );
              }
            },
            child: const Text('Remove'),
          ),
        ],
      ),
    );
  }
}

/// Custom sliding segmented control for Library tabs with smooth active pill animation
class _LibrarySegmentedControl extends StatelessWidget {
  final TabController controller;
  final List<String> labels;
  final ValueChanged<int> onTap;

  const _LibrarySegmentedControl({
    required this.controller,
    required this.labels,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      margin: const EdgeInsets.only(left: 16, right: 16, bottom: 12, top: 4),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.07)
            : Colors.black.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(24),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final totalWidth = constraints.maxWidth;
          final tabWidth = totalWidth / labels.length;

          return AnimatedBuilder(
            animation: controller.animation!,
            builder: (context, child) {
              final value = controller.animation?.value ?? controller.index.toDouble();

              return Stack(
                children: [
                  // Sliding indicator pill
                  Positioned(
                    left: value * tabWidth,
                    top: 0,
                    bottom: 0,
                    width: tabWidth,
                    child: Container(
                      margin: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        color: isDark ? Colors.white.withValues(alpha: 0.14) : Colors.white,
                        borderRadius: BorderRadius.circular(20),
                        boxShadow: isDark
                            ? []
                            : [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.08),
                                  blurRadius: 6,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                      ),
                    ),
                  ),
                  // Tab labels row
                  Row(
                    children: List.generate(labels.length, (index) {
                      final distance = (value - index).abs();
                      final double t = (1.0 - distance).clamp(0.0, 1.0);
                      final selectedColor = isDark ? Colors.white : const Color(0xFF0A0A0E);
                      final unselectedColor = isDark
                          ? Colors.white.withValues(alpha: 0.55)
                          : Colors.black.withValues(alpha: 0.50);
                      final textColor = Color.lerp(unselectedColor, selectedColor, t)!;

                      return Expanded(
                        child: Pressable(
                          onTap: () => onTap(index),
                          behavior: HitTestBehavior.opaque,
                          child: Container(
                            height: 38,
                            alignment: Alignment.center,
                            child: Text(
                              labels[index],
                              style: TextStyle(
                                color: textColor,
                                fontWeight: t > 0.5 ? FontWeight.w700 : FontWeight.w500,
                                fontSize: 13.5,
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

/// Music Library view tab inside LibraryScreen
class _MusicLibraryTabView extends ConsumerWidget {
  const _MusicLibraryTabView();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final userPlaylists = ref.watch(userPlaylistsProvider);
    final likedIds = ref.watch(likedSongsProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final favPlaylist = userPlaylists.firstWhere(
      (p) => p.id == 'fav_playlist',
      orElse: () => MusicPlaylist(
        id: 'fav_playlist',
        title: 'Liked Songs',
        description: 'Favorite tracks saved to library',
        trackCount: likedIds.length,
        tracks: const [],
      ),
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 120),
      children: [
        // Liked Songs Banner Card
        Pressable(
          onTap: () => showPlaylistDetailSheet(context, ref, favPlaylist),
          child: Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              gradient: const LinearGradient(
                colors: [Color(0xFF8A2387), Color(0xFFE94057), Color(0xFFF27121)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFFE94057).withValues(alpha: 0.35),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Row(
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: const Icon(Icons.favorite_rounded, color: Colors.white, size: 32),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Liked Songs',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${favPlaylist.tracks.isNotEmpty ? favPlaylist.tracks.length : likedIds.length} tracks · Auto-synced playlist',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.85),
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
                FilledButton.tonal(
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: const Color(0xFFE94057),
                    shape: const CircleBorder(),
                    padding: const EdgeInsets.all(12),
                  ),
                  onPressed: favPlaylist.tracks.isEmpty
                      ? null
                      : () {
                          ref.read(musicPlayerProvider.notifier).playTrack(
                                favPlaylist.tracks.first,
                                queue: favPlaylist.tracks,
                                index: 0,
                              );
                        },
                  child: const Icon(Icons.play_arrow_rounded, size: 28),
                ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 24),

        // Section header for Custom Playlists
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Your Playlists (${userPlaylists.length})',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
            ),
            FilledButton.tonalIcon(
              onPressed: () => showCreatePlaylistDialog(context, ref),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('New Playlist', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
            ),
          ],
        ),

        const SizedBox(height: 14),

        // List of Playlists
        ...userPlaylists.map((pl) {
          return Container(
            margin: const EdgeInsets.only(bottom: 10),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF0A0A0E) : Colors.white,
              borderRadius: BorderRadius.circular(16),
            ),
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              leading: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: pl.thumbnailUrl != null
                    ? CachedNetworkImage(
                        imageUrl: pl.thumbnailUrl!,
                        width: 50,
                        height: 50,
                        fit: BoxFit.cover,
                        errorWidget: (_, __, ___) => _plIconFallback(isDark),
                      )
                    : _plIconFallback(isDark),
              ),
              title: Text(
                pl.title,
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
              ),
              subtitle: Text(
                '${pl.trackCount} songs · ${pl.description ?? "Playlist"}',
                style: TextStyle(
                  fontSize: 12,
                  color: isDark ? Colors.white60 : Colors.black54,
                ),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (pl.tracks.isNotEmpty)
                    IconButton(
                      icon: const Icon(Icons.play_circle_filled_rounded, color: AppColors.primary, size: 30),
                      onPressed: () {
                        ref.read(musicPlayerProvider.notifier).playTrack(
                              pl.tracks.first,
                              queue: pl.tracks,
                              index: 0,
                            );
                      },
                    ),
                  const Icon(Icons.chevron_right_rounded, color: Colors.white38),
                ],
              ),
              onTap: () => showPlaylistDetailSheet(context, ref, pl),
            ),
          );
        }),
      ],
    );
  }

  Widget _plIconFallback(bool isDark) {
    return Container(
      width: 50,
      height: 50,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF26262E) : const Color(0xFFE5E5EA),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(
        Icons.queue_music_rounded,
        color: isDark ? Colors.white38 : Colors.black38,
        size: 26,
      ),
    );
  }
}

/// Downloaded YouTube Videos section inside the Library tab
class _DownloadedVideosTabView extends ConsumerWidget {
  final String searchQuery;

  const _DownloadedVideosTabView({this.searchQuery = ''});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dlState = ref.watch(youtubeDownloadsProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final query = searchQuery.trim().toLowerCase();

    final videos = query.isEmpty
        ? dlState.videos
        : dlState.videos
            .where((v) =>
                v.title.toLowerCase().contains(query) ||
                v.channelName.toLowerCase().contains(query))
            .toList();

    final activeEntries = dlState.progressByVideoId.entries.toList();

    if (videos.isEmpty && activeEntries.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.video_library_outlined,
                size: 56,
                color: isDark ? Colors.white24 : Colors.black26,
              ),
              const SizedBox(height: 14),
              Text(
                query.isNotEmpty
                    ? 'No matching downloaded videos'
                    : 'No Downloaded YouTube Videos',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white70 : Colors.black87,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Tap Download on any YouTube video to save up to 4K offline.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: isDark ? Colors.white38 : Colors.black45,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 120),
      children: [
        if (activeEntries.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              'Downloading',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: isDark ? Colors.white70 : Colors.black87,
              ),
            ),
          ),
          ...activeEntries.map((entry) {
            final status = dlState.statusByVideoId[entry.key] ?? 'Downloading...';
            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: AppColors.appleGlassDecoration(isDark: isDark, radius: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    status,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: entry.value.clamp(0.0, 1.0),
                    color: const Color(0xFFE52D27),
                  ),
                ],
              ),
            );
          }),
          const SizedBox(height: 8),
        ],
        ...videos.map((video) {
          return Pressable(
            onTap: () {
              ref.read(musicPlayerProvider.notifier).pause();
              ref.read(activeYouTubeVideoProvider.notifier).state =
                  video.toVideoItem();
              ref.read(isYouTubePlayerExpandedProvider.notifier).state = true;
            },
            child: Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(10),
              decoration: AppColors.appleGlassDecoration(isDark: isDark, radius: 16),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: CachedNetworkImage(
                      imageUrl: video.thumbnailUrl,
                      width: 120,
                      height: 68,
                      fit: BoxFit.cover,
                      errorWidget: (_, _, _) => Container(
                        width: 120,
                        height: 68,
                        color: Colors.black26,
                        child: const Icon(Icons.play_arrow_rounded, color: Colors.white54),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          video.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: isDark ? Colors.white : Colors.black87,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${video.channelName} · ${video.formattedSize}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: isDark ? Colors.white54 : Colors.black54,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFFE52D27).withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            video.qualityLabel,
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFFE52D27),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(
                      Icons.delete_outline_rounded,
                      color: isDark ? Colors.white54 : Colors.black45,
                    ),
                    onPressed: () {
                      ref
                          .read(youtubeDownloadsProvider.notifier)
                          .deleteDownload(video.videoId);
                    },
                  ),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }
}
