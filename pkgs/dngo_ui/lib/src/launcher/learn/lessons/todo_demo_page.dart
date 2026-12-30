import 'dart:convert';
import 'dart:io';

import 'package:dartnative/dartnative.dart';
import 'package:dartnative_shared_preferences/dartnative_shared_preferences.dart';

import '../../../theme/host_ui_theme.dart';

const _todosPrefsKey = 'learn_todos_v1';

class _TodoItem {
  _TodoItem({required this.id, required this.title, this.done = false});

  final String id;
  final String title;
  bool done;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'done': done,
      };

  static _TodoItem fromJson(Map<String, dynamic> json) => _TodoItem(
        id: json['id']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        done: json['done'] == true,
      );
}

/// Full-screen persistent Todo app powered by `dartnative_shared_preferences`.
class TodoDemoPage extends StatefulWidget {
  const TodoDemoPage({super.key});

  @override
  State<TodoDemoPage> createState() => _TodoDemoPageState();
}

class _TodoDemoPageState extends State<TodoDemoPage> {
  final TextEditingController _inputController = TextEditingController();
  List<_TodoItem> _todos = <_TodoItem>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadTodos();
  }

  @override
  void dispose() {
    _inputController.dispose();
    super.dispose();
  }

  Future<void> _loadTodos() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_todosPrefsKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw) as List<dynamic>;
        _todos = [
          for (final item in decoded)
            _TodoItem.fromJson(item as Map<String, dynamic>),
        ];
      }
    } catch (_) {}
    if (mounted) {
      setState(() => _loading = false);
    }
  }

  Future<void> _saveTodos() async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode([for (final t in _todos) t.toJson()]);
    await prefs.setString(_todosPrefsKey, encoded);
  }

  Future<void> _addTodo() async {
    final title = _inputController.text.trim();
    if (title.isEmpty) return;
    _inputController.clear();
    setState(() {
      _todos.insert(
        0,
        _TodoItem(
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          title: title,
        ),
      );
    });
    await _saveTodos();
  }

  Future<void> _toggleTodo(int index) async {
    setState(() {
      _todos[index].done = !_todos[index].done;
    });
    await _saveTodos();
  }

  Future<void> _deleteTodo(int index) async {
    setState(() {
      _todos.removeAt(index);
    });
    await _saveTodos();
  }

  Future<void> _clearCompleted() async {
    setState(() {
      _todos.removeWhere((t) => t.done);
    });
    await _saveTodos();
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final doneCount = _todos.where((t) => t.done).length;

    return Scaffold(
      backgroundColor: theme.background,
      appBar: AppBar(
        brightness: theme.brightness,
        backgroundColor: Platform.isAndroid ? theme.background : null,
        automaticallyImplyLeading: true,
        title: Text(
          'Todos ($doneCount/${_todos.length})',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: theme.foreground,
          ),
        ),
        actions: [
          if (doneCount > 0)
            BarButtonItem(
              title: 'Clear Done',
              onPressed: _clearCompleted,
            ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          children: [
            // Add todo input bar
            Row(
              children: [
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: theme.secondary,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: theme.border, width: 1),
                    ),
                    child: TextField(
                      controller: _inputController,
                      style: TextStyle(fontSize: 15, color: theme.foreground),
                      decoration: InputDecoration(
                        hintText: 'Add a task…',
                        hintStyle: TextStyle(color: theme.mutedForeground),
                        border: InputBorder.none,
                      ),
                      onSubmitted: (_) => _addTodo(),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _addTodo,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: theme.foreground,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      'Add',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: theme.background,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Expanded(
              child: _loading
                  ? Center(
                      child: Text(
                        'Loading…',
                        style: TextStyle(color: theme.mutedForeground),
                      ),
                    )
                  : _todos.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                CupertinoIcons.checkmark_circle,
                                size: 36,
                                color: theme.mutedForeground,
                              ),
                              const SizedBox(height: 10),
                              Text(
                                'No tasks yet',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: theme.foreground,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Tasks persist across restarts with SharedPreferences.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: theme.mutedForeground,
                                ),
                              ),
                            ],
                          ),
                        )
                      : ListView.separated(
                          itemCount: _todos.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 8),
                          itemBuilder: (_, index) {
                            final item = _todos[index];
                            return Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 12,
                              ),
                              decoration: BoxDecoration(
                                color: theme.secondary,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: theme.border,
                                  width: 1,
                                ),
                              ),
                              child: Row(
                                children: [
                                  GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => _toggleTodo(index),
                                    child: Icon(
                                      item.done
                                          ? CupertinoIcons.checkmark_circle_fill
                                          : CupertinoIcons.circle,
                                      size: 22,
                                      color: item.done
                                          ? const Color(0xFF22C55E)
                                          : theme.mutedForeground,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTap: () => _toggleTodo(index),
                                      child: Text(
                                        item.title,
                                        style: TextStyle(
                                          fontSize: 14.5,
                                          fontWeight: FontWeight.w500,
                                          color: item.done
                                              ? theme.mutedForeground
                                              : theme.foreground,
                                          decoration: item.done
                                              ? TextDecoration.lineThrough
                                              : TextDecoration.none,
                                        ),
                                      ),
                                    ),
                                  ),
                                  GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => _deleteTodo(index),
                                    child: Padding(
                                      padding: const EdgeInsets.only(left: 8),
                                      child: Icon(
                                        CupertinoIcons.xmark_circle_fill,
                                        size: 18,
                                        color: theme.mutedForeground,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}
