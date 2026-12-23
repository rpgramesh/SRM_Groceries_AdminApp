// Admin category management: Products / Settings > Categories.
// Categories live in Firestore `categories/{id}` and merge over the
// built-in defaults. Customer chips read the same collection live.
// Disabling hides the Customer chip; existing products stay unchanged
// and remain visible under All/search and in Admin.

import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'firebase_options.dart';
import 'models.dart';
import 'store.dart';

class CategoriesPage extends StatefulWidget {
  const CategoriesPage({super.key, required this.store});

  final AdminStore store;

  @override
  State<CategoriesPage> createState() => _CategoriesPageState();
}

class _CategoriesPageState extends State<CategoriesPage> {
  String search = '';
  bool savingDefaults = false;

  AdminStore get store => widget.store;

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _editCategory(ShopCategory? existing) async {
    final name = TextEditingController(text: existing?.name ?? '');
    final emoji = TextEditingController(text: existing?.emoji ?? '🛒');
    final sort = TextEditingController(
      text: '${existing?.sortOrder ?? (store.categories.length + 1) * 10}',
    );
    var isActive = existing?.isActive ?? true;
    final formKey = GlobalKey<FormState>();
    const emojiChoices = <String>[
      '🛒', '🌾', '🌶️', '🥛', '🍪', '❄️', '🥦', '🍎', '☕',
      '🧃', '🍯', '🧴', '🪔', '🍬', '🥚', '🍞', '🧀', '🥩',
    ];

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) => Padding(
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            top: 20,
            bottom: MediaQuery.of(context).viewInsets.bottom + 20,
          ),
          child: Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    existing == null ? 'Add category' : 'Edit category',
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w900,
                      color: kGreen,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'New categories appear in Add/Edit product and in '
                    'Customer category chips after saving.',
                    style: TextStyle(color: kMuted),
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: name,
                    decoration:
                        const InputDecoration(labelText: 'Category name'),
                    validator: (value) =>
                        (value == null || value.trim().isEmpty)
                            ? 'Enter category name'
                            : null,
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: <Widget>[
                      SizedBox(
                        width: 100,
                        child: TextFormField(
                          controller: emoji,
                          decoration:
                              const InputDecoration(labelText: 'Icon emoji'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextFormField(
                          controller: sort,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Sort order (lower first)',
                          ),
                          validator: (value) =>
                              int.tryParse((value ?? '').trim()) == null
                                  ? 'Enter a number'
                                  : null,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: <Widget>[
                      for (final choice in emojiChoices)
                        ChoiceChip(
                          label: Text(choice),
                          selected: emoji.text.trim() == choice,
                          onSelected: (_) =>
                              setSheetState(() => emoji.text = choice),
                        ),
                    ],
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Active'),
                    subtitle: const Text(
                      'Off hides this category chip in Customer app. '
                      'Existing products are not deleted.',
                    ),
                    value: isActive,
                    activeThumbColor: kGreen,
                    onChanged: (value) =>
                        setSheetState(() => isActive = value),
                  ),
                  if (existing != null &&
                      store.productCountForCategory(existing.name) > 0)
                    Text(
                      '${store.productCountForCategory(existing.name)} '
                      'products use this category. Renaming updates only '
                      'their category label; price, stock and barcodes '
                      'stay unchanged.',
                      style: const TextStyle(color: kMuted),
                    ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () {
                        if (formKey.currentState?.validate() ?? false) {
                          Navigator.of(sheetContext).pop(true);
                        }
                      },
                      child: Text(
                          existing == null ? 'Add category' : 'Save category'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (saved != true || !mounted) return;
    final category = ShopCategory(
      id: existing?.id ?? '',
      name: name.text.trim(),
      emoji: emoji.text.trim().isEmpty ? '🛒' : emoji.text.trim(),
      sortOrder: int.tryParse(sort.text.trim()) ?? 999,
      isActive: isActive,
      isDefault: existing?.isDefault ?? false,
    );
    final error =
        await store.saveCategory(category, previousName: existing?.name);
    _snack(error ??
        (existing == null
            ? 'Category added: ${category.name}'
            : 'Category saved: ${category.name}'));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final query = search.trim().toLowerCase();
        final visible = store.categories
            .where((category) =>
                query.isEmpty ||
                category.name.toLowerCase().contains(query))
            .toList();
        // Product categories without a document yet, shown honestly so
        // Admin can create/manage them instead of them being hidden.
        final known = store.categories
            .map((category) => normalizeCategoryName(category.name))
            .toSet();
        final unknownNames = store.products
            .map((product) => product.category.trim())
            .where((name) =>
                name.isNotEmpty &&
                !known.contains(normalizeCategoryName(name)) &&
                (query.isEmpty || name.toLowerCase().contains(query)))
            .toSet()
            .toList()
          ..sort();

        return Scaffold(
          appBar: AppBar(title: const Text('Categories')),
          floatingActionButton: FloatingActionButton.extended(
            backgroundColor: kGreen,
            foregroundColor: Colors.white,
            onPressed: () => _editCategory(null),
            icon: const Icon(Icons.add),
            label: const Text('Add category'),
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
            children: <Widget>[
              const Text(
                'Create categories here, then use them in Add/Edit '
                'product. Customer category chips update live from '
                'Firestore.',
                style: TextStyle(color: kMuted),
              ),
              const SizedBox(height: 8),
              Text(
                !kFirebaseConfigured
                    ? 'Sample mode: category changes stay on this device.'
                    : store.categoriesFromFirestore
                        ? 'Source: Firestore categories + built-in defaults.'
                        : 'Built-in defaults shown. Publish updated '
                            'firestore.rules, then add/edit a category '
                            'to save it to Firestore.',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
              if (store.categoriesError != null) ...<Widget>[
                const SizedBox(height: 6),
                Text(
                  store.categoriesError!,
                  style: const TextStyle(color: Colors.red),
                ),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  FilledButton.icon(
                    onPressed: () => _editCategory(null),
                    icon: const Icon(Icons.add),
                    label: const Text('Add category'),
                  ),
                  if (kFirebaseConfigured)
                    OutlinedButton.icon(
                      onPressed: savingDefaults
                          ? null
                          : () async {
                              setState(() => savingDefaults = true);
                              final message = await store
                                  .saveDefaultCategoriesToFirestore();
                              if (!mounted) return;
                              setState(() => savingDefaults = false);
                              if (message != null) _snack(message);
                            },
                      icon: const Icon(Icons.cloud_upload_outlined),
                      label: const Text('Save defaults to Firestore'),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                onChanged: (value) => setState(() => search = value),
                decoration: const InputDecoration(
                  hintText: 'Search categories...',
                  prefixIcon: Icon(Icons.search, color: kGreen),
                ),
              ),
              const SizedBox(height: 12),
              if (visible.isEmpty && unknownNames.isEmpty)
                const Card(
                  child: ListTile(
                    leading: Icon(Icons.category_outlined, color: kGreen),
                    title: Text('No categories match this search'),
                  ),
                ),
              for (final category in visible)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Card(
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: Colors.white,
                        child: Text(categoryIconEmoji(category.name, category.emoji)),
                      ),
                      title: Text(
                        category.name,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      subtitle: Text(
                        '${store.productCountForCategory(category.name)} '
                        'products - sort ${category.sortOrder}'
                        '${category.isDefault ? ' - default' : ''}'
                        '${category.isActive ? '' : ' - disabled (hidden in Customer)'}',
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Switch(
                            value: category.isActive,
                            activeThumbColor: kGreen,
                            onChanged: (value) async {
                              final error = await store.setCategoryActive(
                                  category, value);
                              _snack(error ??
                                  (value
                                      ? 'Category enabled: ${category.name}'
                                      : 'Category disabled: ${category.name}'));
                            },
                          ),
                          IconButton(
                            tooltip: 'Edit category',
                            onPressed: () => _editCategory(category),
                            icon: const Icon(Icons.edit_outlined),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              for (final name in unknownNames)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Card(
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: Colors.white,
                        child: Text(store.categoryEmojiFor(name)),
                      ),
                      title: Text(
                        name,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      subtitle: Text(
                        '${store.productCountForCategory(name)} products - '
                        'from products, not saved as a category yet',
                      ),
                      trailing: IconButton(
                        tooltip: 'Create category',
                        onPressed: () => _editCategory(
                          ShopCategory(
                            id: '',
                            name: name,
                            emoji: store.categoryEmojiFor(name),
                            sortOrder:
                                (store.categories.length + 1) * 10,
                          ),
                        ),
                        icon: const Icon(Icons.add_circle_outline),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
