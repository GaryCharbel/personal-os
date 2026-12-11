/// How often a category is used, overall or within one project.
class CategoryUsage {
  const CategoryUsage(this.category, this.count, {this.projectId});
  final String category;
  final int count;
  final String? projectId;
}

/// Suggests a category for a new task from the ones already in use (pure
/// Dart, offline). Returns null when nothing fits: categories are never
/// invented.
///
/// 1. A matched project: the category its tasks use most.
/// 2. A category named in the title ("Pay electricity bill" -> Bills),
///    ignoring case and a plural "s"; the most used wins a tie.
String? suggestCategory({
  required String title,
  String? projectId,
  required List<CategoryUsage> usage,
}) {
  if (projectId != null) {
    final inProject = usage.where((u) => u.projectId == projectId).toList()
      ..sort((a, b) => b.count.compareTo(a.count));
    if (inProject.isNotEmpty) return inProject.first.category;
  }

  final totals = <String, int>{};
  for (final u in usage) {
    totals[u.category] = (totals[u.category] ?? 0) + u.count;
  }
  final words = title
      .toLowerCase()
      .split(RegExp(r'[^a-z0-9À-ɏ؀-ۿ]+'))
      .where((w) => w.isNotEmpty)
      .toList();
  final text = ' ${words.join(' ')} ';

  String singular(String w) =>
      w.length > 3 && w.endsWith('s') ? w.substring(0, w.length - 1) : w;
  final stems = {for (final w in words) singular(w)};

  String? best;
  var bestCount = -1;
  for (final MapEntry(key: category, value: count) in totals.entries) {
    final name = category.toLowerCase().trim();
    if (name.isEmpty) continue;
    final matches = name.contains(' ')
        ? text.contains(' $name ')
        : stems.contains(singular(name));
    if (matches && count > bestCount) {
      best = category;
      bestCount = count;
    }
  }
  return best;
}
