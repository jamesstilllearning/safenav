/// SAFENAV CAVITE - Destination Directory screen.
///
/// A directory of all campus destinations (buildings, rooms, facilities,
/// emergency exits, assembly points) with search and category filtering.
///
/// Each destination is resolved to its SVG navigation graph zone so the user
/// can see whether routing is available. Tapping a routable destination opens
/// the route screen; tapping a non-routable destination shows an info message.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/models/navigation_models.dart';
import '../providers/navigation_providers.dart';
import '../../../../core/router/app_routes.dart';
import '../../../../shared/widgets/widgets.dart';

/// Design tokens for the Destination Directory screen.
class _DirectoryTokens {
  const _DirectoryTokens._();
  static const Color mapBackground = Color(0xFFCCFAFF);
  static const Color blue = Color(0xFF0720C0);
  static const Color muted = Color(0xFF5D5D5D);
  static const Color notRoutable = Color(0xFF9E9E9E); // grey
}

/// Destination Directory screen.
class DestinationDirectoryScreen extends ConsumerStatefulWidget {
  const DestinationDirectoryScreen({super.key});

  @override
  ConsumerState<DestinationDirectoryScreen> createState() =>
      _DestinationDirectoryScreenState();
}

class _DestinationDirectoryScreenState
    extends ConsumerState<DestinationDirectoryScreen> {
  final TextEditingController _searchController = TextEditingController();
  DestinationCategory? _selectedCategory;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    ref.read(searchQueryProvider.notifier).state = value;
  }

  void _onDestinationTapped(DirectoryDestination entry) {
    if (!entry.isRoutable) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'No graph route available for "${entry.destination.name}" '
            '(no pathway nodes in ${entry.svgZone?.id ?? 'this zone'}).',
          ),
          backgroundColor: _DirectoryTokens.notRoutable,
          duration: const Duration(seconds: 4),
        ),
      );
      return;
    }
    ref.read(selectedNavigationDestinationZoneProvider.notifier).state =
        entry.svgZone!.id;
    context.push(AppRoutes.navigationRouteRoute(entry.svgZone!.id));
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final directoryAsync = ref.watch(destinationDirectoryProvider);
    final categoriesAsync = ref.watch(destinationCategoriesProvider);

    return Scaffold(
      backgroundColor: _DirectoryTokens.mapBackground,
      body: Column(
        children: [
          // Header
          SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                children: [
                  AppIconButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: Icons.arrow_back,
                    tooltip: 'Back to navigation',
                    semanticLabel: 'Back to navigation screen',
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Destination Directory',
                      style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Search bar
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: 'Search building, room, or facility',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchController.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchController.clear();
                          ref.read(searchQueryProvider.notifier).state = '';
                        },
                      )
                    : null,
                filled: true,
                fillColor: Colors.white,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
                contentPadding: const EdgeInsets.symmetric(vertical: 14),
              ),
              onChanged: _onSearchChanged,
            ),
          ),

          // Category filter chips
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SizedBox(
              height: 40,
              child: switch (categoriesAsync) {
                AsyncData(value: final categories) =>
                    ListView.builder(
                      scrollDirection: Axis.horizontal,
                      itemCount: categories.length,
                      itemBuilder: (context, index) {
                        final cat = categories[index];
                        final selected = _selectedCategory == cat.category;
                        return Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: FilterChip(
                            label: Text(
                              _categoryLabel(cat.category),
                              style: TextStyle(
                                color: selected ? Colors.white : _DirectoryTokens.muted,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            selected: selected,
                            onSelected: (value) => setState(() {
                              _selectedCategory = value ? cat.category : null;
                            }),
                            backgroundColor: Colors.white,
                            selectedColor: _DirectoryTokens.blue,
                            checkmarkColor: Colors.white,
                            labelPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                            ),
                            padding: EdgeInsets.zero,
                            side: BorderSide(
                              color: selected
                                  ? _DirectoryTokens.blue
                                  : colorScheme.outlineVariant,
                            ),
                          ),
                        );
                      },
                    ),
                AsyncError(value: final error) =>
                    Center(child: Text('Failed to load categories: $error')),
                _ => const Center(child: CircularProgressIndicator()),
              },
            ),
          ),

          // Destination list
          Expanded(
            child: switch (directoryAsync) {
              AsyncData(value: final directory) => _buildDestinationList(
                    context,
                    directory,
                    colorScheme,
                  ),
              AsyncError(value: final error) =>
                  Center(child: Text('Failed to load destinations: $error')),
              _ => const Center(child: CircularProgressIndicator()),
            },
          ),
        ],
      ),
    );
  }

  Widget _buildDestinationList(
    BuildContext context,
    List<DirectoryDestination> directory,
    ColorScheme colorScheme,
  ) {
    final query = ref.watch(searchQueryProvider).toLowerCase();
    final filtered = directory.where((entry) {
      if (_selectedCategory != null && entry.category != _selectedCategory) {
        return false;
      }
      if (query.isNotEmpty) {
        final name = entry.destination.name.toLowerCase();
        final desc = (entry.destination.description ?? '').toLowerCase();
        final building = (entry.destination.buildingId ?? '').toLowerCase();
        return name.contains(query) ||
            desc.contains(query) ||
            building.contains(query);
      }
      return true;
    }).toList()
      ..sort((a, b) => a.destination.name.compareTo(b.destination.name));

    if (filtered.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.search_off, size: 48, color: Colors.grey),
            const SizedBox(height: 16),
            Text(
              'No destinations found',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              'Try adjusting your search or category filter.',
              style: TextStyle(color: _DirectoryTokens.muted),
            ),
          ],
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      itemCount: filtered.length,
      itemBuilder: (context, index) {
        final entry = filtered[index];
        return _DestinationTile(
          entry: entry,
          onTap: () => _onDestinationTapped(entry),
        );
      },
    );
  }

  String _categoryLabel(DestinationCategory category) {
    switch (category) {
      case DestinationCategory.building:
        return 'Buildings';
      case DestinationCategory.room:
        return 'Rooms';
      case DestinationCategory.facility:
        return 'Facilities';
      case DestinationCategory.emergency:
        return 'Emergency Exits';
      case DestinationCategory.assembly:
        return 'Assembly Points';
    }
  }
}

/// A single destination entry in the directory list.
class _DestinationTile extends StatelessWidget {
  final DirectoryDestination entry;
  final VoidCallback onTap;

  const _DestinationTile({required this.entry, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final dest = entry.destination;
    final isRoutable = entry.isRoutable;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: Container(
          width: 40,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _categoryColor(entry.category).withValues(alpha: 0.15),
            shape: BoxShape.circle,
          ),
          child: Icon(
            _categoryIcon(entry.category),
            color: _categoryColor(entry.category),
            size: 20,
          ),
        ),
        title: Text(
          dest.name,
          style: const TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 15,
          ),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 2),
            Row(
              children: [
                Text(
                  dest.type.displayName,
                  style: const TextStyle(fontSize: 12, color: Colors.black54),
                ),
                if (dest.buildingId != null && dest.buildingId!.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Text(
                    '• Building ${dest.buildingId}',
                    style: const TextStyle(fontSize: 12, color: Colors.black54),
                  ),
                ],
                if (dest.floorId != null && dest.floorId!.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Text(
                    '• Floor ${dest.floorId}',
                    style: const TextStyle(fontSize: 12, color: Colors.black54),
                  ),
                ],
                if (dest.roomName != null && dest.roomName!.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Text(
                    '• ${dest.roomName}',
                    style: const TextStyle(fontSize: 12, color: Colors.black54),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: isRoutable
                        ? Colors.green.withValues(alpha: 0.15)
                        : Colors.grey.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    isRoutable
                        ? 'Routeable in graph (${entry.svgNodes.length} node(s))'
                        : 'No graph route available',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: isRoutable
                          ? Colors.green.shade700
                          : Colors.grey.shade700,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
        trailing: isRoutable
            ? const Icon(Icons.chevron_right, color: Colors.black45)
            : const Icon(Icons.info_outline, color: Colors.grey),
        onTap: onTap,
      ),
    );
  }

  Color _categoryColor(DestinationCategory category) {
    switch (category) {
      case DestinationCategory.building:
        return const Color(0xFF2196F3); // blue
      case DestinationCategory.room:
        return const Color(0xFF4CAF50); // green
      case DestinationCategory.facility:
        return const Color(0xFFFF9800); // orange
      case DestinationCategory.emergency:
        return const Color(0xFFF44336); // red
      case DestinationCategory.assembly:
        return const Color(0xFFFFEB3B); // yellow
    }
  }

  IconData _categoryIcon(DestinationCategory category) {
    switch (category) {
      case DestinationCategory.building:
        return Icons.apartment;
      case DestinationCategory.room:
        return Icons.meeting_room;
      case DestinationCategory.facility:
        return Icons.store;
      case DestinationCategory.emergency:
        return Icons.emergency;
      case DestinationCategory.assembly:
        return Icons.group;
    }
  }
}
