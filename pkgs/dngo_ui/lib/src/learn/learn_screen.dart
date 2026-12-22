import 'package:dartnative/dartnative.dart';

import '../launcher/project_card.dart';
import '../theme/host_ui_theme.dart';
import 'basic_examples.dart';
import 'learn_widgets.dart';
import 'plugin_examples.dart';

/// Interactive catalog of DartNative Go Basic widget & native Plugin examples.
///
/// Embedded as the middle tab of [HostLauncher]. Tapping any row pushes a
/// [LearnDetailPage] displaying Title, Description, Interactive Preview, and
/// Minimal Commented Code in a single [Column].
class LearnScreen extends StatefulWidget {
  final String themeMode;

  const LearnScreen({
    super.key,
    this.themeMode = 'system',
  });

  @override
  State<LearnScreen> createState() => _LearnScreenState();
}

class _LearnScreenState extends State<LearnScreen> {
  late final List<LearnExampleEntry> _basicItems = buildBasicLearnExamples();
  late final List<LearnExampleEntry> _pluginItems = buildPluginLearnExamples();
  final TextEditingController _searchController = TextEditingController();

  int _filterIndex = 0; // 0 = All, 1 = Basics, 2 = Plugins
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<LearnExampleEntry> _filterList(List<LearnExampleEntry> items) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return items;
    return [
      for (final item in items)
        if (item.title.toLowerCase().contains(q) ||
            item.subtitle.toLowerCase().contains(q) ||
            item.description.toLowerCase().contains(q) ||
            (item.packageName?.toLowerCase().contains(q) ?? false))
          item,
    ];
  }

  void _openExample(LearnExampleEntry entry) {
    Navigator.of(context).push(
      PageRoute(
        builder: (_) => LearnDetailPage(
          entry: entry,
          themeMode: widget.themeMode,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final basics = _filterIndex == 2
        ? const <LearnExampleEntry>[]
        : _filterList(_basicItems);
    final plugins = _filterIndex == 1
        ? const <LearnExampleEntry>[]
        : _filterList(_pluginItems);
    final totalCount = _basicItems.length + _pluginItems.length;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Search input
          Container(
            decoration: BoxDecoration(
              color: theme.secondary,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: theme.border, width: 1),
            ),
            child: TextField(
              controller: _searchController,
              style: TextStyle(
                fontSize: 14,
                color: theme.foreground,
              ),
              cursorColor: theme.primary,
              decoration: InputDecoration(
                hintText: 'Search widgets & plugins…',
                hintStyle: TextStyle(
                  fontSize: 14,
                  color: theme.mutedForeground,
                ),
                filled: false,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 11,
                ),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
              ),
              prefixIcon: CupertinoIcons.search,
              prefixIconColor: theme.mutedForeground,
              prefixIconPadding: const EdgeInsets.only(left: 10, right: 6),
              clearButtonMode: ClearButtonMode.whileEditing,
              onChanged: (value) => setState(() => _query = value),
            ),
          ),
          const SizedBox(height: 12),

          // Category filter pills
          LearnChipSelector(
            labels: [
              'All ($totalCount)',
              'Basics (${_basicItems.length})',
              'Plugins (${_pluginItems.length})',
            ],
            selectedIndex: _filterIndex,
            onSelected: (int index) => setState(() => _filterIndex = index),
          ),
          const SizedBox(height: 18),

          if (basics.isEmpty && plugins.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 40),
              child: Center(
                child: Text(
                  'No examples match "$_query"',
                  style: TextStyle(
                    fontSize: 14,
                    color: theme.mutedForeground,
                  ),
                ),
              ),
            ),

          if (basics.isNotEmpty) ...[
            _buildSectionHeader(
              context,
              title: 'BASICS',
              subtitle: 'Interactive layout, sheets, dialogs & navigation',
            ),
            const SizedBox(height: 6),
            _buildGroupedList(context, basics),
            const SizedBox(height: 24),
          ],

          if (plugins.isNotEmpty) ...[
            _buildSectionHeader(
              context,
              title: 'PLUGINS',
              subtitle: 'Native hardware & OS capabilities bundled in dngo',
            ),
            const SizedBox(height: 6),
            _buildGroupedList(context, plugins),
          ],
        ],
      ),
    );
  }

  Widget _buildSectionHeader(
    BuildContext context, {
    required String title,
    required String subtitle,
  }) {
    final theme = context.theme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: theme.mutedForeground,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          subtitle,
          style: TextStyle(
            fontSize: 12.5,
            color: theme.mutedForeground,
          ),
        ),
      ],
    );
  }

  Widget _buildGroupedList(
    BuildContext context,
    List<LearnExampleEntry> entries,
  ) {
    final theme = context.theme;
    return ListView.separated(
      itemCount: entries.length,
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      physics: const NeverScrollableScrollPhysics(),
      separatorBuilder: (context, index) => Divider(
        color: theme.background,
        height: 2,
        thickness: 2,
      ),
      itemBuilder: (context, index) {
        final entry = entries[index];
        final position = ProjectPosition.at(index, entries.length);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _openExample(entry),
          child: ClipRRect(
            borderRadius: position == ProjectPosition.firstAndLast
                ? BorderRadius.circular(15)
                : BorderRadius.vertical(
                    top: position == ProjectPosition.first
                        ? const Radius.circular(20)
                        : const Radius.circular(0),
                    bottom: position == ProjectPosition.last
                        ? const Radius.circular(20)
                        : const Radius.circular(0),
                  ),
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 12,
              ),
              color: theme.secondary,
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: theme.card,
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: theme.border, width: 1),
                    ),
                    child: Center(
                      child: Icon(
                        entry.icon,
                        size: 19,
                        color: theme.primary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.title,
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w600,
                            color: theme.cardForeground,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          entry.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: theme.mutedForeground,
                          ),
                        ),
                        if (entry.packageName != null) ...[
                          const SizedBox(height: 3),
                          Text(
                            entry.packageName!,
                            style: TextStyle(
                              fontSize: 11,
                              fontFamily: 'Courier',
                              color: theme.primary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    CupertinoIcons.chevron_forward,
                    size: 16,
                    color: theme.mutedForeground,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
