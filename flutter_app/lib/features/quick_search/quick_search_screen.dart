// Copyright (C) 2026 Gerald Hofbauer <info@geraldhofbauer.net>
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU Affero General Public License as
// published by the Free Software Foundation, either version 3 of the
// License, or (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU Affero General Public License for more details.
//
// You should have received a copy of the GNU Affero General Public License
// along with this program.  If not, see <https://www.gnu.org/licenses/>.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/models.dart';
import '../../core/theme/app_theme.dart';
import '../../core/util/entry_copy.dart';
import '../../core/util/entry_tags.dart';
import '../../core/util/search_words.dart';
import '../../shared/widgets/entry_type_icon.dart';
import '../entries/entries_list_screen.dart';
import 'quick_search_controller.dart';

/// Height of one result row; fixed, so keyboard selection can scroll to it.
const _rowExtent = 60.0;

String _copyLabel(CopyField f) => switch (f) {
  CopyField.username => 'Copy username',
  CopyField.password => 'Copy password',
  CopyField.totp => 'Copy 2FA code',
};

String _copiedLabel(CopyField f) => switch (f) {
  CopyField.username => 'Username copied',
  CopyField.password => 'Password copied',
  CopyField.totp => '2FA code copied',
};

/// The vault entries matching [query] (words in any order, `#tag` tokens
/// as filters), favourites first, then by name.
List<EntryResponse> quickSearchResults(
  List<EntryResponse> entries,
  SearchIndex index,
  String query,
) {
  final q = parseTagQuery(query);
  final words = searchWords(q.text);
  return entries
      .where(
        (e) =>
            hasAllTags(index.tagsFor(e.id), q.tags) &&
            matchesAllWords(words, [e.name, e.url, index.text[e.id]]),
      )
      .toList()
    ..sort((a, b) {
      if (a.favorite != b.favorite) return a.favorite ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
}

/// The compact search window: type, pick an entry, copy or open it.
class QuickSearchScreen extends ConsumerStatefulWidget {
  const QuickSearchScreen({super.key});

  @override
  ConsumerState<QuickSearchScreen> createState() => _QuickSearchScreenState();
}

class _QuickSearchScreenState extends ConsumerState<QuickSearchScreen> {
  final _query = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: 'quick-search-field');
  final _firstMenuItem = FocusNode(debugLabel: 'quick-search-menu');
  final _scroll = ScrollController();
  final _menus = <String, MenuController>{};
  int _selected = 0;
  String? _status;
  bool _copying = false;

  @override
  void dispose() {
    _query.dispose();
    _searchFocus.dispose();
    _firstMenuItem.dispose();
    _scroll.dispose();
    super.dispose();
  }

  MenuController _menuFor(String id) =>
      _menus.putIfAbsent(id, MenuController.new);

  void _move(int delta, int count) {
    if (count == 0) return;
    setState(() => _selected = (_selected + delta).clamp(0, count - 1));
    if (!_scroll.hasClients) return;
    final top = _selected * _rowExtent;
    final view = _scroll.position.viewportDimension;
    if (top < _scroll.offset) {
      _scroll.jumpTo(top);
    } else if (top + _rowExtent > _scroll.offset + view) {
      _scroll.jumpTo(top + _rowExtent - view);
    }
  }

  void _openMenu(EntryResponse entry, EntryCopyInfo? info) {
    if (info == null || info.fields.isEmpty) {
      setState(() => _status = 'Nothing to copy in ${entry.name}');
      return;
    }
    _menuFor(entry.id).open();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_firstMenuItem.context != null) _firstMenuItem.requestFocus();
    });
  }

  Future<void> _copy(EntryResponse entry, CopyField field) async {
    if (_copying) return;
    _copying = true;
    String? value;
    try {
      value = await ref.read(copyFieldReaderProvider)(entry.id, field);
    } catch (_) {
      value = null;
    }
    if (!mounted) return;
    if (value == null) {
      _copying = false;
      setState(() => _status = 'Could not read ${entry.name}');
      return;
    }
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    setState(() => _status = _copiedLabel(field));
    // Long enough to read, then out of the way.
    await Future<void>.delayed(const Duration(milliseconds: 450));
    _copying = false;
    if (mounted) await ref.read(quickSearchProvider.notifier).dismiss();
  }

  void _openInVault(EntryResponse entry) =>
      ref.read(quickSearchProvider.notifier).openEntry(entry.id);

  @override
  Widget build(BuildContext context) {
    final entries =
        ref.watch(entriesProvider).valueOrNull ?? const <EntryResponse>[];
    final index =
        ref.watch(searchIndexProvider).valueOrNull ?? SearchIndex.empty;
    final results = quickSearchResults(entries, index, _query.text);
    if (_selected >= results.length && results.isNotEmpty) {
      _selected = results.length - 1;
    }
    EntryResponse? selected() => results.isEmpty
        ? null
        : results[_selected.clamp(0, results.length - 1)];

    // Only while the search field has the focus: in the open copy menu,
    // Enter and the arrows belong to the menu.
    final fieldKeys = <ShortcutActivator, VoidCallback>{
      const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
          _move(1, results.length),
      const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
          _move(-1, results.length),
      const SingleActivator(LogicalKeyboardKey.enter): () {
        final e = selected();
        if (e != null) _openMenu(e, index.copy[e.id]);
      },
      const SingleActivator(LogicalKeyboardKey.numpadEnter): () {
        final e = selected();
        if (e != null) _openMenu(e, index.copy[e.id]);
      },
      const SingleActivator(LogicalKeyboardKey.enter, shift: true): () {
        final e = selected();
        if (e != null) _openInVault(e);
      },
    };

    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
              child: CallbackShortcuts(
                bindings: fieldKeys,
                child: TextField(
                  key: const ValueKey('quick-search-field'),
                  controller: _query,
                  focusNode: _searchFocus,
                  autofocus: true,
                  decoration: const InputDecoration(
                    hintText: 'Search vault',
                    prefixIcon: Icon(Icons.search),
                    isDense: true,
                  ),
                  onChanged: (_) => setState(() {
                    _selected = 0;
                    _status = null;
                    if (_scroll.hasClients) _scroll.jumpTo(0);
                  }),
                ),
              ),
            ),
            Expanded(
              child: results.isEmpty
                  ? Center(
                      child: Text(
                        entries.isEmpty ? '' : 'No entries found',
                        style: const TextStyle(color: AppTheme.onBgDim),
                      ),
                    )
                  : ListView.builder(
                      controller: _scroll,
                      itemExtent: _rowExtent,
                      itemCount: results.length,
                      itemBuilder: (_, i) =>
                          _row(results[i], index.copy[results[i].id], i),
                    ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: AppTheme.border)),
              ),
              child: Text(
                _status ?? 'Enter copies, Shift+Enter opens, Esc closes',
                key: const ValueKey('quick-search-status'),
                style: TextStyle(
                  color: _status == null ? AppTheme.onBgDim : AppTheme.green,
                  fontSize: 12,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(EntryResponse entry, EntryCopyInfo? info, int i) {
    final host = Uri.tryParse(entry.url)?.host ?? '';
    final subtitle = [
      info?.username ?? '',
      host.isNotEmpty ? host : entry.url,
    ].where((s) => s.isNotEmpty).join(' · ');
    final fields = info?.fields ?? const <CopyField>[];
    return ListTile(
      key: ValueKey('quick-result-${entry.id}'),
      selected: i == _selected,
      selectedTileColor: AppTheme.greenFaint,
      leading: EntryTypeIcon(entry.type),
      title: Row(
        children: [
          if (entry.favorite)
            const Padding(
              padding: EdgeInsets.only(right: 4),
              child: Icon(Icons.star, size: 14, color: AppTheme.amber),
            ),
          Expanded(
            child: Text(
              entry.name,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 14),
            ),
          ),
        ],
      ),
      subtitle: subtitle.isEmpty
          ? null
          : Text(
              subtitle,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: AppTheme.onBgDim, fontSize: 12),
            ),
      onTap: () {
        setState(() => _selected = i);
        _openMenu(entry, info);
      },
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          MenuAnchor(
            controller: _menuFor(entry.id),
            onClose: () {
              if (mounted && !_copying) _searchFocus.requestFocus();
            },
            menuChildren: [
              for (final (n, f) in fields.indexed)
                MenuItemButton(
                  key: ValueKey('quick-copy-${f.name}'),
                  focusNode: n == 0 ? _firstMenuItem : null,
                  onPressed: () => _copy(entry, f),
                  child: Text(_copyLabel(f)),
                ),
            ],
            builder: (_, controller, _) => IconButton(
              key: ValueKey('quick-copy-${entry.id}'),
              tooltip: 'Copy',
              icon: const Icon(Icons.content_copy, size: 18),
              onPressed: fields.isEmpty
                  ? null
                  : () {
                      setState(() => _selected = i);
                      controller.isOpen
                          ? controller.close()
                          : _openMenu(entry, info);
                    },
            ),
          ),
          IconButton(
            key: ValueKey('quick-open-${entry.id}'),
            tooltip: 'Open in vault',
            icon: const Icon(Icons.open_in_new, size: 18),
            onPressed: () => _openInVault(entry),
          ),
        ],
      ),
    );
  }
}
